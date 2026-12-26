"""Cross-language canonical-hash fixture (SPEC §6, CHART_FORMAT.md).

Loads the SAME shared fixture the TypeScript contracts test uses
(``packages/contracts/test/fixtures/chart.sample.json``) and asserts the Python
canonicalizer produces the identical canonical JSON + content hash. If Python
and TS ever diverge, one side's test fails — a real finding, never papered over.
"""

from __future__ import annotations

import json
from pathlib import Path

import pytest

from chart_worker.generate.canonical import canonical_json, content_hash

_FIXTURE = (
    Path(__file__).resolve().parents[5]
    / "packages"
    / "contracts"
    / "test"
    / "fixtures"
    / "chart.sample.json"
)


@pytest.fixture(scope="module")
def fixture() -> dict:
    if not _FIXTURE.is_file():
        pytest.skip(f"shared fixture not found: {_FIXTURE}")
    return json.loads(_FIXTURE.read_text(encoding="utf-8"))


def test_python_canonical_json_matches_fixture(fixture: dict) -> None:
    assert canonical_json(fixture["chart"]).decode("utf-8") == fixture["expected_canonical_json"]


def test_python_content_hash_matches_fixture(fixture: dict) -> None:
    assert content_hash(fixture["chart"]) == fixture["expected_content_hash"]
