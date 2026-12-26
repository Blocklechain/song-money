"""The upload → three-charts processing pipeline (SPEC §18).

This package implements the §18 state machine that drives a single
``processing_jobs`` row through the fifteen happy-path states to ``published``:

    file validation → rights-attestation check → metadata extraction →
    ffmpeg transcode (master → gameplay mp3, + duration) → preview generation →
    audio analysis → Easy / Medium / Hard chart generation → quality validation
    → moderation eligibility → ready → published.

Design (production foundation, SPEC §22/§24 — no placeholders masquerading as
features):

* The per-job runner (:func:`process_job`) is **idempotent and resumable** — a
  worker that crashes mid-job can re-claim the row and the handlers skip work
  that already landed (assets present, chart rows present), then re-transition.
* **Token protection (SPEC §10):** the upload token is spent **only** inside the
  atomic ``published`` transaction. Any failure before or during publish leaves
  the token untouched.
* All external effects go through small ports (:mod:`.ports`): a job queue
  (``processing_jobs``), a relational repository (``song_assets`` /
  ``song_charts`` / ``chart_versions`` / token ledger), and an object store
  (R2). Each has a production adapter (psycopg / boto3, lazily imported) and a
  clearly-labelled local-dev adapter so the pipeline builds and runs locally
  without production credentials (SPEC §24).

The queue mechanics (``FOR UPDATE SKIP LOCKED``) live in ``chart_worker/jobs.py``.
There is exactly ONE chart engine: analysis lives in
:mod:`chart_worker.analysis` (``analyze_audio``, librosa) and generation in
:mod:`chart_worker.generate` (``generate_all_charts`` + the canonical
``content_hash``); :mod:`.steps` calls both. The pipeline owns the ffmpeg
transcode/preview/probe, the state machine, the ports, and persistence.
"""

from __future__ import annotations

from .errors import PipelineError, StepError, StepTimeout
from .machine import PipelineContext, process_job, run_cycle
from .models import (
    AssetKind,
    AssetRow,
    AttestationRow,
    PipelineResult,
    SongRow,
)
from .ports import JobStore, ObjectStore, PipelineRepository
from .settings import PipelineSettings

__all__ = [
    "PipelineContext",
    "process_job",
    "run_cycle",
    "PipelineSettings",
    "PipelineError",
    "StepError",
    "StepTimeout",
    "JobStore",
    "ObjectStore",
    "PipelineRepository",
    "AssetKind",
    "AssetRow",
    "AttestationRow",
    "PipelineResult",
    "SongRow",
]
