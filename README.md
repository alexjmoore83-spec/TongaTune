<div align="center">
  <img src="macos/Assets/AppIcon_1024.png" alt="TongaTune Icon" width="140" />
  <h1>TongaTune</h1>
  <p><strong>Live Tongan Radio Streaming, Tongan ASR &amp; Real-Time English Translation for Apple Silicon macOS</strong></p>
  <p>
    <a href="https://github.com/alexjmoore83-spec/TongaTune/releases/latest">Download Latest Release (.dmg)</a> •
    <a href="#how-to-use">How to Use</a> •
    <a href="#google-ai-studio-free-tier-setup">Google AI Studio Setup</a> •
    <a href="#how-we-built-it">Architecture</a>
  </p>
</div>

---

## Overview

**TongaTune** is a native macOS SwiftUI desktop application powered by Apple Silicon MLX (`whisper-large-v3-mlx`, `gemma-4-e4b-it-4bit`), CTranslate2 (`MADLAD-400 3B int8`), and optional **Google AI Studio** (`gemini-3.5-flash-lite` / `gemini-3.8-flash` / `gemini-4-hydrogen`) for listening to live Tongan radio broadcasts with real-time Tongan (*lea faka-Tonga*) transcription and English translation.

### Included Live Stations (11 Streams)
- **Tonga Broadcasting Commission (Caster.fm):**
  - **Radio Tonga 1 (A3Z)** — `1017 AM`, Nuku'alofa (with automatic `streamToken` refresh & `Referer` handling)
- **Zeno.fm Tonga Relay (10 Stations):**
  - **BroadComRadio ONE** (`87.5 FM`), **BroadCom Two** (`89.1 FM`), **Letio Tonga Broadcom 87.5 FM**, **FM87.5 Station One**, **FM89.1 Station Two**, **Kalofiama o e Amanaki**, **Ekinakiaki**, **Radio VTF Home 24/7**, **RADIO VTF SAN FRANCISCO 1**, and **Radio VTF San Francisco** (with live `api.zeno.fm` SSE metadata)

---

## Screenshots

| Cyber Dark Mode | Cryo Light Mode |
|---|---|
| ![TongaTune Cyber Dark](docs/screenshots/tongatune-dark.png) | ![TongaTune Cryo Light](docs/screenshots/tongatune-light.png) |

---

## Key Features

- **Crystal-Clear 44.1 kHz Live Playback:** Uses a dual-pipe `ffmpeg` decoder streaming `44.1 kHz` stereo `float32` PCM directly into macOS `AVAudioEngine` (`AVAudioPlayerNode`), avoiding HTTP `Range`/`HEAD` stalls on infinite radio streams.
- **Neon Glass Sci-Fi UI (Dark & Light):** Toggle between **Cyber Dark**, **Cryo Light**, and **Auto** system appearance, featuring holographic audio spectrum bars, multicolor `TongaTune` header, vector **Flag of Tonga**, and a real-coordinate **Kingdom of Tonga archipelago mini-map** with a pulsing Nuku'alofa beacon.
- **Hybrid Cloud + Offline Tongan Translation:**
  - **Google AI Studio Free Tier (`Gemini Flash Audio` / `Whisper + Gemini Text`)**: Direct multimodal Tongan audio transcription & English translation using ~195 MB RAM, with optional **Auto-Rotate on 429** across `gemini-3.5-flash-lite → gemini-3.8-flash → gemini-4-hydrogen` before falling back to local MLX.
  - **100% Local Apple Silicon Modes:**
    - `Whisper + Gemma 4 + MADLAD` (`tongan_smart`): `whisper-large-v3-mlx` (`mi`/`haw`) → `gemma-4-e4b-it-4bit` conservative Tongan orthography cleanup → `MADLAD-400 3B` (`int8`) or `Opus-MT` fallback.
    - `Gemma 4 Audio + MADLAD` (`gemma4_audio`): Direct multimodal `gemma-4-e4b-it-4bit` audio-to-Tongan → `MADLAD-400 3B`.
    - `Whisper + MADLAD (Fast)` (`fast`): Low-latency local pipeline.
- **English `.txt` Export & Daily Auto-Save:** One-click **Save .txt** dialog plus automatic daily appending to `~/Documents/Fanongo/fanongo-english-YYYY-MM-DD.txt`.

---

## How to Use

### Option A: Download Release DMG (Recommended)
1. Download the `.dmg` from [**Releases**](https://github.com/alexjmoore83-spec/TongaTune/releases/latest) (or unzip if downloaded as a `.zip` archive).
2. Open the `.dmg` and drag **TongaTune.app** into **Applications**.
3. On first launch, if macOS shows an unverified developer prompt (the app is ad-hoc signed), right-click **TongaTune.app → Open**, or run:
   ```bash
   xattr -cr /Applications/TongaTune.app
   open /Applications/TongaTune.app
   ```
4. Pick **Radio Tonga 1 (A3Z)** or any Zeno.fm Tonga station on the left and click **Play**.
5. *(Optional)* Switch between **Cyber Dark**, **Cryo Light**, and **Auto** in the top toolbar.
6. *(Optional)* Toggle **Auto .txt** on/off or click **Save .txt** in the Transmission Log bar to export English transcripts.

> **Note on Lite vs. Full Standalone Builds:**
> The GitHub Release `.dmg` bundles the native SwiftUI app, relocatable Python 3.13, all 82 ML packages, and static `ffmpeg` so it runs out of the box with Google AI Studio Free Tier (~600–800 MB `.dmg`). If you switch to a local offline mode (`Whisper + Gemma 4 + MADLAD`), the app automatically downloads the local weights into `~/Library/Application Support/TongaTune/` on first run. You can also build a 12 GB offline-embedded bundle locally with `./scripts/build_standalone_app.sh`.

---

## Google AI Studio Free Tier Setup

Because no open-source Whisper model has native Tongan (`to`) weights, using Google AI Studio's free tier gives significantly higher Tongan accuracy while using minimal local RAM (~195 MB):

1. Open [**Google AI Studio**](https://aistudio.google.com/) and sign in with your Google account (no credit card required for the free tier).
2. Click **Get API key → Create API key** and copy your key.
3. In **TongaTune**, open the **Neural Core** right panel and paste the key into **Google AI Studio (Free Tier)**.
4. Set **Translation Pipeline → Mode** to **Gemini Flash Audio** (recommended) or **Whisper + Gemini Text**.
5. Choose a free-tier model:
   - `3.5 Flash-Lite (Free)` *(default — fast, optimized for translation)*
   - `3.8 Flash (Free)`
   - `Hydrogen (Free)`
6. Set **Chunk Window** to **12s–15s** to keep RPM low (~3–4 requests/min).
7. *(Optional)* Flip **Auto-Rotate on 429** **ON** to automatically rotate `3.5 Flash-Lite → 3.8 Flash → Hydrogen → Local MLX` if a single model hits its rate limit.

---

## How We Built It

```text
┌──────────────────────────────────────────────────────────────────────────┐
│                     TongaTune.app (Native SwiftUI)                       │
│  Station Sidebar + Tonga Map/Flag  │  AVAudioEngine (44.1kHz PCM)       │
│  Neon Glass Cyber Dark / Cryo Light│  Live HUD + .txt Auto-Save         │
└───────────────────────────┬──────────────────────────▲───────────────────┘
                            │ HTTP / WS (127.0.0.1)    │ 44.1kHz f32le PCM
┌───────────────────────────▼──────────────────────────┴───────────────────┐
│              Embedded FastAPI + Python 3.13 Backend                      │
│  Caster.fm Token Resolver + Zeno.fm Header/SSE Resolver                  │
│  Dual-Pipe Static ffmpeg ──► 44.1kHz Stereo (Playback) + 16kHz Mono (AI) │
│  Energy/Pause VAD Chunker                                                │
│    ├─► Cloud: Google AI Studio (3.5 Flash-Lite / 3.8 Flash / Hydrogen)   │
│    └─► Local Fallback: Whisper MLX ──► Gemma 4 E4B ──► MADLAD-400 (int8) │
└──────────────────────────────────────────────────────────────────────────┘
```

### Technical Notes & Benchmarks (Apple M4, 24 GB RAM)
- **MADLAD-400 3B Fix:** Requires `<2en> <source>` as the source prefix (without `target_prefix`), and runs on CTranslate2 `cpu` `int8` (`intra_threads=8`) to avoid CTranslate2's experimental MPS `Invalid token ID` bug.
- **Stream Ingestion:** Caster.fm streams require dynamic per-session `streamToken` extraction and `Referer: https://widgets.cloud.caster.fm/`; Zeno.fm streams require `Referer: https://zeno.fm/`, `Range: bytes=0-`, and a standard browser `User-Agent`.

| Pipeline Mode | Avg RTF (M4) | Backend RSS |
|---|---:|---:|
| `Whisper + Gemma 4 + MADLAD` (`tongan_smart`) | **0.60x–0.80x** | ~4.4–4.7 GB |
| `Whisper + MADLAD` (`fast`) | **0.34x** | ~6.4 GB |
| `Whisper + Opus-MT` (fallback) | **0.21x** | ~2.5 GB |
| `Gemini Flash Audio` (cloud) | Network (~1–2s) | ~195 MB |

Fits comfortably on **16 GB Apple Silicon Macs (M1/M2/M3/M4)**.

---

## Build From Source

Requires macOS 14+, Xcode (`swift build`), and [`uv`](https://docs.astral.sh/uv/):

```bash
git clone https://github.com/alexjmoore83-spec/TongaTune.git
cd TongaTune

# Build lightweight standalone .app (downloads models on first local run)
./scripts/build_standalone_app.sh --lite

# Or build full offline-embedded 12 GB .app (requires cached models in .cache-hf/.cache-py)
./scripts/build_standalone_app.sh
```
