#!/usr/bin/env python3
"""Seed additional PUBLISHED catalog songs via the REAL Phase-1 pipeline (devx).

SPEC §8 (discovery) wants a catalog with several rows across difficulties and
genres. This seeder synthesizes original masters with ffmpeg, stages them exactly
as the upload flow does, and runs the REAL chart-worker to ``published`` — so the
dev database ends up with genuine, worker-generated songs (3 valid charts each),
never hand-authored or mocked data (SPEC §24).

Used two ways:

* As a library from the Phase-3 e2e / other tests: ``seed_catalog(pg, storage)``.
* As a dev CLI to populate your LOCAL dev database (run AFTER ``scripts/dev-up.sh``
  + ``scripts/seed.sh``)::

      REPO_ROOT="$PWD" tests/.venv/bin/python tests/fixtures/catalog_songs.py

  It seeds into ``DATABASE_URL`` with the configured R2 adapter, idempotently
  (a song whose title already exists for the fixtures artist is skipped).

The same three songs are mirrored, as static worker-generated chart fixtures for
the Godot client, under ``apps/game/assets/fixtures/catalog/`` (see that folder's
``generate_catalog.py`` / ``README.md``).
"""

from __future__ import annotations

import os
import sys
import tempfile
import uuid
from dataclasses import dataclass
from pathlib import Path

TESTS_DIR = Path(__file__).resolve().parents[1]
if str(TESTS_DIR) not in sys.path:
    sys.path.insert(0, str(TESTS_DIR))

from fixtures.generate_fixture import generate  # noqa: E402
from lib import economy  # noqa: E402
from lib.pg import Pg  # noqa: E402

# A stable fixtures artist so re-running the seeder is idempotent.
FIXTURES_USER_ID = "3f0c1d2e-aaaa-4aaa-8aaa-c0a7a1090001"
FIXTURES_ARTIST_ID = "3f0c1d2e-bbbb-4bbb-8bbb-c0a7a1090001"
FIXTURES_ARTIST_NAME = "song.money Fixtures"


@dataclass(frozen=True)
class SongSpec:
    title: str
    genre: str
    visualizer_mode: str
    bpm: int
    tone_hz: int
    duration_s: float


# Three songs across genres / visualizers / tempos (SPEC §8). Short, original
# synthesized masters keep the worker run fast while still yielding a genuine
# easy<=medium<=hard difficulty progression.
CATALOG_SPECS: tuple[SongSpec, ...] = (
    SongSpec("Neon Circuit", "synthwave", "bars", bpm=128, tone_hz=110, duration_s=8.0),
    SongSpec("Velvet Lull", "lofi", "waveform", bpm=84, tone_hz=98, duration_s=7.0),
    SongSpec("Prism Drive", "house", "radial", bpm=124, tone_hz=147, duration_s=9.0),
)


def _master_bytes(spec: SongSpec) -> bytes:
    with tempfile.TemporaryDirectory() as d:
        out = Path(d) / "master.wav"
        generate(out, duration_s=spec.duration_s, bpm=spec.bpm, tone_hz=spec.tone_hz)
        return out.read_bytes()


def ensure_fixtures_artist(pg: Pg) -> dict:
    """Create the stable fixtures artist + its upload signup grant (idempotent)."""
    uname = "fixtures_artist"
    pg.execute(
        f"insert into auth.users (id, email) values ('{FIXTURES_USER_ID}','fixtures@songmoney.local') "
        "on conflict (id) do nothing"
    )
    pg.execute(
        "insert into public.profiles (id, username, username_display, is_artist) "
        f"values ('{FIXTURES_USER_ID}','{uname}','{uname}', true) on conflict (id) do nothing"
    )
    pg.execute(
        "insert into public.artist_profiles (id, user_id, display_name) "
        f"values ('{FIXTURES_ARTIST_ID}','{FIXTURES_USER_ID}','{FIXTURES_ARTIST_NAME}') "
        "on conflict (user_id) do nothing"
    )
    economy.signup_grant(pg, FIXTURES_USER_ID)
    return {"user_id": FIXTURES_USER_ID, "artist_id": FIXTURES_ARTIST_ID}


def _already_published(pg: Pg, artist_id: str, title: str) -> str | None:
    safe = title.replace("'", "''")
    return pg.scalar(
        "select id from public.songs where artist_id="
        f"'{artist_id}' and title='{safe}' and status='published'"
    )


def seed_catalog(pg: Pg, storage, *, specs: tuple[SongSpec, ...] = CATALOG_SPECS) -> list[dict]:
    """Publish each spec through the real pipeline; return seeded song summaries.

    Idempotent: a spec whose title is already published for the fixtures artist is
    left untouched. Raises if a staged song fails to reach ``published``."""
    artist = ensure_fixtures_artist(pg)
    seeded: list[dict] = []
    for spec in specs:
        existing = _already_published(pg, artist["artist_id"], spec.title)
        if existing:
            seeded.append({"song_id": existing, "title": spec.title, "status": "published", "reused": True})
            continue
        staged = economy.stage_song(
            pg, storage, _master_bytes(spec),
            artist_id=artist["artist_id"], title=spec.title,
            genre=spec.genre, visualizer_mode=spec.visualizer_mode,
        )
        final = economy.run_worker_until_terminal(pg, staged["job_id"])
        if final != "published":
            detail = pg.scalar(
                "select coalesce(failure_reason, error_message, 'n/a') "
                f"from public.processing_jobs where id='{staged['job_id']}'"
            )
            raise RuntimeError(f"seed failed for {spec.title!r}: ended {final!r} ({detail})")
        charts = pg.scalar_int(
            f"select count(*) from public.song_charts where song_id='{staged['song_id']}' and is_current"
        )
        seeded.append(
            {
                "song_id": staged["song_id"],
                "title": spec.title,
                "genre": spec.genre,
                "status": "published",
                "charts": charts,
                "reused": False,
            }
        )
    return seeded


def _main() -> int:
    # Load dev env the same way the test suite does, then seed DATABASE_URL.
    for rel in ("infrastructure/env.local.example", "infrastructure/.env.local", ".env"):
        p = TESTS_DIR.parent / rel
        if not p.is_file():
            continue
        for raw in p.read_text(encoding="utf-8").splitlines():
            line = raw.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, _, v = line.partition("=")
            if rel == ".env" or rel.endswith(".env.local"):
                os.environ[k.strip()] = v.strip()
            else:
                os.environ.setdefault(k.strip(), v.strip())
    os.environ.setdefault("REPO_ROOT", str(TESTS_DIR.parent))

    # The worker subprocess runs with cwd=services/chart-worker, so a relative
    # R2_LOCAL_DIR would resolve to a DIFFERENT directory than this seeder's
    # storage client. Pin it to an absolute path so both sides agree.
    if os.environ.get("R2_MODE", "local-fs") == "local-fs":
        local_dir = Path(os.environ.get("R2_LOCAL_DIR", ".localdev/r2"))
        if not local_dir.is_absolute():
            local_dir = TESTS_DIR.parent / local_dir
        os.environ["R2_LOCAL_DIR"] = str(local_dir)

    from lib.storage import get_storage_client

    db_url = os.environ.get("DATABASE_URL", "postgresql://localhost:5432/songmoney_rhythm_dev")
    pg = Pg(db_url)
    if not pg.can_connect():
        print(f"ERROR: cannot reach {db_url} — run scripts/dev-up.sh first", file=sys.stderr)
        return 1
    storage = get_storage_client()
    storage.ensure_bucket()

    print(f"seeding {len(CATALOG_SPECS)} catalog songs into {db_url} via the real pipeline...")
    for row in seed_catalog(pg, storage):
        flag = "reused" if row.get("reused") else f"published ({row.get('charts')} charts)"
        print(f"  {row['title']:14s} [{row.get('genre','?'):9s}] {flag}  id={row['song_id']}")
    total = pg.scalar_int("select count(*) from public.songs where status='published'")
    print(f"done — {total} published songs now visible in the dev catalog.")
    return 0


if __name__ == "__main__":
    raise SystemExit(_main())
