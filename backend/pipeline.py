from __future__ import annotations

import base64
import io
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import threading
import time
from typing import Any
import wave

import numpy as np
import psutil
import requests

PROJECT_ROOT = Path(__file__).resolve().parent.parent
CACHE_HF = Path(os.environ.get("HF_HOME") or (PROJECT_ROOT / ".cache-hf"))
CACHE_PY = Path(os.environ.get("TONGATUNE_CACHE_PY") or (PROJECT_ROOT / ".cache-py"))
BUNDLED_MODELS_DIR = (
    Path(os.environ["TONGATUNE_MODELS_DIR"])
    if os.environ.get("TONGATUNE_MODELS_DIR")
    else None
)
MADLAD_CT2_DIR = (
    (BUNDLED_MODELS_DIR / "madlad-ct2")
    if (BUNDLED_MODELS_DIR and (BUNDLED_MODELS_DIR / "madlad-ct2").exists())
    else (CACHE_HF / "madlad-ct2")
)

# Ensure MLX / HuggingFace read from project-local or app-support caches
os.environ.setdefault("HF_HOME", str(CACHE_HF))
os.environ.setdefault("TOKENIZERS_PARALLELISM", "false")


def find_ffmpeg() -> str:
    env_bin = os.environ.get("TONGATUNE_FFMPEG")
    if env_bin and Path(env_bin).is_file():
        return env_bin
    sys_bin = shutil.which("ffmpeg")
    if sys_bin:
        return sys_bin
    try:
        import imageio_ffmpeg

        return imageio_ffmpeg.get_ffmpeg_exe()
    except Exception:
        return "ffmpeg"

ASR_MODELS: dict[str, str] = {
    "large-v3": "mlx-community/whisper-large-v3-mlx",
    "turbo": "mlx-community/whisper-large-v3-turbo",
}

GEMMA4_E4B_REPO = "mlx-community/gemma-4-e4b-it-4bit"

GEMINI_MODELS: dict[str, str] = {
    "gemini-3.5-flash-lite": "Gemini 3.5 Flash-Lite",
    "gemini-3.8-flash": "Gemini 3.8 Flash",
    "gemini-4-hydrogen": "Gemini Hydrogen",
}

GEMINI_ROTATION_ORDER: list[str] = [
    "gemini-3.5-flash-lite",
    "gemini-3.8-flash",
    "gemini-4-hydrogen",
]

LANGUAGE_PROMPTS: dict[str, str] = {
    "mi": "Ko e letiō Tonga eni. Mālō e lelei ki he kau fanongo.",
    "haw": "Ko e letiō Tonga eni. Mālō e lelei ki he kau fanongo.",
}

HALLUCINATION_EXACT = {
    "",
    "🎵",
    "🎵🎵",
    "🎵🎵🎵",
    "[music]",
    "music",
    "tēnā koutou",
    "tēnā koutou!",
    "tēnā koutou.",
    "tēnā koe",
    "thank you.",
    "thank you",
    "aloha.",
    "aloha",
    "mahalo.",
    "mahalo",
    "you",
    "...",
}

_PHONETIC_FIXES: list[tuple[re.Pattern[str], str]] = [
    (re.compile(r"\bwh", re.IGNORECASE), "f"),
    (re.compile(r"\bmāloa\b", re.IGNORECASE), "mālō"),
    (re.compile(r"\btōnga\b", re.IGNORECASE), "Tonga"),
    (re.compile(r"\bngāhi\b", re.IGNORECASE), "ngaahi"),
    (re.compile(r"\bpuleanga\b", re.IGNORECASE), "pule'anga"),
    (re.compile(r"\bfalemahaki\b", re.IGNORECASE), "fale mahaki"),
    (re.compile(r"\bpotungawe\b", re.IGNORECASE), "potungāue"),
    (re.compile(r"\bpotungaue\b", re.IGNORECASE), "potungāue"),
    (re.compile(r"\bkautaukei\b", re.IGNORECASE), "kau taukei"),
    (re.compile(r"\bkaumataotao\b", re.IGNORECASE), "kau mataotao"),
    (re.compile(r"\bfakatokosii\b", re.IGNORECASE), "fakatokosi'i"),
    (re.compile(r"\bfakatukosi\b", re.IGNORECASE), "fakatokosi'i"),
    (re.compile(r"\bfaingataa\b", re.IGNORECASE), "faingata'a"),
    (re.compile(r"\bkua\b", re.IGNORECASE), "kuo"),
    (re.compile(r"\bmehi\b", re.IGNORECASE), "mei he"),
    (re.compile(r"\bvigatolia\b", re.IGNORECASE), "Vikatoria"),
    (re.compile(r"\bohangei\b", re.IGNORECASE), "'o hangē"),
    (re.compile(r"\bkaikehe\b", re.IGNORECASE), "kaekehe"),
    (re.compile(r"\btīsema\b", re.IGNORECASE), "Tīsema"),
    (re.compile(r"\btesema\b", re.IGNORECASE), "Tīsema"),
    (re.compile(r"\boongoongo\b", re.IGNORECASE), "ongoongo"),
    (re.compile(r"\bngōngoi\b", re.IGNORECASE), "ongoongo"),
]


def _deterministic_tongan_cleanup(text: str) -> str:
    out = text.strip()
    for pat, repl in _PHONETIC_FIXES:
        out = pat.sub(repl, out)
    return re.sub(r"\s+", " ", out).strip()


def _split_sentences(text: str) -> list[str]:
    parts = [p.strip() for p in re.split(r"(?<=[.!?])\s+", text.strip()) if p.strip()]
    return parts if parts else ([text.strip()] if text.strip() else [])


def _is_hallucination(text: str, segments: list[dict[str, Any]], prompt: str = "") -> bool:
    cleaned = text.strip()
    if not cleaned:
        return True
    no_notes = re.sub(r"[🎵🎶♪♫\s]+", "", cleaned)
    if not no_notes:
        return True
    lowered = cleaned.lower()
    if lowered in HALLUCINATION_EXACT:
        return True
    if prompt and lowered.strip(".,! ") in prompt.lower():
        return True
    if segments:
        avg_no_speech = sum(float(s.get("no_speech_prob", 0.0)) for s in segments) / len(segments)
        max_comp = max(float(s.get("compression_ratio", 1.0)) for s in segments)
        if avg_no_speech > 0.78:
            return True
        if max_comp > 2.6 and len(cleaned) > 40:
            return True
    words = lowered.split()
    if len(words) >= 6 and len(set(words)) <= max(2, len(words) // 4):
        return True
    return False


def _audio_f32_to_wav_bytes(audio_f32: np.ndarray, sample_rate: int = 16000) -> bytes:
    pcm_i16 = np.clip(audio_f32 * 32767.0, -32768.0, 32767.0).astype(np.int16)
    buf = io.BytesIO()
    with wave.open(buf, "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sample_rate)
        wf.writeframes(pcm_i16.tobytes())
    return buf.getvalue()


def _parse_gemini_json(raw_text: str) -> dict[str, Any]:
    txt = raw_text.strip()
    if "```" in txt:
        txt = re.sub(r"^```(?:json)?\s*|\s*```$", "", txt, flags=re.S).strip()
    start = txt.find("{")
    end = txt.rfind("}")
    if start != -1 and end != -1 and end > start:
        txt = txt[start : end + 1]
    return json.loads(txt)


class InferencePipeline:
    """Thread-safe pipeline supporting Gemini 2.5 Flash (free tier) + local MLX/CTranslate2 fallback."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._asr_model_key: str | None = None
        self._gemma_model = None
        self._gemma_processor = None
        self._madlad_translator = None
        self._madlad_sp = None
        self._opus_tok = None
        self._opus_model = None
        self._opus_device = "cpu"
        self._gemini_cooldowns: dict[str, float] = {}
        self._process = psutil.Process(os.getpid())

    def _gemini_candidates(self, preferred: str, auto_rotate: bool) -> list[str]:
        base = preferred if preferred in GEMINI_MODELS else GEMINI_ROTATION_ORDER[0]
        order = [base] + ([m for m in GEMINI_ROTATION_ORDER if m != base] if auto_rotate else [])
        now = time.monotonic()
        return [m for m in order if now >= self._gemini_cooldowns.get(m, 0.0)]

    def _run_gemini_with_rotation(
        self,
        preferred: str,
        auto_rotate: bool,
        call_fn: Any,
    ) -> tuple[dict[str, Any] | None, str | None, str | None]:
        """Try preferred Gemini model (and rotated backups if enabled).

        Returns (parsed_json, used_model, notice_or_fallback_reason).
        """
        candidates = self._gemini_candidates(preferred, auto_rotate)
        if not candidates:
            return None, None, "Gemini rate-limit cooldown; using local MLX fallback"

        last_err: str | None = None
        rotated_from: str | None = None
        for idx, model_id in enumerate(candidates):
            try:
                t0 = time.perf_counter()
                obj = call_fn(model_id)
                obj["_elapsed_ms"] = round((time.perf_counter() - t0) * 1000.0, 1)
                notice = (
                    f"{rotated_from} hit 429 → rotated to {model_id}"
                    if rotated_from
                    else None
                )
                return obj, model_id, notice
            except Exception as exc:
                last_err = str(exc)
                if "429" in last_err:
                    self._gemini_cooldowns[model_id] = time.monotonic() + 60.0
                    if idx == 0 and auto_rotate and len(candidates) > 1:
                        rotated_from = model_id
                        continue
                if auto_rotate and idx < len(candidates) - 1:
                    rotated_from = rotated_from or model_id
                    continue
                break

        return None, None, f"{last_err or 'Gemini unavailable'}; falling back to local MLX"

    def get_memory_mb(self) -> float:
        return round(self._process.memory_info().rss / (1024 * 1024), 1)

    def available_models(self) -> dict[str, Any]:
        return {
            "pipeline_modes": [
                {"id": "gemini_audio", "label": "Gemini Flash Audio (AI Studio)"},
                {"id": "gemini_text", "label": "Whisper + Gemini Text"},
                {"id": "tongan_smart", "label": "Whisper + Gemma 4 + MADLAD (Local)"},
                {"id": "gemma4_audio", "label": "Gemma 4 Audio + MADLAD (Local)"},
                {"id": "fast", "label": "Whisper + MADLAD (Fast Local)"},
            ],
            "gemini_models": [
                {"id": k, "label": v} for k, v in GEMINI_MODELS.items()
            ],
            "asr_models": [
                {"id": "large-v3", "label": "Whisper Large v3 (MLX)", "repo": ASR_MODELS["large-v3"]},
                {"id": "turbo", "label": "Whisper Large v3 Turbo (MLX)", "repo": ASR_MODELS["turbo"]},
            ],
            "asr_languages": [
                {"id": "mi", "label": "Māori prompt (mi)"},
                {"id": "haw", "label": "Hawaiian prompt (haw)"},
            ],
            "mt_models": [
                {
                    "id": "madlad",
                    "label": "MADLAD-400 3B (CTranslate2 int8)",
                    "available": MADLAD_CT2_DIR.exists(),
                },
                {
                    "id": "opus-mt",
                    "label": "Opus-MT to→en (Fallback)",
                    "available": True,
                },
            ],
        }

    def warmup(
        self,
        asr_model: str = "large-v3",
        mt_model: str = "madlad",
        pipeline_mode: str = "tongan_smart",
    ) -> dict[str, Any]:
        # Gemini direct audio keeps RAM ~100MB and lazy-loads local models only on fallback.
        if pipeline_mode == "gemini_audio":
            return {
                "asr_load_s": 0.0,
                "gemma_load_s": 0.0,
                "mt_load_s": 0.0,
                "mt_active": "gemini",
                "pipeline_mode": pipeline_mode,
                "rss_mb": self.get_memory_mb(),
            }

        with self._lock:
            t0 = time.perf_counter()
            if pipeline_mode != "gemma4_audio":
                self._ensure_asr_loaded(asr_model)
            asr_load_s = round(time.perf_counter() - t0, 2)

            if pipeline_mode == "gemini_text":
                return {
                    "asr_load_s": asr_load_s,
                    "gemma_load_s": 0.0,
                    "mt_load_s": 0.0,
                    "mt_active": "gemini",
                    "pipeline_mode": pipeline_mode,
                    "rss_mb": self.get_memory_mb(),
                }

            t_g = time.perf_counter()
            if pipeline_mode in ("tongan_smart", "gemma4_audio"):
                self._ensure_gemma_loaded()
            gemma_load_s = round(time.perf_counter() - t_g, 2)

            t1 = time.perf_counter()
            actual_mt = self._ensure_mt_loaded(mt_model)
            mt_load_s = round(time.perf_counter() - t1, 2)
            return {
                "asr_load_s": asr_load_s,
                "gemma_load_s": gemma_load_s,
                "mt_load_s": mt_load_s,
                "mt_active": actual_mt,
                "pipeline_mode": pipeline_mode,
                "rss_mb": self.get_memory_mb(),
            }

    def _ensure_asr_loaded(self, asr_model: str) -> str:
        import mlx_whisper

        bundled_name = "whisper-large-v3-turbo" if asr_model == "turbo" else "whisper-large-v3-mlx"
        if BUNDLED_MODELS_DIR and (BUNDLED_MODELS_DIR / bundled_name).exists():
            repo = str(BUNDLED_MODELS_DIR / bundled_name)
        else:
            repo = ASR_MODELS.get(asr_model, ASR_MODELS["large-v3"])

        if self._asr_model_key != repo:
            silence = np.zeros(8000, dtype=np.float32)
            mlx_whisper.transcribe(silence, path_or_hf_repo=repo, language="mi")
            self._asr_model_key = repo
        return repo

    def _ensure_gemma_loaded(self) -> None:
        if self._gemma_model is None:
            from mlx_vlm import load

            local_gemma = (
                BUNDLED_MODELS_DIR / "gemma-4-e4b-it-4bit"
                if BUNDLED_MODELS_DIR
                else None
            )
            src = str(local_gemma) if (local_gemma and local_gemma.exists()) else GEMMA4_E4B_REPO
            self._gemma_model, self._gemma_processor = load(src)

    def _ensure_mt_loaded(self, mt_model: str) -> str:
        if mt_model == "madlad":
            if not MADLAD_CT2_DIR.exists():
                try:
                    from huggingface_hub import snapshot_download

                    MADLAD_CT2_DIR.parent.mkdir(parents=True, exist_ok=True)
                    snapshot_download(
                        repo_id="Nextcloud-AI/madlad400-3b-mt-ct2-int8",
                        local_dir=str(MADLAD_CT2_DIR),
                    )
                except Exception:
                    pass
            if MADLAD_CT2_DIR.exists():
                if self._madlad_translator is None:
                    import ctranslate2
                    import sentencepiece as spm

                    self._madlad_sp = spm.SentencePieceProcessor(
                        model_file=str(MADLAD_CT2_DIR / "spiece.model")
                    )
                    self._madlad_translator = ctranslate2.Translator(
                        str(MADLAD_CT2_DIR),
                        device="cpu",
                        compute_type="int8",
                        intra_threads=8,
                        inter_threads=1,
                    )
                return "madlad"

        if self._opus_model is None:
            import torch
            from transformers import MarianMTModel, MarianTokenizer

            device = "mps" if torch.backends.mps.is_available() else "cpu"
            local_opus = (
                BUNDLED_MODELS_DIR / "opus-mt-to-en"
                if BUNDLED_MODELS_DIR
                else None
            )
            if local_opus and local_opus.exists():
                self._opus_tok = MarianTokenizer.from_pretrained(
                    str(local_opus), local_files_only=True
                )
                self._opus_model = (
                    MarianMTModel.from_pretrained(str(local_opus), local_files_only=True)
                    .to(device)
                    .eval()
                )
            else:
                mid = "Helsinki-NLP/opus-mt-to-en"
                hub_dir = CACHE_PY / "hub"
                self._opus_tok = MarianTokenizer.from_pretrained(mid, cache_dir=str(hub_dir))

                snaps = sorted((hub_dir / "models--Helsinki-NLP--opus-mt-to-en" / "snapshots").glob("*"))
                st_snap = next((p for p in snaps if (p / "model.safetensors").exists()), None)
                if st_snap is not None:
                    self._opus_model = (
                        MarianMTModel.from_pretrained(str(st_snap), local_files_only=True)
                        .to(device)
                        .eval()
                    )
                else:
                    self._opus_model = (
                        MarianMTModel.from_pretrained(mid, cache_dir=str(hub_dir), revision="refs/pr/5")
                        .to(device)
                        .eval()
                    )
            self._opus_device = device
        return "opus-mt"

    def _call_gemini_audio(
        self, audio_f32: np.ndarray, api_key: str, gemini_model: str
    ) -> dict[str, Any]:
        model_id = gemini_model if gemini_model in GEMINI_MODELS else "gemini-3.5-flash-lite"
        wav_b64 = base64.b64encode(_audio_f32_to_wav_bytes(audio_f32, 16000)).decode("ascii")
        prompt = (
            "Listen carefully to this Tongan (lea faka-Tonga) radio broadcast clip. "
            "If the clip contains only instrumental music, singing without spoken words, or silence, "
            "return JSON {\"is_speech\": false, \"tongan\": \"\", \"english\": \"\"}. "
            "Otherwise, transcribe the spoken Tongan accurately using standard Tongan orthography "
            "(f, ng, glottal stop ') and translate it faithfully into natural English. "
            "If English speech is mixed in, preserve it accurately. "
            "Return strict JSON: {\"is_speech\": true, \"tongan\": \"...\", \"english\": \"...\"}"
        )
        url = (
            f"https://generativelanguage.googleapis.com/v1beta/models/{model_id}:generateContent"
        )
        payload = {
            "contents": [
                {
                    "parts": [
                        {"text": prompt},
                        {"inlineData": {"mimeType": "audio/wav", "data": wav_b64}},
                    ]
                }
            ],
            "generationConfig": {
                "temperature": 0.1,
                "responseMimeType": "application/json",
            },
        }
        resp = requests.post(
            url,
            headers={"x-goog-api-key": api_key, "Content-Type": "application/json"},
            json=payload,
            timeout=25,
        )
        if resp.status_code == 429:
            raise RuntimeError("429 RESOURCE_EXHAUSTED (Gemini free tier limit)")
        resp.raise_for_status()
        data = resp.json()
        text = data["candidates"][0]["content"]["parts"][0]["text"]
        return _parse_gemini_json(text)

    def _call_gemini_text(
        self, raw_asr: str, api_key: str, gemini_model: str
    ) -> dict[str, Any]:
        model_id = gemini_model if gemini_model in GEMINI_MODELS else "gemini-3.5-flash-lite"
        prompt = (
            "This ASR transcript came from Tongan (lea faka-Tonga) radio using a Māori acoustic model "
            "(so 'wh' may represent Tongan 'f', 'w'->'v/u', 'kua'->'kuo', etc.). "
            "Reconstruct the clean Tongan text and translate it faithfully into natural English. "
            "Return strict JSON: {\"tongan\": \"...\", \"english\": \"...\"}\n\n"
            f"ASR: {raw_asr}"
        )
        url = (
            f"https://generativelanguage.googleapis.com/v1beta/models/{model_id}:generateContent"
        )
        payload = {
            "contents": [{"parts": [{"text": prompt}]}],
            "generationConfig": {
                "temperature": 0.1,
                "responseMimeType": "application/json",
            },
        }
        resp = requests.post(
            url,
            headers={"x-goog-api-key": api_key, "Content-Type": "application/json"},
            json=payload,
            timeout=20,
        )
        if resp.status_code == 429:
            raise RuntimeError("429 RESOURCE_EXHAUSTED (Gemini free tier limit)")
        resp.raise_for_status()
        data = resp.json()
        text = data["candidates"][0]["content"]["parts"][0]["text"]
        return _parse_gemini_json(text)

    def _normalize_tongan_with_gemma(self, raw_asr: str) -> str:
        from mlx_vlm import generate
        from mlx_vlm.prompt_utils import apply_chat_template

        self._ensure_gemma_loaded()
        prompt_text = (
            "Lightly normalize this phonetic Polynesian ASR transcript into Tongan (lea faka-Tonga) spelling. "
            "ONLY fix obvious Māori->Tongan spelling (wh->f, w->v/u, kua->kuo, ngāhi->ngaahi, mehi->mei he, "
            "puleanga->pule'anga, falemahaki->fale mahaki, fakatukosi->fakatokosi'i, potungawe->potungāue, "
            "kautaukei->kau taukei, kaumataotao->kau mataotao, ohangei->'o hangē, kaikehe->kaekehe, vigatolia->Vikatoria). "
            "Keep all other words and names intact; do NOT invent new words. Output ONLY the Tongan text.\n\n"
            f"ASR: {raw_asr}"
        )
        prompt = apply_chat_template(
            self._gemma_processor, self._gemma_model.config, prompt_text, num_images=0
        )
        out = generate(
            self._gemma_model, self._gemma_processor, prompt, max_tokens=180, temperature=0.0
        )
        cleaned = (out.text if hasattr(out, "text") else str(out)).strip()
        return _deterministic_tongan_cleanup(cleaned or raw_asr)

    def _transcribe_audio_with_gemma(self, audio_f32: np.ndarray) -> str:
        import scipy.io.wavfile as wavfile
        from mlx_vlm import generate
        from mlx_vlm.prompt_utils import apply_chat_template

        self._ensure_gemma_loaded()
        pcm_i16 = np.clip(audio_f32 * 32767.0, -32768.0, 32767.0).astype(np.int16)
        with tempfile.NamedTemporaryFile(suffix=".wav", delete=True) as tmp:
            wavfile.write(tmp.name, 16000, pcm_i16)
            prompt = apply_chat_template(
                self._gemma_processor,
                self._gemma_model.config,
                "Listen carefully to this Tongan (lea faka-Tonga) audio. Transcribe ONLY the spoken Tongan words "
                "in proper Tongan spelling (f, ng, glottal stop '). Add periods between sentences. "
                "If there is only music or silence with no speech, reply strictly: [MUSIC]",
                num_audios=1,
            )
            out = generate(
                self._gemma_model,
                self._gemma_processor,
                prompt,
                audio=[tmp.name],
                max_tokens=180,
                temperature=0.0,
            )
        return _deterministic_tongan_cleanup(
            (out.text if hasattr(out, "text") else str(out)).strip()
        )

    def translate_text(
        self, text: str, mt_model: str = "madlad", beam_size: int = 3
    ) -> tuple[str, float, str]:
        """Translate Tongan text to English. Returns (english_text, elapsed_ms, active_model)."""
        cleaned = text.strip()
        if not cleaned:
            return "", 0.0, mt_model

        with self._lock:
            t0 = time.perf_counter()
            active = self._ensure_mt_loaded(mt_model)
            sentences = _split_sentences(cleaned)

            if active == "madlad":
                toks = [self._madlad_sp.encode(f"<2en> {s}", out_type=str) for s in sentences]
                results = self._madlad_translator.translate_batch(
                    toks,
                    beam_size=beam_size,
                    max_decoding_length=256,
                    repetition_penalty=1.1,
                )
                decoded = [self._madlad_sp.decode(r.hypotheses[0]).strip() for r in results]
                out = " ".join(d for d in decoded if d)
            else:
                import torch

                outputs: list[str] = []
                for s in sentences:
                    inputs = self._opus_tok(
                        s, return_tensors="pt", truncation=True, max_length=256
                    ).to(self._opus_device)
                    with torch.no_grad():
                        gen = self._opus_model.generate(
                            **inputs, max_new_tokens=200, num_beams=4
                        )
                    outputs.append(
                        self._opus_tok.decode(gen[0], skip_special_tokens=True).strip()
                    )
                out = " ".join(o for o in outputs if o)

            elapsed_ms = round((time.perf_counter() - t0) * 1000.0, 1)
            return out, elapsed_ms, active

    def transcribe_and_translate(
        self,
        audio_f32: np.ndarray,
        asr_model: str = "large-v3",
        asr_lang: str = "mi",
        mt_model: str = "madlad",
        pipeline_mode: str = "tongan_smart",
        gemini_api_key: str | None = None,
        gemini_model: str = "gemini-3.5-flash-lite",
        gemini_auto_rotate: bool = False,
        beam_size: int = 3,
    ) -> dict[str, Any] | None:
        """Run selected ASR + MT pipeline with optional Gemini rotation and local fallback."""
        import mlx_whisper

        if audio_f32.size < 8000:
            return None

        duration_s = round(float(audio_f32.size) / 16000.0, 2)
        lang = asr_lang if asr_lang in LANGUAGE_PROMPTS else "mi"
        prompt = LANGUAGE_PROMPTS[lang]
        api_key = (gemini_api_key or os.environ.get("GEMINI_API_KEY") or "").strip()
        fallback_reason: str | None = None

        # 1) Gemini Flash Direct Audio Mode
        if pipeline_mode == "gemini_audio":
            if not api_key:
                fallback_reason = "No Gemini API key; using local MLX fallback"
            else:
                obj, used_model, notice = self._run_gemini_with_rotation(
                    gemini_model,
                    gemini_auto_rotate,
                    lambda mid: self._call_gemini_audio(audio_f32, api_key, mid),
                )
                if obj is not None and used_model is not None:
                    elapsed_ms = float(obj.get("_elapsed_ms", 0.0))
                    if not obj.get("is_speech", True):
                        return None
                    tongan_text = (obj.get("tongan") or "").strip()
                    english_text = (obj.get("english") or "").strip()
                    if not english_text and not tongan_text:
                        return None
                    rtf = round((elapsed_ms / 1000.0) / max(duration_s, 0.01), 3)
                    return {
                        "duration_s": duration_s,
                        "raw_asr_text": tongan_text,
                        "tongan_text": tongan_text,
                        "english_text": english_text,
                        "asr_ms": elapsed_ms,
                        "norm_ms": 0.0,
                        "mt_ms": 0.0,
                        "total_ms": elapsed_ms,
                        "rtf": rtf,
                        "asr_model": used_model,
                        "asr_lang": "to",
                        "mt_model": used_model,
                        "pipeline_mode": "gemini_audio",
                        "fallback_reason": notice,
                        "rss_mb": self.get_memory_mb(),
                    }
                fallback_reason = notice

            # Automatic fallback to local tongan_smart
            res = self.transcribe_and_translate(
                audio_f32,
                asr_model=asr_model,
                asr_lang=lang,
                mt_model=mt_model,
                pipeline_mode="tongan_smart",
                beam_size=beam_size,
            )
            if res is not None:
                res["fallback_reason"] = fallback_reason
            return res

        # 2) Local Whisper / Gemma / MADLAD modes (+ optional gemini_text)
        norm_ms = 0.0
        with self._lock:
            if pipeline_mode == "gemma4_audio":
                t_asr = time.perf_counter()
                tongan_text = self._transcribe_audio_with_gemma(audio_f32)
                asr_ms = round((time.perf_counter() - t_asr) * 1000.0, 1)
                if _is_hallucination(tongan_text, [], prompt=prompt):
                    return None
                raw_asr_text = tongan_text
            else:
                repo = self._ensure_asr_loaded(asr_model)
                t_asr = time.perf_counter()
                asr_out = mlx_whisper.transcribe(
                    audio_f32,
                    path_or_hf_repo=repo,
                    language=lang,
                    initial_prompt=prompt,
                    condition_on_previous_text=False,
                )
                asr_ms = round((time.perf_counter() - t_asr) * 1000.0, 1)
                raw_asr_text = (asr_out.get("text") or "").strip()
                segments = asr_out.get("segments") or []
                if _is_hallucination(raw_asr_text, segments, prompt=prompt):
                    return None

                if pipeline_mode == "gemini_text":
                    if not api_key:
                        fallback_reason = "No Gemini API key; using local MLX fallback"
                    else:
                        obj, used_model, notice = self._run_gemini_with_rotation(
                            gemini_model,
                            gemini_auto_rotate,
                            lambda mid: self._call_gemini_text(raw_asr_text, api_key, mid),
                        )
                        if obj is not None and used_model is not None:
                            mt_ms = float(obj.get("_elapsed_ms", 0.0))
                            tongan_text = (obj.get("tongan") or raw_asr_text).strip()
                            english_text = (obj.get("english") or "").strip()
                            total_ms = round(asr_ms + mt_ms, 1)
                            rtf = round((total_ms / 1000.0) / max(duration_s, 0.01), 3)
                            return {
                                "duration_s": duration_s,
                                "raw_asr_text": raw_asr_text,
                                "tongan_text": tongan_text,
                                "english_text": english_text,
                                "asr_ms": asr_ms,
                                "norm_ms": 0.0,
                                "mt_ms": mt_ms,
                                "total_ms": total_ms,
                                "rtf": rtf,
                                "asr_model": asr_model,
                                "asr_lang": lang,
                                "mt_model": used_model,
                                "pipeline_mode": "gemini_text",
                                "fallback_reason": notice,
                                "rss_mb": self.get_memory_mb(),
                            }
                        fallback_reason = notice

                if pipeline_mode in ("tongan_smart", "gemini_text"):
                    t_norm = time.perf_counter()
                    tongan_text = self._normalize_tongan_with_gemma(raw_asr_text)
                    norm_ms = round((time.perf_counter() - t_norm) * 1000.0, 1)
                else:
                    tongan_text = _deterministic_tongan_cleanup(raw_asr_text)

        english_text, mt_ms, mt_active = self.translate_text(
            tongan_text, mt_model=mt_model, beam_size=beam_size
        )
        total_ms = round(asr_ms + norm_ms + mt_ms, 1)
        rtf = round((total_ms / 1000.0) / max(duration_s, 0.01), 3)

        return {
            "duration_s": duration_s,
            "raw_asr_text": raw_asr_text,
            "tongan_text": tongan_text,
            "english_text": english_text,
            "asr_ms": asr_ms,
            "norm_ms": norm_ms,
            "mt_ms": mt_ms,
            "total_ms": total_ms,
            "rtf": rtf,
            "asr_model": "gemma4-e4b" if pipeline_mode == "gemma4_audio" else asr_model,
            "asr_lang": lang,
            "mt_model": mt_active,
            "pipeline_mode": pipeline_mode,
            "fallback_reason": fallback_reason,
            "rss_mb": self.get_memory_mb(),
        }

    def transcribe_file(
        self,
        audio_path: str | Path,
        asr_model: str = "large-v3",
        asr_lang: str = "mi",
        mt_model: str = "madlad",
        pipeline_mode: str = "tongan_smart",
        gemini_api_key: str | None = None,
        gemini_model: str = "gemini-3.5-flash-lite",
        gemini_auto_rotate: bool = False,
        beam_size: int = 3,
        max_seconds: float | None = None,
    ) -> dict[str, Any] | None:
        cmd = [find_ffmpeg(), "-v", "error", "-i", str(audio_path)]
        if max_seconds is not None:
            cmd += ["-t", str(max_seconds)]
        cmd += ["-f", "f32le", "-ac", "1", "-ar", "16000", "-"]
        raw = subprocess.check_output(cmd)
        audio = np.frombuffer(raw, dtype=np.float32).copy()
        return self.transcribe_and_translate(
            audio,
            asr_model=asr_model,
            asr_lang=asr_lang,
            mt_model=mt_model,
            pipeline_mode=pipeline_mode,
            gemini_api_key=gemini_api_key,
            gemini_model=gemini_model,
            gemini_auto_rotate=gemini_auto_rotate,
            beam_size=beam_size,
        )
