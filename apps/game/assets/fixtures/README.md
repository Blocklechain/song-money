# Phase-2 gameplay fixture (SPEC §23)

An **original**, synthesized test song + its three auto-generated charts. Used by
the headless acceptance playthrough (`tests/acceptance_playthrough_test.gd`) and
the assembled gameplay scene (`scenes/game/game.tscn`). Synthesized tones only —
no third-party audio, no licensing concern (SPEC §23: "synthesized fixtures are
fine").

| File | What |
|---|---|
| `fixture_song.ogg` | 28 s, 120 BPM, 4-section original tone/beat track (Ogg Vorbis). |
| `fixture_easy.json` | Easy chart (low density), Phase-1 worker, `algorithm_version 1.0.0`. |
| `fixture_medium.json` | Medium chart (moderate density). |
| `fixture_hard.json` | Hard chart (higher density, rising in later sections). |
| `generate_fixture_charts.py` | The exact analysis+generation script used below. |

The charts are the **real** output of the Phase-1 chart worker
(`services/chart-worker`: `chart_worker.analysis.analyze_audio` →
`chart_worker.generate.generate_all_charts`), not hand-authored. Each note time,
offset, duration, `max_score` and `content_hash` is schema-valid
(`docs/CHART_FORMAT.md`) and loads through the Godot `ChartLoader`. Analysis found
tempo ≈ 117 BPM, 50 beats, 83 onsets → 13 / 84 / 97 notes (easy / medium / hard),
a genuine, musically-meaningful difficulty progression.

## Regenerating (deterministic)

### 1. Synthesize the audio with ffmpeg (original; clear transient onsets)

Three enveloped-pluck layers mixed: a 90 Hz kick on every beat (0.5 s) for the
whole song, a section-pitched melody pluck (220→262→294→330 Hz across four 7 s
sections), and a 1.1 kHz hi-hat on eighth-notes in the back half for a rising
density the hard chart picks up. ffmpeg's native `vorbis` encoder is experimental,
hence `-strict -2`, and the filtergraph forces `fltp`/stereo so it accepts the
`aevalsrc` output.

```bash
cd apps/game/assets/fixtures
ffmpeg -y \
  -f lavfi -i "aevalsrc=0.80*sin(2*PI*90*t)*exp(-16*mod(t\,0.5)):s=44100:d=28" \
  -f lavfi -i "aevalsrc=0.45*sin(2*PI*(220*between(t\,0\,7)+262*between(t\,7\,14)+294*between(t\,14\,21)+330*between(t\,21\,28))*t)*exp(-11*mod(t\,0.5)):s=44100:d=28" \
  -f lavfi -i "aevalsrc=0.22*sin(2*PI*1100*t)*exp(-40*mod(t\,0.25))*between(t\,14\,28):s=44100:d=28" \
  -filter_complex "[0:a][1:a][2:a]amix=inputs=3:normalize=0,alimiter=limit=0.95,aformat=sample_fmts=fltp:channel_layouts=stereo[out]" \
  -map "[out]" -c:a vorbis -strict -2 -q:a 6 fixture_song.ogg
```

### 2. Generate the three charts with the Phase-1 worker

```bash
cd services/chart-worker
./.venv/bin/python ../../apps/game/assets/fixtures/generate_fixture_charts.py \
  ../../apps/game/assets/fixtures/fixture_song.ogg \
  ../../apps/game/assets/fixtures
```

The script pins stable UUIDs for `song_id` / `chart_id` and asserts each chart's
`content_hash` matches the canonical serializer, so regeneration is byte-identical
(SPEC §6 determinism).

## Note

Playing this in headless Godot produces **no sound** (the dummy audio driver does
not advance `AudioStreamPlayer`); that is exactly why the acceptance test drives
the `Conductor` through a `ManualClockSource` instead of real playback (SPEC §5,
§23). On-device audio feel is a separate human gate.
