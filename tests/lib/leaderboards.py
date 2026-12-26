"""Phase-4 leaderboard / competitive-integrity test harness (devx). SPEC §16, §21.

Drives the REAL ranked write path against a REAL local Postgres:

* The authoritative score is the REAL server recompute + disposition
  (services/api/src/modules/scores/{recompute,submission}.ts), run via the
  ``pg_acceptance_recompute.ts`` tsx runner — the client number is never trusted.
* The write is the REAL atomic ``submit_score`` SECURITY DEFINER RPC
  (supabase/migrations/0007_leaderboards.sql), invoked exactly as
  ``scores/store.ts::commitSubmission`` invokes it.
* The read-back ranking query mirrors ``leaderboards/store.ts::rankableRows``
  (the SAME visibility rule: non-flagged best submission + published song), and
  the game-API ranking + public-website render are the REAL ``rankPage`` +
  ``website-render.ts`` via the ``pg_acceptance_render.ts`` runner.

So only the thin glue (session insert, the ranking SELECT) is mirrored in Python,
exactly like ``lib/economy.py`` mirrors the economy service SQL; every SCORING,
DISPOSITION, RANKING and RENDER decision runs the production TypeScript.
"""

from __future__ import annotations

import json
import os
import subprocess
import tempfile
import uuid
from pathlib import Path

import pytest

from lib.pg import Pg, PgError

REPO_ROOT = Path(os.environ.get("REPO_ROOT", Path(__file__).resolve().parents[2]))
RECOMPUTE_RUNNER = REPO_ROOT / "services" / "api" / "test" / "phase4" / "pg_acceptance_recompute.ts"
RENDER_RUNNER = REPO_ROOT / "services" / "api" / "test" / "phase4" / "pg_acceptance_render.ts"


# --- tsx runners (REAL recompute/disposition + ranking/render) ----------------
def _tsx() -> list[str]:
    cand = REPO_ROOT / "node_modules" / ".bin" / "tsx"
    if not cand.is_file():
        pytest.skip("node_modules/.bin/tsx missing — run `npm install` to enable the Phase-4 acceptance runners")
    return [str(cand)]


def _run_json(runner: Path, payload: dict) -> dict:
    with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
        json.dump(payload, f)
        tmp = f.name
    try:
        proc = subprocess.run(
            _tsx() + [str(runner), tmp],
            capture_output=True, text=True, timeout=120, cwd=str(REPO_ROOT),
        )
        assert proc.returncode == 0, f"{runner.name} exited {proc.returncode}:\n{proc.stdout}\n{proc.stderr}"
        return json.loads(proc.stdout.strip().splitlines()[-1])
    finally:
        os.unlink(tmp)


def recompute(chart: dict, input_events: list[dict], client_score: int, *, rate_limited: bool = False) -> dict:
    """The AUTHORITATIVE server recompute + disposition for one submission."""
    return _run_json(RECOMPUTE_RUNNER, {
        "chart": chart,
        "input_events": input_events,
        "client_score": client_score,
        "rate_limited": rate_limited,
    })


def render(scope: str, rows: list[dict], user_id: str) -> dict:
    """The REAL game-API ranking + public-website render over the read-back rows."""
    return _run_json(RENDER_RUNNER, {"scope": scope, "rows": rows, "user_id": user_id})


# --- seed a published song + its chart (notes from the parity fixture) --------
def seed_published_song(pg: Pg, chart: dict, artist_id: str) -> dict:
    """Insert a published song + its single current chart from a chart dict (the
    parity fixture chart carries real notes + a valid content_hash)."""
    song_id = chart["song_id"]
    notes_json = json.dumps(chart["notes"]).replace("'", "''")
    pg.execute(
        "insert into public.songs (id, artist_id, title, status, content_hash) "
        f"values ('{song_id}','{artist_id}','Neon Pulse','published','{chart['content_hash']}')"
    )
    pg.execute(
        "insert into public.song_charts "
        "(id, song_id, difficulty, algorithm_version, chart_version, audio_duration_ms, offset_ms, "
        " lanes, max_score, note_count, content_hash, notes, is_current) "
        f"values ('{chart['chart_id']}','{song_id}','{chart['difficulty']}','{chart['algorithm_version']}',"
        f"{chart['chart_version']},{chart['audio_duration_ms']},{chart['offset_ms']},{chart['lanes']},"
        f"{chart['max_score']},{chart['note_count']},'{chart['content_hash']}','{notes_json}'::jsonb, true)"
    )
    return {"song_id": song_id, "chart_id": chart["chart_id"], "difficulty": chart["difficulty"]}


# --- open a ranked session (mirrors sessions/store.ts::insertSession) ----------
def open_session(pg: Pg, user_id: str, song_id: str, chart_id: str, difficulty: str) -> str:
    return pg.scalar(
        "insert into public.gameplay_sessions (user_id, song_id, chart_id, difficulty, ranked, status) "
        f"values ('{user_id}','{song_id}','{chart_id}','{difficulty}', true, 'open') returning id"
    )


# --- the atomic submit_score RPC (scores/store.ts::commitSubmission) -----------
class DuplicateSubmissionError(RuntimeError):
    """A second submission for the same session — the UNIQUE(session_id) backstop."""


def submit_score(pg: Pg, *, session_id: str, user_id: str, song_id: str, chart_id: str,
                 difficulty: str, disp: dict) -> dict:
    """Invoke the REAL atomic ``submit_score`` RPC with the authoritative recompute
    values (exactly the named args scores/store.ts passes). Returns its jsonb."""
    jc = json.dumps(disp["judgments"]).replace("'", "''")
    sql = (
        "select public.submit_score("
        f"'{session_id}'::uuid,'{user_id}'::uuid,'{song_id}'::uuid,'{chart_id}'::uuid,'{difficulty}',"
        f"{int(disp['score'])}::bigint,{float(disp['accuracy_pct'])}::numeric,{int(disp['max_combo'])},"
        f"'{disp['grade']}',{str(disp['full_combo']).lower()},{str(disp['perfect_play']).lower()},"
        f"'{jc}'::jsonb,{str(disp['flagged']).lower()})"
    )
    try:
        row = pg.scalar(sql)
    except PgError as err:
        if "23505" in str(err) or "duplicate key value" in str(err):
            raise DuplicateSubmissionError(str(err)) from err
        raise
    return json.loads(row) if isinstance(row, str) else (row or {})


# --- read-back ranking query (mirrors leaderboards/store.ts::rankableRows) -----
def board_rows(pg: Pg, song_id: str, difficulty: str) -> list[dict]:
    """Visible, score-desc rows for a (song,difficulty) board — the SAME visibility
    rule the production store enforces (non-flagged best submission + published
    song). Shaped as RankableRow for the render runner."""
    rows = pg.query(
        "select e.user_id, p.username_display, e.best_score, s.accuracy, s.grade, s.max_combo, "
        "       s.full_combo, s.perfect_play, s.created_at, e.song_id, so.title, e.difficulty "
        "from public.leaderboard_entries e "
        "join public.score_submissions s on s.id = e.best_submission_id "
        "join public.profiles p on p.id = e.user_id "
        "join public.songs so on so.id = e.song_id "
        f"where e.song_id='{song_id}' and e.difficulty='{difficulty}' "
        "  and s.flagged = false and so.status = 'published' "
        "order by e.best_score desc, s.created_at asc"
    )
    out: list[dict] = []
    for r in rows:
        out.append({
            "user_id": r[0],
            "handle": r[1],
            "score": int(r[2]),
            "accuracy_pct": float(r[3]),
            "grade": r[4],
            "max_combo": int(r[5]),
            "full_combo": r[6] == "t",
            "perfect_play": r[7] == "t",
            "achieved_at": r[8],
            "song_id": r[9],
            "song_title": r[10],
            "difficulty": r[11],
        })
    return out


def submission_row(pg: Pg, submission_id: str) -> dict | None:
    rows = pg.query(
        "select score, grade, flagged from public.score_submissions "
        f"where id='{submission_id}'"
    )
    if not rows:
        return None
    return {"score": int(rows[0][0]), "grade": rows[0][1], "flagged": rows[0][2] == "t"}


# --- moderation (leaderboards/store.ts::moderateSubmission -> the 0007 RPC) ----
def moderate(pg: Pg, submission_id: str, flagged: bool, actor_id: str, action: str, notes: str | None = None) -> dict:
    notes_sql = "null" if notes is None else f"'{notes}'"
    row = pg.scalar(
        "select public.moderate_leaderboard_submission("
        f"'{submission_id}'::uuid,{str(flagged).lower()},'{actor_id}'::uuid,'{action}',{notes_sql})"
    )
    return json.loads(row) if isinstance(row, str) else (row or {})


def audit_count(pg: Pg, submission_id: str) -> int:
    return pg.scalar_int(
        "select count(*) from public.moderation_actions "
        f"where target_type='score_submission' and target_id='{submission_id}'"
    )


# --- durable rate limiter (sessions/rate-limit.ts -> the 0007 RPC) ------------
def rate_limit_consume(pg: Pg, key: str, limit: int, window_ms: int) -> dict:
    row = pg.scalar(f"select public.rate_limit_consume('{key}',{limit},{window_ms}::bigint)")
    return json.loads(row) if isinstance(row, str) else (row or {})
