"""Shared pytest fixtures for the song.money Rhythm integration tests (devx).

Provides environment loading (so `pytest` works whether or not it was launched
via scripts/e2e.sh), an isolated ephemeral TEST database built from the dev auth
shim + the canonical migrations, and a storage client over the configured R2
dev adapter. Tests that need a component that is not reachable/implemented SKIP
with a precise reason (SPEC §24) rather than fail or fake a pass.
"""

from __future__ import annotations

import os
import shutil
import sys
from pathlib import Path

import pytest

TESTS_DIR = Path(__file__).resolve().parent
REPO_ROOT = TESTS_DIR.parent
sys.path.insert(0, str(TESTS_DIR))  # make `lib`, `fixtures` importable

from lib.pg import Pg, PgError  # noqa: E402


# --- environment -------------------------------------------------------------
def _parse_env_file(path: Path) -> dict[str, str]:
    out: dict[str, str] = {}
    if not path.is_file():
        return out
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, _, value = line.partition("=")
        key = key.strip()
        value = value.strip()
        if key:
            out[key] = value
    return out


def _load_env() -> None:
    """Load env files WITHOUT overriding values already set in the process."""
    os.environ.setdefault("REPO_ROOT", str(REPO_ROOT))
    for rel in ("infrastructure/env.local.example", "infrastructure/.env.local", ".env"):
        for key, value in _parse_env_file(REPO_ROOT / rel).items():
            # earlier files set defaults; later files + real env win.
            if rel == ".env" or rel.endswith(".env.local"):
                os.environ[key] = value
            else:
                os.environ.setdefault(key, value)


_load_env()


def pytest_configure(config: pytest.Config) -> None:
    config.addinivalue_line("markers", "requires_pg: needs a reachable Postgres")
    config.addinivalue_line("markers", "e2e: full upload->charts acceptance path")


# --- paths -------------------------------------------------------------------
DEV_AUTH_SHIM = REPO_ROOT / "infrastructure" / "supabase" / "00_dev_auth_shim.sql"
MIGRATIONS = [
    REPO_ROOT / "supabase" / "migrations" / "0001_init.sql",
    REPO_ROOT / "supabase" / "migrations" / "0002_rls.sql",
    REPO_ROOT / "supabase" / "migrations" / "0003_seed.sql",
    REPO_ROOT / "supabase" / "migrations" / "0005_auth_moderation.sql",
    REPO_ROOT / "supabase" / "migrations" / "0006_economy_rpcs.sql",
    REPO_ROOT / "supabase" / "migrations" / "0007_leaderboards.sql",
    REPO_ROOT / "supabase" / "migrations" / "0008_progression_challenges.sql",
    REPO_ROOT / "supabase" / "migrations" / "0009_campaigns_analytics.sql",
    REPO_ROOT / "supabase" / "migrations" / "0010_account_privacy.sql",
]
VERIFY_SQL = REPO_ROOT / "supabase" / "migrations" / "0004_verify.sql"


def _db_name(url: str) -> str:
    return url.split("?", 1)[0].rstrip("/").rsplit("/", 1)[-1]


def _drop_db(maintenance_pg: Pg, name: str) -> None:
    """Robustly drop the ephemeral test DB, tolerant of lingering connections.

    Back-to-back suite runs (phase4/5/6/7 e2e) can leave a short-lived psql
    connection racing a drop. We prefer Postgres 13+ ``DROP DATABASE ... WITH
    (FORCE)`` which terminates leftover backends atomically; if that is not
    available we fall back to an explicit terminate-then-drop. Either path is
    idempotent and never raises (teardown must not fail the session).
    """
    try:
        maintenance_pg.execute(f'drop database if exists "{name}" with (force)')
        return
    except PgError:
        pass
    try:
        maintenance_pg.execute(
            f"select pg_terminate_backend(pid) from pg_stat_activity "
            f"where datname = '{name}' and pid <> pg_backend_pid()"
        )
        maintenance_pg.execute(f'drop database if exists "{name}"')
    except PgError:
        pass


# --- fixtures ----------------------------------------------------------------
@pytest.fixture(scope="session")
def maintenance_pg() -> Pg:
    if not shutil.which("psql"):
        pytest.skip("psql not on PATH — cannot run DB integration tests")
    url = os.environ.get("MAINTENANCE_DATABASE_URL", "postgresql://localhost:5432/postgres")
    pg = Pg(url)
    if not pg.can_connect():
        pytest.skip(
            f"Postgres not reachable at {url} — run scripts/setup.sh "
            "(or start Postgres) to enable DB integration tests"
        )
    return pg


@pytest.fixture(scope="session")
def test_db(maintenance_pg: Pg) -> Pg:
    """A fresh, isolated test database built from shim + migrations; dropped after."""
    test_url = os.environ.get(
        "TEST_DATABASE_URL", "postgresql://localhost:5432/songmoney_rhythm_test"
    )
    name = _db_name(test_url)
    assert name and name not in ("postgres", ""), f"refusing to use {name!r} as the test DB"

    # Drop + recreate for a clean slate (force-drop any lingering connection from
    # a prior back-to-back run before creating).
    _drop_db(maintenance_pg, name)
    maintenance_pg.execute(f'create database "{name}"')

    pg = Pg(test_url)
    assert DEV_AUTH_SHIM.is_file(), f"dev auth shim missing: {DEV_AUTH_SHIM}"
    pg.execute_file(str(DEV_AUTH_SHIM))
    for m in MIGRATIONS:
        assert m.is_file(), f"migration missing: {m}"
        pg.execute_file(str(m))

    yield pg

    # Teardown: force-drop the ephemeral DB (never raises).
    _drop_db(maintenance_pg, name)


@pytest.fixture(scope="session")
def storage(tmp_path_factory: pytest.TempPathFactory):
    from lib.storage import get_storage_client

    # For the filesystem adapter, write under a pytest temp dir so tests never
    # pollute the repo (scripts/dev runtime still use R2_LOCAL_DIR as configured).
    if os.environ.get("R2_MODE", "local-fs") == "local-fs":
        os.environ["R2_LOCAL_DIR"] = str(tmp_path_factory.mktemp("r2"))
    client = get_storage_client()
    client.ensure_bucket()
    return client
