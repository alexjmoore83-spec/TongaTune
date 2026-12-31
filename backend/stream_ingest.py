from __future__ import annotations

from collections import deque
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
import json
import os
import queue
import subprocess
import threading
import time
from typing import Any, Callable
import uuid

import numpy as np
import requests

from backend.pipeline import InferencePipeline, find_ffmpeg
from backend.stations import RadioStation
from backend.stream_resolver import resolve_station_stream

SAMPLE_RATE = 16000
FRAME_SAMPLES = 1600  # 100 ms per RMS frame
BYTES_PER_FRAME = FRAME_SAMPLES * 4  # float32 mono
PLAYBACK_SAMPLE_RATE = 44100
PLAYBACK_CHUNK_BYTES = 16384  # ~46 ms of 44.1 kHz stereo float32


def _read_exact(stream: Any, n: int) -> bytes:
    buf = bytearray()
    while len(buf) < n:
        chunk = stream.read(n - len(buf))
        if not chunk:
            break
        buf.extend(chunk)
    return bytes(buf)


class LiveStreamManager:
    """Manages live radio ingestion, dual PCM playback + ASR fan-out, VAD chunking, and Tongan->English ML."""

    def __init__(
        self,
        pipeline: InferencePipeline,
        emit_event: Callable[[dict[str, Any]], None],
    ) -> None:
        self.pipeline = pipeline
        self.emit_event = emit_event

        self._stop_event = threading.Event()
        self._ingest_thread: threading.Thread | None = None
        self._pcm_thread: threading.Thread | None = None
        self._playback_pcm_thread: threading.Thread | None = None
        self._meta_thread: threading.Thread | None = None
        self._ffmpeg_proc: subprocess.Popen[bytes] | None = None

        self._inference_executor = ThreadPoolExecutor(max_workers=1, thread_name_prefix="fanongo-ml")
        self._pending_chunks = 0
        self._state_lock = threading.Lock()

        self.active_station: RadioStation | None = None
        self.status: str = "idle"
        self.now_playing: str = ""
        self.settings: dict[str, Any] = {
            "pipeline_mode": "gemini_audio",
            "gemini_model": "gemini-3.5-flash-lite",
            "gemini_auto_rotate": False,
            "asr_model": "large-v3",
            "asr_lang": "mi",
            "mt_model": "madlad",
            "chunk_seconds": 12.0,
        }
        self._gemini_api_key: str = ""

        # MP3 proxy subscribers
        self._audio_clients_lock = threading.Lock()
        self._audio_clients: set[queue.Queue[bytes | None]] = set()
        self._recent_mp3: deque[bytes] = deque(maxlen=40)

        # Decoded 44.1 kHz stereo float32 PCM subscribers for native AVAudioEngine playback
        self._pcm_clients_lock = threading.Lock()
        self._pcm_clients: set[queue.Queue[bytes | None]] = set()
        self._recent_pcm: deque[bytes] = deque(maxlen=16)

    def update_settings(self, **kwargs: Any) -> dict[str, Any]:
        with self._state_lock:
            if "gemini_api_key" in kwargs and kwargs["gemini_api_key"] is not None:
                self._gemini_api_key = str(kwargs["gemini_api_key"]).strip()
            for key in (
                "pipeline_mode",
                "gemini_model",
                "gemini_auto_rotate",
                "asr_model",
                "asr_lang",
                "mt_model",
                "chunk_seconds",
            ):
                if key in kwargs and kwargs[key] is not None:
                    self.settings[key] = kwargs[key]
            return dict(self.settings)

    def has_gemini_key(self) -> bool:
        return bool(self._gemini_api_key or os.environ.get("GEMINI_API_KEY", "").strip())

    def register_audio_client(self) -> queue.Queue[bytes | None]:
        q: queue.Queue[bytes | None] = queue.Queue(maxsize=256)
        with self._audio_clients_lock:
            for chunk in list(self._recent_mp3)[-12:]:
                try:
                    q.put_nowait(chunk)
                except queue.Full:
                    break
            self._audio_clients.add(q)
        return q

    def unregister_audio_client(self, q: queue.Queue[bytes | None]) -> None:
        with self._audio_clients_lock:
            self._audio_clients.discard(q)

    def register_pcm_client(self) -> queue.Queue[bytes | None]:
        q: queue.Queue[bytes | None] = queue.Queue(maxsize=128)
        with self._pcm_clients_lock:
            for chunk in list(self._recent_pcm)[-4:]:
                try:
                    q.put_nowait(chunk)
                except queue.Full:
                    break
            self._pcm_clients.add(q)
        return q

    def unregister_pcm_client(self, q: queue.Queue[bytes | None]) -> None:
        with self._pcm_clients_lock:
            self._pcm_clients.discard(q)

    def _broadcast_mp3(self, chunk: bytes) -> None:
        with self._audio_clients_lock:
            self._recent_mp3.append(chunk)
            dead: list[queue.Queue[bytes | None]] = []
            for q in self._audio_clients:
                try:
                    q.put_nowait(chunk)
                except queue.Full:
                    try:
                        q.get_nowait()
                        q.put_nowait(chunk)
                    except queue.Empty:
                        dead.append(q)
            for q in dead:
                self._audio_clients.discard(q)

    def _broadcast_pcm(self, chunk: bytes) -> None:
        with self._pcm_clients_lock:
            self._recent_pcm.append(chunk)
            dead: list[queue.Queue[bytes | None]] = []
            for q in self._pcm_clients:
                try:
                    q.put_nowait(chunk)
                except queue.Full:
                    try:
                        q.get_nowait()
                        q.put_nowait(chunk)
                    except queue.Empty:
                        dead.append(q)
            for q in dead:
                self._pcm_clients.discard(q)

    def _close_clients(self) -> None:
        with self._audio_clients_lock:
            self._recent_mp3.clear()
            for q in list(self._audio_clients):
                try:
                    q.put_nowait(None)
                except queue.Full:
                    pass
        with self._pcm_clients_lock:
            self._recent_pcm.clear()
            for q in list(self._pcm_clients):
                try:
                    q.put_nowait(None)
                except queue.Full:
                    pass

    def _set_status(self, status: str, detail: str = "") -> None:
        self.status = status
        self.emit_event(
            {
                "type": "status",
                "status": status,
                "detail": detail,
                "station_id": self.active_station.id if self.active_station else None,
                "station_name": self.active_station.name if self.active_station else None,
                "rss_mb": self.pipeline.get_memory_mb(),
            }
        )

    def start(self, station: RadioStation, **settings: Any) -> None:
        self.stop()
        self.update_settings(**settings)
        self._stop_event.clear()
        self.active_station = station
        self.now_playing = ""

        self._set_status("connecting", f"Resolving {station.name}...")
        self._ingest_thread = threading.Thread(
            target=self._run_ingest_loop,
            args=(station,),
            daemon=True,
            name="fanongo-ingest",
        )
        self._ingest_thread.start()

    def stop(self) -> None:
        self._stop_event.set()
        if self._ffmpeg_proc and self._ffmpeg_proc.poll() is None:
            try:
                if self._ffmpeg_proc.stdin:
                    self._ffmpeg_proc.stdin.close()
                self._ffmpeg_proc.terminate()
            except Exception:
                pass
        if self._ingest_thread and self._ingest_thread.is_alive():
            self._ingest_thread.join(timeout=2.0)
        if self._pcm_thread and self._pcm_thread.is_alive():
            self._pcm_thread.join(timeout=2.0)
        if self._playback_pcm_thread and self._playback_pcm_thread.is_alive():
            self._playback_pcm_thread.join(timeout=2.0)
        self._ffmpeg_proc = None
        self._close_clients()
        self.active_station = None
        self._set_status("idle", "Stopped")

    def _start_ffmpeg(self, input_format: str = "mp3") -> subprocess.Popen[bytes]:
        r_fd, w_fd = os.pipe()
        proc = subprocess.Popen(
            [
                find_ffmpeg(),
                "-loglevel",
                "error",
                "-fflags",
                "+nobuffer+discardcorrupt",
                "-flags",
                "low_delay",
                "-probesize",
                "4096",
                "-analyzeduration",
                "100000",
                "-f",
                input_format,
                "-i",
                "pipe:0",
                "-f",
                "f32le",
                "-ac",
                "1",
                "-ar",
                str(SAMPLE_RATE),
                "pipe:1",
                "-f",
                "f32le",
                "-ac",
                "2",
                "-ar",
                str(PLAYBACK_SAMPLE_RATE),
                f"pipe:{w_fd}",
            ],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            pass_fds=(w_fd,),
        )
        os.close(w_fd)
        playback_pipe = os.fdopen(r_fd, "rb")

        self._ffmpeg_proc = proc
        self._pcm_thread = threading.Thread(
            target=self._run_pcm_reader,
            args=(proc,),
            daemon=True,
            name="fanongo-pcm-asr",
        )
        self._playback_pcm_thread = threading.Thread(
            target=self._run_playback_pcm_reader,
            args=(playback_pipe,),
            daemon=True,
            name="fanongo-pcm-play",
        )
        self._pcm_thread.start()
        self._playback_pcm_thread.start()
        return proc

    def _run_playback_pcm_reader(self, pipe_stream: Any) -> None:
        try:
            while not self._stop_event.is_set():
                chunk = pipe_stream.read(PLAYBACK_CHUNK_BYTES)
                if not chunk:
                    break
                self._broadcast_pcm(chunk)
        finally:
            try:
                pipe_stream.close()
            except Exception:
                pass

    def _run_zeno_metadata(self, sse_url: str) -> None:
        try:
            with requests.get(sse_url, stream=True, timeout=15) as resp:
                for line in resp.iter_lines(decode_unicode=True):
                    if self._stop_event.is_set():
                        break
                    if line and line.startswith("data:"):
                        payload = line[5:].strip()
                        try:
                            data = json.loads(payload)
                            title = data.get("streamTitle") or ""
                            if title and title != self.now_playing:
                                self.now_playing = title
                                self.emit_event({"type": "metadata", "now_playing": title})
                        except json.JSONDecodeError:
                            pass
        except Exception:
            pass

    def _run_ingest_loop(self, station: RadioStation) -> None:
        backoff = 1.0
        warmed = False
        while not self._stop_event.is_set():
            proc: subprocess.Popen[bytes] | None = None
            try:
                resolved = resolve_station_stream(station)
                if resolved.metadata_sse_url:
                    self._meta_thread = threading.Thread(
                        target=self._run_zeno_metadata,
                        args=(resolved.metadata_sse_url,),
                        daemon=True,
                    )
                    self._meta_thread.start()

                self._set_status("buffering", f"Connecting to {resolved.station_name}...")
                with requests.get(
                    resolved.url,
                    headers=resolved.headers,
                    stream=True,
                    timeout=(10, 20),
                ) as resp:
                    resp.raise_for_status()
                    icy_name = resp.headers.get("icy-name") or resolved.station_name
                    if icy_name and not self.now_playing:
                        self.emit_event({"type": "metadata", "now_playing": icy_name})

                    ctype = (resp.headers.get("content-type") or "").lower()
                    in_fmt = "aac" if "aac" in ctype else "mp3"
                    proc = self._start_ffmpeg(in_fmt)
                    self._set_status("live", f"Streaming {station.name}")
                    backoff = 1.0

                    if not warmed:
                        warmed = True
                        with self._state_lock:
                            asr_m = self.settings["asr_model"]
                            mt_m = self.settings["mt_model"]
                            p_mode = self.settings["pipeline_mode"]
                        self._inference_executor.submit(
                            self.pipeline.warmup, asr_m, mt_m, p_mode
                        )

                    for chunk in resp.iter_content(chunk_size=2048):
                        if self._stop_event.is_set():
                            break
                        if not chunk:
                            continue
                        self._broadcast_mp3(chunk)
                        if proc.stdin:
                            try:
                                proc.stdin.write(chunk)
                                proc.stdin.flush()
                            except BrokenPipeError:
                                break
            except Exception as exc:
                if self._stop_event.is_set():
                    break
                self._set_status("reconnecting", f"Stream interrupted ({exc}); refreshing...")
                time.sleep(backoff)
                backoff = min(backoff * 1.5, 8.0)
            finally:
                if proc and proc.poll() is None:
                    try:
                        if proc.stdin:
                            proc.stdin.close()
                        proc.terminate()
                    except Exception:
                        pass

    def _run_pcm_reader(self, proc: subprocess.Popen[bytes]) -> None:
        assert proc.stdout is not None
        frames: list[np.ndarray] = []
        total_samples = 0
        speech_frames = 0
        quiet_streak_frames = 0
        overlap_tail = np.zeros(0, dtype=np.float32)
        last_level_emit = 0.0

        while not self._stop_event.is_set():
            raw = _read_exact(proc.stdout, BYTES_PER_FRAME)
            if len(raw) < BYTES_PER_FRAME:
                break

            frame = np.frombuffer(raw, dtype=np.float32).copy()
            rms = float(np.sqrt(np.mean(frame * frame)))
            peak = float(np.max(np.abs(frame)))

            now = time.monotonic()
            if now - last_level_emit >= 0.07:
                last_level_emit = now
                self.emit_event(
                    {
                        "type": "level",
                        "rms": round(min(rms * 4.5, 1.0), 3),
                        "peak": round(min(peak, 1.0), 3),
                    }
                )

            with self._state_lock:
                target_s = float(self.settings["chunk_seconds"])
            min_s = max(2.5, target_s * 0.55)
            max_s = max(target_s + 2.5, min_s + 2.0)

            frames.append(frame)
            total_samples += frame.size

            if rms >= 0.012:
                speech_frames += 1
                quiet_streak_frames = 0
            else:
                quiet_streak_frames += 1

            accum_s = total_samples / SAMPLE_RATE

            should_cut = False
            if accum_s >= min_s and quiet_streak_frames >= 3 and speech_frames >= 5:
                should_cut = True
            elif accum_s >= max_s:
                should_cut = True

            if should_cut:
                chunk_audio = np.concatenate(([overlap_tail] if overlap_tail.size else []) + frames)
                if speech_frames >= 4:
                    overlap_len = min(int(0.4 * SAMPLE_RATE), chunk_audio.size)
                    overlap_tail = chunk_audio[-overlap_len:].copy()
                    self._enqueue_chunk(chunk_audio)
                else:
                    overlap_tail = np.zeros(0, dtype=np.float32)

                frames.clear()
                total_samples = 0
                speech_frames = 0
                quiet_streak_frames = 0

    def _enqueue_chunk(self, audio: np.ndarray) -> None:
        if self._pending_chunks >= 2:
            return
        self._pending_chunks += 1
        with self._state_lock:
            asr_m = self.settings["asr_model"]
            asr_l = self.settings["asr_lang"]
            mt_m = self.settings["mt_model"]
            p_mode = self.settings["pipeline_mode"]
            g_model = self.settings["gemini_model"]
            g_rot = bool(self.settings.get("gemini_auto_rotate", False))
            g_key = self._gemini_api_key
            station_id = self.active_station.id if self.active_station else ""
            station_name = self.active_station.name if self.active_station else ""

        def _worker() -> None:
            try:
                res = self.pipeline.transcribe_and_translate(
                    audio,
                    asr_model=asr_m,
                    asr_lang=asr_l,
                    mt_model=mt_m,
                    pipeline_mode=p_mode,
                    gemini_api_key=g_key,
                    gemini_model=g_model,
                    gemini_auto_rotate=g_rot,
                    beam_size=3,
                )
                if res and not self._stop_event.is_set():
                    res.update(
                        {
                            "type": "caption",
                            "id": str(uuid.uuid4()),
                            "timestamp": datetime.now(timezone.utc).isoformat(),
                            "station_id": station_id,
                            "station_name": station_name,
                        }
                    )
                    self.emit_event(res)
            except Exception as exc:
                self.emit_event({"type": "error", "message": str(exc)})
            finally:
                self._pending_chunks = max(0, self._pending_chunks - 1)

        self._inference_executor.submit(_worker)
