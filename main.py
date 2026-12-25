import base64
import html
import ipaddress
import json
import os
import re
import shutil
import socket
import subprocess
import tempfile
import urllib.parse
import urllib.request
from typing import Any
from urllib.parse import quote, urljoin, urlparse

import yt_dlp
from fastapi import FastAPI, HTTPException, Query, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, StreamingResponse
from pydantic import BaseModel
from starlette.background import BackgroundTask

app = FastAPI(title="Video Downloader Server", version="2.0.0")
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
    expose_headers=["Content-Disposition", "Content-Length"],
)

DESKTOP_UA = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
    "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
)
MOBILE_UA = (
    "Mozilla/5.0 (Linux; Android 14; Redmi Note 14) "
    "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"
)
MAX_FILENAME_LEN = 80
COOKIES_CACHE_PATH: str | None = None


class VideoReq(BaseModel):
    url: str
    quality: str = "best"


class InfoReq(BaseModel):
    url: str


def extract_first_url(text: str) -> str:
    raw = (text or "").strip()
    if not raw:
        return ""
    match = re.search(r"https?://[^\s<>'\"`]+", raw)
    if match:
        return match.group(0).rstrip(".,);!\"'")
    return raw


def is_safe_public_url(url: str) -> bool:
    try:
        parsed = urlparse(url)
    except Exception:
        return False
    if parsed.scheme not in ("http", "https"):
        return False
    host = (parsed.hostname or "").strip().lower()
    if not host or host in ("localhost", "localhost.localdomain"):
        return False
    try:
        ip = ipaddress.ip_address(host)
        return not (
            ip.is_private
            or ip.is_loopback
            or ip.is_link_local
            or ip.is_multicast
            or ip.is_reserved
            or ip.is_unspecified
        )
    except ValueError:
        pass
    try:
        infos = socket.getaddrinfo(host, None, proto=socket.IPPROTO_TCP)
        for info in infos:
            addr = info[4][0]
            ip = ipaddress.ip_address(addr)
            if (
                ip.is_private
                or ip.is_loopback
                or ip.is_link_local
                or ip.is_multicast
                or ip.is_reserved
                or ip.is_unspecified
            ):
                return False
    except Exception:
        # Allow DNS resolution errors to surface naturally in HTTP/yt-dlp handlers
        return True
    return True


def require_public_url(raw_text: str) -> str:
    url = extract_first_url(raw_text)
    if not url:
        raise HTTPException(status_code=400, detail="الرابط فارغ")
    if not url.startswith(("http://", "https://")):
        raise HTTPException(status_code=400, detail="يرجى إدخال رابط صحيح يبدأ بـ http أو https")
    if not is_safe_public_url(url):
        raise HTTPException(status_code=400, detail="الرابط غير مسموح به")
    return url


def get_base_url(request: Request) -> str:
    configured = (os.getenv("PUBLIC_BASE_URL") or "").strip().rstrip("/")
    if configured:
        return configured
    proto = request.headers.get("x-forwarded-proto") or request.url.scheme or "https"
    host = request.headers.get("x-forwarded-host") or request.headers.get("host") or request.url.netloc
    return f"{proto}://{host}".rstrip("/")


def detect_platform(url: str) -> str:
    host = (urlparse(url).netloc or "").lower()
    if any(d in host for d in ("youtube.com", "youtu.be", "youtube-nocookie.com")):
        return "youtube"
    if "tiktok.com" in host:
        return "tiktok"
    if any(d in host for d in ("facebook.com", "fb.watch", "fb.com")):
        return "facebook"
    if any(d in host for d in ("instagram.com", "instagr.am", "ig.me")):
        return "instagram"
    return "other"


def is_tiktok(url: str) -> bool:
    return detect_platform(url) == "tiktok"


def is_facebook(url: str) -> bool:
    return detect_platform(url) == "facebook"


def is_instagram(url: str) -> bool:
    return detect_platform(url) == "instagram"


def find_ffmpeg() -> str:
    exe = shutil.which("ffmpeg")
    if exe:
        return exe
    try:
        import imageio_ffmpeg

        return imageio_ffmpeg.get_ffmpeg_exe()
    except Exception:
        return ""


def get_cookies_file() -> str | None:
    global COOKIES_CACHE_PATH
    file_env = (os.getenv("YTDLP_COOKIES_FILE") or "").strip()
    if file_env and os.path.isfile(file_env):
        return file_env
    b64 = (os.getenv("YTDLP_COOKIES_B64") or "").strip()
    if not b64:
        return None
    if COOKIES_CACHE_PATH and os.path.isfile(COOKIES_CACHE_PATH):
        return COOKIES_CACHE_PATH
    try:
        decoded = base64.b64decode(b64)
        fd, path = tempfile.mkstemp(prefix="ytdlp_cookies_", suffix=".txt")
        with os.fdopen(fd, "wb") as f:
            f.write(decoded)
        COOKIES_CACHE_PATH = path
        return path
    except Exception:
        return None


def base_ydl_opts() -> dict[str, Any]:
    opts: dict[str, Any] = {
        "quiet": True,
        "no_warnings": True,
        "noplaylist": True,
        "geo_bypass": True,
        "socket_timeout": 25,
        "http_headers": {
            "User-Agent": DESKTOP_UA,
            "Accept-Language": "ar,en-US;q=0.9,en;q=0.8",
        },
    }
    ffmpeg = find_ffmpeg()
    if ffmpeg:
        opts["ffmpeg_location"] = ffmpeg
    cookies = get_cookies_file()
    if cookies:
        opts["cookiefile"] = cookies
    return opts


def sanitize_filename(title: str, ext: str, fallback: str = "video") -> tuple[str, str]:
    cleaned = re.sub(r'[\\/:*?"<>|\r\n\t]+', " ", title or "").strip()
    cleaned = re.sub(r"\s+", " ", cleaned)[:MAX_FILENAME_LEN].strip(" .")
    if not cleaned:
        cleaned = fallback
    ascii_name = re.sub(r"[^a-zA-Z0-9._ -]", "", cleaned).strip()
    ascii_name = re.sub(r"\s+", "_", ascii_name)[:48].strip("._") or fallback
    utf8_name = f"{cleaned}.{ext}"
    ascii_full = f"{ascii_name}.{ext}"
    return ascii_full, utf8_name


def build_content_disposition(title: str, ext: str, fallback: str = "video") -> str:
    ascii_full, utf8_name = sanitize_filename(title, ext, fallback)
    return f"attachment; filename=\"{ascii_full}\"; filename*=UTF-8''{quote(utf8_name, safe='')}"


def parse_quality(quality: str) -> dict[str, Any]:
    q = (quality or "best").strip().lower()
    if q in ("audio", "mp3", "audio_192"):
        return {"kind": "audio", "bitrate": "192", "height": None, "ext": "mp3", "id": "audio_192"}
    if q == "audio_128":
        return {"kind": "audio", "bitrate": "128", "height": None, "ext": "mp3", "id": "audio_128"}
    if q == "audio_320":
        return {"kind": "audio", "bitrate": "320", "height": None, "ext": "mp3", "id": "audio_320"}
    if q == "hd":
        return {"kind": "video", "height": 720, "ext": "mp4", "id": "720p"}
    m = re.match(r"^(\d{3,4})p?$", q)
    if m:
        h = max(144, min(2160, int(m.group(1))))
        return {"kind": "video", "height": h, "ext": "mp4", "id": f"{h}p"}
    return {"kind": "video", "height": None, "ext": "mp4", "id": "best"}


def get_format_selector(quality: str, has_ffmpeg: bool) -> str:
    spec = parse_quality(quality)
    if spec["kind"] == "audio":
        return "bestaudio[ext=m4a]/bestaudio/best"
    h = spec["height"]
    if has_ffmpeg:
        if h:
            return (
                f"bestvideo[height<={h}][vcodec^=avc1]+bestaudio[ext=m4a]/"
                f"bestvideo[height<={h}]+bestaudio/"
                f"best[height<={h}][ext=mp4]/best[height<={h}]/best"
            )
        return (
            "bestvideo[vcodec^=avc1]+bestaudio[ext=m4a]/"
            "bestvideo+bestaudio/"
            "best[ext=mp4]/best"
        )
    if h:
        return f"best[height<={h}][ext=mp4]/best[height<={h}]/best"
    return "best[ext=mp4]/best"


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
                raw = resp.read(450000)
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


def normalize_tikwm_url(maybe_url: str | None) -> str:
    if not maybe_url:
        return ""
    if maybe_url.startswith("http"):
        return maybe_url
    if maybe_url.startswith("//"):
        return "https:" + maybe_url
    return urljoin("https://www.tikwm.com", maybe_url)


def fetch_tikwm_data(url: str) -> dict[str, Any]:
    api = "https://www.tikwm.com/api/"
    encoded = urllib.parse.urlencode({"url": url, "hd": "1"}).encode("utf-8")
    req = urllib.request.Request(
        api,
        data=encoded,
        headers={
            "User-Agent": DESKTOP_UA,
            "Content-Type": "application/x-www-form-urlencoded",
            "Accept": "application/json",
        },
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=18) as resp:
        payload = json.loads(resp.read().decode("utf-8", errors="ignore"))

    if payload.get("code") != 0 or not payload.get("data"):
        raise ValueError(payload.get("msg") or "TikWM could not extract post")
    return payload["data"]


def build_tiktok_info(url: str, data: dict[str, Any], base_url: str) -> dict[str, Any]:
    title = (data.get("title") or "").strip() or "فيديو تيك توك"
    author_obj = data.get("author") or {}
    author = author_obj.get("nickname") or author_obj.get("unique_id") or ""
    thumbnail = normalize_tikwm_url(data.get("origin_cover") or data.get("cover"))
    duration = int(data.get("duration") or 0) or None
    images = [normalize_tikwm_url(u) for u in (data.get("images") or []) if u]
    music_url = normalize_tikwm_url(data.get("music"))
    hd_url = normalize_tikwm_url(data.get("hdplay"))
    sd_url = normalize_tikwm_url(data.get("play"))
    hd_size = data.get("hd_size") or None
    sd_size = data.get("size") or None
    encoded_src = quote(url, safe="")

    if images:
        slideshow_url = f"{base_url}/slideshow-video?url={encoded_src}" if music_url else None
        qualities = []
        if slideshow_url and find_ffmpeg():
            qualities.append(
                {
                    "id": "slideshow_mp4",
                    "label": "فيديو سلايد شو (MP4)",
                    "sublabel": "دمج الصور مع الصوت",
                    "ext": "mp4",
                    "kind": "video",
                    "height": 1280,
                    "filesize": None,
                    "downloadUrl": slideshow_url,
                }
            )
        if music_url:
            qualities.append(
                {
                    "id": "audio_192",
                    "label": "صوت فقط (MP3)",
                    "sublabel": "الصوت الأصلي للمنشور",
                    "ext": "mp3",
                    "kind": "audio",
                    "height": None,
                    "filesize": None,
                    "downloadUrl": f"{base_url}/file?url={encoded_src}&quality=audio",
                }
            )
        return {
            "platform": "tiktok",
            "type": "photos",
            "title": title,
            "author": author,
            "thumbnail": thumbnail or (images[0] if images else None),
            "duration": duration,
            "sourceUrl": url,
            "watermarkFree": True,
            "images": images,
            "audioUrl": f"{base_url}/file?url={encoded_src}&quality=audio" if music_url else None,
            "videoUrl": slideshow_url,
            "downloadUrl": slideshow_url or images[0],
            "ext": "mp4" if slideshow_url else "jpg",
            "qualities": qualities,
        }

    qualities: list[dict[str, Any]] = []
    if hd_url:
        qualities.append(
            {
                "id": "1080p",
                "label": "HD بدون علامة مائية",
                "sublabel": "أعلى جودة متاحة",
                "ext": "mp4",
                "kind": "video",
                "height": 1080,
                "filesize": hd_size,
                "downloadUrl": f"{base_url}/file?url={encoded_src}&quality=best",
            }
        )
    if sd_url and sd_url != hd_url:
        qualities.append(
            {
                "id": "720p",
                "label": "جودة قياسية بدون علامة مائية",
                "sublabel": "حجم أقل وتوفير باقة",
                "ext": "mp4",
                "kind": "video",
                "height": 720,
                "filesize": sd_size,
                "downloadUrl": f"{base_url}/file?url={encoded_src}&quality=720p",
            }
        )
    elif sd_url and not hd_url:
        qualities.append(
            {
                "id": "best",
                "label": "بدون علامة مائية",
                "sublabel": "أفضل جودة متاحة",
                "ext": "mp4",
                "kind": "video",
                "height": 720,
                "filesize": sd_size,
                "downloadUrl": f"{base_url}/file?url={encoded_src}&quality=best",
            }
        )

    if music_url:
        qualities.append(
            {
                "id": "audio_192",
                "label": "صوت فقط (MP3)",
                "sublabel": "الصوت الأصلي بدون علامة مائية",
                "ext": "mp3",
                "kind": "audio",
                "height": None,
                "filesize": None,
                "downloadUrl": f"{base_url}/file?url={encoded_src}&quality=audio",
            }
        )

    if not qualities:
        raise ValueError("No media returned by TikWM")

    return {
        "platform": "tiktok",
        "type": "video",
        "title": title,
        "author": author,
        "thumbnail": thumbnail,
        "duration": duration,
        "sourceUrl": url,
        "watermarkFree": True,
        "images": [],
        "audioUrl": f"{base_url}/file?url={encoded_src}&quality=audio" if music_url else None,
        "videoUrl": qualities[0]["downloadUrl"],
        "downloadUrl": qualities[0]["downloadUrl"],
        "ext": "mp4",
        "qualities": qualities,
    }


def extract_tiktok_via_tikwm(url: str, quality: str, base_url: str):
    data = fetch_tikwm_data(url)
    info = build_tiktok_info(url, data, base_url)
    if info["type"] == "photos":
        if quality in ("audio", "audio_128", "audio_192", "audio_320", "mp3") and info.get("audioUrl"):
            return {
                "type": "audio",
                "platform": "tiktok",
                "title": info["title"],
                "author": info["author"],
                "thumbnail": info["thumbnail"],
                "downloadUrl": info["audioUrl"],
                "ext": "mp3",
            }
        return info

    spec = parse_quality(quality)
    if spec["kind"] == "audio" and info.get("audioUrl"):
        return {
            "type": "audio",
            "platform": "tiktok",
            "title": info["title"],
            "author": info["author"],
            "thumbnail": info["thumbnail"],
            "downloadUrl": info["audioUrl"],
            "ext": "mp3",
            "qualities": info["qualities"],
        }
    target_url = info["downloadUrl"]
    if spec["height"] and spec["height"] <= 720:
        for q in info["qualities"]:
            if q["kind"] == "video" and q.get("height") and q["height"] <= 720:
                target_url = q["downloadUrl"]
                break
    return {
        **info,
        "downloadUrl": target_url,
        "ext": "mp4",
    }


def extract_html_photos(page_html: str, page_url: str, default_title: str) -> tuple[str, list[str]]:
    found: list[str] = []
    seen: set[str] = set()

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
            for skip in (
                "static.xx.fbcdn.net",
                "rsrc.php",
                "emoji.php",
                "p50x50",
                "s50x50",
                "s100x100",
                "static.cdninstagram.com",
            )
        ):
            return
        if u not in seen:
            seen.add(u)
            found.append(u)

    for pat in (
        r'<meta[^>]+property=["\']og:image["\'][^>]+content=["\']([^"\']+)["\']',
        r'<meta[^>]+content=["\']([^"\']+)["\'][^>]+property=["\']og:image["\']',
        r'<meta[^>]+name=["\']twitter:image["\'][^>]+content=["\']([^"\']+)["\']',
    ):
        for m in re.findall(pat, page_html, re.I):
            add_url(m)

    if not found:
        for m in re.findall(
            r'https://(?:scontent|instagram\.f)[^"\'\s<>\\]+?\.(?:jpg|jpeg|png|webp)[^"\'\s<>\\]*',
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
    title = html.unescape(title_match.group(1)).strip() if title_match else default_title
    return title, found


def estimate_audio_size(formats: list[dict[str, Any]], duration: float | None, bitrate_kbps: int) -> int | None:
    if duration and duration > 0:
        return int((duration * bitrate_kbps * 1000) / 8)
    audio_sizes = [
        f.get("filesize") or f.get("filesize_approx")
        for f in formats
        if f.get("acodec") != "none" and f.get("vcodec") == "none"
    ]
    audio_sizes = [s for s in audio_sizes if s]
    return max(audio_sizes) if audio_sizes else None


def build_qualities_from_ydl(
    info: dict[str, Any],
    source_url: str,
    base_url: str,
    has_ffmpeg: bool,
) -> list[dict[str, Any]]:
    formats = info.get("formats") or []
    duration = info.get("duration")
    encoded_src = quote(source_url, safe="")

    best_audio_size = 0
    for f in formats:
        if f.get("vcodec") == "none" and f.get("acodec") not in (None, "none"):
            sz = f.get("filesize") or f.get("filesize_approx") or 0
            if sz > best_audio_size:
                best_audio_size = sz

    height_best: dict[int, dict[str, Any]] = {}
    progressive_heights: set[int] = set()
    for f in formats:
        vcodec = f.get("vcodec")
        acodec = f.get("acodec")
        h = f.get("height")
        if not h or vcodec in (None, "none"):
            continue
        is_progressive = acodec not in (None, "none")
        if is_progressive:
            progressive_heights.add(int(h))
        if not has_ffmpeg and not is_progressive:
            continue
        sz = f.get("filesize") or f.get("filesize_approx") or 0
        if not is_progressive and sz and best_audio_size:
            sz = sz + best_audio_size
        existing = height_best.get(int(h))
        # Prefer mp4 / higher size estimate if same height
        score = (
            1 if (f.get("ext") == "mp4") else 0,
            1 if is_progressive else 0,
            f.get("tbr") or 0,
            sz,
        )
        if not existing or score > existing["score"]:
            height_best[int(h)] = {"height": int(h), "size": sz or None, "score": score}

    label_map = {
        2160: ("2160p 4K", "فائقة الوضوح"),
        1440: ("1440p 2K", "جودة عالية جداً"),
        1080: ("1080p Full HD", "وضوح كامل"),
        720: ("720p HD", "وضوح عالي"),
        480: ("480p SD", "جودة متوسطة"),
        360: ("360p", "حجم صغير"),
        240: ("240p", "توفير باقة"),
    }

    qualities: list[dict[str, Any]] = []
    # Map exact heights to clean standard buckets
    bucket_targets = [2160, 1440, 1080, 720, 480, 360, 240]
    used_heights: set[int] = set()

    if height_best:
        available_sorted = sorted(height_best.keys(), reverse=True)
        for target in bucket_targets:
            matched = next(
                (h for h in available_sorted if h not in used_heights and abs(h - target) <= (120 if target >= 720 else 60)),
                None,
            )
            if matched is None:
                continue
            if not has_ffmpeg and matched not in progressive_heights:
                continue
            used_heights.add(matched)
            entry = height_best[matched]
            label, sublabel = label_map[target]
            qualities.append(
                {
                    "id": f"{target}p",
                    "label": label,
                    "sublabel": sublabel,
                    "ext": "mp4",
                    "kind": "video",
                    "height": target,
                    "filesize": entry["size"],
                    "downloadUrl": f"{base_url}/file?url={encoded_src}&quality={target}p",
                }
            )

    if not qualities:
        qualities.append(
            {
                "id": "best",
                "label": "أفضل جودة متاحة",
                "sublabel": "فيديو MP4",
                "ext": "mp4",
                "kind": "video",
                "height": None,
                "filesize": info.get("filesize") or info.get("filesize_approx"),
                "downloadUrl": f"{base_url}/file?url={encoded_src}&quality=best",
            }
        )

    qualities.append(
        {
            "id": "audio_192",
            "label": "صوت فقط MP3 (192kbps)",
            "sublabel": "جودة صوت ممتازة",
            "ext": "mp3",
            "kind": "audio",
            "height": None,
            "filesize": estimate_audio_size(formats, duration, 192),
            "downloadUrl": f"{base_url}/file?url={encoded_src}&quality=audio_192",
        }
    )
    if has_ffmpeg:
        qualities.append(
            {
                "id": "audio_320",
                "label": "صوت فقط MP3 (320kbps)",
                "sublabel": "أعلى جودة صوت",
                "ext": "mp3",
                "kind": "audio",
                "height": None,
                "filesize": estimate_audio_size(formats, duration, 320),
                "downloadUrl": f"{base_url}/file?url={encoded_src}&quality=audio_320",
            }
        )
    return qualities


def download_to_file(url: str, dest_path: str, timeout: int = 30, headers: dict[str, str] | None = None):
    req_headers = {"User-Agent": DESKTOP_UA}
    if headers:
        req_headers.update(headers)
    req = urllib.request.Request(url, headers=req_headers)
    with urllib.request.urlopen(req, timeout=timeout) as resp, open(dest_path, "wb") as f:
        shutil.copyfileobj(resp, f)


def get_audio_duration(audio_path: str, ffmpeg_exe: str = "") -> float:
    ffprobe = shutil.which("ffprobe")
    if ffprobe:
        try:
            out = subprocess.check_output(
                [
                    ffprobe,
                    "-v",
                    "error",
                    "-show_entries",
                    "format=duration",
                    "-of",
                    "default=noprint_wrappers=1:nokey=1",
                    audio_path,
                ],
                timeout=10,
                text=True,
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


def extract_media_info(raw_url: str, base_url: str) -> dict[str, Any]:
    platform = detect_platform(raw_url)
    final_url = raw_url
    page_html = ""
    if platform in ("tiktok", "facebook", "instagram"):
        final_url, page_html = resolve_redirects(raw_url, user_agent=MOBILE_UA)
        platform = detect_platform(final_url) if detect_platform(final_url) != "other" else platform

    # Primary TikTok extractor: watermark-free HD/SD + audio + photo slideshows
    if platform == "tiktok":
        try:
            data = fetch_tikwm_data(final_url)
            return build_tiktok_info(final_url, data, base_url)
        except Exception:
            if "/photo/" in final_url:
                raise HTTPException(
                    status_code=400,
                    detail="تعذر استخراج صور تيك توك حالياً، جرب مرة أخرى",
                )

    has_ffmpeg = bool(find_ffmpeg())
    ydl_opts = {**base_ydl_opts(), "format": get_format_selector("best", has_ffmpeg)}
    try:
        with yt_dlp.YoutubeDL(ydl_opts) as ydl:
            info = ydl.extract_info(final_url, download=False)
            if not info:
                raise ValueError("Empty extractor response")
            if info.get("entries"):
                entries = [e for e in info["entries"] if e]
                if not entries:
                    raise ValueError("No entries found")
                info = entries[0]
            qualities = build_qualities_from_ydl(info, final_url, base_url, has_ffmpeg)
            return {
                "platform": platform,
                "type": "video",
                "title": (info.get("title") or "").strip() or "فيديو",
                "author": info.get("uploader") or info.get("channel") or "",
                "thumbnail": info.get("thumbnail"),
                "duration": int(info["duration"]) if info.get("duration") else None,
                "sourceUrl": final_url,
                "watermarkFree": platform in ("tiktok", "youtube", "facebook", "instagram"),
                "images": [],
                "audioUrl": next((q["downloadUrl"] for q in qualities if q["kind"] == "audio"), None),
                "videoUrl": qualities[0]["downloadUrl"],
                "downloadUrl": qualities[0]["downloadUrl"],
                "ext": "mp4",
                "qualities": qualities,
            }
    except Exception as e:
        if platform == "facebook":
            if not page_html:
                _, page_html = resolve_redirects(final_url, user_agent=DESKTOP_UA)
            title, imgs = extract_html_photos(page_html, final_url, "صورة من فيسبوك")
            if imgs:
                return {
                    "platform": "facebook",
                    "type": "photos",
                    "title": title,
                    "author": "",
                    "thumbnail": imgs[0],
                    "duration": None,
                    "sourceUrl": final_url,
                    "watermarkFree": True,
                    "images": imgs,
                    "audioUrl": None,
                    "videoUrl": None,
                    "downloadUrl": imgs[0],
                    "ext": "jpg",
                    "qualities": [],
                }
            raise HTTPException(
                status_code=400,
                detail="الرابط من فيسبوك غير مدعوم (قد يكون خاصاً أو يحتاج تسجيل دخول أو منشوراً نصياً فقط)",
            )

        if platform == "instagram":
            if not page_html:
                _, page_html = resolve_redirects(final_url, user_agent=DESKTOP_UA)
            title, imgs = extract_html_photos(page_html, final_url, "منشور إنستجرام")
            if imgs:
                return {
                    "platform": "instagram",
                    "type": "photos",
                    "title": title,
                    "author": "",
                    "thumbnail": imgs[0],
                    "duration": None,
                    "sourceUrl": final_url,
                    "watermarkFree": True,
                    "images": imgs,
                    "audioUrl": None,
                    "videoUrl": None,
                    "downloadUrl": imgs[0],
                    "ext": "jpg",
                    "qualities": [],
                }
            raise HTTPException(
                status_code=400,
                detail="تعذر استخراج رابط إنستجرام (قد يكون الحساب خاصاً أو يحتاج Cookies على السيرفر)",
            )

        raise HTTPException(status_code=400, detail=f"تعذر استخراج الفيديو: {e}")


def stream_remote_url(
    url: str,
    media_type: str,
    content_disposition: str,
    headers: dict[str, str] | None = None,
    opener: urllib.request.OpenerDirector | None = None,
    timeout: int = 30,
) -> StreamingResponse:
    req_headers = {"User-Agent": DESKTOP_UA}
    if headers:
        req_headers.update(headers)
    req = urllib.request.Request(url, headers=req_headers)
    resp = opener.open(req, timeout=timeout) if opener else urllib.request.urlopen(req, timeout=timeout)
    content_length = resp.headers.get("Content-Length")

    def iter_chunks():
        try:
            while True:
                chunk = resp.read(65536)
                if not chunk:
                    break
                yield chunk
        finally:
            resp.close()

    resp_headers = {"Content-Disposition": content_disposition}
    if content_length:
        resp_headers["Content-Length"] = content_length
    return StreamingResponse(iter_chunks(), media_type=media_type, headers=resp_headers)


@app.get("/")
def health():
    return {
        "status": "ok",
        "version": "2.0.0",
        "ffmpeg": bool(find_ffmpeg()),
        "cookiesConfigured": bool(get_cookies_file()),
        "features": [
            "info",
            "multi_quality",
            "video_mp4_merge",
            "audio_mp3",
            "tiktok_no_watermark",
            "tiktok_photos",
            "tiktok_slideshow_mp4",
            "facebook_share_and_photos",
            "instagram_reels_and_photos",
        ],
    }


@app.post("/info")
def get_video_info(req: InfoReq, request: Request):
    clean_url = require_public_url(req.url)
    return extract_media_info(clean_url, get_base_url(request))


@app.post("/download")
def extract_video(req: VideoReq, request: Request):
    clean_url = require_public_url(req.url)
    base_url = get_base_url(request)
    info = extract_media_info(clean_url, base_url)
    if info["type"] == "photos":
        spec = parse_quality(req.quality)
        if spec["kind"] == "audio" and info.get("audioUrl"):
            return {
                "type": "audio",
                "platform": info["platform"],
                "title": info["title"],
                "author": info.get("author"),
                "thumbnail": info.get("thumbnail"),
                "downloadUrl": info["audioUrl"],
                "ext": "mp3",
            }
        return info

    spec = parse_quality(req.quality)
    encoded_src = quote(info["sourceUrl"], safe="")
    if spec["kind"] == "audio":
        return {
            **info,
            "type": "audio",
            "downloadUrl": f"{base_url}/file?url={encoded_src}&quality={quote(spec['id'], safe='')}",
            "ext": "mp3",
        }

    download_url = f"{base_url}/file?url={encoded_src}&quality={quote(spec['id'], safe='')}"
    return {
        **info,
        "downloadUrl": download_url,
        "ext": "mp4",
    }


@app.get("/slideshow-video")
def build_slideshow_video(url: str = Query(...)):
    """Stitch TikTok photo slideshow (1 or more images) + its audio into a single MP4 video."""
    clean_url = require_public_url(url)
    ffmpeg = find_ffmpeg()
    if not ffmpeg:
        raise HTTPException(
            status_code=501,
            detail="السيرفر الحالي لا يحتوي على ffmpeg لدمج الصور مع الصوت في فيديو MP4",
        )

    final_url = clean_url
    if is_tiktok(clean_url):
        final_url, _ = resolve_redirects(clean_url, user_agent=MOBILE_UA)

    data = fetch_tikwm_data(final_url)
    title = (data.get("title") or "").strip() or "tiktok_slideshow"
    images = [normalize_tikwm_url(u) for u in (data.get("images") or []) if u]
    audio_url = normalize_tikwm_url(data.get("music"))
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

        vf = "scale=720:1280:force_original_aspect_ratio=decrease,pad=720:1280:(ow-iw)/2:(oh-ih)/2:black,format=yuv420p"

        if len(img_paths) == 1:
            cmd = [
                ffmpeg,
                "-y",
                "-loop",
                "1",
                "-i",
                img_paths[0],
                "-i",
                audio_path,
                "-vf",
                vf,
                "-c:v",
                "libx264",
                "-preset",
                "veryfast",
                "-tune",
                "stillimage",
                "-crf",
                "26",
                "-c:a",
                "aac",
                "-b:a",
                "128k",
                "-shortest",
                "-movflags",
                "+faststart",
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
                ffmpeg,
                "-y",
                "-f",
                "concat",
                "-safe",
                "0",
                "-i",
                list_path,
                "-i",
                audio_path,
                "-vf",
                vf,
                "-c:v",
                "libx264",
                "-preset",
                "veryfast",
                "-crf",
                "26",
                "-c:a",
                "aac",
                "-b:a",
                "128k",
                "-shortest",
                "-movflags",
                "+faststart",
                out_mp4,
            ]

        subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, timeout=120)
        ascii_name, _ = sanitize_filename(title, "mp4", "tiktok_video")
        return FileResponse(
            out_mp4,
            media_type="video/mp4",
            filename=ascii_name,
            headers={"Content-Disposition": build_content_disposition(title, "mp4", "tiktok_video")},
            background=BackgroundTask(lambda: shutil.rmtree(tmpdir, ignore_errors=True)),
        )
    except Exception as e:
        shutil.rmtree(tmpdir, ignore_errors=True)
        raise HTTPException(status_code=500, detail=f"تعذر دمج الصور والصوت في فيديو: {e}")


@app.get("/proxy-image")
def proxy_image(url: str = Query(...), name: str = Query("photo.jpg")):
    clean_url = require_public_url(url)
    try:
        safe_name = re.sub(r"[^a-zA-Z0-9._-]", "_", name) or "photo.jpg"
        return stream_remote_url(
            clean_url,
            media_type="image/jpeg",
            content_disposition=f'attachment; filename="{safe_name}"',
            timeout=25,
        )
    except Exception as e:
        raise HTTPException(status_code=400, detail=str(e))


@app.get("/file")
def stream_video(url: str = Query(...), quality: str = Query("best")):
    clean_url = require_public_url(url)
    target_url = clean_url
    platform = detect_platform(clean_url)
    if platform in ("tiktok", "facebook", "instagram"):
        target_url, _ = resolve_redirects(clean_url, user_agent=MOBILE_UA)
        platform = detect_platform(target_url) if detect_platform(target_url) != "other" else platform

    spec = parse_quality(quality)
    is_audio = spec["kind"] == "audio"
    ffmpeg = find_ffmpeg()

    # For TikTok, serve watermark-free media from TikWM first
    if platform == "tiktok":
        try:
            data = fetch_tikwm_data(target_url)
            title = (data.get("title") or "").strip() or "tiktok_video"
            if is_audio:
                music_url = normalize_tikwm_url(data.get("music"))
                if music_url:
                    return stream_remote_url(
                        music_url,
                        media_type="audio/mpeg",
                        content_disposition=build_content_disposition(title, "mp3", "tiktok_audio"),
                        timeout=40,
                    )
            else:
                hd_url = normalize_tikwm_url(data.get("hdplay"))
                sd_url = normalize_tikwm_url(data.get("play"))
                chosen = hd_url if (not spec["height"] or spec["height"] >= 1080) else (sd_url or hd_url)
                chosen = chosen or sd_url
                if chosen:
                    return stream_remote_url(
                        chosen,
                        media_type="video/mp4",
                        content_disposition=build_content_disposition(title, "mp4", "tiktok_video"),
                        timeout=40,
                    )
        except Exception:
            pass

    # If ffmpeg is installed, download & merge/transcode in a temp dir so 1080p+ and true MP3 work cleanly
    if ffmpeg:
        tmpdir = tempfile.mkdtemp(prefix="vdl_")
        try:
            ydl_opts = {
                **base_ydl_opts(),
                "format": get_format_selector(quality, has_ffmpeg=True),
                "outtmpl": os.path.join(tmpdir, "media.%(ext)s"),
            }
            if is_audio:
                ydl_opts["postprocessors"] = [
                    {
                        "key": "FFmpegExtractAudio",
                        "preferredcodec": "mp3",
                        "preferredquality": spec["bitrate"],
                    }
                ]
            else:
                ydl_opts["merge_output_format"] = "mp4"
                ydl_opts["postprocessor_args"] = ["-movflags", "+faststart"]

            with yt_dlp.YoutubeDL(ydl_opts) as ydl:
                info = ydl.extract_info(target_url, download=True)
                if info and info.get("entries"):
                    entries = [e for e in info["entries"] if e]
                    info = entries[0] if entries else info
                title = (info.get("title") if info else None) or "video"

            files = [
                os.path.join(tmpdir, fn)
                for fn in os.listdir(tmpdir)
                if os.path.isfile(os.path.join(tmpdir, fn)) and not fn.endswith(".part")
            ]
            if not files:
                raise HTTPException(status_code=500, detail="لم يتم إنشاء ملف التحميل")
            out_path = max(files, key=os.path.getsize)
            actual_ext = os.path.splitext(out_path)[1].lstrip(".").lower() or spec["ext"]
            media_type = "audio/mpeg" if is_audio else f"video/{'mp4' if actual_ext == 'mp4' else actual_ext}"
            ascii_name, _ = sanitize_filename(title, actual_ext, "video")
            return FileResponse(
                out_path,
                media_type=media_type,
                filename=ascii_name,
                headers={"Content-Disposition": build_content_disposition(title, actual_ext, "video")},
                background=BackgroundTask(lambda: shutil.rmtree(tmpdir, ignore_errors=True)),
            )
        except HTTPException:
            shutil.rmtree(tmpdir, ignore_errors=True)
            raise
        except Exception as e:
            shutil.rmtree(tmpdir, ignore_errors=True)
            raise HTTPException(status_code=400, detail=f"تعذر تحميل الملف: {e}")

    # Fallback without ffmpeg: direct progressive stream
    ydl_opts = {**base_ydl_opts(), "format": get_format_selector(quality, has_ffmpeg=False)}
    try:
        with yt_dlp.YoutubeDL(ydl_opts) as ydl:
            info = ydl.extract_info(target_url, download=False)
            direct_url = info.get("url")
            headers = info.get("http_headers", {})
            title = info.get("title") or "video"
            if not direct_url:
                raise HTTPException(status_code=400, detail="لم يتم العثور على رابط مباشر للفيديو")
            opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(ydl.cookiejar))
            ext = info.get("ext") or ("m4a" if is_audio else "mp4")
            media = "audio/mp4" if is_audio else "video/mp4"
            return stream_remote_url(
                direct_url,
                media_type=media,
                content_disposition=build_content_disposition(title, ext, "video"),
                headers=headers,
                opener=opener,
                timeout=35,
            )
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=400, detail=str(e))
