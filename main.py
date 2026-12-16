from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel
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

@app.post("/download")
def extract_video(req: VideoReq):
    fmt = "bestvideo+bestaudio/best"
    if req.quality == "hd":
        fmt = "best[height<=720]/best"
    elif req.quality == "audio":
        fmt = "bestaudio/best"

    ydl_opts = {"format": fmt, "quiet": True, "no_warnings": True}
    try:
        with yt_dlp.YoutubeDL(ydl_opts) as ydl:
            info = ydl.extract_info(req.url, download=False)
            return {
                "title": info.get("title", "فيديو"),
                "downloadUrl": info.get("url"),
                "ext": info.get("ext", "mp4")
            }
    except Exception as e:
        raise HTTPException(status_code=400, detail=str(e))
