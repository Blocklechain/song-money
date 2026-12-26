#!/usr/bin/env python3
"""Generate the Phase-3 additional CATALOG fixtures for the Godot client (devx).

Three original, synthesized songs across genres / visualizers / tempos, each with
its three REAL worker-generated charts (``chart_worker.analysis.analyze_audio`` ->
``chart_worker.generate.generate_all_charts``) and a small playable Ogg master.
A ``catalog_manifest.json`` ties them together in the ``CatalogListResponse`` shape
from ``@songmoney/contracts`` so the client has a multi-row catalog for local dev
and offline browsing (SPEC §8). Synthesized tones only — no third-party audio,
no licensing concern (SPEC §13, §23). Charts are the real algorithm output, never
hand-authored or mocked (SPEC §24).

These songs mirror (by title / genre / visualizer) the ones the backend dev
seeder publishes into Postgres (``tests/fixtures/catalog_songs.py``); the audio is
independently synthesized here, so ids/charts are this fixture's own.

Run from the chart-worker venv (needs librosa etc.)::

    cd services/chart-worker
    ./.venv/bin/python ../../apps/game/assets/fixtures/catalog/generate_catalog.py

Deterministic: fixed UUIDs + a fixed ffmpeg synth, and each chart's content_hash
is asserted against the canonical serializer, so regeneration is byte-identical.
"""

from __future__ import annotations

import json
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

from chart_worker.analysis import analyze_audio
from chart_worker.generate import content_hash, generate_all_charts
from chart_worker.schema import Difficulty

OUT_DIR = Path(__file__).resolve().parent
SAMPLE_RATE = 44100
DIFF_ORDER = (Difficulty.EASY, Difficulty.MEDIUM, Difficulty.HARD)


@dataclass(frozen=True)
class Song:
    slug: str
    song_id: str
    artist_id: str
    title: str
    artist_name: str
    genre: str
    visualizer_mode: str
    bpm: int
    tone_hz: int
    duration_s: float


SONGS = (
    Song("neon_circuit", "c4a10900-1111-4a11-8a11-000000000001",
         "c4a10900-a111-4a11-8a11-000000000001", "Neon Circuit", "VIOLET WAVE",
         "synthwave", "bars", bpm=128, tone_hz=110, duration_s=8.0),
    Song("velvet_lull", "c4a10900-2222-4a22-8a22-000000000002",
         "c4a10900-a222-4a22-8a22-000000000002", "Velvet Lull", "Cyan Echo",
         "lofi", "waveform", bpm=84, tone_hz=98, duration_s=7.0),
    Song("prism_drive", "c4a10900-3333-4a33-8a33-000000000003",
         "c4a10900-a333-4a33-8a33-000000000003", "Prism Drive", "Magenta Signal",
         "house", "radial", bpm=124, tone_hz=147, duration_s=9.0),
)


def _synth_ogg(song: Song, ogg_path: Path) -> None:
    """A fixed-tempo click over a low sine, encoded to a small Ogg Vorbis master.
    Clear transient onsets give the analysis a real beat grid to chart."""
    beat = 60.0 / song.bpm
    click = f"0.6*sin(2*PI*1000*t)*exp(-30*(t-{beat:.6f}*floor(t/{beat:.6f})))"
    cmd = [
        "ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin", "-y",
        "-f", "lavfi", "-i", f"aevalsrc=exprs={click}:s={SAMPLE_RATE}:d={song.duration_s}",
        "-f", "lavfi", "-i", f"sine=frequency={song.tone_hz}:duration={song.duration_s}:sample_rate={SAMPLE_RATE}",
        "-filter_complex",
        "[0:a]volume=1.0[click];[1:a]volume=0.3[bass];"
        "[click][bass]amix=inputs=2:normalize=0,aformat=sample_fmts=fltp:channel_layouts=stereo[a]",
        "-map", "[a]", "-ar", str(SAMPLE_RATE), "-c:a", "vorbis", "-strict", "-2", "-q:a", "5",
        str(ogg_path),
    ]
    proc = subprocess.run(cmd, capture_output=True, text=True)
    if proc.returncode != 0:
        raise RuntimeError(f"ffmpeg failed for {song.slug}:\n{proc.stderr.strip()}")


def _popularity_seed() -> dict:
    # Offline fixtures carry no engagement signal, so the bounded indicator is the
    # honest 'new' tier (SPEC §8: never fabricate request counts).
    return {"tier": "new", "score": 0, "unique_players": 0}


def main() -> int:
    items = []
    for song in SONGS:
        song_dir = OUT_DIR / song.slug
        song_dir.mkdir(parents=True, exist_ok=True)
        ogg = song_dir / "master.ogg"
        _synth_ogg(song, ogg)

        chart_ids = {
            d: f"{song.song_id[:-3]}e{i+1}" for i, d in enumerate(DIFF_ORDER)
        }
        analysis = analyze_audio(str(ogg))
        charts = generate_all_charts(analysis, song_id=song.song_id, chart_ids=chart_ids, chart_version=1)

        difficulties = []
        duration_ms = None
        for d in DIFF_ORDER:
            ch = charts[d]
            doc = ch.model_dump(mode="json", exclude_none=True)
            assert doc["content_hash"] == content_hash(doc), f"hash mismatch {song.slug}/{d.value}"
            assert doc["note_count"] == len(doc["notes"])
            (song_dir / f"fixture_{d.value}.json").write_text(
                json.dumps(doc, indent=2) + "\n"
            )
            difficulties.append(d.value)
            duration_ms = doc["audio_duration_ms"]

        print(
            f"{song.title:14s} [{song.genre:9s}] "
            + " ".join(f"{d.value}={charts[d].note_count}" for d in DIFF_ORDER)
            + f"  dur={duration_ms}ms"
        )
        items.append({
            "song_id": song.song_id,
            "title": song.title,
            "artist": {"artist_id": song.artist_id, "display_name": song.artist_name},
            "genre": song.genre,
            "duration_ms": duration_ms,
            "cover_url": None,
            "preview_url": f"fixture://catalog/{song.slug}/master.ogg",
            "difficulties": difficulties,
            "popularity": _popularity_seed(),
            "unlock": {"unlocked": False, "source": None, "free_to_unlock": False},
            "visualizer_mode": song.visualizer_mode,
            "published_at": None,
        })

    manifest = {"items": items, "nextCursor": None}
    (OUT_DIR / "catalog_manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    print(f"wrote {len(items)} songs + catalog_manifest.json to {OUT_DIR}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
