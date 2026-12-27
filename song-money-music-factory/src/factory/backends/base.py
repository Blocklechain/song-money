"""Pluggable music-generation backend interface (spec Phase 1 + Phase 14).

A backend turns a TrackSpec into an audio file on disk. The factory loads exactly
ONE backend at a time (spec: avoid multiple simultaneous model instances) and can
unload it to release memory. The interface is deliberately tiny so the model can
be swapped (fallback → ACE-Step → a future model) without touching the pipeline.
"""

from __future__ import annotations

import abc
from pathlib import Path

from ..generation.spec import TrackSpec


class MusicBackend(abc.ABC):
    """Abstract generation backend. Implementations must be import-safe (no heavy
    model import at construction) — heavy work happens in ``load()``."""

    name: str = "abstract"
    version: str = "0"

    @abc.abstractmethod
    def load(self) -> None:
        """Load the model into memory (idempotent). May be slow."""

    @abc.abstractmethod
    def unload(self) -> None:
        """Release model memory (idempotent)."""

    @abc.abstractmethod
    def generate(self, spec: TrackSpec, out_path: Path) -> Path:
        """Generate audio for ``spec`` and write it to ``out_path`` (a WAV).

        Returns the written path. Must raise on failure (never write silence and
        claim success — QC is a safety net, not a license to fake output).
        """

    def info(self) -> dict[str, str]:
        return {"name": self.name, "version": self.version}

    # Context-manager sugar so callers can guarantee unload.
    def __enter__(self) -> "MusicBackend":
        self.load()
        return self

    def __exit__(self, *exc: object) -> None:
        self.unload()
