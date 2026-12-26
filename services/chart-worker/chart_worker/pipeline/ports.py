"""Ports (interfaces) the pipeline depends on — SPEC §22 clean seams.

Three structural protocols isolate the pipeline from infrastructure:

* :class:`JobStore` — the ``processing_jobs`` queue + lease + history. The claim
  mechanics (``FOR UPDATE SKIP LOCKED``) are specified in ``chart_worker/jobs.py``;
  this protocol is what the *state machine* consumes. It adds one method beyond
  the ``jobs.JobStore`` ABC — :meth:`begin_attempt` — which the Postgres store
  must implement (see delivery notes / rootLevelNeeds).
* :class:`PipelineRepository` — relational reads/writes for ``songs``,
  ``song_assets``, ``song_charts``, ``chart_versions`` and the token ledger.
* :class:`ObjectStore` — R2 object get/put (masters in, derived assets out).

Each has a production adapter (psycopg / boto3) and a labelled local-dev adapter
so everything runs locally without production credentials (SPEC §24).
"""

from __future__ import annotations

from typing import Protocol, runtime_checkable

from ..schema import JobFailureReason, ProcessingJob, ProcessingState
from .models import AssetKind, AssetRow, AttestationRow, SongRow


@runtime_checkable
class JobStore(Protocol):
    """The durable job queue the state machine drives (SPEC §18)."""

    def claim_next(self, worker_id: str, *, batch_size: int = 1) -> list[ProcessingJob]:
        """Atomically claim up to ``batch_size`` runnable jobs (SKIP LOCKED)."""

    def begin_attempt(self, job_id: str, worker_id: str) -> ProcessingJob:
        """Increment ``attempts``, refresh the lease, and return the fresh row.

        Called once per processing run so retry accounting is durable even if
        the worker crashes mid-job.
        """

    def transition(self, job_id: str, to_state: ProcessingState, *, detail: str | None = None) -> ProcessingJob:
        """Advance a job to ``to_state`` and append a history entry (atomic)."""

    def fail(
        self,
        job_id: str,
        reason: JobFailureReason,
        *,
        message: str,
        retry_eligible: bool,
    ) -> ProcessingJob:
        """Mark a job ``failed``; the upload token is NOT consumed (SPEC §10)."""

    def release(self, job_id: str) -> None:
        """Clear the lease so another attempt can re-claim the row."""

    def recover_stalled(self, *, visibility_timeout_seconds: int) -> int:
        """Release leases older than the timeout (crash recovery). Returns count."""

    def get(self, job_id: str) -> ProcessingJob | None:
        """Fetch a single job by id."""


@runtime_checkable
class ObjectStore(Protocol):
    """R2 / S3-compatible object storage (SPEC §17)."""

    def exists(self, key: str) -> bool: ...

    def get_bytes(self, key: str) -> bytes: ...

    def put_bytes(self, key: str, data: bytes, *, content_type: str) -> None: ...

    def delete(self, key: str) -> None: ...


@runtime_checkable
class PipelineRepository(Protocol):
    """Relational reads/writes for the pipeline (SPEC §19)."""

    # --- reads ---------------------------------------------------------------
    def get_song(self, song_id: str) -> SongRow | None: ...

    def get_artist_user_id(self, artist_id: str) -> str | None: ...

    def get_master_asset(self, song_id: str) -> AssetRow | None: ...

    def get_rights_attestation(self, song_id: str) -> AttestationRow | None: ...

    def has_open_copyright_request(self, song_id: str) -> bool: ...

    def find_asset(self, song_id: str, kind: AssetKind) -> AssetRow | None: ...

    def find_current_chart(self, song_id: str, difficulty: str) -> dict | None:
        """Return the current ``song_charts`` row (as a dict) or ``None``."""

    def next_chart_version(self, song_id: str, difficulty: str) -> int: ...

    # --- writes --------------------------------------------------------------
    def upsert_asset(
        self,
        *,
        song_id: str,
        artist_id: str,
        kind: AssetKind,
        storage_key: str,
        content_type: str,
        size_bytes: int | None,
        content_hash: str | None,
    ) -> AssetRow:
        """Insert (or update on ``storage_key`` conflict) a derived asset row."""

    def set_song_metadata(
        self,
        song_id: str,
        *,
        duration_ms: int | None = None,
        content_hash: str | None = None,
        status: str | None = None,
    ) -> None:
        """Update song-level fields set during processing (atomic per call)."""

    def write_chart(
        self,
        *,
        chart_id: str,
        song_id: str,
        difficulty: str,
        chart_version: int,
        algorithm_version: str,
        audio_duration_ms: int,
        offset_ms: int,
        max_score: int,
        note_count: int,
        content_hash: str,
        notes: list[dict],
    ) -> str:
        """Atomically upsert ``song_charts`` (current) + ``chart_versions``.

        ``chart_id`` is the deterministic PK (also folded into ``content_hash``),
        so the stored row's id matches the hash and a recomputation over the row
        verifies (CHART_FORMAT.md). Idempotent: a second call for an existing
        ``(song_id, difficulty, chart_version)`` is a no-op. Returns the chart id.
        """

    def publish_song(self, song_id: str, *, idempotency_key: str) -> bool:
        """Atomically consume ONE upload token and mark the song ``published``.

        The token spend and the status flip are a single transaction, so a
        failure anywhere rolls back the spend (SPEC §10 token protection).
        Idempotent on ``idempotency_key`` — a re-run never double-spends.
        Returns ``True`` if a token was spent on this call, ``False`` if the
        spend had already been recorded (idempotent re-run).
        Raises :class:`~chart_worker.pipeline.errors.InsufficientTokensError`
        when no token is available (nothing is consumed).
        """
