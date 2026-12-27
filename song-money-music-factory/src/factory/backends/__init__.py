"""Backend registry — resolve the configured generation backend by name."""

from __future__ import annotations

from .base import MusicBackend
from .fallback import FallbackBackend


def get_backend(name: str | None = None) -> MusicBackend:
    from ..config import backend_name

    resolved = (name or backend_name()).lower()
    if resolved in ("fallback", "procedural", "fallback-procedural"):
        return FallbackBackend()
    if resolved in ("acestep", "ace-step", "ace-step-1.5"):
        from .ace_step import AceStepBackend

        return AceStepBackend()
    raise ValueError(f"unknown backend: {resolved!r} (expected 'fallback' or 'acestep')")


__all__ = ["MusicBackend", "FallbackBackend", "get_backend"]
