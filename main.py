import html
import json
import os
import re
import shutil
import subprocess
import tempfile
import urllib.parse
import urllib.request
from urllib.parse import quote, urljoin, urlparse

import yt_dlp
from fastapi import FastAPI, HTTPException, Query
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, StreamingResponse
from pydantic import BaseModel
from starlette.background import BackgroundTask

app = FastAPI()
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)

DESKTOP_UA = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
    "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
)
MOBILE_UA = (
    "Mozilla/5.0 (Linux; Android 14; Redmi Note 14) "
    "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36"
)
SERVER_BASE = "https://video-server-eight.vercel.app"


class VideoReq(BaseModel):
    url: str
    quality: str = "best"


def get_format(quality: str) -> str:
    if quality == "hd":
        return "best[height<=720][ext=mp4]/best[height<=720]/best"
    if quality == "audio":
        return "bestaudio/best"
    return "best[ext=mp4]/best"


def is_tiktok(url: str) -> bool:
    host = (urlparse(url).netloc or "").lower()
    return "tiktok.com" in host


def is_facebook(url: str) -> bool:
    host = (urlparse(url).netloc or "").lower()
    return "facebook.com" in host or "fb.watch" in host or "fb.com" in host


def resolve_redirects(url: str, user_agent: str = MOBILE_UA, timeout: int = 12) -> tuple[str, str]:
    req = urllib.request.Request(
        url,
        headers={
            "User-Agent": user_agent,
            "Accept-Language": "en-US,en;q=0.9,ar;q=0.8",
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            final_url = resp.geturl() or url
            ctype = resp.headers.get("Content-Type", "")
            body = ""
            if "text/html" in ctype.lower():
                raw = resp.read(350000)
                body = raw.decode("utf-8", errors="ignore")
                m = re.search(
                    r'<meta[^>]+http-equiv=["\']refresh["\'][^>]+content=["\'][^"\']*url=([^"\'>\s]+)',
                    body,
                    re.I,
                )
                if m:
                    refresh_url = html.unescape(m.group(1))
                    if refresh_url.startswith("http"):
                        final_url = refresh_url
            return final_url, body
    except Exception:
        return url, ""


def extract_tiktok_via_tikwm(url: str, quality: str):
    api = "https://www.tikwm.com/api/"
    encoded = urllib.parse.urlencode({"url": url, "hd": "1"}).encode("utf-8")
    req = urllib.request.Request(
        api,
        data=encoded,
        headers={
            "User-Agent": DESKTOP_UA,
            "Content-Type": "application/x-www-form-urlencoded",
        },
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=15) as resp:
        payload = json.loads(resp.read().decode("utf-8", errors="ignore"))

    if payload.get("code") != 0 or not payload.get("data"):
        raise ValueError(payload.get("msg") or "TikWM could not extract post")

    data = payload["data"]
    title = data.get("title") or "منشور تيك توك"
    images = data.get("images") or []
    music_url = data.get("music") or ""

    if images:
        if quality == "audio" and music_url:
            return {
                "type": "audio",
                "title": title,
                "downloadUrl": music_url,
                "ext": "mp3",
            }
        slideshow_video_url = None
        if music_url:
            slideshow_video_url = f"{SERVER_BASE}/slideshow-video?url={quote(url, safe='')}"
        return {
            "type": "photos",
            "title": title,
            "images": images,
            "audioUrl": music_url or None,
            "videoUrl": slideshow_video_url,
            "downloadUrl": slideshow_video_url or images[0],
            "ext": "mp4" if slideshow_video_url else "jpg",
        }

    if quality == "audio" and music_url:
        return {"type": "audio", "title": title, "downloadUrl": music_url, "ext": "mp3"}
    video_url = data.get("hdplay") if quality == "best" else data.get("play")
    video_url = video_url or data.get("play") or data.get("wmplay")
    if video_url:
        return {"type": "video", "title": title, "downloadUrl": video_url, "ext": "mp4"}
    raise ValueError("No media returned by TikWM")


def extract_facebook_photos_from_html(page_html: str, page_url: str):
    found = []
    seen = set()

    def add_url(u: str):
        if not u:
            return
        u = html.unescape(u).replace("\\u0026", "&").replace("\\/", "/")
        if u.startswith("//"):
            u = "https:" + u
        elif u.startswith("/"):
            u = urljoin(page_url, u)
        if not u.startswith("http"):
            return
        lower = u.lower()
        if any(
            skip in lower
            for skip in ["static.xx.fbcdn.net", "rsrc.php", "emoji.php", "p50x50", "s50x50", "s100x100"]
        ):
            return
        if u not in seen:
            seen.add(u)
            found.append(u)

    for pat in [
        r'<meta[^>]+property=["\']og:image["\'][^>]+content=["\']([^"\']+)["\']',
        r'<meta[^>]+content=["\']([^"\']+)["\'][^>]+property=["\']og:image["\']',
        r'<meta[^>]+name=["\']twitter:image["\'][^>]+content=["\']([^"\']+)["\']',
    ]:
        for m in re.findall(pat, page_html, re.I):
            add_url(m)

    if not found:
        for m in re.findall(
            r'https://scontent[^"\'\s<>\\]+?\.(?:jpg|jpeg|png|webp)[^"\'\s<>\\]*',
            page_html,
            re.I,
        ):
            add_url(m)
            if len(found) >= 12:
                break

    title_match = re.search(
        r'<meta[^>]+property=["\']og:title["\'][^>]+content=["\']([^"\']+)["\']',
        page_html,
        re.I,
    )
    title = html.unescape(title_match.group(1)).strip() if title_match else "صورة من فيسبوك"
    return title, found


def download_to_file(url: str, dest_path: str, timeout: int = 25):
    req = urllib.request.Request(url, headers={"User-Agent": DESKTOP_UA})
    with urllib.request.urlopen(req, timeout=timeout) as resp, open(dest_path, "wb") as f:
        shutil.copyfileobj(resp, f)


def find_ffmpeg() -> str:
    exe = shutil.which("ffmpeg")
    if exe:
        return exe
    try:
        import imageio_ffmpeg
        return imageio_ffmpeg.get_ffmpeg_exe()
    except Exception:
        return ""


def get_audio_duration(audio_path: str, ffmpeg_exe: str = "") -> float:
    ffprobe = shutil.which("ffprobe")
    if ffprobe:
        try:
            out = subprocess.check_output(
                [
                    ffprobe, "-v", "error",
                    "-show_entries", "format=duration",
                    "-of", "default=noprint_wrappers=1:nokey=1",
                    audio_path,
                ],
                timeout=10, text=True,
            ).strip()
            return max(1.0, float(out))
        except Exception:
            pass
    if ffmpeg_exe:
        try:
            proc = subprocess.run([ffmpeg_exe, "-i", audio_path], capture_output=True, text=True, timeout=10)
            m = re.search(r"Duration:\s*(\d+):(\d+):(\d+(?:\.\d+)?)", proc.stderr or "")
            if m:
                h, mn, s = float(m.group(1)), float(m.group(2)), float(m.group(3))
                return max(1.0, h * 3600 + mn * 60 + s)
        except Exception:
            pass
    return 0.0


@app.get("/")
def health():
    return {
        "status": "ok",
        "ffmpeg": bool(find_ffmpeg()),
        "features": ["video", "audio", "tiktok_photos", "tiktok_slideshow_mp4", "facebook_share_and_photos"],
    }


@app.post("/download")
def extract_video(req: VideoReq):
    raw_url = (req.url or "").strip()
    if not raw_url:
        raise HTTPException(status_code=400, detail="الرابط فارغ")

    final_url = raw_url
    page_html = ""
    if is_tiktok(raw_url) or is_facebook(raw_url):
        final_url, page_html = resolve_redirects(raw_url, user_agent=MOBILE_UA)

    # 1) TikTok /photo/ slideshow posts (not supported by yt-dlp!)
    if is_tiktok(final_url) and "/photo/" in final_url:
        try:
            return extract_tiktok_via_tikwm(final_url, req.quality)
        except Exception:
            if req.quality == "audio":
                final_url = final_url.replace("/photo/", "/video/")
            else:
                raise HTTPException(status_code=400, detail="تعذر استخراج صور تيك توك حالياً، جرب مرة تانية")

    ydl_opts = {"format": get_format(req.quality), "quiet": True, "no_warnings": True}
    try:
        with yt_dlp.YoutubeDL(ydl_opts) as ydl:
            info = ydl.extract_info(final_url, download=False)
            stream_url = (
                f"{SERVER_BASE}/file"
                f"?url={quote(final_url, safe='')}&quality={quote(req.quality, safe='')}"
            )
            return {
                "title": info.get("title", "فيديو"),
                "downloadUrl": stream_url,
                "ext": "mp3" if req.quality == "audio" else "mp4",
            }
    except Exception as e:
        if is_tiktok(final_url) or is_tiktok(raw_url):
            try:
                return extract_tiktok_via_tikwm(final_url, req.quality)
            except Exception:
                pass

        if is_facebook(final_url) or is_facebook(raw_url):
            if not page_html:
                _, page_html = resolve_redirects(final_url, user_agent=DESKTOP_UA)
            title, imgs = extract_facebook_photos_from_html(page_html, final_url)
            if imgs:
                return {
                    "type": "photos",
                    "title": title,
                    "images": imgs,
                    "audioUrl": None,
                    "videoUrl": None,
                    "downloadUrl": imgs[0],
                    "ext": "jpg",
                }
            raise HTTPException(
                status_code=400,
                detail="الرابط من فيسبوك غير مدعوم (قد يكون خاص أو يحتاج تسجيل دخول أو منشور نصي فقط)",
            )

        raise HTTPException(status_code=400, detail=str(e))


@app.get("/slideshow-video")
def build_slideshow_video(url: str = Query(...)):
    """Stitch TikTok photo slideshow (1 or more images) + its audio into a single MP4 video."""
    ffmpeg = find_ffmpeg()
    if not ffmpeg:
        raise HTTPException(
            status_code=501,
            detail="السيرفر الحالي لا يحتوي على ffmpeg لدمج الصورة مع الصوت في فيديو MP4",
        )

    final_url = url
    if is_tiktok(url):
        final_url, _ = resolve_redirects(url, user_agent=MOBILE_UA)

    data = extract_tiktok_via_tikwm(final_url, "best")
    images = data.get("images") or []
    audio_url = data.get("audioUrl")
    if not images or not audio_url:
        raise HTTPException(status_code=400, detail="لم يتم العثور على صور وصوت للدمج")

    tmpdir = tempfile.mkdtemp(prefix="ttslide_")
    out_mp4 = os.path.join(tmpdir, "tiktok_slideshow.mp4")
    audio_path = os.path.join(tmpdir, "audio.mp3")

    try:
        download_to_file(audio_url, audio_path)
        img_paths = []
        for idx, img_url in enumerate(images[:15]):
            ip = os.path.join(tmpdir, f"img_{idx:02d}.jpg")
            download_to_file(img_url, ip)
            img_paths.append(ip)

        # Ensure even dimensions + mobile-friendly 720p H.264/AAC MP4
        vf = "scale=720:1280:force_original_aspect_ratio=decrease,pad=720:1280:(ow-iw)/2:(oh-ih)/2:black,format=yuv420p"

        if len(img_paths) == 1:
            cmd = [
                ffmpeg, "-y",
                "-loop", "1",
                "-i", img_paths[0],
                "-i", audio_path,
                "-vf", vf,
                "-c:v", "libx264", "-preset", "veryfast", "-tune", "stillimage", "-crf", "26",
                "-c:a", "aac", "-b:a", "128k",
                "-shortest",
                "-movflags", "+faststart",
                out_mp4,
            ]
        else:
            total_dur = get_audio_duration(audio_path, ffmpeg)
            per_img = max(2.0, (total_dur / len(img_paths)) if total_dur > 0 else 3.0)
            list_path = os.path.join(tmpdir, "list.txt")
            with open(list_path, "w", encoding="utf-8") as lf:
                for ip in img_paths:
                    lf.write(f"file '{ip}'\n")
                    lf.write(f"duration {per_img:.2f}\n")
                lf.write(f"file '{img_paths[-1]}'\n")
            cmd = [
                ffmpeg, "-y",
                "-f", "concat", "-safe", "0", "-i", list_path,
                "-i", audio_path,
                "-vf", vf,
                "-c:v", "libx264", "-preset", "veryfast", "-crf", "26",
                "-c:a", "aac", "-b:a", "128k",
                "-shortest",
                "-movflags", "+faststart",
                out_mp4,
            ]

        subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, timeout=55)

        return FileResponse(
            out_mp4,
            media_type="video/mp4",
            filename="tiktok_video.mp4",
            background=BackgroundTask(lambda: shutil.rmtree(tmpdir, ignore_errors=True)),
        )
    except Exception as e:
        shutil.rmtree(tmpdir, ignore_errors=True)
        raise HTTPException(status_code=500, detail=f"تعذر دمج الصورة والصوت في فيديو: {e}")


@app.get("/proxy-image")
def proxy_image(url: str = Query(...), name: str = Query("photo.jpg")):
    if not url.startswith("http"):
        raise HTTPException(status_code=400, detail="رابط غير صالح")
    try:
        safe_name = re.sub(r"[^a-zA-Z0-9._-]", "_", name) or "photo.jpg"
        req = urllib.request.Request(url, headers={"User-Agent": DESKTOP_UA})
        resp = urllib.request.urlopen(req, timeout=25)

        def iterimg():
            try:
                while True:
                    chunk = resp.read(65536)
                    if not chunk:
                        break
                    yield chunk
            finally:
                resp.close()

        return StreamingResponse(
            iterimg(),
            media_type="image/jpeg",
            headers={"Content-Disposition": f'attachment; filename="{safe_name}"'},
        )
    except Exception as e:
        raise HTTPException(status_code=400, detail=str(e))


@app.get("/file")
def stream_video(url: str = Query(...), quality: str = Query("best")):
    target_url = url
    if is_tiktok(url) or is_facebook(url):
        target_url, _ = resolve_redirects(url, user_agent=MOBILE_UA)

    ydl_opts = {"format": get_format(quality), "quiet": True, "no_warnings": True}
    try:
        with yt_dlp.YoutubeDL(ydl_opts) as ydl:
            info = ydl.extract_info(target_url, download=False)
            direct_url = info.get("url")
            headers = info.get("http_headers", {})
            if not direct_url:
                raise HTTPException(status_code=400, detail="لم يتم العثور على رابط الفيديو")
            req = urllib.request.Request(direct_url, headers=headers)
            opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(ydl.cookiejar))
            resp = opener.open(req, timeout=30)

            def iterfile():
                try:
                    while True:
                        chunk = resp.read(65536)
                        if not chunk:
                            break
                        yield chunk
                finally:
                    resp.close()

            ext = "mp3" if quality == "audio" else "mp4"
            media = "audio/mpeg" if quality == "audio" else "video/mp4"
            return StreamingResponse(
                iterfile(),
                media_type=media,
                headers={"Content-Disposition": f'attachment; filename="video.{ext}"'},
            )
    except Exception as e:
        raise HTTPException(status_code=400, detail=str(e))
