"""Production relational adapter over Supabase Postgres (psycopg 3).

Implements :class:`~chart_worker.pipeline.ports.PipelineRepository` with real
SQL against the schema in ``supabase/migrations`` (DATA_MODEL.md). ``psycopg`` is
imported lazily so this module loads even where the driver is absent (e.g. a
test host); the in-memory adapter in :mod:`chart_worker.pipeline.devkit` is used
for local runs and tests.

Atomicity (SPEC §19): chart writes and the publish token-spend each run inside a
single transaction. The publish spend checks the idempotency key **under a row
lock on the token account** before inserting the ledger row — the ledger's
``BEFORE INSERT`` trigger mutates the balance, so an ``ON CONFLICT DO NOTHING``
would double-decrement on a re-run; the explicit guard prevents that and makes
the spend exactly-once (SPEC §10).
"""

from __future__ import annotations

from typing import Any

from .errors import InsufficientTokensError
from .models import AssetKind, AssetRow, AttestationRow, SongRow


class PostgresPipelineRepository:
    def __init__(self, database_url: str) -> None:
        self._database_url = database_url
        self._conn: Any = None

    def _connect(self) -> Any:
        if self._conn is None or getattr(self._conn, "closed", True):
            import psycopg  # lazy runtime dependency

            self._conn = psycopg.connect(self._database_url, autocommit=False)
        return self._conn

    def close(self) -> None:
        if self._conn is not None and not getattr(self._conn, "closed", True):
            self._conn.close()
        self._conn = None

    # --- reads ---------------------------------------------------------------
    def get_song(self, song_id: str) -> SongRow | None:
        conn = self._connect()
        with conn.transaction(), conn.cursor() as cur:
            cur.execute(
                "SELECT id, artist_id, title, status, duration_ms, content_hash "
                "FROM songs WHERE id = %s",
                (song_id,),
            )
            row = cur.fetchone()
        if row is None:
            return None
        return SongRow(
            song_id=str(row[0]), artist_id=str(row[1]), title=row[2], status=row[3],
            duration_ms=row[4], content_hash=row[5],
        )

    def get_artist_user_id(self, artist_id: str) -> str | None:
        conn = self._connect()
        with conn.transaction(), conn.cursor() as cur:
            cur.execute("SELECT user_id FROM artist_profiles WHERE id = %s", (artist_id,))
            row = cur.fetchone()
        return str(row[0]) if row else None

    def get_master_asset(self, song_id: str) -> AssetRow | None:
        return self.find_asset(song_id, AssetKind.MASTER)

    def find_asset(self, song_id: str, kind: AssetKind) -> AssetRow | None:
        conn = self._connect()
        with conn.transaction(), conn.cursor() as cur:
            cur.execute(
                "SELECT id, song_id, artist_id, kind, storage_key, content_type, "
                "size_bytes, content_hash, uploaded FROM song_assets "
                "WHERE song_id = %s AND kind = %s ORDER BY created_at DESC LIMIT 1",
                (song_id, kind.value),
            )
            row = cur.fetchone()
        if row is None:
            return None
        return AssetRow(
            asset_id=str(row[0]), song_id=str(row[1]) if row[1] else None,
            artist_id=str(row[2]), kind=AssetKind(row[3]), storage_key=row[4],
            content_type=row[5], size_bytes=row[6], content_hash=row[7], uploaded=row[8],
        )

    def get_rights_attestation(self, song_id: str) -> AttestationRow | None:
        conn = self._connect()
        with conn.transaction(), conn.cursor() as cur:
            cur.execute(
                "SELECT song_id, artist_id, owns_rights, authorized_to_publish, "
                "accepts_terms, terms_version FROM song_rights_attestations "
                "WHERE song_id = %s ORDER BY created_at DESC LIMIT 1",
                (song_id,),
            )
            row = cur.fetchone()
        if row is None:
            return None
        return AttestationRow(
            song_id=str(row[0]), artist_id=str(row[1]), owns_rights=row[2],
            authorized_to_publish=row[3], accepts_terms=row[4], terms_version=row[5],
        )

    def has_open_copyright_request(self, song_id: str) -> bool:
        conn = self._connect()
        with conn.transaction(), conn.cursor() as cur:
            cur.execute(
                "SELECT EXISTS (SELECT 1 FROM copyright_requests "
                "WHERE song_id = %s AND status IN ('open','under_review'))",
                (song_id,),
            )
            row = cur.fetchone()
        return bool(row[0]) if row else False

    def find_current_chart(self, song_id: str, difficulty: str) -> dict | None:
        conn = self._connect()
        with conn.transaction(), conn.cursor() as cur:
            cur.execute(
                "SELECT id, algorithm_version, chart_version, audio_duration_ms, "
                "offset_ms, max_score, note_count, content_hash, notes "
                "FROM song_charts WHERE song_id = %s AND difficulty = %s AND is_current",
                (song_id, difficulty),
            )
            row = cur.fetchone()
        if row is None:
            return None
        return {
            "chart_id": str(row[0]), "algorithm_version": row[1], "chart_version": row[2],
            "audio_duration_ms": row[3], "offset_ms": row[4], "max_score": row[5],
            "note_count": row[6], "content_hash": row[7], "notes": row[8],
        }

    def next_chart_version(self, song_id: str, difficulty: str) -> int:
        conn = self._connect()
        with conn.transaction(), conn.cursor() as cur:
            cur.execute(
                "SELECT COALESCE(MAX(chart_version), 0) + 1 FROM chart_versions "
                "WHERE song_id = %s AND difficulty = %s",
                (song_id, difficulty),
            )
            row = cur.fetchone()
        return int(row[0]) if row else 1

    # --- writes --------------------------------------------------------------
    def upsert_asset(
        self, *, song_id: str, artist_id: str, kind: AssetKind, storage_key: str,
        content_type: str, size_bytes: int | None, content_hash: str | None,
    ) -> AssetRow:
        conn = self._connect()
        with conn.transaction(), conn.cursor() as cur:
            cur.execute(
                "INSERT INTO song_assets "
                "(song_id, artist_id, kind, storage_key, content_type, size_bytes, content_hash, uploaded) "
                "VALUES (%s, %s, %s, %s, %s, %s, %s, true) "
                "ON CONFLICT (storage_key) DO UPDATE SET "
                "song_id = EXCLUDED.song_id, artist_id = EXCLUDED.artist_id, kind = EXCLUDED.kind, "
                "content_type = EXCLUDED.content_type, size_bytes = EXCLUDED.size_bytes, "
                "content_hash = EXCLUDED.content_hash, uploaded = true "
                "RETURNING id, uploaded",
                (song_id, artist_id, kind.value, storage_key, content_type, size_bytes, content_hash),
            )
            row = cur.fetchone()
        return AssetRow(
            asset_id=str(row[0]), song_id=song_id, artist_id=artist_id, kind=kind,
            storage_key=storage_key, content_type=content_type, size_bytes=size_bytes,
            content_hash=content_hash, uploaded=True,
        )

    def set_song_metadata(
        self, song_id: str, *, duration_ms: int | None = None,
        content_hash: str | None = None, status: str | None = None,
    ) -> None:
        sets: list[str] = []
        params: list[Any] = []
        if duration_ms is not None:
            sets.append("duration_ms = %s")
            params.append(duration_ms)
        if content_hash is not None:
            sets.append("content_hash = %s")
            params.append(content_hash)
        if status is not None:
            sets.append("status = %s")
            params.append(status)
        if status == "published":
            sets.append("published_at = now()")
        if not sets:
            return
        params.append(song_id)
        conn = self._connect()
        with conn.transaction(), conn.cursor() as cur:
            cur.execute(f"UPDATE songs SET {', '.join(sets)} WHERE id = %s", params)

    def write_chart(
        self, *, chart_id: str, song_id: str, difficulty: str, chart_version: int,
        algorithm_version: str, audio_duration_ms: int, offset_ms: int, max_score: int,
        note_count: int, content_hash: str, notes: list[dict],
    ) -> str:
        from psycopg.types.json import Jsonb

        conn = self._connect()
        with conn.transaction(), conn.cursor() as cur:
            cur.execute(
                "SELECT id FROM song_charts WHERE song_id = %s AND difficulty = %s AND chart_version = %s",
                (song_id, difficulty, chart_version),
            )
            existing = cur.fetchone()
            if existing is not None:
                return str(existing[0])  # idempotent no-op

            cur.execute(
                "UPDATE song_charts SET is_current = false "
                "WHERE song_id = %s AND difficulty = %s AND is_current",
                (song_id, difficulty),
            )
            cur.execute(
                "INSERT INTO song_charts "
                "(id, song_id, difficulty, algorithm_version, chart_version, audio_duration_ms, "
                " offset_ms, lanes, max_score, note_count, content_hash, notes, is_current) "
                "VALUES (%s, %s, %s, %s, %s, %s, %s, 4, %s, %s, %s, %s, true) RETURNING id",
                (chart_id, song_id, difficulty, algorithm_version, chart_version, audio_duration_ms,
                 offset_ms, max_score, note_count, content_hash, Jsonb(notes)),
            )
            chart_id = str(cur.fetchone()[0])
            cur.execute(
                "INSERT INTO chart_versions "
                "(song_id, difficulty, chart_version, algorithm_version, content_hash) "
                "VALUES (%s, %s, %s, %s, %s) "
                "ON CONFLICT (song_id, difficulty, chart_version) DO NOTHING",
                (song_id, difficulty, chart_version, algorithm_version, content_hash),
            )
        return chart_id

    def publish_song(self, song_id: str, *, idempotency_key: str) -> bool:
        conn = self._connect()
        with conn.transaction(), conn.cursor() as cur:
            cur.execute(
                "SELECT ap.user_id FROM songs s JOIN artist_profiles ap ON ap.id = s.artist_id "
                "WHERE s.id = %s",
                (song_id,),
            )
            row = cur.fetchone()
            if row is None:
                raise InsufficientTokensError(f"song {song_id} or its artist not found")
            user_id = str(row[0])

            # Lock the token account so the idempotency check + ledger insert are
            # serialized against concurrent publishes for the same user.
            cur.execute(
                "SELECT free_balance, purchased_balance FROM token_accounts "
                "WHERE user_id = %s AND kind = 'upload' FOR UPDATE",
                (user_id,),
            )
            account = cur.fetchone()

            cur.execute(
                "SELECT 1 FROM token_transactions WHERE idempotency_key = %s", (idempotency_key,)
            )
            already_spent = cur.fetchone() is not None

            spent = False
            if not already_spent:
                if account is None:
                    raise InsufficientTokensError()
                free_balance, purchased_balance = int(account[0]), int(account[1])
                if free_balance > 0:
                    source = "free"
                elif purchased_balance > 0:
                    source = "purchased"
                else:
                    raise InsufficientTokensError()
                cur.execute(
                    "INSERT INTO token_transactions "
                    "(user_id, kind, source, reason, delta, balance_after, idempotency_key, reference_id) "
                    "VALUES (%s, 'upload', %s, 'publish_consume', -1, 0, %s, %s)",
                    (user_id, source, idempotency_key, song_id),
                )
                spent = True

            cur.execute(
                "UPDATE songs SET status = 'published', published_at = now() WHERE id = %s",
                (song_id,),
            )
        return spent


__all__ = ["PostgresPipelineRepository"]
