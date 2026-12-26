"""Database schema + DB-level invariant tests (SPEC §19, §23).

Runs against a fresh, isolated test database built by the `test_db` fixture from
the dev auth shim + the canonical migrations. Covers the guarantees SPEC §23
requires to live in the DB (not the app): case-insensitive username uniqueness,
non-negative balances, token idempotency/append-only, duplicate-purchase
prevention, durable unlocks, and the "exactly one current chart" rule. These
run today on a local Postgres and also prove the local setup path works.
"""

from __future__ import annotations

import uuid

import pytest

from lib.pg import Pg, PgError


def _new_user(pg: Pg, username: str) -> str:
    uid = str(uuid.uuid4())
    pg.execute(f"insert into auth.users (id, email) values ('{uid}', '{uid}@test.local')")
    pg.execute(
        "insert into public.profiles (id, username, username_display) "
        f"values ('{uid}', '{username}', '{username}')"
    )
    return uid


# --- structure ---------------------------------------------------------------
def test_all_core_tables_exist(test_db: Pg):
    expected = {
        "profiles", "artist_profiles", "songs", "song_assets", "song_charts",
        "chart_versions", "song_rights_attestations", "processing_jobs",
        "processing_job_history", "upload_batches", "campaigns", "token_accounts",
        "token_transactions", "purchase_transactions", "player_song_unlocks",
        "gameplay_sessions", "score_submissions", "leaderboard_entries",
    }
    rows = test_db.query(
        "select table_name from information_schema.tables where table_schema='public'"
    )
    present = {r[0] for r in rows}
    assert expected <= present, f"missing tables: {expected - present}"


def test_seed_catalog_present(test_db: Pg):
    # 0003_seed.sql reference data.
    assert test_db.scalar_int("select count(*) from public.free_grant_definitions") >= 2
    assert test_db.scalar_int("select count(*) from public.token_products") >= 3
    assert test_db.scalar_int("select count(*) from public.achievements") >= 6
    assert test_db.scalar(
        "select amount::text from public.free_grant_definitions where kind='upload'"
    ) == "10"
    assert test_db.scalar(
        "select amount::text from public.free_grant_definitions where kind='unlock'"
    ) == "100"


# --- the canonical invariant suite (0004_verify.sql) -------------------------
def test_db_invariant_checks_pass(test_db: Pg):
    """Runs the GUC-gated 0004_verify.sql; a non-zero exit (RAISE) would fail."""
    from pathlib import Path

    verify = Path(__file__).resolve().parent.parent / "supabase" / "migrations" / "0004_verify.sql"
    assert verify.is_file()
    # If any CHECK fails the DO block RAISEs -> psql exits non-zero -> PgError.
    test_db.execute_file(str(verify), set_vars={"songmoney.run_tests": "on"})


# --- focused per-invariant tests --------------------------------------------
def test_username_case_insensitive_unique(test_db: Pg):
    _new_user(test_db, "CaseUser")
    with pytest.raises(PgError):
        _new_user(test_db, "caseuser")  # citext unique must reject the case variant


def test_signup_grant_credits_balance_via_trigger(test_db: Pg):
    uid = _new_user(test_db, "granter")
    test_db.execute(
        "insert into public.token_transactions "
        "(user_id, kind, source, reason, delta, balance_after, idempotency_key) "
        f"values ('{uid}','unlock','free','signup_grant',100,0,'signup_grant:unlock:{uid}')"
    )
    bal = test_db.scalar_int(
        f"select free_balance from public.token_accounts where user_id='{uid}' and kind='unlock'"
    )
    assert bal == 100  # balance_after derived by the trigger, bucket credited


def test_token_idempotency_key_is_exactly_once(test_db: Pg):
    uid = _new_user(test_db, "idemp")
    key = f"signup_grant:unlock:{uid}"
    test_db.execute(
        "insert into public.token_transactions "
        "(user_id, kind, source, reason, delta, balance_after, idempotency_key) "
        f"values ('{uid}','unlock','free','signup_grant',100,0,'{key}')"
    )
    with pytest.raises(PgError):
        test_db.execute(
            "insert into public.token_transactions "
            "(user_id, kind, source, reason, delta, balance_after, idempotency_key) "
            f"values ('{uid}','unlock','free','signup_grant',100,0,'{key}')"
        )


def test_negative_balance_rejected(test_db: Pg):
    uid = _new_user(test_db, "overspend")
    test_db.execute(
        "insert into public.token_transactions "
        "(user_id, kind, source, reason, delta, balance_after, idempotency_key) "
        f"values ('{uid}','unlock','free','signup_grant',5,0,'g:{uid}')"
    )
    with pytest.raises(PgError):
        test_db.execute(
            "insert into public.token_transactions "
            "(user_id, kind, source, reason, delta, balance_after, idempotency_key) "
            f"values ('{uid}','unlock','free','unlock_consume',-10,0,'spend:{uid}')"
        )
    # Balance unchanged after the rejected overspend.
    assert test_db.scalar_int(
        f"select free_balance from public.token_accounts where user_id='{uid}' and kind='unlock'"
    ) == 5


def test_token_ledger_is_append_only(test_db: Pg):
    uid = _new_user(test_db, "immutable")
    test_db.execute(
        "insert into public.token_transactions "
        "(user_id, kind, source, reason, delta, balance_after, idempotency_key) "
        f"values ('{uid}','unlock','free','signup_grant',5,0,'imm:{uid}')"
    )
    with pytest.raises(PgError):
        test_db.execute(f"update public.token_transactions set delta=0 where user_id='{uid}'")
    with pytest.raises(PgError):
        test_db.execute(f"delete from public.token_transactions where user_id='{uid}'")


def test_exactly_one_current_chart_per_song_difficulty(test_db: Pg):
    uid = _new_user(test_db, "charter")
    artist = test_db.scalar(
        "insert into public.artist_profiles (user_id, display_name) "
        f"values ('{uid}','Charter') returning id"
    )
    song = test_db.scalar(
        "insert into public.songs (artist_id, title, status) "
        f"values ('{artist}','Song','processing') returning id"
    )
    h = "a" * 64

    def insert_chart(version: int, is_current: bool) -> None:
        test_db.execute(
            "insert into public.song_charts "
            "(song_id, difficulty, algorithm_version, chart_version, audio_duration_ms, "
            " offset_ms, lanes, max_score, note_count, content_hash, notes, is_current) "
            f"values ('{song}','easy','1.0.0',{version},6000,0,4,1000000,0,'{h}','[]'::jsonb,{str(is_current).lower()})"
        )

    insert_chart(1, True)
    # A second *current* easy chart must violate the partial unique index.
    with pytest.raises(PgError):
        insert_chart(2, True)
    # But a non-current historical version is allowed.
    insert_chart(2, False)
    assert test_db.scalar_int(
        f"select count(*) from public.song_charts where song_id='{song}' and difficulty='easy'"
    ) == 2
    assert test_db.scalar_int(
        f"select count(*) from public.song_charts where song_id='{song}' and difficulty='easy' and is_current"
    ) == 1


def test_duplicate_unlock_rejected(test_db: Pg):
    uid = _new_user(test_db, "unlocker")
    artist_uid = _new_user(test_db, "unlockartist")
    artist = test_db.scalar(
        "insert into public.artist_profiles (user_id, display_name) "
        f"values ('{artist_uid}','A') returning id"
    )
    song = test_db.scalar(
        "insert into public.songs (artist_id, title, status) "
        f"values ('{artist}','S','published') returning id"
    )
    test_db.execute(
        f"insert into public.player_song_unlocks (user_id, song_id, source) values ('{uid}','{song}','token')"
    )
    with pytest.raises(PgError):
        test_db.execute(
            f"insert into public.player_song_unlocks (user_id, song_id, source) values ('{uid}','{song}','token')"
        )
