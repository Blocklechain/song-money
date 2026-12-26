"""Phase-5 progression / achievements / challenges test harness (devx). SPEC §9, §16, §21.

Drives the REAL server-authoritative progression award against a REAL local
Postgres (the isolated ``test_db`` with ``0008_progression_challenges.sql``
applied):

* The award math is the REAL production orchestration
  (services/api/src/modules/progression/service.ts::awardForAcceptedSubmission
  + award.ts / achievements/rules / challenges/rotation+rules), run via the
  ``pg_acceptance_award.ts`` tsx runner — progression is NEVER client-set.
* The write is the REAL atomic ``award_progression`` SECURITY DEFINER RPC
  (supabase/migrations/0008), invoked exactly as
  ``progression/store.ts::commitAward`` invokes it (same named args).
* The read-back mirrors ``progression/store.ts::getProgression`` (the SAME
  columns the GET /progression endpoint returns).

So only the thin DB-access glue (context resolution, the RPC call, the read-back
SELECTs) is mirrored in Python — exactly like ``lib/economy.py`` and
``lib/leaderboards.py``; every XP / level / rank / star / achievement / challenge
DECISION runs the production TypeScript. Skips (never fakes a pass) when tsx is
unavailable.
"""

from __future__ import annotations

import json
import os
import subprocess
import tempfile
from pathlib import Path

import pytest

from lib.pg import Pg, PgError

REPO_ROOT = Path(os.environ.get("REPO_ROOT", Path(__file__).resolve().parents[2]))
AWARD_RUNNER = REPO_ROOT / "services" / "api" / "test" / "phase5" / "pg_acceptance_award.ts"
SUBMIT_RUNNER = REPO_ROOT / "services" / "api" / "test" / "phase5" / "pg_acceptance_submit.ts"
MIGRATION_0008 = REPO_ROOT / "supabase" / "migrations" / "0008_progression_challenges.sql"


# --- 0008 migration (owned by the progression backend agent) ------------------
def apply_progression_migration(pg: Pg) -> None:
    """Apply 0008 to the shared session ``test_db``. Idempotent (the migration is
    all CREATE ... IF NOT EXISTS / CREATE OR REPLACE), so applying it on top of
    the conftest migration chain is safe and additive."""
    assert MIGRATION_0008.is_file(), f"Phase-5 migration missing: {MIGRATION_0008}"
    pg.execute_file(str(MIGRATION_0008))


def has_progression_schema(pg: Pg) -> bool:
    return pg.scalar_int(
        "select count(*) from information_schema.tables "
        "where table_schema='public' and table_name='progression_awards'"
    ) > 0


# --- the REAL award orchestration (tsx runner) --------------------------------
def _tsx() -> list[str]:
    cand = REPO_ROOT / "node_modules" / ".bin" / "tsx"
    if not cand.is_file():
        pytest.skip("node_modules/.bin/tsx missing — run `npm install` to enable the Phase-5 award runner")
    return [str(cand)]


def run_award(event: dict, now: str, context: dict, *,
              challenge_progress: dict | None = None,
              challenge_facts: dict | None = None) -> dict:
    """Run the REAL ``awardForAcceptedSubmission`` with the Python-resolved
    context and return ``{rpc_args, result}`` (the precomputed award_progression
    arguments + the authoritative award result)."""
    payload = {"event": event, "now": now, "context": context}
    if challenge_progress is not None:
        payload["challenge_progress"] = challenge_progress
    if challenge_facts is not None:
        payload["challenge_facts"] = challenge_facts
    with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
        json.dump(payload, f)
        tmp = f.name
    try:
        proc = subprocess.run(
            _tsx() + [str(AWARD_RUNNER), tmp],
            capture_output=True, text=True, timeout=120, cwd=str(REPO_ROOT),
        )
        assert proc.returncode == 0, f"pg_acceptance_award exited {proc.returncode}:\n{proc.stdout}\n{proc.stderr}"
        # The service logs one JSON line to stdout before the result; the LAST
        # stdout line is the runner's payload.
        return json.loads(proc.stdout.strip().splitlines()[-1])
    finally:
        os.unlink(tmp)


def run_submit_and_award(*, session: dict, chart: dict, committed: dict, artist_id: str,
                         input_events: list[dict], client_reported: dict, now: str,
                         context: dict, challenge_progress: dict | None = None,
                         challenge_facts: dict | None = None) -> dict:
    """Run the REAL ``submitScore`` (scores/service.ts) end to end — recompute →
    commit (already done by the real ``submit_score`` RPC, echoed here) → the
    wired progression award hook — and return
    ``{submission_result, rpc_args, result}``. This proves SEAM 1: the award is
    reachable THROUGH the real submit path, and SubmissionResult carries the
    server-decided ``progression_award``."""
    payload: dict = {
        "session": session,
        "chart": chart,
        "committed": committed,
        "artist_id": artist_id,
        "input_events": input_events,
        "client_reported": client_reported,
        "now": now,
        "context": context,
    }
    if challenge_progress is not None:
        payload["challenge_progress"] = challenge_progress
    if challenge_facts is not None:
        payload["challenge_facts"] = challenge_facts
    with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
        json.dump(payload, f)
        tmp = f.name
    try:
        proc = subprocess.run(
            _tsx() + [str(SUBMIT_RUNNER), tmp],
            capture_output=True, text=True, timeout=120, cwd=str(REPO_ROOT),
        )
        assert proc.returncode == 0, f"pg_acceptance_submit exited {proc.returncode}:\n{proc.stdout}\n{proc.stderr}"
        return json.loads(proc.stdout.strip().splitlines()[-1])
    finally:
        os.unlink(tmp)


# --- award CONTEXT resolved from real Postgres --------------------------------
# Mirrors progression/store.ts::loadAwardContext, with ONE deliberate deviation
# documented as a rootLevelNeed: ``first_clear`` counts PRIOR accepted
# submissions EXCLUDING the just-committed one (the production query counts the
# current row too — see the e2e test's note / rootLevelNeed).
def load_award_context(pg: Pg, event: dict) -> dict:
    user_id = event["user_id"]
    song_id = event["song_id"]
    chart_id = event["chart_id"]
    difficulty = event["difficulty"]

    prog = pg.query(
        "select xp, level, rank_tier, stars, updated_at from public.player_progression "
        f"where user_id='{user_id}'"
    )
    totals = pg.query(
        "select songs_played, distinct_songs, distinct_artists, ranked_submissions, "
        "full_combos, perfect_plays, s_grades, best_combo "
        f"from public.player_progression_totals where user_id='{user_id}'"
    )
    t = totals[0] if totals else ["0"] * 8
    totals_obj = {
        "songs_played": int(t[0]), "distinct_songs": int(t[1]), "distinct_artists": int(t[2]),
        "ranked_submissions": int(t[3]), "full_combos": int(t[4]), "perfect_plays": int(t[5]),
        "s_grades": int(t[6]), "best_combo": int(t[7]),
    }
    if prog:
        state = {
            "user_id": user_id, "xp": int(prog[0][0]), "level": int(prog[0][1]),
            "rank": prog[0][2], "stars": int(prog[0][3]), "totals": totals_obj,
            "updated_at": prog[0][4] or event["created_at"],
        }
    else:
        state = {
            "user_id": user_id, "xp": 0, "level": 1, "rank": "rookie", "stars": 0,
            "totals": totals_obj, "updated_at": event["created_at"],
        }

    prior_stars = pg.scalar(
        "select stars from public.player_song_stars "
        f"where user_id='{user_id}' and song_id='{song_id}' and difficulty='{difficulty}'"
    )
    # PRIOR accepted clears of THIS chart, excluding the current submission.
    prior_chart = pg.scalar_int(
        "select count(*) from public.score_submissions "
        f"where user_id='{user_id}' and chart_id='{chart_id}' and flagged=false "
        f"and id<>'{event['submission_id']}'"
    )
    unlocked = pg.query(
        "select a.code from public.player_achievements pa "
        "join public.achievements a on a.id = pa.achievement_id "
        f"where pa.user_id='{user_id}'"
    )
    return {
        "state": state,
        "first_clear": prior_chart == 0,
        "prior_chart_stars": int(prior_stars) if prior_stars not in (None, "") else 0,
        # Mirror production: first_song/first_artist off the prior distinct totals.
        "first_song": totals_obj["distinct_songs"] == 0,
        "first_artist": totals_obj["distinct_artists"] == 0,
        "already_unlocked": [r[0] for r in unlocked],
    }


# --- the atomic award_progression RPC (progression/store.ts::commitAward) ------
def _sql_text_array(values: list[str]) -> str:
    if not values:
        return "'{}'::text[]"
    inner = ",".join("'" + str(v).replace("'", "''") + "'" for v in values)
    return f"array[{inner}]::text[]"


def _sql_jsonb(value) -> str:
    return "'" + json.dumps(value).replace("'", "''") + "'::jsonb"


def award_progression(pg: Pg, rpc_args: dict) -> dict:
    """Invoke the REAL ``award_progression`` SECURITY DEFINER RPC with the
    precomputed arguments (exactly what progression/store.ts::commitAward passes).
    Returns the RPC's jsonb ``{submission_id, created_at, duplicate, result}``."""
    a = rpc_args
    sql = (
        "select public.award_progression("
        f"'{a['p_submission_id']}'::uuid,"
        f"'{a['p_user_id']}'::uuid,"
        f"'{a['p_song_id']}'::uuid,"
        f"'{a['p_difficulty']}',"
        f"{int(a['p_chart_stars'])},"
        f"{int(a['p_xp_delta'])},"
        f"{int(a['p_new_xp'])}::bigint,"
        f"{int(a['p_new_level'])},"
        f"'{a['p_new_rank']}',"
        f"{int(a['p_stars_delta'])},"
        f"{int(a['p_new_total_stars'])},"
        f"{_sql_jsonb(a['p_totals'])},"
        f"{_sql_text_array(a['p_achievement_codes'])},"
        f"{_sql_jsonb(a['p_challenge_updates'])},"
        f"{_sql_jsonb(a['p_result'])})"
    )
    row = pg.scalar(sql)
    return json.loads(row) if isinstance(row, str) else (row or {})


# --- read-back (mirrors progression/store.ts::getProgression → GET /progression)
def read_progression(pg: Pg, user_id: str) -> dict | None:
    prog = pg.query(
        "select xp, level, rank_tier, stars from public.player_progression "
        f"where user_id='{user_id}'"
    )
    if not prog:
        return None
    totals = pg.query(
        "select songs_played, distinct_songs, distinct_artists, ranked_submissions, "
        "full_combos, perfect_plays, s_grades, best_combo "
        f"from public.player_progression_totals where user_id='{user_id}'"
    )
    t = totals[0] if totals else ["0"] * 8
    return {
        "xp": int(prog[0][0]),
        "level": int(prog[0][1]),
        "rank": prog[0][2],
        "stars": int(prog[0][3]),
        "totals": {
            "songs_played": int(t[0]), "distinct_songs": int(t[1]), "distinct_artists": int(t[2]),
            "ranked_submissions": int(t[3]), "full_combos": int(t[4]), "perfect_plays": int(t[5]),
            "s_grades": int(t[6]), "best_combo": int(t[7]),
        },
    }


def chart_stars(pg: Pg, user_id: str, song_id: str, difficulty: str) -> int:
    v = pg.scalar(
        "select stars from public.player_song_stars "
        f"where user_id='{user_id}' and song_id='{song_id}' and difficulty='{difficulty}'"
    )
    return int(v) if v not in (None, "") else 0


def unlocked_codes(pg: Pg, user_id: str) -> set[str]:
    rows = pg.query(
        "select a.code from public.player_achievements pa "
        "join public.achievements a on a.id = pa.achievement_id "
        f"where pa.user_id='{user_id}' order by a.code"
    )
    return {r[0] for r in rows}


def challenge_progress(pg: Pg, user_id: str) -> dict[str, dict]:
    rows = pg.query(
        "select challenge_id, progress, completed from public.challenge_progress "
        f"where user_id='{user_id}'"
    )
    return {r[0]: {"progress": int(r[1]), "completed": r[2] == "t"} for r in rows}


def award_ledger_count(pg: Pg, submission_id: str) -> int:
    return pg.scalar_int(
        f"select count(*) from public.progression_awards where submission_id='{submission_id}'"
    )


# --- build the authoritative award event from an accepted submission ----------
def award_event_from_submission(*, submission_id: str, user_id: str, song: dict,
                                artist_id: str, disp: dict, personal_best: bool,
                                created_at: str) -> dict:
    """Assemble the ProgressionAwardEvent the scores hook would build from the
    server-recomputed disposition (SPEC §16 — only server values, no client
    numbers). ``disp`` is the REAL recompute+disposition from lib.leaderboards."""
    return {
        "submission_id": submission_id,
        "user_id": user_id,
        "song_id": song["song_id"],
        "artist_id": artist_id,
        "chart_id": song["chart_id"],
        "difficulty": song["difficulty"],
        "chart_version": int(song["chart"]["chart_version"]),
        "score": int(disp["score"]),
        "max_score": int(song["chart"]["max_score"]),
        "accuracy": float(disp["accuracy_pct"]) / 100.0,
        "max_combo": int(disp["max_combo"]),
        "grade": disp["grade"],
        "full_combo": bool(disp["full_combo"]),
        "perfect_play": bool(disp["perfect_play"]),
        "personal_best": bool(personal_best),
        "created_at": created_at,
    }


# --- client-cannot-write probes (SPEC §9/§16 server-authoritative) ------------
def rpc_denied_for_role(pg: Pg, role: str, rpc_args: dict) -> bool:
    """True when a non-service DB role (what a client's JWT maps to) is DENIED
    EXECUTE on award_progression. 0008 revokes EXECUTE from public and grants it
    to service_role only, so a client can never run the award."""
    a = rpc_args
    sql = (
        f"set role {role}; "
        "select public.award_progression("
        f"'{a['p_submission_id']}'::uuid,'{a['p_user_id']}'::uuid,'{a['p_song_id']}'::uuid,"
        f"'{a['p_difficulty']}',0,0,0::bigint,1,'rookie',0,0,'{{}}'::jsonb,'{{}}'::text[],'[]'::jsonb,'{{}}'::jsonb)"
    )
    try:
        pg.execute(sql)
        return False  # it ran → NOT denied
    except PgError as e:
        msg = str(e).lower()
        return "permission denied" in msg or "must be owner" in msg


def table_write_denied_for_role(pg: Pg, role: str, user_id: str) -> bool:
    """True when a non-service role cannot write a progression table directly
    (RLS: the 0008 tables grant only SELECT to anon/authenticated; no write
    policy), so a client cannot set its own progression even with DB access."""
    sql = (
        f"set role {role}; "
        f"insert into public.player_song_stars (user_id, song_id, difficulty, stars) "
        f"values ('{user_id}','{user_id}','easy',3)"
    )
    try:
        pg.execute(sql)
        return False
    except PgError as e:
        msg = str(e).lower()
        return (
            "permission denied" in msg
            or "row-level security" in msg
            or "violates row-level security" in msg
            or "policy" in msg
        )
