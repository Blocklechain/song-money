"""Persistent SQLite job queue (spec Phase 3).

Crash/restart-safe (WAL + atomic single-writer transitions), de-duplicating
(UNIQUE dedupe_key), with retry + exponential backoff, attempt limits, and a disk
guard. On open it RECOVERS jobs left mid-flight in a transitional state (a crash
between steps) back to a safe resumable state. The queue stores the full TrackSpec
and the evolving TrackMeta so a resumed run never regenerates completed work.
"""

from __future__ import annotations

import json
import os
import shutil
import sqlite3
import time
from pathlib import Path
from typing import Any, Iterable

from ..config import data_dir, min_free_disk_gb
from ..generation.spec import TrackSpec

# Job lifecycle states (spec Phase 3).
PENDING = "pending"
GENERATING = "generating"
ANALYZING = "analyzing"
ENCODING = "encoding"
AWAITING_REVIEW = "awaiting_review"
UPLOADING = "uploading"
REGISTERING = "registering"
COMPLETED = "completed"
FAILED = "failed"
REJECTED = "rejected"

TRANSITIONAL = (GENERATING, ANALYZING, ENCODING, UPLOADING, REGISTERING)
TERMINAL = (COMPLETED, FAILED, REJECTED)
ALL_STATES = (PENDING, *TRANSITIONAL, AWAITING_REVIEW, *TERMINAL)

MAX_ATTEMPTS = int(os.environ.get("FACTORY_MAX_ATTEMPTS", "5"))


def _now() -> float:
    return time.time()


class Queue:
    def __init__(self, path: str | Path | None = None) -> None:
        self.path = Path(path) if path else (data_dir() / "queue.sqlite")
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self._conn = sqlite3.connect(str(self.path), timeout=30.0)
        self._conn.row_factory = sqlite3.Row
        self._conn.execute("PRAGMA journal_mode=WAL")
        self._conn.execute("PRAGMA busy_timeout=30000")
        self._conn.execute("PRAGMA synchronous=NORMAL")
        self._init_db()

    def close(self) -> None:
        self._conn.close()

    def __enter__(self) -> "Queue":
        return self

    def __exit__(self, *exc: object) -> None:
        self.close()

    def _init_db(self) -> None:
        self._conn.executescript(
            """
            CREATE TABLE IF NOT EXISTS jobs (
                track_id    TEXT PRIMARY KEY,
                dedupe_key  TEXT UNIQUE NOT NULL,
                genre       TEXT NOT NULL,
                state       TEXT NOT NULL,
                attempts    INTEGER NOT NULL DEFAULT 0,
                next_at     REAL NOT NULL DEFAULT 0,
                review      TEXT,                 -- approved | rejected | NULL
                error       TEXT,
                fingerprint TEXT,
                spec_json   TEXT NOT NULL,
                meta_json   TEXT,
                created_at  REAL NOT NULL,
                updated_at  REAL NOT NULL
            );
            CREATE INDEX IF NOT EXISTS ix_jobs_state ON jobs(state, next_at);
            CREATE INDEX IF NOT EXISTS ix_jobs_genre ON jobs(genre);
            CREATE INDEX IF NOT EXISTS ix_jobs_fp ON jobs(fingerprint);
            """
        )
        self._conn.commit()

    # -- enqueue / dedupe ---------------------------------------------------
    def enqueue(self, spec: TrackSpec) -> bool:
        """Insert a job. Returns False if the creative-intent dedupe_key already
        exists (prevents duplicate generation jobs)."""
        now = _now()
        try:
            self._conn.execute(
                "INSERT INTO jobs(track_id, dedupe_key, genre, state, attempts, next_at, "
                "spec_json, created_at, updated_at) VALUES (?,?,?,?,?,?,?,?,?)",
                (spec.track_id, spec.dedupe_key(), spec.genre, PENDING, 0, now,
                 json.dumps(spec.to_dict()), now, now),
            )
            self._conn.commit()
            return True
        except sqlite3.IntegrityError:
            return False

    def enqueue_many(self, specs: Iterable[TrackSpec]) -> int:
        added = 0
        for s in specs:
            if self.enqueue(s):
                added += 1
        return added

    # -- claim / transition -------------------------------------------------
    def claim_next(self, from_state: str, to_state: str) -> dict[str, Any] | None:
        """Atomically move one ready job from `from_state` to `to_state` and return
        it. Single-writer SQLite makes the select+update race-free."""
        now = _now()
        cur = self._conn.execute(
            "UPDATE jobs SET state=?, updated_at=? WHERE track_id = ("
            "  SELECT track_id FROM jobs WHERE state=? AND next_at<=? "
            "  ORDER BY created_at LIMIT 1) RETURNING track_id",
            (to_state, now, from_state, now),
        )
        row = cur.fetchone()
        self._conn.commit()
        if row is None:
            return None
        return self.get(row["track_id"])

    def set_state(self, track_id: str, state: str, *, error: str | None = None,
                  review: str | None = None) -> None:
        self._conn.execute(
            "UPDATE jobs SET state=?, error=?, review=COALESCE(?, review), updated_at=? "
            "WHERE track_id=?",
            (state, error, review, _now(), track_id),
        )
        self._conn.commit()

    def save_meta(self, track_id: str, meta: dict[str, Any], *, fingerprint: str | None = None) -> None:
        self._conn.execute(
            "UPDATE jobs SET meta_json=?, fingerprint=COALESCE(?, fingerprint), updated_at=? "
            "WHERE track_id=?",
            (json.dumps(meta), fingerprint, _now(), track_id),
        )
        self._conn.commit()

    def fail_or_retry(self, track_id: str, error: str, *, base_backoff_s: float = 5.0) -> str:
        """Retry transient failures with exponential backoff; give up after
        MAX_ATTEMPTS (→ failed). Returns the resulting state."""
        row = self.get(track_id)
        attempts = int(row["attempts"]) + 1
        if attempts >= MAX_ATTEMPTS:
            self._conn.execute(
                "UPDATE jobs SET state=?, attempts=?, error=?, updated_at=? WHERE track_id=?",
                (FAILED, attempts, f"max_attempts: {error}", _now(), track_id),
            )
            self._conn.commit()
            return FAILED
        backoff = base_backoff_s * (2 ** (attempts - 1))
        self._conn.execute(
            "UPDATE jobs SET state=?, attempts=?, next_at=?, error=?, updated_at=? WHERE track_id=?",
            (PENDING, attempts, _now() + backoff, error, _now(), track_id),
        )
        self._conn.commit()
        return PENDING

    def recover(self) -> int:
        """Reset jobs interrupted mid-step (transitional states) back to PENDING so
        a restart resumes them. Returns how many were recovered."""
        placeholders = ",".join("?" for _ in TRANSITIONAL)
        cur = self._conn.execute(
            f"UPDATE jobs SET state=?, updated_at=? WHERE state IN ({placeholders})",
            (PENDING, _now(), *TRANSITIONAL),
        )
        self._conn.commit()
        return cur.rowcount

    def set_review(self, track_id: str, approved: bool) -> None:
        self.set_state(
            track_id,
            UPLOADING if approved else REJECTED,
            review="approved" if approved else "rejected",
        )

    # -- reads --------------------------------------------------------------
    def get(self, track_id: str) -> dict[str, Any] | None:
        row = self._conn.execute("SELECT * FROM jobs WHERE track_id=?", (track_id,)).fetchone()
        return dict(row) if row else None

    def spec_of(self, track_id: str) -> TrackSpec:
        d = json.loads(self.get(track_id)["spec_json"])
        return TrackSpec(**d)

    def list_by_state(self, state: str, limit: int = 1000) -> list[dict[str, Any]]:
        rows = self._conn.execute(
            "SELECT * FROM jobs WHERE state=? ORDER BY created_at LIMIT ?", (state, limit)
        ).fetchall()
        return [dict(r) for r in rows]

    def counts(self) -> dict[str, int]:
        rows = self._conn.execute("SELECT state, COUNT(*) c FROM jobs GROUP BY state").fetchall()
        out = {s: 0 for s in ALL_STATES}
        for r in rows:
            out[r["state"]] = r["c"]
        return out

    def counts_by_genre(self) -> dict[str, int]:
        rows = self._conn.execute(
            "SELECT genre, COUNT(*) c FROM jobs WHERE state=? GROUP BY genre", (COMPLETED,)
        ).fetchall()
        return {r["genre"]: r["c"] for r in rows}

    def all_fingerprints(self) -> list[str]:
        rows = self._conn.execute(
            "SELECT fingerprint FROM jobs WHERE fingerprint IS NOT NULL"
        ).fetchall()
        return [r["fingerprint"] for r in rows]

    def completed_metas(self) -> list[dict[str, Any]]:
        rows = self._conn.execute(
            "SELECT meta_json FROM jobs WHERE state=? AND meta_json IS NOT NULL", (COMPLETED,)
        ).fetchall()
        return [json.loads(r["meta_json"]) for r in rows]

    # -- disk guard ---------------------------------------------------------
    def disk_ok(self) -> bool:
        free_gb = shutil.disk_usage(self.path.parent).free / (1024 ** 3)
        return free_gb >= min_free_disk_gb()

    def free_disk_gb(self) -> float:
        return shutil.disk_usage(self.path.parent).free / (1024 ** 3)


__all__ = ["Queue", *[s.upper() for s in ()], "PENDING", "GENERATING", "ANALYZING",
           "ENCODING", "AWAITING_REVIEW", "UPLOADING", "REGISTERING", "COMPLETED",
           "FAILED", "REJECTED", "ALL_STATES", "TRANSITIONAL", "TERMINAL", "MAX_ATTEMPTS"]
