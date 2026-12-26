"""END-TO-END acceptance — Phase 5 (Progression / Achievements / Challenges).
SPEC §9, §16, §21, §24.

Runs against a REAL local Postgres (the isolated ``test_db`` built from the
migration chain, here with ``0008_progression_challenges.sql`` applied) and
exercises the REAL server-authoritative award path — so the ``award_progression``
RPC actually executes and the award math is the production TypeScript, not an
in-memory double.

The §21 Phase-5 acceptance narrative:

  * an ACCEPTED ranked submission (the REAL recompute + ``submit_score`` RPC)
    awards XP + stars SERVER-SIDE, and a GET /progression read reflects the new
    xp / level / rank / stars (SPEC §9/§16);
  * crossing a level threshold moves the RANK TIER (rookie → pulse);
  * a full-combo / perfect / S-grade first clear UNLOCKS the milestone
    achievements, whose reward XP folds into the same grant;
  * a daily/weekly CHALLENGE PROGRESSES from the accepted play (and completes on
    the target-crossing transition);
  * RE-FIRING the same submission does NOT double-award (idempotent ledger);
  * progression CANNOT be set by the client — the award RPC is service-role only
    and the progression tables reject non-service writes (no write endpoint).

Only the thin DB-access glue (context resolution, the RPC call, the read-back
SELECTs) is mirrored in Python, exactly like ``lib/economy.py`` /
``lib/leaderboards.py``; every XP / level / rank / star / achievement / challenge
DECISION runs the production TypeScript via the ``pg_acceptance_award.ts`` runner.
Skips (never fakes a pass) when tsx is unavailable.
"""

from __future__ import annotations

import copy
import uuid
from pathlib import Path

import pytest

from lib import economy, leaderboards, progression
from lib.pg import Pg

FIXTURE = Path(__file__).resolve().parent.parent / "fixtures" / "phase4" / "parity_cases.json"

# A FIXED server-time evaluation instant whose deterministic rotation selects a
# `play_songs` challenge for BOTH the daily and the weekly window (verified from
# challenges/rotation.ts), so one accepted play provably advances a challenge
# regardless of which pool entry a random date would pick.
AWARD_NOW = "2026-06-11T12:00:00.000Z"


@pytest.fixture(scope="module")
def parity() -> dict:
    import json

    assert FIXTURE.is_file(), f"parity fixture missing: {FIXTURE}"
    return json.loads(FIXTURE.read_text(encoding="utf-8"))


def _case(parity: dict, name: str) -> dict:
    for c in parity["cases"]:
        if c["name"] == name:
            return c
    raise AssertionError(f"fixture case {name} missing")


@pytest.fixture(scope="module")
def prog_db(test_db: Pg) -> Pg:
    """The session ``test_db`` with the Phase-5 migration applied (idempotent)."""
    progression.apply_progression_migration(test_db)
    assert progression.has_progression_schema(test_db), "0008 did not create the progression schema"
    return test_db


@pytest.fixture()
def seeded(prog_db: Pg, parity: dict) -> dict:
    """A published song (its real chart) under a fresh artist, plus a fresh
    player. Each test gets its OWN song_id/chart_id + user so the shared
    session DB stays isolated."""
    artist = economy.create_user(prog_db, is_artist=True, label="ProgArtist")
    player = economy.create_user(prog_db, is_artist=False, label="Player")
    chart = copy.deepcopy(parity["chart"])
    chart["song_id"] = str(uuid.uuid4())
    chart["chart_id"] = str(uuid.uuid4())
    song = leaderboards.seed_published_song(prog_db, chart, artist["artist_id"])
    return {"artist": artist, "player": player, "song": {**song, "chart": chart}}


def _submit_accepted(pg: Pg, player: dict, song: dict, case: dict) -> dict:
    """The REAL ranked path: open session → REAL recompute/disposition → atomic
    submit_score RPC. Returns {disp, rpc, event} for an ACCEPTED submission."""
    session_id = leaderboards.open_session(
        pg, player["user_id"], song["song_id"], song["chart_id"], song["difficulty"]
    )
    disp = leaderboards.recompute(song["chart"], case["input_events"], case["expected"]["score"])
    assert disp["outcome"] == "accepted", "fixture case must be an accepted submission"
    rpc = leaderboards.submit_score(
        pg, session_id=session_id, user_id=player["user_id"], song_id=song["song_id"],
        chart_id=song["chart_id"], difficulty=song["difficulty"], disp=disp,
    )
    event = progression.award_event_from_submission(
        submission_id=rpc["submission_id"], user_id=player["user_id"], song=song,
        artist_id="",  # not needed by the award math; filled below from artist
        disp=disp, personal_best=rpc["personal_best"], created_at=AWARD_NOW,
    )
    return {"disp": disp, "rpc": rpc, "event": event, "session_id": session_id}


def _award(pg: Pg, event: dict, **kw) -> dict:
    """Resolve the award CONTEXT from real Postgres, run the REAL award math, and
    persist it via the REAL award_progression RPC. Returns {rpc_args, result, rpc}."""
    ctx = progression.load_award_context(pg, event)
    out = progression.run_award(event, AWARD_NOW, ctx, **kw)
    rpc = progression.award_progression(pg, out["rpc_args"])
    return {"rpc_args": out["rpc_args"], "result": out["result"], "rpc": rpc, "context": ctx}


# --- §21 acceptance: an accepted submission awards XP/stars; GET reflects it ---
def test_accepted_submission_awards_xp_and_stars_and_get_reflects(prog_db: Pg, seeded: dict):
    player, song, artist = seeded["player"], seeded["song"], seeded["artist"]
    s = _submit_accepted(prog_db, player, song, _case_all_perfect(prog_db))
    s["event"]["artist_id"] = artist["artist_id"]

    awarded = _award(prog_db, s["event"])
    res, args = awarded["result"], awarded["rpc_args"]

    # Server-authoritative award: a first-clear flawless play earns FULL XP + stars.
    assert awarded["context"]["first_clear"] is True
    assert res["xp_breakdown"]["multiplier"] == "full"
    assert res["xp_breakdown"]["first_clear_bonus"] == 150
    assert res["xp_awarded"] > 0
    assert res["stars_delta"] == 3 and res["chart_stars"] == 3  # perfect/S ⇒ 3 stars

    # GET /progression (mirrored read) reflects the NEW xp / level / rank / stars.
    got = progression.read_progression(prog_db, player["user_id"])
    assert got is not None, "progression row created by the award"
    assert got["xp"] == args["p_new_xp"] == res["state"]["xp"]
    assert got["level"] == args["p_new_level"] == res["new_level"]
    assert got["rank"] == args["p_new_rank"] == res["new_rank"]
    assert got["stars"] == args["p_new_total_stars"] == 3
    assert got["totals"]["ranked_submissions"] == 1
    assert got["totals"]["full_combos"] == 1 and got["totals"]["perfect_plays"] == 1

    # Per-chart star record persisted (best rating).
    assert progression.chart_stars(prog_db, player["user_id"], song["song_id"], song["difficulty"]) == 3
    # Exactly-once ledger row.
    assert progression.award_ledger_count(prog_db, s["rpc"]["submission_id"]) == 1


# --- SEAM 1: the award is reached THROUGH the real submitScore path -----------
def test_accepted_submit_path_awards_and_get_reflects(prog_db: Pg, seeded: dict):
    """The REAL submitScore (recompute → commit → wired award hook) returns a
    `progression_award` for an ACCEPTED submission, and GET /progression reflects
    the new xp/level/rank/stars — i.e. the award is reachable through the real
    submit path, not only by calling awardForAcceptedSubmission directly."""
    player, song, artist = seeded["player"], seeded["song"], seeded["artist"]
    case = _case_all_perfect(prog_db)
    s = _submit_accepted(prog_db, player, song, case)
    s["event"]["artist_id"] = artist["artist_id"]
    disp = s["disp"]

    ctx = progression.load_award_context(prog_db, s["event"])
    client_reported = {
        "score": int(disp["score"]),
        "accuracy": float(disp["accuracy_pct"]) / 100.0,
        "max_combo": int(disp["max_combo"]),
        "grade": disp["grade"],
        "full_combo": bool(disp["full_combo"]),
        "perfect_play": bool(disp["perfect_play"]),
    }
    session = {
        "id": s["session_id"], "user_id": player["user_id"], "song_id": song["song_id"],
        "chart_id": song["chart_id"], "difficulty": song["difficulty"], "status": "open",
    }
    out = progression.run_submit_and_award(
        session=session, chart=song["chart"], committed=s["rpc"], artist_id=artist["artist_id"],
        input_events=case["input_events"], client_reported=client_reported, now=AWARD_NOW, context=ctx,
    )

    # SEAM 1: the submission result carries the SERVER-decided award for an accepted play.
    sub_res = out["submission_result"]
    assert sub_res["outcome"] == "accepted"
    assert sub_res["progression_award"] is not None, "accepted submit returns a progression_award"
    assert sub_res["progression_award"]["xp_awarded"] == out["result"]["xp_awarded"]
    assert sub_res["progression_award"]["xp_awarded"] > 0

    # Persist the award the submit path produced (the REAL award_progression RPC).
    progression.award_progression(prog_db, out["rpc_args"])

    # GET /progression reflects the new xp / level / rank / stars (server-authoritative).
    got = progression.read_progression(prog_db, player["user_id"])
    assert got is not None
    assert got["xp"] == out["rpc_args"]["p_new_xp"] == out["result"]["state"]["xp"]
    assert got["level"] == out["result"]["new_level"]
    assert got["rank"] == out["result"]["new_rank"]
    assert got["stars"] == out["rpc_args"]["p_new_total_stars"]
    assert got["totals"]["ranked_submissions"] == 1


# --- SEAM 2: a completed daily challenge's reward_xp is granted once per period -
def test_completed_challenge_reward_is_granted_once_across_replays(prog_db: Pg, seeded: dict):
    """Replaying a COMPLETED daily challenge (a new submission_id each time, so the
    award ledger does not stop it) must NOT re-grant its reward_xp. The award reads
    the player's real per-period `challenge_progress` (anti-farm, SPEC §9); the
    unit test `progression/store.test.ts` is the revert-to-fail proof that
    `loadChallengeState` performs that read in production. Here we drive the real
    award engine with the PERSISTED completed state to prove the money invariant:
    the completion transition grants reward_xp ONCE, a replay grants ZERO."""
    player, song, artist = seeded["player"], seeded["song"], seeded["artist"]

    # First play that COMPLETES the daily `play_songs` challenge (target 3): seed
    # progress at 2 so this crossing completes it and grants reward_xp once.
    s1 = _submit_accepted(prog_db, player, song, _case_all_perfect(prog_db))
    s1["event"]["artist_id"] = artist["artist_id"]
    a1 = _award(prog_db, s1["event"], challenge_progress={"daily": {"progress": 2, "completed": False}})
    daily1 = {a["period"]: a for a in a1["result"]["challenges_advanced"]}.get("daily")
    assert daily1 is not None and daily1["completed"] is True
    reward = daily1["reward_xp"]
    assert reward > 0
    assert a1["result"]["xp_breakdown"]["challenge_bonus"] >= reward

    # The daily challenge_progress is now persisted completed=true in the DB — the
    # exact state production's loadChallengeState reads on the next submission.
    cp = progression.challenge_progress(prog_db, player["user_id"])
    assert any(v["completed"] and v["progress"] >= 3 for v in cp.values()), "daily completion persisted"

    # A REPLAY, with the award engine fed that PERSISTED completed daily state.
    s2 = _submit_accepted(prog_db, player, song, _case_all_perfect(prog_db))
    s2["event"]["artist_id"] = artist["artist_id"]
    ctx2 = progression.load_award_context(prog_db, s2["event"])
    out2 = progression.run_award(
        s2["event"], AWARD_NOW, ctx2,
        challenge_progress={"daily": {"progress": 3, "completed": True}},
    )
    advanced2 = {a["period"]: a for a in out2["result"]["challenges_advanced"]}
    if "daily" in advanced2:
        assert advanced2["daily"]["completed"] is False, "an already-completed daily does not re-complete"
        assert advanced2["daily"]["reward_xp"] == 0
    assert out2["result"]["xp_breakdown"]["challenge_bonus"] == 0, "completed daily grants reward_xp only once per period"


# --- a full-combo / perfect / S first clear unlocks the milestone achievements -
def test_first_clear_unlocks_full_combo_and_other_milestones(prog_db: Pg, seeded: dict):
    player, song, artist = seeded["player"], seeded["song"], seeded["artist"]
    s = _submit_accepted(prog_db, player, song, _case_all_perfect(prog_db))
    s["event"]["artist_id"] = artist["artist_id"]

    awarded = _award(prog_db, s["event"])
    res = awarded["result"]

    unlocked = {a["code"] for a in res["achievements_unlocked"]}
    assert "first_full_combo" in unlocked, "a full combo unlocks the full-combo achievement"
    assert {"first_play", "first_perfect", "first_s_grade"} <= unlocked

    # Persisted to player_achievements, and the reward XP folded into the grant.
    held = progression.unlocked_codes(prog_db, player["user_id"])
    assert {"first_play", "first_full_combo", "first_perfect", "first_s_grade"} <= held
    assert res["xp_breakdown"]["achievement_bonus"] > 0


# --- a daily/weekly challenge progresses from the accepted play ---------------
def test_accepted_play_progresses_a_challenge(prog_db: Pg, seeded: dict):
    player, song, artist = seeded["player"], seeded["song"], seeded["artist"]
    s = _submit_accepted(prog_db, player, song, _case_all_perfect(prog_db))
    s["event"]["artist_id"] = artist["artist_id"]

    awarded = _award(prog_db, s["event"])
    advanced = awarded["result"]["challenges_advanced"]
    assert advanced, "at least one challenge advanced from the accepted play"
    assert all(a["progress"] >= 1 for a in advanced)

    # Persisted to challenge_progress with progress >= 1.
    cp = progression.challenge_progress(prog_db, player["user_id"])
    assert cp, "challenge_progress rows persisted"
    assert any(v["progress"] >= 1 for v in cp.values())


# --- a challenge COMPLETES on the target-crossing transition ------------------
def test_challenge_completes_on_target_crossing(prog_db: Pg, seeded: dict):
    player, song, artist = seeded["player"], seeded["song"], seeded["artist"]
    s = _submit_accepted(prog_db, player, song, _case_all_perfect(prog_db))
    s["event"]["artist_id"] = artist["artist_id"]

    # Daily play_songs target is 3; seed progress at 2 so this play crosses it.
    awarded = _award(prog_db, s["event"], challenge_progress={"daily": {"progress": 2, "completed": False}})
    advanced = {a["period"]: a for a in awarded["result"]["challenges_advanced"]}
    assert "daily" in advanced
    assert advanced["daily"]["completed"] is True, "crossing the target completes the challenge once"
    assert advanced["daily"]["reward_xp"] > 0
    # The completion reward XP folded into the grant.
    assert awarded["result"]["xp_breakdown"]["challenge_bonus"] >= advanced["daily"]["reward_xp"]

    cp = progression.challenge_progress(prog_db, player["user_id"])
    assert any(v["completed"] for v in cp.values()), "a completed challenge persisted"


# --- crossing a level threshold moves the rank tier (rookie → pulse) ----------
def test_crossing_level_threshold_changes_rank_tier(prog_db: Pg, seeded: dict):
    player, song, artist = seeded["player"], seeded["song"], seeded["artist"]
    # Seed the player just BELOW level 10 (xpToReachLevel(10) == 13500), rank rookie.
    prog_db.execute(
        "insert into public.player_progression (user_id, xp, level, rank_tier, stars) "
        f"values ('{player['user_id']}', 13450, 9, 'rookie', 0)"
    )
    s = _submit_accepted(prog_db, player, song, _case_all_perfect(prog_db))
    s["event"]["artist_id"] = artist["artist_id"]

    awarded = _award(prog_db, s["event"])
    res = awarded["result"]

    assert res["previous_rank"] == "rookie"
    assert res["new_rank"] == "pulse", "crossing into level 10 promotes rookie → pulse"
    assert res["rank_changed"] is True and res["leveled_up"] is True
    assert res["new_level"] >= 10

    got = progression.read_progression(prog_db, player["user_id"])
    assert got["rank"] == "pulse" and got["level"] >= 10
    # The level_10 achievement unlocks on reaching the level.
    assert "level_10" in progression.unlocked_codes(prog_db, player["user_id"])


# --- re-firing the same submission does NOT double-award (idempotency) --------
def test_resubmission_does_not_double_award(prog_db: Pg, seeded: dict):
    player, song, artist = seeded["player"], seeded["song"], seeded["artist"]
    s = _submit_accepted(prog_db, player, song, _case_all_perfect(prog_db))
    s["event"]["artist_id"] = artist["artist_id"]

    awarded = _award(prog_db, s["event"])
    first = progression.read_progression(prog_db, player["user_id"])
    assert progression.award_ledger_count(prog_db, s["rpc"]["submission_id"]) == 1

    # Re-fire the EXACT same award_progression RPC (at-least-once delivery).
    again = progression.award_progression(prog_db, awarded["rpc_args"])
    assert again["duplicate"] is True, "the ledger dedupes by submission_id"

    after = progression.read_progression(prog_db, player["user_id"])
    assert after == first, "no XP / level / rank / star change on a re-fired award"
    assert progression.award_ledger_count(prog_db, s["rpc"]["submission_id"]) == 1


# --- progression CANNOT be set by the client (server-authoritative) -----------
def test_progression_cannot_be_set_by_the_client(prog_db: Pg, seeded: dict):
    player, song, artist = seeded["player"], seeded["song"], seeded["artist"]
    s = _submit_accepted(prog_db, player, song, _case_all_perfect(prog_db))
    s["event"]["artist_id"] = artist["artist_id"]
    ctx = progression.load_award_context(prog_db, s["event"])
    rpc_args = progression.run_award(s["event"], AWARD_NOW, ctx)["rpc_args"]

    # The award RPC is service-role ONLY — a client's DB role (anon/authenticated)
    # is denied EXECUTE, so a client can never run the award (SPEC §9/§16).
    for role in ("authenticated", "anon"):
        assert progression.rpc_denied_for_role(prog_db, role, rpc_args) is True, (
            f"role {role} must be denied EXECUTE on award_progression"
        )
        # And it cannot write a progression table directly (RLS: read-only to clients).
        assert progression.table_write_denied_for_role(prog_db, role, player["user_id"]) is True, (
            f"role {role} must be denied a direct progression-table write"
        )

    # There is NO progression write endpoint (reads only) — static guard.
    routes = (Path(progression.REPO_ROOT) / "services" / "api" / "src" / "modules"
              / "progression" / "routes.ts").read_text(encoding="utf-8")
    for verb in (".post(", ".put(", ".patch(", ".delete("):
        assert verb not in routes, f"progression routes must expose no {verb} write endpoint"


# --- helpers ------------------------------------------------------------------
def _case_all_perfect(_pg: Pg) -> dict:
    # Loaded lazily so the module-scoped parity fixture is reused.
    import json

    data = json.loads(FIXTURE.read_text(encoding="utf-8"))
    for c in data["cases"]:
        if c["name"] == "all_perfect_full_combo":
            return c
    raise AssertionError("all_perfect_full_combo case missing")
