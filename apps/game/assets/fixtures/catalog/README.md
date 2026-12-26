# Phase-3 catalog fixtures (SPEC §8, §23)

A small, multi-song **catalog** for the Godot client to browse offline / in local
dev: three original, synthesized songs across genres, visualizers and tempos,
each with its three **real** Phase-1-worker charts and a short playable Ogg
master.

| Song | Genre | Visualizer | Charts (easy/med/hard notes) |
|---|---|---|---|
| Neon Circuit | synthwave | bars | 5 / 21 / 23 |
| Velvet Lull | lofi | waveform | 9 / 11 / 13 |
| Prism Drive | house | radial | 5 / 23 / 24 |

```
catalog/
  catalog_manifest.json      # CatalogListResponse ({ items: CatalogSong[], nextCursor })
  <slug>/master.ogg          # short synthesized Ogg Vorbis master (playable)
  <slug>/fixture_easy.json   # real worker charts (CHART_FORMAT.md shape)
  <slug>/fixture_medium.json
  <slug>/fixture_hard.json
  generate_catalog.py        # the exact (deterministic) generator
```

The charts are the genuine output of the chart worker
(`chart_worker.analysis.analyze_audio` → `chart_worker.generate.generate_all_charts`),
not hand-authored: every note time, offset, duration, `max_score` and
`content_hash` is schema-valid (`docs/CHART_FORMAT.md`), the difficulty
progression is monotonic (easy ≤ medium ≤ hard), and each `content_hash` is
asserted against the canonical serializer, so regeneration is byte-identical
(SPEC §6 determinism). Audio is synthesized tones only — no third-party audio,
no licensing concern (SPEC §13, §23).

These songs mirror (by title / genre / visualizer) the ones the backend dev
seeder publishes into Postgres via the real pipeline
(`tests/fixtures/catalog_songs.py`); the audio here is independently synthesized,
so the ids and charts are this fixture's own. The committed files are validated
by `tests/test_catalog_fixtures.py`.

## Regenerating

```bash
cd services/chart-worker
./.venv/bin/python ../../apps/game/assets/fixtures/catalog/generate_catalog.py
```

(Needs the chart-worker venv — `scripts/run-worker.sh --once` builds it — and
ffmpeg with the experimental `vorbis` encoder, hence `-strict -2`.)
