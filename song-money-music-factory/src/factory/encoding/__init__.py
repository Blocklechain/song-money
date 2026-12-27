"""Audio encoding via ffmpeg (spec Phase 8).

Produces mobile/iOS + Godot-friendly streaming audio: AAC-LC in M4A, 128 kbps
stereo at a fixed sample rate, loudness-normalized (EBU R128 via loudnorm) without
heavy compression, plus an optional short preview. The original WAV is kept
locally during processing. Final chart offsets are computed against the ENCODED
audio by the caller (analysis runs on the encoded file).
"""

from __future__ import annotations

import os
import shutil
import subprocess
from pathlib import Path


class EncodeError(RuntimeError):
    pass


def ffmpeg_bin() -> str:
    return os.environ.get("FFMPEG_BIN", "ffmpeg")


def have_ffmpeg() -> bool:
    return shutil.which(ffmpeg_bin()) is not None


def _run(args: list[str]) -> None:
    proc = subprocess.run(args, capture_output=True, text=True)
    if proc.returncode != 0:
        raise EncodeError(f"ffmpeg failed ({proc.returncode}): {proc.stderr[-800:]}")


def encode_m4a(src_wav: str | Path, out_m4a: str | Path, *,
               bitrate: str | None = None, sample_rate: int = 44100) -> Path:
    if not have_ffmpeg():
        raise EncodeError("ffmpeg not found on PATH (set FFMPEG_BIN).")
    out = Path(out_m4a)
    out.parent.mkdir(parents=True, exist_ok=True)
    br = bitrate or os.environ.get("AUDIO_BITRATE", "128k")
    _run([
        ffmpeg_bin(), "-y", "-i", str(src_wav),
        "-af", "loudnorm=I=-14:TP=-1.5:LRA=11",
        "-c:a", "aac", "-b:a", br, "-ar", str(sample_rate), "-ac", "2",
        "-movflags", "+faststart",          # byte-range / progressive streaming
        str(out),
    ])
    if not out.is_file() or out.stat().st_size == 0:
        raise EncodeError(f"encode produced no output: {out}")
    return out


def encode_preview(src_wav: str | Path, out_m4a: str | Path, *,
                   seconds: int = 15, start_s: float = 0.0,
                   sample_rate: int = 44100) -> Path:
    if not have_ffmpeg():
        raise EncodeError("ffmpeg not found on PATH (set FFMPEG_BIN).")
    out = Path(out_m4a)
    out.parent.mkdir(parents=True, exist_ok=True)
    br = os.environ.get("PREVIEW_BITRATE", "96k")
    _run([
        ffmpeg_bin(), "-y", "-ss", str(start_s), "-t", str(seconds), "-i", str(src_wav),
        "-af", "loudnorm=I=-14:TP=-1.5:LRA=11,afade=t=out:st=%d:d=1" % max(0, seconds - 1),
        "-c:a", "aac", "-b:a", br, "-ar", str(sample_rate), "-ac", "2",
        "-movflags", "+faststart", str(out),
    ])
    if not out.is_file():
        raise EncodeError(f"preview produced no output: {out}")
    return out


__all__ = ["encode_m4a", "encode_preview", "have_ffmpeg", "EncodeError"]
