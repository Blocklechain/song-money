"""Environment-driven pipeline settings (SPEC §24: config via env only).

These tune the processing steps. They intentionally live beside the pipeline
(rather than in ``chart_worker/config.py``, which this folder does not own) and
read the same repo-root ``.env.example`` keys. New keys this module introduces
are listed for ``.env.example`` in the delivery notes (rootLevelNeeds).

Every value has a safe default so the pipeline runs locally with no environment
set at all (SPEC §24 local dev path).
"""

from __future__ import annotations

import os
from dataclasses import dataclass, field


def _int(key: str, default: int) -> int:
    raw = os.environ.get(key, "").strip()
    if not raw:
        return default
    try:
        value = int(raw)
    except ValueError:
        return default
    return value if value > 0 else default


def _float(key: str, default: float) -> float:
    raw = os.environ.get(key, "").strip()
    if not raw:
        return default
    try:
        return float(raw)
    except ValueError:
        return default


def _str(key: str, default: str) -> str:
    return os.environ.get(key, "").strip() or default


def _csv(key: str, default: tuple[str, ...]) -> tuple[str, ...]:
    raw = os.environ.get(key, "").strip()
    if not raw:
        return default
    return tuple(part.strip() for part in raw.split(",") if part.strip())


_DEFAULT_AUDIO_TYPES = (
    "audio/wav",
    "audio/x-wav",
    "audio/mpeg",
    "audio/flac",
    "audio/aac",
    "audio/mp4",
)


@dataclass(frozen=True, slots=True)
class PipelineSettings:
    """Resolved, immutable pipeline configuration."""

    # --- Per-step execution ---------------------------------------------------
    #: Wall-clock budget for any single pipeline step before it is treated as a
    #: ``worker_timeout`` failure (SPEC §18 processing timeouts).
    step_timeout_seconds: int = 300
    #: Max attempts before a job is terminally failed (mirrors JOB_WORKER_MAX_ATTEMPTS).
    max_attempts: int = 3
    #: Seconds a claimed job may be leased before :meth:`recover_stalled` reclaims it.
    visibility_timeout_seconds: int = 1800

    # --- ffmpeg ---------------------------------------------------------------
    ffmpeg_path: str = "ffmpeg"
    ffprobe_path: str = "ffprobe"
    transcode_bitrate: str = "192k"
    transcode_sample_rate: int = 44_100

    # --- Preview (short clip, SPEC §18 step 7) --------------------------------
    preview_seconds: int = 20
    preview_start_fraction: float = 0.25

    # --- Analysis (SPEC §6) ---------------------------------------------------
    analysis_sample_rate: int = 22_050

    # --- File validation (SPEC §15/§20) --------------------------------------
    max_audio_bytes: int = 52_428_800
    allowed_audio_types: tuple[str, ...] = _DEFAULT_AUDIO_TYPES

    # --- Local-dev object store (SPEC §24 labelled adapter) -------------------
    #: When R2 credentials are absent this directory backs a filesystem
    #: object store so the pipeline runs end-to-end locally.
    local_storage_dir: str | None = None

    # --- Quality gate (SPEC §6 step 12) --------------------------------------
    #: A track that yields fewer than this many Hard notes is not a playable
    #: rhythm game and fails quality validation.
    min_hard_notes: int = 8

    #: Rights-attestation terms version expected to be on file (audit only).
    terms_version: str = "1.0"

    _extra: dict[str, str] = field(default_factory=dict, repr=False, compare=False)

    @staticmethod
    def from_env() -> "PipelineSettings":
        return PipelineSettings(
            step_timeout_seconds=_int("JOB_STEP_TIMEOUT_SECONDS", 300),
            max_attempts=_int("JOB_WORKER_MAX_ATTEMPTS", 3),
            visibility_timeout_seconds=_int("JOB_WORKER_VISIBILITY_TIMEOUT_SECONDS", 1800),
            ffmpeg_path=_str("FFMPEG_PATH", "ffmpeg"),
            ffprobe_path=_str("FFPROBE_PATH", "ffprobe"),
            transcode_bitrate=_str("TRANSCODE_BITRATE", "192k"),
            transcode_sample_rate=_int("TRANSCODE_SAMPLE_RATE", 44_100),
            preview_seconds=_int("PREVIEW_LENGTH_SECONDS", 20),
            preview_start_fraction=_float("PREVIEW_START_FRACTION", 0.25),
            analysis_sample_rate=_int("ANALYSIS_SAMPLE_RATE", 22_050),
            max_audio_bytes=_int("UPLOAD_MAX_AUDIO_BYTES", 52_428_800),
            allowed_audio_types=_csv("UPLOAD_ALLOWED_AUDIO_TYPES", _DEFAULT_AUDIO_TYPES),
            local_storage_dir=os.environ.get("LOCAL_STORAGE_DIR", "").strip() or None,
            terms_version=_str("UPLOAD_TERMS_VERSION", "1.0"),
        )
