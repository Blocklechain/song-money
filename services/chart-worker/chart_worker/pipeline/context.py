"""The :class:`PipelineContext` carried through every step.

Holds the ports (repository, object store), resolved settings, a bound
structured logger, and a per-run scratch space for deterministically-derivable
intermediates (e.g. the audio analysis) so a single run avoids recomputing them
— while a *resumed* run safely recomputes them from persisted state.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any

from .logging import StructuredLogger
from .ports import ObjectStore, PipelineRepository
from .settings import PipelineSettings


@dataclass(slots=True)
class PipelineContext:
    repo: PipelineRepository
    objects: ObjectStore
    settings: PipelineSettings
    logger: StructuredLogger
    worker_id: str = "chart-worker"
    #: Per-run cache; never a source of truth (resume recomputes from storage).
    scratch: dict[str, Any] = field(default_factory=dict)
