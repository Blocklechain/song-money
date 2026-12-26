"""CROSS-LANGUAGE SCORE PARITY — Phase 4 (Leaderboards / Competitive Integrity).

SPEC §16, §21, §23; docs/SCORING.md, docs/LEADERBOARDS.md.

The leaderboard score is the server's recompute of the submitted input events
against the published chart (SPEC §16). For a ranked number to "appear
consistently in game and on the website" (the §21 Phase-4 acceptance), the Godot
client's ScoreKeeper/Judge and the TypeScript server recompute must reduce the
SAME tap log to the SAME score — otherwise a legitimate play would score one way
on-device and another on the board.

This test proves that by feeding ONE canonical input-event stream (and two more:
a flawless full-combo and an all-miss) to BOTH engines, as separate OS processes
in separate languages:

  * Godot  — apps/game/tests/parity_harness.gd, the REAL Judge + ScoreKeeper.
  * Server — services/api/src/modules/scores/recompute.ts, the CANONICAL recompute.

and asserting they produce identical score / accuracy / grade / max_combo /
full_combo / perfect_play / judgment-counts, AND that both equal the
hand-derived `expected` in the fixture (so agreement is not two copies of the
same bug — the expected values come from docs/SCORING.md, not either engine).

Skips (never fails, never fakes a pass — SPEC §24) when the godot binary or the
tsx runner is unavailable.
"""

from __future__ import annotations

import json
import math
import os
import shutil
import subprocess
from pathlib import Path

import pytest

TESTS_DIR = Path(__file__).resolve().parent.parent
REPO_ROOT = TESTS_DIR.parent
FIXTURE = TESTS_DIR / "fixtures" / "phase4" / "parity_cases.json"
GAME_DIR = REPO_ROOT / "apps" / "game"
HARNESS = "res://tests/parity_harness.gd"
RUNNER = REPO_ROOT / "services" / "api" / "test" / "phase4" / "recompute_runner.ts"

# accuracy is a float; everything else is exact. ~1e-9 swamps GDScript-vs-V8
# float print precision but is far tighter than any real scoring divergence.
ACC_TOL = 1e-9

RESULT_KEYS_EXACT = ("score", "grade", "max_combo", "full_combo", "perfect_play")


def _godot_bin() -> str | None:
    for cand in (os.environ.get("GODOT_BIN"), "godot", "godot4", "/opt/homebrew/bin/godot"):
        if cand and shutil.which(cand):
            return shutil.which(cand)
        if cand and Path(cand).is_file() and os.access(cand, os.X_OK):
            return cand
    return None


def _tsx_bin() -> Path | None:
    cand = REPO_ROOT / "node_modules" / ".bin" / "tsx"
    return cand if cand.is_file() else None


def _parse_parity_lines(stdout: str) -> dict[str, dict]:
    """Collect `PARITY <name> <json>` lines into {name: result}."""
    out: dict[str, dict] = {}
    done = None
    for line in stdout.splitlines():
        line = line.strip()
        if line.startswith("PARITY_DONE "):
            done = int(line.split()[1])
        elif line.startswith("PARITY "):
            _, name, payload = line.split(" ", 2)
            out[name] = json.loads(payload)
    assert done is not None, f"no PARITY_DONE marker in output:\n{stdout}"
    assert done == len(out), f"PARITY_DONE {done} but parsed {len(out)} results"
    return out


def _run_godot() -> dict[str, dict]:
    godot = _godot_bin()
    if not godot:
        pytest.skip("godot binary not found (set GODOT_BIN) — cannot run the client parity harness")
    proc = subprocess.run(
        [godot, "--headless", "--path", str(GAME_DIR), "--script", HARNESS, "--",
         f"--case={FIXTURE}"],
        capture_output=True, text=True, timeout=120, cwd=str(REPO_ROOT),
    )
    assert proc.returncode == 0, f"godot harness exited {proc.returncode}:\n{proc.stdout}\n{proc.stderr}"
    return _parse_parity_lines(proc.stdout)


def _run_server() -> dict[str, dict]:
    tsx = _tsx_bin()
    if not tsx:
        pytest.skip("node_modules/.bin/tsx missing — run `npm install` to enable the server parity runner")
    proc = subprocess.run(
        [str(tsx), str(RUNNER), str(FIXTURE)],
        capture_output=True, text=True, timeout=120, cwd=str(REPO_ROOT),
    )
    assert proc.returncode == 0, f"recompute runner exited {proc.returncode}:\n{proc.stdout}\n{proc.stderr}"
    return _parse_parity_lines(proc.stdout)


def _assert_result_eq(label: str, got: dict, want: dict) -> None:
    for k in RESULT_KEYS_EXACT:
        assert got[k] == want[k], f"{label}: {k} mismatch — got {got[k]!r}, want {want[k]!r}"
    assert got["judgments"] == want["judgments"], (
        f"{label}: judgment counts mismatch — got {got['judgments']}, want {want['judgments']}"
    )
    assert math.isclose(got["accuracy"], want["accuracy"], rel_tol=0.0, abs_tol=ACC_TOL), (
        f"{label}: accuracy mismatch — got {got['accuracy']!r}, want {want['accuracy']!r}"
    )


@pytest.fixture(scope="module")
def fixture_cases() -> dict:
    assert FIXTURE.is_file(), f"parity fixture missing: {FIXTURE}"
    return json.loads(FIXTURE.read_text(encoding="utf-8"))


@pytest.fixture(scope="module")
def godot_results() -> dict[str, dict]:
    return _run_godot()


@pytest.fixture(scope="module")
def server_results() -> dict[str, dict]:
    return _run_server()


def test_both_engines_scored_every_case(fixture_cases, godot_results, server_results):
    names = {c["name"] for c in fixture_cases["cases"]}
    assert set(godot_results) == names, "godot harness did not score every case"
    assert set(server_results) == names, "server runner did not score every case"


def test_godot_matches_hand_derived_expected(fixture_cases, godot_results):
    """The Godot engine independently reproduces docs/SCORING.md."""
    for case in fixture_cases["cases"]:
        _assert_result_eq(f"godot/{case['name']}", godot_results[case["name"]], case["expected"])


def test_server_recompute_matches_hand_derived_expected(fixture_cases, server_results):
    """The server recompute independently reproduces docs/SCORING.md."""
    for case in fixture_cases["cases"]:
        _assert_result_eq(f"server/{case['name']}", server_results[case["name"]], case["expected"])


def test_godot_and_server_agree_exactly(fixture_cases, godot_results, server_results):
    """THE parity assertion: the two independent implementations agree, so a
    valid score is the same in game and on the server-backed website (SPEC §21)."""
    for case in fixture_cases["cases"]:
        name = case["name"]
        _assert_result_eq(f"parity/{name}", godot_results[name], server_results[name])
