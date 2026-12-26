"""END-TO-END acceptance — Phase 4 (Leaderboards / Competitive Integrity).
SPEC §16, §21, §24.

Runs against a REAL local Postgres (the isolated ``test_db`` built from the
migrations, now incl. 0007_leaderboards.sql) and exercises the REAL ranked write
path — so the ``submit_score`` RPC actually executes, not an in-memory double.

The §21 Phase-4 acceptance narrative:

  * open a ranked session → submit a recorded input-event stream → the SERVER
    recompute + the atomic ``submit_score`` RPC persist a leaderboard entry →
    the SAME score/rank appears via the game-facing leaderboard read AND the
    public-website render (byte-identical), for two players ranked correctly;
  * ANTI-ABUSE: a tampered client score is OVERRIDDEN by the server recompute
    and flagged off the board; a duplicate submission is rejected by the
    UNIQUE(session_id) backstop; an impossible-timing stream is flagged and
    never ranks;
  * MODERATION: hiding a best submission writes a durable audit row and drops it
    to the next-best fallback; restoring re-adds it;
  * RATE LIMITING is DURABLE across Postgres connections (instances/restarts).

Every authoritative value is the REAL recompute+disposition TS
(pg_acceptance_recompute.ts), the REAL atomic RPC, and the REAL ranking+render
TS (pg_acceptance_render.ts) — only the session insert + the read-back SELECT
are mirrored in Python (like lib/economy.py). Skips (never fakes a pass) when
tsx is unavailable.
"""

from __future__ import annotations

import copy
import json
import uuid
from pathlib import Path

import pytest

from lib import economy, leaderboards
from lib.leaderboards import DuplicateSubmissionError
from lib.pg import Pg

FIXTURE = Path(__file__).resolve().parent.parent / "fixtures" / "phase4" / "parity_cases.json"


@pytest.fixture(scope="module")
def parity() -> dict:
    assert FIXTURE.is_file(), f"parity fixture missing: {FIXTURE}"
    return json.loads(FIXTURE.read_text(encoding="utf-8"))


def _case(parity: dict, name: str) -> dict:
    for c in parity["cases"]:
        if c["name"] == name:
            return c
    raise AssertionError(f"fixture case {name} missing")


@pytest.fixture()
def seeded(test_db: Pg, parity: dict) -> dict:
    """A published song + its real chart, under a fresh artist. The ``test_db`` is
    session-scoped (shared across tests), so give each test its OWN song_id +
    chart_id (the recompute ignores them, and the content_hash stays byte-valid)
    to keep the boards isolated."""
    artist = economy.create_user(test_db, is_artist=True, label="BoardArtist")
    chart = copy.deepcopy(parity["chart"])
    chart["song_id"] = str(uuid.uuid4())
    chart["chart_id"] = str(uuid.uuid4())
    song = leaderboards.seed_published_song(test_db, chart, artist["artist_id"])
    return {**artist, **song, "chart": chart}


def _play_and_submit(pg: Pg, player: dict, song: dict, events: list[dict], client_score: int) -> dict:
    """The whole client→server ranked path: open session → REAL recompute →
    atomic submit_score RPC. Returns {disp, rpc, session_id}."""
    session_id = leaderboards.open_session(pg, player["user_id"], song["song_id"], song["chart_id"], song["difficulty"])
    disp = leaderboards.recompute(song["chart"], events, client_score)
    rpc = leaderboards.submit_score(
        pg, session_id=session_id, user_id=player["user_id"], song_id=song["song_id"],
        chart_id=song["chart_id"], difficulty=song["difficulty"], disp=disp,
    )
    return {"disp": disp, "rpc": rpc, "session_id": session_id}


# --- the §21 acceptance: game ↔ website consistency ---------------------------
def test_ranked_submit_persists_and_is_consistent_in_game_and_website(test_db: Pg, seeded: dict, parity: dict):
    song = seeded
    mixed = _case(parity, "mixed_perfect_great_good_miss")     # 681111 / C
    full = _case(parity, "all_perfect_full_combo")             # 1000000 / S

    ava = economy.create_user(test_db, is_artist=False, label="Ava")
    bo = economy.create_user(test_db, is_artist=False, label="Bo")

    # Ava submits the mixed stream HONESTLY (client == server, no mismatch).
    a = _play_and_submit(test_db, ava, song, mixed["input_events"], mixed["expected"]["score"])
    assert a["disp"]["outcome"] == "accepted"
    assert a["disp"]["score"] == mixed["expected"]["score"] == 681111
    assert a["rpc"]["rank"] == 1 and a["rpc"]["personal_best"] is True

    # The submission + leaderboard entry + session flip actually persisted.
    assert leaderboards.submission_row(test_db, a["rpc"]["submission_id"]) == {"score": 681111, "grade": "C", "flagged": False}
    assert test_db.scalar(f"select status from public.gameplay_sessions where id='{a['session_id']}'") == "submitted"

    # Bo submits the flawless stream → tops the board.
    b = _play_and_submit(test_db, bo, song, full["input_events"], full["expected"]["score"])
    assert b["disp"]["score"] == 1000000
    assert b["rpc"]["rank"] == 1  # Bo's 1,000,000 is rank 1 at submit time.

    # Read the board back (the SAME query the game API + website consume) and
    # render both the game-API entries and the public website HTML.
    rows = leaderboards.board_rows(test_db, song["song_id"], song["difficulty"])
    assert [r["score"] for r in rows] == [1000000, 681111], "score-desc order"

    rendered_a = leaderboards.render("difficulty", rows, ava["user_id"])
    rendered_b = leaderboards.render("difficulty", rows, bo["user_id"])
    game = {e["user_id"]: e for e in rendered_a["entries"]}

    # Game-facing API dense ranks: Bo #1, Ava #2.
    assert game[bo["user_id"]]["rank"] == 1 and game[bo["user_id"]]["score"] == 1000000
    assert game[ava["user_id"]]["rank"] == 2 and game[ava["user_id"]]["score"] == 681111

    # THE §21 acceptance: the public website row == the game API row (same
    # score + rank), for BOTH players.
    assert rendered_b["scraped"] == {"rank": 1, "score": 1000000, "grade": "S"}
    assert rendered_a["scraped"] == {"rank": 2, "score": 681111, "grade": "C"}


# --- anti-abuse: the client score is never trusted ----------------------------
def test_tampered_client_score_is_overridden_and_flagged_off_the_board(test_db: Pg, seeded: dict, parity: dict):
    song = seeded
    mixed = _case(parity, "mixed_perfect_great_good_miss")
    mallory = economy.create_user(test_db, is_artist=False, label="Mallory")

    # Mallory CLAIMS 999,999 but the recorded stream only earns 681,111.
    res = _play_and_submit(test_db, mallory, song, mixed["input_events"], 999_999)
    assert res["disp"]["score"] == 681111, "ranked score is the SERVER recompute, not the client's claim"
    assert res["disp"]["outcome"] == "flagged"
    assert "score_mismatch" in res["disp"]["suspicious_reasons"]
    assert res["rpc"]["rank"] is None, "a flagged result never ranks"

    # Persisted with the SERVER score + flagged; absent from the board.
    assert leaderboards.submission_row(test_db, res["rpc"]["submission_id"]) == {"score": 681111, "grade": "C", "flagged": True}
    rows = leaderboards.board_rows(test_db, song["song_id"], song["difficulty"])
    assert all(r["user_id"] != mallory["user_id"] for r in rows)


def test_duplicate_submission_is_rejected_by_the_unique_backstop(test_db: Pg, seeded: dict, parity: dict):
    song = seeded
    mixed = _case(parity, "mixed_perfect_great_good_miss")
    player = economy.create_user(test_db, is_artist=False, label="Dup")

    first = _play_and_submit(test_db, player, song, mixed["input_events"], mixed["expected"]["score"])
    disp = first["disp"]
    # A direct second commit on the SAME session hits UNIQUE(session_id).
    with pytest.raises(DuplicateSubmissionError):
        leaderboards.submit_score(
            test_db, session_id=first["session_id"], user_id=player["user_id"], song_id=song["song_id"],
            chart_id=song["chart_id"], difficulty=song["difficulty"], disp=disp,
        )


def test_impossible_timing_stream_is_flagged_and_never_ranks(test_db: Pg, seeded: dict):
    song = seeded
    cheater = economy.create_user(test_db, is_artist=False, label="Cheater")
    # Two taps in the SAME lane 5 ms apart — physically impossible (superhuman).
    impossible = [{"lane": 0, "t_ms": 500}, {"lane": 0, "t_ms": 505}, {"lane": 1, "t_ms": 1000}]

    res = _play_and_submit(test_db, cheater, song, impossible, 0)
    assert res["disp"]["outcome"] == "flagged"
    assert "superhuman_tap_rate" in res["disp"]["suspicious_reasons"]
    assert res["rpc"]["rank"] is None

    rows = leaderboards.board_rows(test_db, song["song_id"], song["difficulty"])
    assert all(r["user_id"] != cheater["user_id"] for r in rows)


# --- moderation: durable audit + next-best fallback ---------------------------
def test_moderation_hide_writes_audit_and_falls_back_then_restores(test_db: Pg, seeded: dict, parity: dict):
    song = seeded
    mixed = _case(parity, "mixed_perfect_great_good_miss")
    pathological = _case(parity, "pathological_combo_runs")    # 616667 / D

    admin = economy.create_user(test_db, is_artist=False, label="Admin")
    player = economy.create_user(test_db, is_artist=False, label="TwoRuns")

    # Player has TWO legitimate runs on this chart: 616667 then 681111 (best).
    low = _play_and_submit(test_db, player, song, pathological["input_events"], pathological["expected"]["score"])
    high = _play_and_submit(test_db, player, song, mixed["input_events"], mixed["expected"]["score"])
    assert low["disp"]["score"] == 616667 and high["disp"]["score"] == 681111

    rows = leaderboards.board_rows(test_db, song["song_id"], song["difficulty"])
    assert [r["score"] for r in rows if r["user_id"] == player["user_id"]] == [681111]

    # Admin hides the best submission → NEXT-BEST FALLBACK to 616667 (not a drop),
    # and a durable moderation_actions audit row is written.
    out = leaderboards.moderate(test_db, high["rpc"]["submission_id"], True, admin["user_id"], "hide_leaderboard_entry", "cheating")
    assert out == {"exists": True}
    assert leaderboards.audit_count(test_db, high["rpc"]["submission_id"]) == 1
    rows = leaderboards.board_rows(test_db, song["song_id"], song["difficulty"])
    assert [r["score"] for r in rows if r["user_id"] == player["user_id"]] == [616667], "fell back to next-best, not dropped"

    # Restore → the best submission returns + a second audit row.
    leaderboards.moderate(test_db, high["rpc"]["submission_id"], False, admin["user_id"], "restore_leaderboard_entry")
    assert leaderboards.audit_count(test_db, high["rpc"]["submission_id"]) == 2
    rows = leaderboards.board_rows(test_db, song["song_id"], song["difficulty"])
    assert [r["score"] for r in rows if r["user_id"] == player["user_id"]] == [681111], "restored to best"


# --- rate limiting is DURABLE across connections (instances/restarts) ----------
def test_rate_limit_is_shared_and_durable_across_connections(test_db: Pg):
    key = "ranked:session:test-durable-user"
    # First two attempts allowed, third blocked (limit 2 / 60s) — on ONE conn.
    assert leaderboards.rate_limit_consume(test_db, key, 2, 60000)["allowed"] is True
    assert leaderboards.rate_limit_consume(test_db, key, 2, 60000)["allowed"] is True
    assert leaderboards.rate_limit_consume(test_db, key, 2, 60000)["allowed"] is False

    # A SEPARATE Pg handle (a different API instance / a restart) sees the SAME
    # exhausted window — the cap is shared + durable, not per-process.
    other = Pg(test_db.url)
    blocked = leaderboards.rate_limit_consume(other, key, 2, 60000)
    assert blocked["allowed"] is False and blocked["retry_after_ms"] > 0
