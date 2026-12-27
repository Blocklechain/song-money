"""Configuration loading (YAML + environment overrides).

Config lives in ``config/*.yaml`` at the project root; env vars override the few
values that commonly change per run or per machine (durations, backend, data dir).
Secrets (R2 credentials) are read from the environment ONLY — never from YAML and
never committed.
"""

from __future__ import annotations

import os
from functools import lru_cache
from pathlib import Path
from typing import Any

import yaml


def project_root() -> Path:
    # src/factory/config.py -> project root is three parents up.
    return Path(__file__).resolve().parents[2]


def config_dir() -> Path:
    return project_root() / "config"


def data_dir() -> Path:
    d = Path(os.environ.get("FACTORY_DATA_DIR", str(project_root() / "data")))
    d.mkdir(parents=True, exist_ok=True)
    return d


def _load_yaml(name: str) -> dict[str, Any]:
    path = config_dir() / name
    with path.open("r", encoding="utf-8") as fh:
        return yaml.safe_load(fh) or {}


@lru_cache(maxsize=None)
def genres() -> dict[str, Any]:
    return _load_yaml("genres.yaml")["genres"]


@lru_cache(maxsize=None)
def generation() -> dict[str, Any]:
    return _load_yaml("generation.yaml")


@lru_cache(maxsize=None)
def difficulty() -> dict[str, Any]:
    return _load_yaml("difficulty.yaml")


@lru_cache(maxsize=None)
def boards() -> dict[str, Any]:
    return _load_yaml("boards.yaml")


def duration_bounds() -> tuple[int, int]:
    gen = generation()["duration"]
    lo = int(os.environ.get("DURATION_MIN_S", gen["min_s"]))
    hi = int(os.environ.get("DURATION_MAX_S", gen["max_s"]))
    return lo, hi


def backend_name() -> str:
    return os.environ.get("FACTORY_BACKEND", generation().get("backend", "fallback"))


def emit_difficulties() -> list[str]:
    return list(difficulty()["emit"])


def min_free_disk_gb() -> float:
    return float(os.environ.get("FACTORY_MIN_FREE_DISK_GB", "5"))
