"""ffmpeg transcode / preview / probe (SPEC §18 steps 5–7).

Thin, deterministic wrappers over the ffmpeg + ffprobe binaries (system
binaries configured by ``FFMPEG_PATH`` / ``FFPROBE_PATH``, SPEC §17). All I/O is
on temp files; the caller owns R2. Any ffmpeg failure is surfaced as a
:class:`StepError` with a precise :class:`JobFailureReason`.

These operate on bytes so the pipeline can feed them straight from the object
store and push the result straight back, without assuming a shared filesystem
with the API.
"""

from __future__ import annotations

import os
import subprocess
import tempfile
from dataclasses import dataclass

from ..schema import JobFailureReason
from .errors import StepError, StepTimeout
from .settings import PipelineSettings


@dataclass(frozen=True, slots=True)
class ProbeResult:
    duration_ms: int
    codec_name: str | None
    sample_rate: int | None
    channels: int | None


def _run(cmd: list[str], *, timeout_s: int, input_bytes: bytes | None = None) -> subprocess.CompletedProcess[bytes]:
    try:
        return subprocess.run(
            cmd,
            input=input_bytes,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=timeout_s,
            check=False,
        )
    except subprocess.TimeoutExpired as exc:
        raise StepTimeout(f"{os.path.basename(cmd[0])} timed out after {timeout_s}s") from exc
    except FileNotFoundError as exc:
        raise StepError(
            JobFailureReason.INTERNAL_ERROR,
            f"binary not found: {cmd[0]!r} (configure FFMPEG_PATH / FFPROBE_PATH)",
            retryable=False,
        ) from exc


def _write_temp(data: bytes, suffix: str) -> str:
    fd, path = tempfile.mkstemp(suffix=suffix, prefix="songmoney-")
    with os.fdopen(fd, "wb") as fh:
        fh.write(data)
    return path


def probe(data: bytes, settings: PipelineSettings) -> ProbeResult:
    """Extract technical metadata + duration from audio bytes (ffprobe)."""
    src = _write_temp(data, ".bin")
    try:
        cmd = [
            settings.ffprobe_path, "-v", "error",
            "-select_streams", "a:0",
            "-show_entries", "stream=codec_name,sample_rate,channels",
            "-show_entries", "format=duration",
            "-of", "default=noprint_wrappers=1:nokey=0",
            src,
        ]
        proc = _run(cmd, timeout_s=settings.step_timeout_seconds)
        if proc.returncode != 0:
            raise StepError(
                JobFailureReason.METADATA_EXTRACTION_FAILED,
                f"ffprobe failed: {proc.stderr.decode('utf-8', 'replace')[:500]}",
                retryable=False,
            )
        fields: dict[str, str] = {}
        for line in proc.stdout.decode("utf-8", "replace").splitlines():
            if "=" in line:
                key, _, value = line.partition("=")
                fields[key.strip()] = value.strip()

        duration_raw = fields.get("duration", "")
        try:
            duration_ms = int(round(float(duration_raw) * 1000))
        except ValueError:
            duration_ms = 0
        if duration_ms <= 0:
            raise StepError(
                JobFailureReason.METADATA_EXTRACTION_FAILED,
                "could not determine a positive audio duration",
                retryable=False,
            )

        def _maybe_int(key: str) -> int | None:
            try:
                return int(fields[key])
            except (KeyError, ValueError):
                return None

        return ProbeResult(
            duration_ms=duration_ms,
            codec_name=fields.get("codec_name") or None,
            sample_rate=_maybe_int("sample_rate"),
            channels=_maybe_int("channels"),
        )
    finally:
        os.unlink(src)


def transcode_to_mp3(data: bytes, settings: PipelineSettings) -> tuple[bytes, int]:
    """Transcode a master to a gameplay MP3 and return ``(mp3_bytes, duration_ms)``.

    Deterministic given the same input + ffmpeg settings. The duration is read
    back from the *transcoded* output so it is authoritative for the chart
    (``audio_duration_ms``).
    """
    src = _write_temp(data, ".master")
    out = src + ".mp3"
    try:
        cmd = [
            settings.ffmpeg_path, "-nostdin", "-hide_banner", "-loglevel", "error",
            "-y", "-i", src,
            "-map", "a:0",
            "-c:a", "libmp3lame", "-b:a", settings.transcode_bitrate,
            "-ar", str(settings.transcode_sample_rate), "-ac", "2",
            # Strip metadata for determinism/privacy; no cover art re-embedding.
            "-map_metadata", "-1",
            out,
        ]
        proc = _run(cmd, timeout_s=settings.step_timeout_seconds)
        if proc.returncode != 0 or not os.path.isfile(out):
            raise StepError(
                JobFailureReason.TRANSCODE_FAILED,
                f"ffmpeg transcode failed: {proc.stderr.decode('utf-8', 'replace')[:500]}",
                retryable=True,
            )
        mp3 = _read(out)
        duration_ms = probe(mp3, settings).duration_ms
        return mp3, duration_ms
    finally:
        os.unlink(src)
        if os.path.isfile(out):
            os.unlink(out)


def make_preview(data: bytes, settings: PipelineSettings, *, duration_ms: int) -> bytes:
    """Produce a short preview clip MP3 (SPEC §18 step 7).

    Starts ``preview_start_fraction`` into the track (so previews land in the
    body of the song, not the intro) and runs ``preview_seconds``, clamped to
    the track length. Deterministic.
    """
    total_s = max(duration_ms / 1000.0, 0.0)
    clip_s = min(float(settings.preview_seconds), total_s) if total_s > 0 else float(settings.preview_seconds)
    start_s = 0.0
    if total_s > clip_s:
        start_s = min(total_s * settings.preview_start_fraction, total_s - clip_s)
    start_s = max(0.0, start_s)

    src = _write_temp(data, ".mp3")
    out = src + ".preview.mp3"
    try:
        cmd = [
            settings.ffmpeg_path, "-nostdin", "-hide_banner", "-loglevel", "error",
            "-y", "-ss", f"{start_s:.3f}", "-t", f"{clip_s:.3f}", "-i", src,
            "-c:a", "libmp3lame", "-b:a", settings.transcode_bitrate,
            "-map_metadata", "-1",
            out,
        ]
        proc = _run(cmd, timeout_s=settings.step_timeout_seconds)
        if proc.returncode != 0 or not os.path.isfile(out):
            raise StepError(
                JobFailureReason.PREVIEW_FAILED,
                f"ffmpeg preview failed: {proc.stderr.decode('utf-8', 'replace')[:500]}",
                retryable=True,
            )
        return _read(out)
    finally:
        os.unlink(src)
        if os.path.isfile(out):
            os.unlink(out)


def decode_pcm_mono(data: bytes, settings: PipelineSettings) -> tuple[bytes, int]:
    """Decode audio to raw mono float32 PCM at the analysis sample rate.

    Returns ``(pcm_bytes, sample_rate)``. ffmpeg handles every supported input
    format, so analysis never needs a format-specific decoder.
    """
    src = _write_temp(data, ".audio")
    try:
        sr = settings.analysis_sample_rate
        cmd = [
            settings.ffmpeg_path, "-nostdin", "-hide_banner", "-loglevel", "error",
            "-i", src, "-ac", "1", "-ar", str(sr), "-f", "f32le", "-",
        ]
        proc = _run(cmd, timeout_s=settings.step_timeout_seconds)
        if proc.returncode != 0:
            raise StepError(
                JobFailureReason.ANALYSIS_FAILED,
                f"ffmpeg decode for analysis failed: {proc.stderr.decode('utf-8', 'replace')[:500]}",
                retryable=True,
            )
        return proc.stdout, sr
    finally:
        os.unlink(src)


def _read(path: str) -> bytes:
    with open(path, "rb") as fh:
        return fh.read()
