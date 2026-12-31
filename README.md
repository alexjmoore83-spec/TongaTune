# TongaTune — Live Tonga Radio + Tongan ASR & English Translation (macOS)

Native SwiftUI macOS desktop app (`TongaTune.app`) with a **Neon Glass Sci-Fi** UI (Cyber Dark & Cryo Light modes), live `AVAudioEngine` 44.1 kHz stereo playback, Kingdom of Tonga archipelago map & flag, English `.txt` transcript export/auto-save, and local + Google AI Studio Tongan-to-English speech translation.

## Features

- **Stations Included (11 live Tonga streams)**:
  - **Caster.fm**: `Radio Tonga 1 (A3Z)` (Tonga Broadcasting Commission) with automatic `streamToken` refresh and `Referer` handling.
  - **Zeno.fm Tonga Stations (10)**: `BroadComRadio ONE`, `BroadCom Two`, `Letio Tonga Broadcom 87.5 FM`, `FM87.5 Station One`, `FM89.1 Station Two`, `Kalofiama o e Amanaki`, `Ekinakiaki`, `Radio VTF Home 24/7`, `RADIO VTF SAN FRANCISCO 1`, and `Radio VTF San Francisco` with live SSE metadata.
- **Audio & Ingestion (`backend/stream_ingest.py`)**:
  - Low-delay dual-pipe `ffmpeg` decoding: `44.1 kHz` stereo `float32` PCM streamed directly to `AVAudioEngine` (`PCMAudioPlayer.swift`) + `16 kHz` mono `float32` PCM for VAD chunking and live spectrum telemetry.
- **Translation Pipelines (`backend/pipeline.py`)**:
  - **Google AI Studio (Free Tier)**: `gemini_audio` (direct audio → Tongan + English, ~195 MB RAM) and `gemini_text` (`Whisper MLX` + Gemini text), supporting `gemini-3.5-flash-lite`, `gemini-3.8-flash`, and `gemini-4-hydrogen` with optional **Auto-Rotate on 429** and automatic local MLX fallback.
  - **Offline / Local Apple Silicon**:
    - `tongan_smart`: `whisper-large-v3-mlx` (`mi` / `haw`) → `gemma-4-e4b-it-4bit` conservative Tongan cleanup → `MADLAD-400 3B` (`ctranslate2` int8) or `Opus-MT` fallback.
    - `gemma4_audio`: Direct multimodal `gemma-4-e4b-it-4bit` audio-to-Tongan → `MADLAD-400 3B`.
    - `fast`: `whisper-large-v3-mlx` → `MADLAD-400 3B` / `Opus-MT`.
- **Transcript Saving**: Manual **Save .txt** dialog plus **Auto .txt** daily logging to `~/Documents/Fanongo/`.

## Build & Run

### 1. Development build (uses `.venv-ml` & `.cache-hf`)
```bash
./macos/build_app.sh
open build/TongaTune.app
```

### 2. Complete Standalone App (Everything Embedded for Another Mac)
Bundles `TongaTune.app` with relocatable Python 3.13, ML packages (`requirements.txt`), static `ffmpeg`, and local models (`~12 GB`, works offline on any Apple Silicon Mac):
```bash
./scripts/build_standalone_app.sh
```
*(Or `./scripts/build_standalone_app.sh --lite` for a smaller bundle without embedded model weights.)*

### 3. Apple Silicon Benchmark
```bash
./.venv-ml/bin/python -m backend.benchmark
```
