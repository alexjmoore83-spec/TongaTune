#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$ROOT_DIR/build/TongaTune.app"
RES_DIR="$APP_DIR/Contents/Resources"
LITE_MODE=false

if [[ "${1:-}" == "--lite" ]]; then
  LITE_MODE=true
fi

echo "==> 1/6 Building SwiftUI TongaTune.app..."
"$ROOT_DIR/macos/build_app.sh"

echo "==> 2/6 Embedding Python backend..."
rm -rf "$RES_DIR/backend" "$RES_DIR/runtime" "$RES_DIR/bin" "$RES_DIR/models" "$RES_DIR/samples"
mkdir -p "$RES_DIR/backend" "$RES_DIR/bin" "$RES_DIR/samples"
cp "$ROOT_DIR"/backend/*.py "$RES_DIR/backend/"

echo "==> 3/6 Embedding relocatable Python 3.13 + ML packages..."
UV_BIN="$(command -v uv || echo "$HOME/.local/bin/uv")"
if [[ ! -x "$UV_BIN" ]]; then
  echo "ERROR: uv not found. Install uv first (https://docs.astral.sh/uv/)." >&2
  exit 1
fi

PY_SRC="$("$UV_BIN" python find 3.13 2>/dev/null || true)"
if [[ -z "$PY_SRC" || ! -e "$PY_SRC" ]]; then
  "$UV_BIN" python install 3.13
  PY_SRC="$("$UV_BIN" python find 3.13)"
fi
PY_ROOT="$(cd "$(dirname "$PY_SRC")/.." && pwd)"
mkdir -p "$RES_DIR/runtime"
cp -RL "$PY_ROOT"/. "$RES_DIR/runtime/"

# Ensure python3 & python3.13 inside runtime/bin are valid relative executables
chmod -R u+w "$RES_DIR/runtime"
rm -f "$RES_DIR"/runtime/lib/python*/EXTERNALLY-MANAGED
"$UV_BIN" pip install --python "$RES_DIR/runtime/bin/python3.13" --break-system-packages -r "$ROOT_DIR/requirements.txt"

echo "==> 4/6 Embedding static arm64 ffmpeg binary..."
FFMPEG_SRC="$("$RES_DIR/runtime/bin/python3.13" -c 'import imageio_ffmpeg; print(imageio_ffmpeg.get_ffmpeg_exe())')"
cp "$FFMPEG_SRC" "$RES_DIR/bin/ffmpeg"
chmod +x "$RES_DIR/bin/ffmpeg"

echo "==> 5/6 Embedding benchmark samples..."
if [[ -f "$ROOT_DIR/samples/rnz/rnz_0_30.wav" ]]; then
  cp "$ROOT_DIR/samples/rnz/rnz_0_30.wav" "$RES_DIR/samples/"
fi
if [[ -f "$ROOT_DIR/samples/rnz/rnz_30_55.wav" ]]; then
  cp "$ROOT_DIR/samples/rnz/rnz_30_55.wav" "$RES_DIR/samples/"
fi

if [[ "$LITE_MODE" == "false" ]]; then
  echo "==> 6/6 Embedding ML models (Whisper Large v3 MLX, Gemma 4 E4B, MADLAD-400, Opus-MT)..."
  mkdir -p "$RES_DIR/models"

  WHISPER_SNAP="$(ls -d "$ROOT_DIR/.cache-hf/hub/models--mlx-community--whisper-large-v3-mlx/snapshots/"* 2>/dev/null | head -n 1 || true)"
  if [[ -n "$WHISPER_SNAP" ]]; then
    cp -RL "$WHISPER_SNAP" "$RES_DIR/models/whisper-large-v3-mlx"
  fi

  GEMMA_SNAP="$(ls -d "$ROOT_DIR/.cache-hf/hub/models--mlx-community--gemma-4-e4b-it-4bit/snapshots/"* 2>/dev/null | head -n 1 || true)"
  if [[ -n "$GEMMA_SNAP" ]]; then
    cp -RL "$GEMMA_SNAP" "$RES_DIR/models/gemma-4-e4b-it-4bit"
  fi

  if [[ -d "$ROOT_DIR/.cache-hf/madlad-ct2" ]]; then
    cp -RL "$ROOT_DIR/.cache-hf/madlad-ct2" "$RES_DIR/models/madlad-ct2"
  fi

  OPUS_BASE="$ROOT_DIR/.cache-py/hub/models--Helsinki-NLP--opus-mt-to-en/snapshots"
  OPUS_TOK="$(ls -d "$OPUS_BASE"/*/source.spm 2>/dev/null | head -n 1 || true)"
  OPUS_ST="$(ls -d "$OPUS_BASE"/*/model.safetensors 2>/dev/null | head -n 1 || true)"
  if [[ -n "$OPUS_TOK" && -n "$OPUS_ST" ]]; then
    mkdir -p "$RES_DIR/models/opus-mt-to-en"
    cp -L "$(dirname "$OPUS_TOK")"/{source.spm,target.spm,tokenizer_config.json,vocab.json} "$RES_DIR/models/opus-mt-to-en/" 2>/dev/null || true
    cp -L "$(dirname "$OPUS_ST")"/{config.json,generation_config.json,model.safetensors} "$RES_DIR/models/opus-mt-to-en/"
  fi
else
  echo "==> 6/6 Skipping model weights (--lite build)"
fi

echo "==> Ad-hoc codesigning standalone bundle..."
codesign --force --deep --sign - "$APP_DIR" 2>/dev/null || true
touch "$APP_DIR"

echo "Done! Standalone app size:"
du -sh "$APP_DIR"
