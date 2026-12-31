from __future__ import annotations

import json
from pathlib import Path
import platform
import time

import psutil

from backend.pipeline import InferencePipeline, PROJECT_ROOT
from backend.stations import STATIONS_BY_ID
from backend.stream_resolver import resolve_station_stream


def main() -> None:
    pipe = InferencePipeline()
    samples = [
        ("rnz_0_30 (15s)", PROJECT_ROOT / "samples" / "rnz" / "rnz_0_30.wav", 15.0),
        ("rnz_30_55 (15s)", PROJECT_ROOT / "samples" / "rnz" / "rnz_30_55.wav", 15.0),
        ("radio_tonga_1_now_60s (15s)", PROJECT_ROOT / "samples" / "radio_tonga_1_now_60s.mp3", 15.0),
        ("rt1_live_check", PROJECT_ROOT / "samples" / "live_check" / "rt1.wav", None),
    ]

    configs = [
        ("large-v3", "mi", "madlad"),
        ("large-v3", "haw", "madlad"),
        ("turbo", "mi", "madlad"),
        ("large-v3", "mi", "opus-mt"),
    ]

    report: dict = {
        "machine": platform.machine(),
        "total_ram_gb": round(psutil.virtual_memory().total / (1024**3), 1),
        "configs": [],
    }

    for asr_m, lang, mt_m in configs:
        warm = pipe.warmup(asr_model=asr_m, mt_model=mt_m)
        items = []
        for name, path, max_s in samples:
            if not path.exists():
                continue
            t0 = time.perf_counter()
            res = pipe.transcribe_file(
                path,
                asr_model=asr_m,
                asr_lang=lang,
                mt_model=mt_m,
                beam_size=2,
                max_seconds=max_s,
            )
            items.append({"sample": name, "wall_s": round(time.perf_counter() - t0, 2), "result": res})
        valid = [i["result"] for i in items if i["result"] is not None]
        avg_rtf = round(sum(r["rtf"] for r in valid) / len(valid), 3) if valid else None
        report["configs"].append(
            {
                "asr_model": asr_m,
                "asr_lang": lang,
                "mt_model": mt_m,
                "warmup": warm,
                "avg_rtf": avg_rtf,
                "rss_mb": pipe.get_memory_mb(),
                "samples": items,
            }
        )

    # Also verify live stream resolution for Caster.fm + Zeno.fm
    stream_checks = []
    for sid in ("radio-tonga-1", "zeno-broadcom-one", "zeno-broadcom-two", "zeno-kalofiama"):
        st = STATIONS_BY_ID[sid]
        t0 = time.perf_counter()
        res = resolve_station_stream(st)
        stream_checks.append(
            {
                "station_id": sid,
                "name": st.name,
                "source": st.source,
                "resolve_ms": round((time.perf_counter() - t0) * 1000.0, 1),
                "url_prefix": res.url.split("?")[0],
            }
        )
    report["stream_checks"] = stream_checks
    print(json.dumps(report, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
