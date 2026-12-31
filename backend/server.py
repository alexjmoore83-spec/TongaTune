from __future__ import annotations

import argparse
import asyncio
from contextlib import asynccontextmanager
import os
from pathlib import Path
import queue
from typing import Any

from fastapi import FastAPI, HTTPException, WebSocket, WebSocketDisconnect
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import Response, StreamingResponse
from pydantic import BaseModel
import uvicorn

from backend.pipeline import InferencePipeline, PROJECT_ROOT
from backend.stations import STATIONS, STATIONS_BY_ID
from backend.stream_ingest import LiveStreamManager


class StartStreamRequest(BaseModel):
    station_id: str = "radio-tonga-1"
    pipeline_mode: str = "gemini_audio"
    gemini_model: str = "gemini-3.5-flash-lite"
    gemini_auto_rotate: bool = False
    gemini_api_key: str | None = None
    asr_model: str = "large-v3"
    asr_lang: str = "mi"
    mt_model: str = "madlad"
    chunk_seconds: float = 12.0


class SettingsRequest(BaseModel):
    pipeline_mode: str | None = None
    gemini_model: str | None = None
    gemini_auto_rotate: bool | None = None
    gemini_api_key: str | None = None
    asr_model: str | None = None
    asr_lang: str | None = None
    mt_model: str | None = None
    chunk_seconds: float | None = None


class WarmupRequest(BaseModel):
    pipeline_mode: str = "gemini_audio"
    asr_model: str = "large-v3"
    mt_model: str = "madlad"


class BenchmarkRequest(BaseModel):
    pipeline_mode: str = "gemini_audio"
    gemini_model: str = "gemini-3.5-flash-lite"
    gemini_auto_rotate: bool = False
    gemini_api_key: str | None = None
    asr_model: str = "large-v3"
    asr_lang: str = "mi"
    mt_model: str = "madlad"


class EventHub:
    def __init__(self) -> None:
        self.loop: asyncio.AbstractEventLoop | None = None
        self.clients: set[WebSocket] = set()

    def set_loop(self, loop: asyncio.AbstractEventLoop) -> None:
        self.loop = loop

    def emit(self, payload: dict[str, Any]) -> None:
        if self.loop is None or self.loop.is_closed():
            return
        asyncio.run_coroutine_threadsafe(self._broadcast(payload), self.loop)

    async def _broadcast(self, payload: dict[str, Any]) -> None:
        dead: list[WebSocket] = []
        for ws in list(self.clients):
            try:
                await ws.send_json(payload)
            except Exception:
                dead.append(ws)
        for ws in dead:
            self.clients.discard(ws)


hub = EventHub()
pipeline = InferencePipeline()
stream_manager = LiveStreamManager(pipeline=pipeline, emit_event=hub.emit)


@asynccontextmanager
async def lifespan(_app: FastAPI):
    hub.set_loop(asyncio.get_running_loop())
    yield
    stream_manager.stop()


app = FastAPI(title="Fanongo Backend", version="0.3.0", lifespan=lifespan)
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.get("/api/health")
def health() -> dict[str, Any]:
    return {
        "ok": True,
        "status": stream_manager.status,
        "active_station": stream_manager.active_station.to_dict() if stream_manager.active_station else None,
        "now_playing": stream_manager.now_playing,
        "settings": stream_manager.settings,
        "gemini_configured": stream_manager.has_gemini_key(),
        "rss_mb": pipeline.get_memory_mb(),
        "models": pipeline.available_models(),
    }


@app.get("/api/stations")
def list_stations() -> dict[str, Any]:
    return {"stations": [s.to_dict() for s in STATIONS]}


@app.post("/api/warmup")
async def warmup_models(req: WarmupRequest) -> dict[str, Any]:
    hub.emit({"type": "status", "status": "loading_models", "detail": "Loading Whisper MLX, Gemma 4 & MADLAD-400..."})
    result = await asyncio.to_thread(pipeline.warmup, req.asr_model, req.mt_model, req.pipeline_mode)
    hub.emit({"type": "status", "status": stream_manager.status, "detail": "Models ready", **result})
    return result


@app.post("/api/stream/start")
def start_stream(req: StartStreamRequest) -> dict[str, Any]:
    station = STATIONS_BY_ID.get(req.station_id)
    if not station:
        raise HTTPException(status_code=404, detail=f"Unknown station: {req.station_id}")
    stream_manager.start(
        station,
        pipeline_mode=req.pipeline_mode,
        gemini_model=req.gemini_model,
        gemini_auto_rotate=req.gemini_auto_rotate,
        gemini_api_key=req.gemini_api_key,
        asr_model=req.asr_model,
        asr_lang=req.asr_lang,
        mt_model=req.mt_model,
        chunk_seconds=req.chunk_seconds,
    )
    return {"started": True, "station": station.to_dict(), "settings": stream_manager.settings}


@app.post("/api/stream/stop")
def stop_stream() -> dict[str, Any]:
    stream_manager.stop()
    return {"stopped": True}


@app.post("/api/settings")
def update_settings(req: SettingsRequest) -> dict[str, Any]:
    updated = stream_manager.update_settings(
        pipeline_mode=req.pipeline_mode,
        gemini_model=req.gemini_model,
        gemini_auto_rotate=req.gemini_auto_rotate,
        gemini_api_key=req.gemini_api_key,
        asr_model=req.asr_model,
        asr_lang=req.asr_lang,
        mt_model=req.mt_model,
        chunk_seconds=req.chunk_seconds,
    )
    return {"settings": updated, "gemini_configured": stream_manager.has_gemini_key()}


@app.get("/api/stream/pcm")
async def stream_pcm():
    """Live 44.1 kHz stereo float32 PCM stream for native macOS AVAudioEngine playback."""
    q = stream_manager.register_pcm_client()

    async def pcm_generator():
        try:
            while True:
                try:
                    chunk = await asyncio.to_thread(q.get, True, 1.5)
                except queue.Empty:
                    if stream_manager.status == "idle":
                        break
                    continue
                if chunk is None:
                    break
                yield chunk
        finally:
            stream_manager.unregister_pcm_client(q)

    return StreamingResponse(
        pcm_generator(),
        media_type="application/octet-stream",
        headers={
            "Cache-Control": "no-store",
            "X-Audio-Sample-Rate": "44100",
            "X-Audio-Channels": "2",
            "X-Audio-Format": "f32le",
        },
    )


@app.head("/api/stream/audio")
def head_audio():
    return Response(status_code=200, media_type="audio/mpeg")


@app.get("/api/stream/audio")
async def stream_audio():
    """Live MP3 pass-through endpoint."""
    q = stream_manager.register_audio_client()

    async def mp3_generator():
        try:
            while True:
                try:
                    chunk = await asyncio.to_thread(q.get, True, 1.5)
                except queue.Empty:
                    if stream_manager.status == "idle":
                        break
                    continue
                if chunk is None:
                    break
                yield chunk
        finally:
            stream_manager.unregister_audio_client(q)

    return StreamingResponse(
        mp3_generator(),
        media_type="audio/mpeg",
        headers={
            "Cache-Control": "no-store",
            "X-Content-Type-Options": "nosniff",
        },
    )


@app.post("/api/benchmark")
async def run_benchmark(req: BenchmarkRequest) -> dict[str, Any]:
    samples_root = Path(os.environ.get("TONGATUNE_SAMPLES_DIR") or (PROJECT_ROOT / "samples"))
    candidate_specs = [
        ("rnz_0_30.wav", [samples_root / "rnz_0_30.wav", samples_root / "rnz" / "rnz_0_30.wav"], 15.0),
        ("rnz_30_55.wav", [samples_root / "rnz_30_55.wav", samples_root / "rnz" / "rnz_30_55.wav"], 15.0),
        ("radio_tonga_1_now_60s.mp3", [samples_root / "radio_tonga_1_now_60s.mp3"], 15.0),
    ]
    sample_specs = [
        (label, next((c for c in cands if c.exists()), None), max_s)
        for label, cands, max_s in candidate_specs
    ]

    def _exec() -> dict[str, Any]:
        warm = pipeline.warmup(
            asr_model=req.asr_model,
            mt_model=req.mt_model,
            pipeline_mode=req.pipeline_mode,
        )
        rows = []
        for label, path, max_s in sample_specs:
            if path is None or not path.exists():
                continue
            res = pipeline.transcribe_file(
                path,
                asr_model=req.asr_model,
                asr_lang=req.asr_lang,
                mt_model=req.mt_model,
                pipeline_mode=req.pipeline_mode,
                gemini_api_key=req.gemini_api_key,
                gemini_model=req.gemini_model,
                gemini_auto_rotate=req.gemini_auto_rotate,
                beam_size=3,
                max_seconds=max_s,
            )
            rows.append({"sample": label, "result": res})
        valid = [r["result"] for r in rows if r["result"] is not None]
        avg_rtf = round(sum(r["rtf"] for r in valid) / len(valid), 3) if valid else None
        return {
            "warmup": warm,
            "pipeline_mode": req.pipeline_mode,
            "asr_model": req.asr_model,
            "asr_lang": req.asr_lang,
            "mt_model": req.mt_model,
            "avg_rtf": avg_rtf,
            "rss_mb": pipeline.get_memory_mb(),
            "samples": rows,
        }

    return await asyncio.to_thread(_exec)


@app.websocket("/ws")
async def websocket_endpoint(ws: WebSocket) -> None:
    await ws.accept()
    hub.clients.add(ws)
    try:
        await ws.send_json(
            {
                "type": "snapshot",
                "status": stream_manager.status,
                "station_id": stream_manager.active_station.id if stream_manager.active_station else None,
                "station_name": stream_manager.active_station.name if stream_manager.active_station else None,
                "now_playing": stream_manager.now_playing,
                "settings": stream_manager.settings,
                "rss_mb": pipeline.get_memory_mb(),
            }
        )
        while True:
            await ws.receive_text()
    except WebSocketDisconnect:
        pass
    finally:
        hub.clients.discard(ws)


def main() -> None:
    parser = argparse.ArgumentParser(description="Fanongo Radio + Tongan ASR/MT Server")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8765)
    args = parser.parse_args()
    uvicorn.run(app, host=args.host, port=args.port, log_level="warning")


if __name__ == "__main__":
    main()
