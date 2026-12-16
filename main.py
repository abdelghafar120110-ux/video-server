from fastapi import FastAPI, HTTPException, Query
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import StreamingResponse
from pydantic import BaseModel
from urllib.parse import quote
import urllib.request
import yt_dlp

app = FastAPI()
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)

class VideoReq(BaseModel):
    url: str
    quality: str = "best"

def get_format(quality: str) -> str:
    if quality == "hd":
        return "best[height<=720][ext=mp4]/best[height<=720]/best"
    if quality == "audio":
        return "bestaudio/best"
    return "best[ext=mp4]/best"

@app.post("/download")
def extract_video(req: VideoReq):
    ydl_opts = {"format": get_format(req.quality), "quiet": True, "no_warnings": True}
    try:
        with yt_dlp.YoutubeDL(ydl_opts) as ydl:
            info = ydl.extract_info(req.url, download=False)
            stream_url = (
                f"https://video-server-eight.vercel.app/file"
                f"?url={quote(req.url, safe='')}&quality={quote(req.quality, safe='')}"
            )
            return {
                "title": info.get("title", "فيديو"),
                "downloadUrl": stream_url,
                "ext": "mp3" if req.quality == "audio" else "mp4",
            }
    except Exception as e:
        raise HTTPException(status_code=400, detail=str(e))

@app.get("/file")
def stream_video(url: str = Query(...), quality: str = Query("best")):
    ydl_opts = {"format": get_format(quality), "quiet": True, "no_warnings": True}
    try:
        with yt_dlp.YoutubeDL(ydl_opts) as ydl:
            info = ydl.extract_info(url, download=False)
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
