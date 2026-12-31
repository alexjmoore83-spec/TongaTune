# Fanongo — Phase 0 validation results

Date: 2026-12-30 (Pacific/Tongatapu: 2026-12-31)
Machine: Apple M4, 24 GB RAM, macOS 27.3.1, Chrome 159

## 1. Radio stream — works

- Station: **Radio Tonga 1 (A3Z)**, Tonga Broadcasting Commission.
- Official widget: `https://widgets.cloud.caster.fm/player/?token=<public-token>&frameId=<id>&theme=light&color=810002&desktop=false`
- The widget's hidden `<audio id="playerAudioElement">` resolves to an MP3 stream (96 kbps, 48 kHz stereo) on `morcast.caster.fm:11896`, protected by a per-session token.
- Direct `stream.zeno.fm` URLs listed in radio directories return `401`.
- A 90-second sample was recorded locally to `samples/radio_tonga_1_90s.mp3` for model testing (not for publication).
- Browser plan still stands: embed the official Caster.fm player and capture the tab's audio with `getDisplayMedia` (Chrome/Edge desktop), so no stream hotlinking or CORS workaround is needed.

## 2. Tongan speech-to-text — no usable open model found

Checked:

| Model / family | Tongan support | Result |
|---|---|---|
| TinyASR | No (75 languages) | Not usable |
| Meta MMS (mms-1b-all) | No `ton` adapter (1,198 adapters scanned) | Not usable |
| Meta Omnilingual ASR (1,693 language codes) | No `ton` / `ton_Latn` | Not usable |
| Whisper (base) | No Tongan token | Not usable without fine-tuning |
| `kalisia/whisper-small-tonga_5hrs` | Zambian Tonga (`toi`), not lea faka-Tonga | Wrong language |
| `onnx-community/whisper-small-tonga-ONNX` / `chiyo123/whisper-small-tonga` | Claims Tongan | Broken output (loops: `bamboobo...`, `[Music]`) |
| `simzacademy/whisper-small-tonga` | Claims Tongan (`to`), WER 51.1% on its own eval | Tested on real Radio Tonga 1 audio: `[Music]`, repeated gibberish (`mwakali mwakali...`); not usable |

`simzacademy` was tested on M4 MPS with 25–30 s chunks from the live Radio Tonga 1 recording. Forcing `language=haw/en/mi` did not help. A 2025 Applied Sciences paper on Tongan ASR used a private 1.44 h corpus and did not release weights; Windy Translate also lists no speech model covering Tongan.

Conclusion: there is no off-the-shelf open Tongan ASR model good enough to drive live captions.

## 3. Tongan → English translation — model exists, quality is poor for news

- Only real open model: `Helsinki-NLP/opus-mt-to-en` (Marian, Apache-2.0, ~297 MB, trained on JW300; BLEU 49.3 on JW300 test).
- Tested on general Tongan sentences on M4 MPS. Examples:

| Tongan input | Output |
|---|---|
| `Mālō e lelei, ko e talanoa faka'ofo'ofa eni ki he kakai 'o Tonga.` | `Thanks to the good news, this is beautiful to people " in South America.` |
| `Kuo foki mai 'a e kau taki 'o e Pule'anga Tonga mei he fonua muli.` | `The South Kingdom leaders have returned from foreign lands.` |
| `E fai 'a e fakataha 'a e Fale Alea 'o Tonga 'i he uike kaha'u.` | `" The Kingdom Hall will be held ' in the future week.` |
| `Ko e fē foki ho'o hui?` | `Where are your bones also?` |

- `WindyTranslate/translate-to-en` is only a tiny numerical perturbation of the same OPUS-MT weights (not a retrain).
- NLLB-200 tokenizer has no `ton_Latn`.

Conclusion: translation also needs fine-tuning on Tongan news parallel text (e.g., TBC bilingual articles) before it is presentable.

## 4. Recommendation

Do not publish a "live translation" page running these models — it would show repeated nonsense. The honest paths are:

1. **Data + fine-tune route (matches the no-API goal):** build a Tongan speech corpus and a Tongan–English news parallel corpus, fine-tune Whisper (small/base) and Marian, then export to ONNX and keep the static GitHub Pages design. This is a research/data project, not a one-day build.
2. **Relax the no-API constraint:** use a speech/translation service that supports Tongan; ships quickly but breaks the offline/no-service requirement.
3. **Build only the product shell now:** GitHub Pages app with Radio Tonga 1 player, tab-audio capture, and subtitle UI; keep the ASR/MT slot pluggable until a Tongan model exists.

## Local files

- `samples/radio_tonga_1_90s.mp3` — 90 s test recording (do not commit/publish)
- `tools/` — throwaway validation scripts (`test_asr.mjs`, `test_whisper_pt.py`, `test_mt.py`)
- `.cache/`, `.cache-py/` — model downloads (do not commit)
