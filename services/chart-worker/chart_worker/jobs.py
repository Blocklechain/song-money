"""Job store over the Postgres ``processing_jobs`` table (SPEC §18, §20).

Queue decision (SPEC §18): a Postgres table claimed with
``FOR UPDATE SKIP LOCKED`` — no extra queue infrastructure. This module defines
the abstract ``JobStore`` interface the pipeline runs against, plus the
Postgres implementation's wiring and the claim/transition SQL. The per-state
processing logic (transcode, analysis, chart generation) lives in the
``pipeline`` submodule built by the audio-processing agent.
"""

from __future__ import annotations

from abc import ABC, abstractmethod
from typing import TYPE_CHECKING

from .schema import JobFailureReason, JobHistoryEntry, ProcessingJob, ProcessingState

if TYPE_CHECKING:  # psycopg is a runtime dep; keep import light for typing.
    from psycopg import Connection


class JobStore(ABC):
    """Durable job queue interface (claim / transition / recover).

    Implementations MUST make ``claim_next`` atomic and skip rows locked by
    other workers, and MUST record every state change in the job's history.
    """

    @abstractmethod
    def claim_next(self, worker_id: str, *, batch_size: int = 1) -> list[ProcessingJob]:
        """Atomically claim up to ``batch_size`` runnable jobs for this worker.

        Uses ``SELECT ... FOR UPDATE SKIP LOCKED`` so concurrent workers never
        claim the same row. A claimed job has ``locked_by`` / ``locked_at`` set.
        """

    @abstractmethod
    def transition(
        self,
        job_id: str,
        to_state: ProcessingState,
        *,
        detail: str | None = None,
    ) -> ProcessingJob:
        """Advance a job to ``to_state`` and append a history entry (atomic)."""

    @abstractmethod
    def fail(
        self,
        job_id: str,
        reason: JobFailureReason,
        *,
        message: str,
        retry_eligible: bool,
    ) -> ProcessingJob:
        """Mark a job failed with a reason; token is NOT consumed (SPEC §10)."""

    @abstractmethod
    def release(self, job_id: str) -> None:
        """Clear the lease on a claimed job (e.g. after a cycle)."""

    @abstractmethod
    def recover_stalled(self, *, visibility_timeout_seconds: int) -> int:
        """Release leases older than the visibility timeout (crash recovery)."""

    @abstractmethod
    def get(self, job_id: str) -> ProcessingJob | None:
        """Fetch a single job by id."""


# --- SQL (the load-bearing queue decision, SPEC §18/§20) ---------------------
#
# NOTE: the ``processing_jobs`` PK column is ``id`` (see supabase/migrations);
# the worker code speaks ``job_id``. We alias ``id AS job_id`` in SQL and never
# rename the column.

# Columns selected everywhere a row becomes a ``ProcessingJob`` (``id`` aliased).
_JOB_COLUMNS = (
    "id AS job_id, song_id, batch_id, state, attempts, max_attempts, "
    "failure_reason, error_message, retry_eligible, locked_by, locked_at, "
    "created_at, updated_at"
)

# Same columns, qualified to the ``j`` alias for the claim query's RETURNING,
# where an unqualified ``id`` is ambiguous against the joined ``claimable`` CTE.
_JOB_COLUMNS_J = (
    "j.id AS job_id, j.song_id, j.batch_id, j.state, j.attempts, j.max_attempts, "
    "j.failure_reason, j.error_message, j.retry_eligible, j.locked_by, j.locked_at, "
    "j.created_at, j.updated_at"
)

# Claim: order oldest-first among runnable rows, skip rows another worker holds.
# A row is runnable when it is not terminal and either unleased or expired.
_CLAIM_SQL = f"""
WITH claimable AS (
    SELECT id
    FROM processing_jobs
    WHERE state NOT IN ('published', 'failed')
      AND (locked_at IS NULL OR locked_at < now() - make_interval(secs => %(visibility)s))
    ORDER BY created_at
    FOR UPDATE SKIP LOCKED
    LIMIT %(batch_size)s
)
UPDATE processing_jobs AS j
SET locked_by = %(worker_id)s,
    locked_at = now(),
    updated_at = now()
FROM claimable
WHERE j.id = claimable.id
RETURNING {_JOB_COLUMNS_J};
"""

# One processing run: bump attempts + refresh the lease, durably (SPEC §18).
_BEGIN_ATTEMPT_SQL = f"""
UPDATE processing_jobs
SET attempts = attempts + 1,
    locked_by = %(worker_id)s,
    locked_at = now(),
    updated_at = now()
WHERE id = %(job_id)s
RETURNING {_JOB_COLUMNS};
"""

_TRANSITION_SQL = f"""
UPDATE processing_jobs
SET state = %(to_state)s,
    updated_at = now()
WHERE id = %(job_id)s
RETURNING {_JOB_COLUMNS};
"""

_FAIL_SQL = f"""
UPDATE processing_jobs
SET state = 'failed',
    failure_reason = %(reason)s,
    error_message = %(message)s,
    retry_eligible = %(retry_eligible)s,
    locked_by = NULL,
    locked_at = NULL,
    updated_at = now()
WHERE id = %(job_id)s
RETURNING {_JOB_COLUMNS};
"""

_RELEASE_SQL = """
UPDATE processing_jobs
SET locked_by = NULL, locked_at = NULL, updated_at = now()
WHERE id = %(job_id)s;
"""

_RECOVER_SQL = """
UPDATE processing_jobs
SET locked_by = NULL, locked_at = NULL, updated_at = now()
WHERE state NOT IN ('published', 'failed')
  AND locked_at IS NOT NULL
  AND locked_at < now() - make_interval(secs => %(visibility)s);
"""

_GET_SQL = f"SELECT {_JOB_COLUMNS} FROM processing_jobs WHERE id = %(job_id)s;"

_INSERT_HISTORY_SQL = """
INSERT INTO processing_job_history (job_id, state, detail, at)
VALUES (%(job_id)s, %(state)s, %(detail)s, now());
"""


class PostgresJobStore(JobStore):
    """Postgres-backed job store. Pipeline step bodies are built separately.

    This class owns the queue mechanics; the audio-processing agent supplies
    the per-state handlers that call ``transition`` / ``fail`` as they progress.
    """

    def __init__(self, database_url: str, *, visibility_timeout_seconds: int) -> None:
        self._database_url = database_url
        self._visibility_timeout_seconds = visibility_timeout_seconds
        self._conn: "Connection | None" = None

    def connect(self) -> "Connection":
        """Open (or reuse) the worker's Postgres connection."""
        if self._conn is None:
            import psycopg  # local import: runtime dependency

            self._conn = psycopg.connect(self._database_url, autocommit=False)
        return self._conn

    def close(self) -> None:
        if self._conn is not None:
            self._conn.close()
            self._conn = None

    # --- row mapping ---------------------------------------------------------
    @staticmethod
    def _row_to_job(row: dict) -> ProcessingJob:
        """Map a ``dict_row`` (``id`` already aliased to ``job_id``) to the model."""

        def _iso(value: object) -> str | None:
            if value is None:
                return None
            isoformat = getattr(value, "isoformat", None)
            return isoformat() if callable(isoformat) else str(value)

        return ProcessingJob(
            job_id=str(row["job_id"]),
            song_id=str(row["song_id"]),
            batch_id=str(row["batch_id"]) if row.get("batch_id") else None,
            state=ProcessingState(row["state"]),
            attempts=int(row["attempts"]),
            max_attempts=int(row["max_attempts"]),
            failure_reason=(
                JobFailureReason(row["failure_reason"]) if row.get("failure_reason") else None
            ),
            error_message=row.get("error_message"),
            retry_eligible=bool(row["retry_eligible"]),
            locked_by=row.get("locked_by"),
            locked_at=_iso(row.get("locked_at")),
            history=[],  # the append-only log lives in processing_job_history
            created_at=_iso(row["created_at"]) or "",
            updated_at=_iso(row["updated_at"]) or "",
        )

    def _cursor(self):
        from psycopg.rows import dict_row

        return self.connect().cursor(row_factory=dict_row)

    # --- queue mechanics (SKIP LOCKED, history, token protection, SPEC §18) --
    def claim_next(self, worker_id: str, *, batch_size: int = 1) -> list[ProcessingJob]:
        conn = self.connect()
        try:
            with self._cursor() as cur:
                cur.execute(
                    _CLAIM_SQL,
                    {
                        "visibility": self._visibility_timeout_seconds,
                        "batch_size": batch_size,
                        "worker_id": worker_id,
                    },
                )
                rows = cur.fetchall()
            conn.commit()
        except Exception:
            conn.rollback()
            raise
        return [self._row_to_job(r) for r in rows]

    def begin_attempt(self, job_id: str, worker_id: str) -> ProcessingJob:
        conn = self.connect()
        try:
            with self._cursor() as cur:
                cur.execute(_BEGIN_ATTEMPT_SQL, {"job_id": job_id, "worker_id": worker_id})
                row = cur.fetchone()
            conn.commit()
        except Exception:
            conn.rollback()
            raise
        if row is None:
            raise KeyError(f"processing job not found: {job_id}")
        return self._row_to_job(row)

    def transition(
        self,
        job_id: str,
        to_state: ProcessingState,
        *,
        detail: str | None = None,
    ) -> ProcessingJob:
        conn = self.connect()
        try:
            with self._cursor() as cur:
                cur.execute(_TRANSITION_SQL, {"job_id": job_id, "to_state": to_state.value})
                row = cur.fetchone()
                if row is None:
                    raise KeyError(f"processing job not found: {job_id}")
                cur.execute(
                    _INSERT_HISTORY_SQL,
                    {"job_id": job_id, "state": to_state.value, "detail": detail},
                )
            conn.commit()
        except Exception:
            conn.rollback()
            raise
        return self._row_to_job(row)

    def fail(
        self,
        job_id: str,
        reason: JobFailureReason,
        *,
        message: str,
        retry_eligible: bool,
    ) -> ProcessingJob:
        # Mark failed + append history atomically. The upload token is NEVER
        # consumed here — the spend only happens inside the publish transaction
        # (SPEC §10), which this path never reaches.
        conn = self.connect()
        try:
            with self._cursor() as cur:
                cur.execute(
                    _FAIL_SQL,
                    {
                        "job_id": job_id,
                        "reason": reason.value,
                        "message": message[:2000],
                        "retry_eligible": retry_eligible,
                    },
                )
                row = cur.fetchone()
                if row is None:
                    raise KeyError(f"processing job not found: {job_id}")
                cur.execute(
                    _INSERT_HISTORY_SQL,
                    {
                        "job_id": job_id,
                        "state": ProcessingState.FAILED.value,
                        "detail": f"{reason.value}: {message}"[:2000],
                    },
                )
            conn.commit()
        except Exception:
            conn.rollback()
            raise
        return self._row_to_job(row)

    def release(self, job_id: str) -> None:
        conn = self.connect()
        try:
            with self._cursor() as cur:
                cur.execute(_RELEASE_SQL, {"job_id": job_id})
            conn.commit()
        except Exception:
            conn.rollback()
            raise

    def recover_stalled(self, *, visibility_timeout_seconds: int) -> int:
        conn = self.connect()
        try:
            with self._cursor() as cur:
                cur.execute(_RECOVER_SQL, {"visibility": visibility_timeout_seconds})
                count = cur.rowcount
            conn.commit()
        except Exception:
            conn.rollback()
            raise
        return int(count if count is not None and count >= 0 else 0)

    def get(self, job_id: str) -> ProcessingJob | None:
        conn = self.connect()
        try:
            with self._cursor() as cur:
                cur.execute(_GET_SQL, {"job_id": job_id})
                row = cur.fetchone()
            conn.commit()
        except Exception:
            conn.rollback()
            raise
        return self._row_to_job(row) if row is not None else None


__all__ = [
    "JobStore",
    "PostgresJobStore",
    "JobHistoryEntry",
    "ProcessingJob",
]
