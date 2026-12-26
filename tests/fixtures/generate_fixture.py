#!/usr/bin/env python3
"""Synthesize an ORIGINAL audio fixture with ffmpeg (SPEC §23 test fixtures).

Generates a short tone + click track entirely from ffmpeg's ``lavfi`` synthesis
sources — no sampled or third-party audio, so there is no licensing issue
(SPEC §13: game audio is always the artist's own; here the "artist" is this
generator). The result is a fixed-tempo click over a low sine, which gives the
analysis pipeline a clear beat grid and onsets to chart.

Deterministic: identical ffmpeg + identical args => byte-identical WAV on the
same machine, which the acceptance test relies on for the determinism check.

CLI::

    python3 generate_fixture.py [out.wav] [--duration 6] [--bpm 120] [--seed tone]
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import subprocess
from pathlib import Path

SAMPLE_RATE = 44100
DEFAULT_DURATION_S = 6.0
DEFAULT_BPM = 120
DEFAULT_TONE_HZ = 110  # low sine for tonal/bass content


def _ffmpeg() -> str:
    return os.environ.get("FFMPEG_PATH", "ffmpeg")


def build_command(
    out_path: Path,
    *,
    duration_s: float,
    bpm: int,
    tone_hz: int,
) -> list[str]:
    beat = 60.0 / bpm  # seconds per click
    # Exponentially-decaying 1 kHz click at every beat. Phase within the beat is
    # (t - beat*floor(t/beat)); written without commas so it parses cleanly as a
    # single lavfi expression.
    click_expr = (
        f"0.6*sin(2*PI*1000*t)*exp(-30*(t-{beat:.6f}*floor(t/{beat:.6f})))"
    )
    return [
        _ffmpeg(),
        "-hide_banner",
        "-loglevel", "error",
        "-nostdin",
        "-y",
        "-f", "lavfi",
        "-i", f"aevalsrc=exprs={click_expr}:s={SAMPLE_RATE}:d={duration_s}",
        "-f", "lavfi",
        "-i", f"sine=frequency={tone_hz}:duration={duration_s}:sample_rate={SAMPLE_RATE}",
        "-filter_complex",
        "[0:a]volume=1.0[click];[1:a]volume=0.3[bass];"
        "[click][bass]amix=inputs=2:normalize=0[a]",
        "-map", "[a]",
        "-ac", "1",
        "-ar", str(SAMPLE_RATE),
        "-c:a", "pcm_s16le",
        "-sample_fmt", "s16",
        str(out_path),
    ]


def generate(
    out_path: str | Path,
    *,
    duration_s: float = DEFAULT_DURATION_S,
    bpm: int = DEFAULT_BPM,
    tone_hz: int = DEFAULT_TONE_HZ,
) -> dict:
    """Generate the fixture WAV and a sidecar metadata JSON; return the metadata."""
    out_path = Path(out_path)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    cmd = build_command(out_path, duration_s=duration_s, bpm=bpm, tone_hz=tone_hz)
    proc = subprocess.run(cmd, capture_output=True, text=True)
    if proc.returncode != 0:
        raise RuntimeError(
            f"ffmpeg failed (exit {proc.returncode}):\n{proc.stderr.strip()}"
        )
    data = out_path.read_bytes()
    meta = {
        "file": out_path.name,
        "kind": "synthesized-tone-click",
        "original": True,
        "duration_s": duration_s,
        "bpm": bpm,
        "tone_hz": tone_hz,
        "sample_rate": SAMPLE_RATE,
        "channels": 1,
        "codec": "pcm_s16le",
        "content_type": "audio/wav",
        "size_bytes": len(data),
        "sha256": hashlib.sha256(data).hexdigest(),
    }
    out_path.with_suffix(out_path.suffix + ".meta.json").write_text(
        json.dumps(meta, indent=2, sort_keys=True)
    )
    return meta


def _main() -> int:
    p = argparse.ArgumentParser(description="Synthesize an original audio fixture (ffmpeg).")
    p.add_argument("out", nargs="?", default="assets/tone_click.wav")
    p.add_argument("--duration", type=float, default=DEFAULT_DURATION_S)
    p.add_argument("--bpm", type=int, default=DEFAULT_BPM)
    p.add_argument("--tone-hz", type=int, default=DEFAULT_TONE_HZ)
    args = p.parse_args()
    out = Path(args.out)
    if not out.is_absolute():
        out = Path(__file__).resolve().parent / out
    meta = generate(out, duration_s=args.duration, bpm=args.bpm, tone_hz=args.tone_hz)
    print(json.dumps(meta, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(_main())
