"""Environment-driven configuration for the chart-worker (SPEC §17, §18).

Mirrors the relevant keys from the repo-root ``.env.example``. Fails loud and
early for missing required values rather than running with ``None``.
"""

from __future__ import annotations

import os
from dataclasses import dataclass


class ConfigError(RuntimeError):
    """Raised when required configuration is missing or malformed."""


def _require(key: str) -> str:
    value = os.environ.get(key, "").strip()
    if not value:
        raise ConfigError(f"Missing required environment variable: {key}")
    return value


def _get(key: str, default: str) -> str:
    value = os.environ.get(key, "").strip()
    return value or default


def _get_int(key: str, default: int) -> int:
    value = os.environ.get(key, "").strip()
    if not value:
        return default
    try:
        return int(value)
    except ValueError as exc:  # pragma: no cover - defensive
        raise ConfigError(f"Invalid integer for {key}: {value!r}") from exc


@dataclass(frozen=True, slots=True)
class R2Config:
    account_id: str
    access_key_id: str
    secret_access_key: str
    endpoint: str
    bucket: str
    public_base_url: str | None


@dataclass(frozen=True, slots=True)
class WorkerConfig:
    """Resolved worker configuration."""

    database_url: str
    r2: R2Config
    ffmpeg_path: str
    log_level: str
    poll_interval_seconds: int
    batch_size: int
    visibility_timeout_seconds: int
    max_attempts: int

    @staticmethod
    def from_env() -> "WorkerConfig":
        return WorkerConfig(
            database_url=_require("DATABASE_URL"),
            r2=R2Config(
                account_id=_require("R2_ACCOUNT_ID"),
                access_key_id=_require("R2_ACCESS_KEY_ID"),
                secret_access_key=_require("R2_SECRET_ACCESS_KEY"),
                endpoint=_require("R2_ENDPOINT"),
                bucket=_require("R2_BUCKET"),
                public_base_url=os.environ.get("R2_PUBLIC_BASE_URL") or None,
            ),
            ffmpeg_path=_get("FFMPEG_PATH", "ffmpeg"),
            log_level=_get("LOG_LEVEL", "info"),
            poll_interval_seconds=_get_int("JOB_WORKER_POLL_INTERVAL_SECONDS", 5),
            batch_size=_get_int("JOB_WORKER_BATCH_SIZE", 1),
            visibility_timeout_seconds=_get_int("JOB_WORKER_VISIBILITY_TIMEOUT_SECONDS", 1800),
            max_attempts=_get_int("JOB_WORKER_MAX_ATTEMPTS", 3),
        )
