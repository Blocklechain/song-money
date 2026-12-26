"""Chart format: validity + deterministic content hash (SPEC §6, §23).

Exercises the independent verifier in lib/chartcheck.py against the CHART_FORMAT
rules, and (when available) cross-checks it against the Python worker's pydantic
mirror so the two cannot silently diverge. Runs today — pure Python.
"""

from __future__ import annotations

import importlib.util
from pathlib import Path

import pytest

from lib import chartcheck

REPO_ROOT = Path(__file__).resolve().parent.parent


def make_chart(notes=None, **overrides) -> dict:
    if notes is None:
        notes = [
            {"t_ms": 0, "lane": 0, "kind": "tap"},
            {"t_ms": 500, "lane": 2, "kind": "tap"},
            {"t_ms": 1000, "lane": 1, "kind": "tap"},
        ]
    chart = {
        "chart_id": "11111111-1111-4111-8111-111111111111",
        "song_id": "22222222-2222-4222-8222-222222222222",
        "difficulty": "easy",
        "algorithm_version": "1.0.0",
        "chart_version": 1,
        "audio_duration_ms": 6000,
        "offset_ms": 0,
        "lanes": 4,
        "notes": notes,
        "max_score": 1_000_000,
        "note_count": len(notes),
    }
    chart.update(overrides)
    chart["content_hash"] = chartcheck.content_hash(chart)
    return chart


# --- determinism -------------------------------------------------------------
def test_content_hash_is_deterministic_and_key_order_independent():
    c1 = make_chart()
    # Rebuild with keys inserted in a different order; hash must be identical.
    reordered = {k: c1[k] for k in reversed(list(c1))}
    assert chartcheck.content_hash(c1) == chartcheck.content_hash(reordered)


def test_content_hash_excludes_itself():
    c = make_chart()
    tampered = dict(c)
    tampered["content_hash"] = "0" * 64
    # Excluding content_hash from the canonical form => same canonical hash.
    assert chartcheck.content_hash(c) == chartcheck.content_hash(tampered)


def test_content_hash_is_64_lower_hex():
    h = chartcheck.content_hash(make_chart())
    assert len(h) == 64 and h == h.lower()
    assert all(ch in "0123456789abcdef" for ch in h)


def test_hash_changes_when_notes_change():
    a = make_chart()
    b = make_chart(notes=[{"t_ms": 10, "lane": 0, "kind": "tap"}])
    assert a["content_hash"] != b["content_hash"]


# --- validity (acceptance) ---------------------------------------------------
def test_valid_chart_passes():
    chartcheck.validate_chart(make_chart())


# --- validity (each rejection) ----------------------------------------------
def test_rejects_note_count_mismatch():
    c = make_chart()
    c["note_count"] = 99
    c["content_hash"] = chartcheck.content_hash(c)
    with pytest.raises(chartcheck.ChartInvalid, match="note_count"):
        chartcheck.validate_chart(c)


def test_rejects_wrong_lane_total():
    c = make_chart(lanes=5)
    with pytest.raises(chartcheck.ChartInvalid, match="lanes must be 4"):
        chartcheck.validate_chart(c)


def test_rejects_out_of_range_lane():
    c = make_chart(notes=[{"t_ms": 0, "lane": 7, "kind": "tap"}])
    with pytest.raises(chartcheck.ChartInvalid, match="out of 0..3"):
        chartcheck.validate_chart(c)


def test_rejects_note_past_duration():
    c = make_chart(notes=[{"t_ms": 999999, "lane": 0, "kind": "tap"}])
    with pytest.raises(chartcheck.ChartInvalid, match="past audio_duration_ms"):
        chartcheck.validate_chart(c)


def test_rejects_hold_past_duration():
    c = make_chart(notes=[{"t_ms": 5900, "lane": 0, "kind": "hold", "d_ms": 500}])
    with pytest.raises(chartcheck.ChartInvalid, match="hold end"):
        chartcheck.validate_chart(c)


def test_rejects_unsorted_notes():
    c = make_chart(
        notes=[
            {"t_ms": 1000, "lane": 0, "kind": "tap"},
            {"t_ms": 10, "lane": 1, "kind": "tap"},
        ]
    )
    with pytest.raises(chartcheck.ChartInvalid, match="not sorted"):
        chartcheck.validate_chart(c)


def test_rejects_duplicate_note():
    c = make_chart(
        notes=[
            {"t_ms": 10, "lane": 0, "kind": "tap"},
            {"t_ms": 10, "lane": 0, "kind": "tap"},
        ]
    )
    with pytest.raises(chartcheck.ChartInvalid, match="duplicate note"):
        chartcheck.validate_chart(c)


def test_rejects_bad_content_hash():
    c = make_chart()
    c["content_hash"] = "deadbeef"
    with pytest.raises(chartcheck.ChartInvalid, match="content_hash"):
        chartcheck.validate_chart(c)


def test_rejects_tampered_content_hash():
    c = make_chart()
    c["content_hash"] = "a" * 64
    with pytest.raises(chartcheck.ChartInvalid, match="content_hash mismatch"):
        chartcheck.validate_chart(c)


# --- cross-check against the Python worker mirror (optional) -----------------
def _load_worker_schema():
    path = REPO_ROOT / "services" / "chart-worker" / "chart_worker" / "schema.py"
    if not path.is_file():
        return None
    try:
        import pydantic  # noqa: F401
    except ImportError:
        return None
    # schema.py uses `from __future__` + stdlib + pydantic only; load standalone.
    spec = importlib.util.spec_from_file_location("cw_schema", path)
    if not spec or not spec.loader:
        return None
    mod = importlib.util.module_from_spec(spec)
    try:
        # Register before exec so pydantic can resolve the model's forward
        # references (Difficulty/NoteKind) against the module namespace.
        import sys

        sys.modules[spec.name] = mod
        spec.loader.exec_module(mod)
        mod.Chart.model_rebuild()
    except Exception:
        return None
    return mod


def test_worker_pydantic_mirror_agrees_when_available():
    mod = _load_worker_schema()
    if mod is None:
        pytest.skip("worker schema mirror or pydantic unavailable")
    # A chart the independent verifier accepts must parse under the mirror.
    good = make_chart()
    mod.Chart.model_validate(good)
    # And one the verifier rejects (unsorted) must fail the mirror too.
    bad = make_chart(
        notes=[
            {"t_ms": 1000, "lane": 0, "kind": "tap"},
            {"t_ms": 10, "lane": 1, "kind": "tap"},
        ]
    )
    with pytest.raises(Exception):
        mod.Chart.model_validate(bad)
