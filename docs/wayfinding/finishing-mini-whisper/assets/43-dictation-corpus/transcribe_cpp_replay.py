#!/usr/bin/env python3
"""Replay a corpus stage through transcribe.cpp (GGUF + Metal), writing asr-replay JSONL.

Mirrors `transcribe_cohere.py` so `bakeoff.py` compares it directly against Parakeet v2 and MLX.
Model weights are memory-mapped into Metal; each recording is decoded before its timer starts.
"""

import argparse
import json
import os
from pathlib import Path
import resource
import sys
import time

import soundfile as sf

CORPUS = Path(__file__).resolve().parent
REPOSITORY = CORPUS.parents[4]
DEFAULT_LIB = REPOSITORY / ".build/transcribe.cpp/build/src/libtranscribe.dylib"
DEFAULT_BINDINGS = REPOSITORY / ".build/transcribe.cpp/bindings/python/src"


def read_samples(path: Path):
    """16 kHz mono float32 PCM, matching `asr-replay` and `transcribe_cohere.py`."""
    samples, sample_rate = sf.read(path, dtype="float32")
    if sample_rate != 16000 or samples.ndim != 1:
        raise ValueError(f"{path} is not 16 kHz mono")
    return samples


def peak_rss_bytes() -> int:
    return resource.getrusage(resource.RUSAGE_SELF).ru_maxrss


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--stage", type=Path, required=True)
    parser.add_argument("--recordings", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--model", type=Path, required=True, help="Path to .gguf file")
    parser.add_argument("--language", default="en")
    parser.add_argument(
        "--transcript-style",
        choices=("verbatim", "clean"),
        default="verbatim",
    )
    parser.add_argument(
        "--timestamps",
        choices=("none", "word"),
        default="none",
    )
    parser.add_argument("--runtime", type=Path, help="JSON destination: load, memory")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    os.environ.setdefault("TRANSCRIBE_LIBRARY", str(DEFAULT_LIB))
    if str(DEFAULT_BINDINGS) not in sys.path:
        sys.path.insert(0, str(DEFAULT_BINDINGS))

    import transcribe_cpp

    entries = [
        json.loads(line)
        for line in args.stage.read_text(encoding="utf-8").splitlines()
        if line.strip()
    ]
    recordings = [(entry, args.recordings / f"{entry['id']}.wav") for entry in entries]
    missing = [path for _, path in recordings if not path.exists()]
    if missing:
        raise FileNotFoundError(f"missing recording: {missing[0]}")

    model_path = args.model.resolve()
    if not model_path.exists():
        raise FileNotFoundError(f"missing GGUF model: {model_path}")

    started = time.monotonic()
    with transcribe_cpp.Model(str(model_path)) as model, model.session() as session:
        session.run(
            read_samples(recordings[0][1]),
            language=args.language,
            transcript_style=args.transcript_style,
            timestamps=args.timestamps,
        )
        load_seconds = time.monotonic() - started
        args.output.parent.mkdir(parents=True, exist_ok=True)

        with args.output.open("w", encoding="utf-8") as sink:
            for entry, wav in recordings:
                samples = read_samples(wav)
                started = time.monotonic()
                result = session.run(
                    samples,
                    language=args.language,
                    transcript_style=args.transcript_style,
                    timestamps=args.timestamps,
                )
                latency_ms = (time.monotonic() - started) * 1000
                transcript = result.text.strip()
                sink.write(
                    json.dumps(
                        {
                            "audioSeconds": len(samples) / 16000,
                            "id": entry["id"],
                            "latencyMs": latency_ms,
                            "outcome": "transcript",
                            "transcript": transcript,
                        },
                        sort_keys=True,
                    )
                    + "\n"
                )
                print(f"{entry['id']}: {latency_ms:.0f} ms  {transcript}")

    peak = peak_rss_bytes()
    print(
        f"model load: {load_seconds * 1000:.0f} ms; peak RSS: {peak / 2**20:.0f} MiB",
        file=sys.stderr,
    )
    if args.runtime:
        runtime = {
            "identity": f"transcribe.cpp/{model_path.name} {args.transcript_style}",
            "stage": args.stage.name,
            "entries": len(recordings),
            "loadSeconds": load_seconds,
            "peakResidentBytes": peak,
            "modelBytes": model_path.stat().st_size,
        }
        args.runtime.write_text(json.dumps(runtime, indent=2, sort_keys=True) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
