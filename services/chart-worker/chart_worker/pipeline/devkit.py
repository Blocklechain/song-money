"""Local-dev / test adapters (SPEC §24: clearly-labelled development adapters).

In-memory implementations of the three ports so the whole pipeline runs with no
Postgres, no R2, and no credentials — for local development and the automated
tests (SPEC §23). These are **development adapters**: they faithfully reproduce
the production invariants the pipeline relies on (atomic chart upserts,
exactly-once idempotent token spend, non-negative balances, lease/recovery) but
hold everything in process. They are never used when real infrastructure is
configured.
"""

from __future__ import annotations

import threading
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone

from ..schema import (
    JobFailureReason,
    JobHistoryEntry,
    ProcessingJob,
    ProcessingState,
    TERMINAL_PROCESSING_STATES,
)
from .context import PipelineContext
from .errors import InsufficientTokensError
from .logging import get_logger
from .models import AssetKind, AssetRow, AttestationRow, SongRow
from .settings import PipelineSettings


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _iso(dt: datetime) -> str:
    return dt.isoformat()


# ---------------------------------------------------------------------------
# Object store
# ---------------------------------------------------------------------------
class InMemoryObjectStore:
    """Dict-backed object store (dev/test)."""

    def __init__(self) -> None:
        self._data: dict[str, bytes] = {}

    def exists(self, key: str) -> bool:
        return key in self._data

    def get_bytes(self, key: str) -> bytes:
        return self._data[key]

    def put_bytes(self, key: str, data: bytes, *, content_type: str) -> None:
        self._data[key] = bytes(data)

    def delete(self, key: str) -> None:
        self._data.pop(key, None)


# ---------------------------------------------------------------------------
# Job store
# ---------------------------------------------------------------------------
class InMemoryJobStore:
    """In-memory ``processing_jobs`` queue with lease + history + recovery."""

    def __init__(self) -> None:
        self._jobs: dict[str, ProcessingJob] = {}
        self._lock = threading.RLock()

    # seeding helper
    def add(self, job: ProcessingJob) -> ProcessingJob:
        with self._lock:
            self._jobs[job.job_id] = job
        return job

    def claim_next(self, worker_id: str, *, batch_size: int = 1) -> list[ProcessingJob]:
        with self._lock:
            now = _now()
            runnable = [
                j for j in self._jobs.values()
                if j.state not in TERMINAL_PROCESSING_STATES and self._claimable(j, now)
            ]
            runnable.sort(key=lambda j: j.created_at)
            claimed: list[ProcessingJob] = []
            for job in runnable[:batch_size]:
                job.locked_by = worker_id
                job.locked_at = _iso(now)
                job.updated_at = _iso(now)
                claimed.append(job)
            return claimed

    def _claimable(self, job: ProcessingJob, now: datetime) -> bool:
        if job.locked_at is None:
            return True
        leased = datetime.fromisoformat(job.locked_at)
        # Default visibility window for the claim scan; recovery uses the config.
        return leased < now - timedelta(seconds=1800)

    def begin_attempt(self, job_id: str, worker_id: str) -> ProcessingJob:
        with self._lock:
            job = self._jobs[job_id]
            job.attempts += 1
            job.locked_by = worker_id
            job.locked_at = _iso(_now())
            job.updated_at = _iso(_now())
            return job

    def transition(self, job_id: str, to_state: ProcessingState, *, detail: str | None = None) -> ProcessingJob:
        with self._lock:
            job = self._jobs[job_id]
            job.state = to_state
            job.updated_at = _iso(_now())
            job.history.append(JobHistoryEntry(state=to_state, at=_iso(_now()), detail=detail))
            return job

    def fail(
        self, job_id: str, reason: JobFailureReason, *, message: str, retry_eligible: bool
    ) -> ProcessingJob:
        with self._lock:
            job = self._jobs[job_id]
            job.state = ProcessingState.FAILED
            job.failure_reason = reason
            job.error_message = message[:2000]
            job.retry_eligible = retry_eligible
            job.locked_by = None
            job.locked_at = None
            job.updated_at = _iso(_now())
            job.history.append(
                JobHistoryEntry(state=ProcessingState.FAILED, at=_iso(_now()), detail=f"{reason.value}: {message}"[:2000])
            )
            return job

    def release(self, job_id: str) -> None:
        with self._lock:
            job = self._jobs.get(job_id)
            if job is not None:
                job.locked_by = None
                job.locked_at = None
                job.updated_at = _iso(_now())

    def recover_stalled(self, *, visibility_timeout_seconds: int) -> int:
        with self._lock:
            now = _now()
            count = 0
            for job in self._jobs.values():
                if job.state in TERMINAL_PROCESSING_STATES or job.locked_at is None:
                    continue
                leased = datetime.fromisoformat(job.locked_at)
                if leased < now - timedelta(seconds=visibility_timeout_seconds):
                    job.locked_by = None
                    job.locked_at = None
                    job.updated_at = _iso(now)
                    count += 1
            return count

    def get(self, job_id: str) -> ProcessingJob | None:
        with self._lock:
            return self._jobs.get(job_id)


# ---------------------------------------------------------------------------
# Repository
# ---------------------------------------------------------------------------
@dataclass
class _Account:
    free: int = 0
    purchased: int = 0


@dataclass
class _ChartRow:
    data: dict
    is_current: bool = True


class InMemoryRepository:
    """In-memory :class:`~chart_worker.pipeline.ports.PipelineRepository`."""

    def __init__(self) -> None:
        self._lock = threading.RLock()
        self.songs: dict[str, SongRow] = {}
        self.artist_users: dict[str, str] = {}
        self.assets: list[AssetRow] = []
        self.attestations: dict[str, AttestationRow] = {}
        self.open_copyright: set[str] = set()
        self.accounts: dict[tuple[str, str], _Account] = {}
        self.token_tx: dict[str, dict] = {}  # idempotency_key -> row
        self.charts: dict[tuple[str, str], list[_ChartRow]] = {}
        self.chart_versions: dict[tuple[str, str], list[int]] = {}

    # --- reads ---------------------------------------------------------------
    def get_song(self, song_id: str) -> SongRow | None:
        return self.songs.get(song_id)

    def get_artist_user_id(self, artist_id: str) -> str | None:
        return self.artist_users.get(artist_id)

    def get_master_asset(self, song_id: str) -> AssetRow | None:
        return self.find_asset(song_id, AssetKind.MASTER)

    def get_rights_attestation(self, song_id: str) -> AttestationRow | None:
        return self.attestations.get(song_id)

    def has_open_copyright_request(self, song_id: str) -> bool:
        return song_id in self.open_copyright

    def find_asset(self, song_id: str, kind: AssetKind) -> AssetRow | None:
        for asset in reversed(self.assets):
            if asset.song_id == song_id and asset.kind == kind and asset.uploaded:
                return asset
        return None

    def find_current_chart(self, song_id: str, difficulty: str) -> dict | None:
        with self._lock:
            for row in self.charts.get((song_id, difficulty), []):
                if row.is_current:
                    return dict(row.data)
        return None

    def next_chart_version(self, song_id: str, difficulty: str) -> int:
        with self._lock:
            versions = self.chart_versions.get((song_id, difficulty), [])
            return (max(versions) + 1) if versions else 1

    # --- writes --------------------------------------------------------------
    def upsert_asset(
        self, *, song_id: str, artist_id: str, kind: AssetKind, storage_key: str,
        content_type: str, size_bytes: int | None, content_hash: str | None,
    ) -> AssetRow:
        with self._lock:
            for i, asset in enumerate(self.assets):
                if asset.storage_key == storage_key:
                    updated = AssetRow(
                        asset_id=asset.asset_id, song_id=song_id, artist_id=artist_id,
                        kind=kind, storage_key=storage_key, content_type=content_type,
                        size_bytes=size_bytes, content_hash=content_hash, uploaded=True,
                    )
                    self.assets[i] = updated
                    return updated
            new = AssetRow(
                asset_id=f"asset-{len(self.assets) + 1}", song_id=song_id, artist_id=artist_id,
                kind=kind, storage_key=storage_key, content_type=content_type,
                size_bytes=size_bytes, content_hash=content_hash, uploaded=True,
            )
            self.assets.append(new)
            return new

    def set_song_metadata(
        self, song_id: str, *, duration_ms: int | None = None,
        content_hash: str | None = None, status: str | None = None,
    ) -> None:
        with self._lock:
            song = self.songs[song_id]
            self.songs[song_id] = SongRow(
                song_id=song.song_id, artist_id=song.artist_id, title=song.title,
                status=status if status is not None else song.status,
                duration_ms=duration_ms if duration_ms is not None else song.duration_ms,
                content_hash=content_hash if content_hash is not None else song.content_hash,
            )

    def write_chart(
        self, *, chart_id: str, song_id: str, difficulty: str, chart_version: int,
        algorithm_version: str, audio_duration_ms: int, offset_ms: int, max_score: int,
        note_count: int, content_hash: str, notes: list[dict],
    ) -> str:
        with self._lock:
            key = (song_id, difficulty)
            rows = self.charts.setdefault(key, [])
            for row in rows:
                if row.data["chart_version"] == chart_version:
                    return row.data["chart_id"]  # idempotent no-op
            for row in rows:
                row.is_current = False
            data = {
                "chart_id": chart_id, "song_id": song_id, "difficulty": difficulty,
                "algorithm_version": algorithm_version, "chart_version": chart_version,
                "audio_duration_ms": audio_duration_ms, "offset_ms": offset_ms,
                "max_score": max_score, "note_count": note_count,
                "content_hash": content_hash, "notes": list(notes),
            }
            rows.append(_ChartRow(data=data, is_current=True))
            self.chart_versions.setdefault(key, []).append(chart_version)
            return chart_id

    def publish_song(self, song_id: str, *, idempotency_key: str) -> bool:
        with self._lock:
            song = self.songs.get(song_id)
            if song is None:
                raise InsufficientTokensError(f"song {song_id} not found")
            user_id = self.artist_users.get(song.artist_id)
            if user_id is None:
                raise InsufficientTokensError("artist has no user account")

            spent = False
            if idempotency_key not in self.token_tx:
                account = self.accounts.get((user_id, "upload"))
                if account is None:
                    raise InsufficientTokensError()
                if account.free > 0:
                    account.free -= 1
                    source = "free"
                elif account.purchased > 0:
                    account.purchased -= 1
                    source = "purchased"
                else:
                    raise InsufficientTokensError()
                self.token_tx[idempotency_key] = {
                    "user_id": user_id, "kind": "upload", "source": source,
                    "reason": "publish_consume", "delta": -1, "reference_id": song_id,
                }
                spent = True

            self.set_song_metadata(song_id, status="published")
            return spent

    # --- test/seed helpers ---------------------------------------------------
    def grant_upload_tokens(self, user_id: str, *, free: int = 0, purchased: int = 0) -> None:
        acct = self.accounts.setdefault((user_id, "upload"), _Account())
        acct.free += free
        acct.purchased += purchased

    def publish_consume_count(self, song_id: str) -> int:
        return sum(
            1 for tx in self.token_tx.values()
            if tx["reason"] == "publish_consume" and tx["reference_id"] == song_id
        )


# ---------------------------------------------------------------------------
# Wiring
# ---------------------------------------------------------------------------
@dataclass
class DevHarness:
    store: InMemoryJobStore
    repo: InMemoryRepository
    objects: InMemoryObjectStore
    context: PipelineContext
    settings: PipelineSettings


def build_dev_harness(settings: PipelineSettings | None = None, *, worker_id: str = "dev-worker") -> DevHarness:
    """Build a fully in-memory pipeline harness for local runs and tests."""
    settings = settings or PipelineSettings()
    store = InMemoryJobStore()
    repo = InMemoryRepository()
    objects = InMemoryObjectStore()
    ctx = PipelineContext(
        repo=repo, objects=objects, settings=settings,
        logger=get_logger("chart_worker.pipeline.dev"), worker_id=worker_id,
    )
    return DevHarness(store=store, repo=repo, objects=objects, context=ctx, settings=settings)


__all__ = [
    "InMemoryObjectStore",
    "InMemoryJobStore",
    "InMemoryRepository",
    "DevHarness",
    "build_dev_harness",
]
