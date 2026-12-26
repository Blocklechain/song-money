"""Guard the committed Phase-3 catalog fixtures (SPEC §8, §23).

The Godot client's additional catalog
(``apps/game/assets/fixtures/catalog/``) ships real worker-generated charts and a
``CatalogListResponse`` manifest. These checks keep them honest without needing
the worker venv or ffmpeg: every committed chart must be schema-valid per
``docs/CHART_FORMAT.md`` (which also recomputes + verifies its content_hash), the
difficulty progression must be monotonic, and the manifest must agree with the
charts actually on disk.
"""

from __future__ import annotations

import json
from pathlib import Path

import pytest

from lib import chartcheck

CATALOG = Path(__file__).resolve().parent.parent / "apps" / "game" / "assets" / "fixtures" / "catalog"
DIFFICULTIES = ("easy", "medium", "hard")


def _manifest() -> dict:
    return json.loads((CATALOG / "catalog_manifest.json").read_text(encoding="utf-8"))


def test_catalog_dir_exists_with_a_manifest():
    assert CATALOG.is_dir(), f"catalog fixtures missing: {CATALOG}"
    assert (CATALOG / "catalog_manifest.json").is_file()
    assert len(_manifest()["items"]) >= 2, "catalog should have multiple songs (SPEC §8)"


def test_manifest_items_match_the_contract_shape():
    m = _manifest()
    assert m["nextCursor"] is None
    genres = set()
    for item in m["items"]:
        for key in ("song_id", "title", "artist", "difficulties", "popularity", "unlock", "visualizer_mode"):
            assert key in item, f"{item.get('title')!r} missing {key}"
        assert item["artist"]["artist_id"] and item["artist"]["display_name"]
        assert item["difficulties"], "a catalog song must expose at least one difficulty"
        # bounded, non-fabricated popularity for offline fixtures (SPEC §8)
        assert item["popularity"]["tier"] == "new" and item["popularity"]["unique_players"] == 0
        assert item["unlock"]["unlocked"] is False
        genres.add(item["genre"])
    assert len(genres) >= 2, "catalog should span multiple genres (SPEC §8)"


@pytest.mark.parametrize("song_dir", sorted(p for p in CATALOG.glob("*") if p.is_dir()))
def test_each_songs_charts_are_valid_versioned_and_monotonic(song_dir: Path):
    counts: dict[str, int] = {}
    song_ids: set[str] = set()
    for difficulty in DIFFICULTIES:
        chart_path = song_dir / f"fixture_{difficulty}.json"
        assert chart_path.is_file(), f"{song_dir.name}: missing {difficulty} chart"
        chart = json.loads(chart_path.read_text(encoding="utf-8"))
        chartcheck.validate_chart(chart)  # schema + content_hash (raises if bad)
        assert chart["difficulty"] == difficulty
        assert chart["chart_version"] >= 1
        assert chart["note_count"] > 0
        counts[difficulty] = chart["note_count"]
        song_ids.add(chart["song_id"])
    assert len(song_ids) == 1, "all three charts must belong to one song"
    assert counts["easy"] <= counts["medium"] <= counts["hard"], f"non-monotonic: {counts}"


def test_manifest_agrees_with_the_charts_on_disk():
    for item in _manifest()["items"]:
        # preview_url points at a master that exists under the song's folder.
        slug = item["preview_url"].split("/")[-2]
        song_dir = CATALOG / slug
        assert song_dir.is_dir(), f"manifest references missing song dir {slug!r}"
        on_disk = {d for d in DIFFICULTIES if (song_dir / f"fixture_{d}.json").is_file()}
        assert set(item["difficulties"]) == on_disk, (
            f"{item['title']}: manifest difficulties {item['difficulties']} != charts {sorted(on_disk)}"
        )
        # the manifest song_id matches the charts' song_id
        easy = json.loads((song_dir / "fixture_easy.json").read_text(encoding="utf-8"))
        assert easy["song_id"] == item["song_id"]
