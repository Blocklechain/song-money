# tests/fixtures/ — test audio fixtures

Original, synthesized audio used by the integration + end-to-end tests
(SPEC §23: "synthesized fixtures are fine").

- `generate_fixture.py` — synthesizes a short **tone + click** track with ffmpeg
  (`lavfi` synthesis: an exponentially-decaying 1 kHz click at a fixed tempo over
  a low sine). The output is entirely generated — no sampled or third-party
  audio, so there is no licensing issue (SPEC §13). Given the same ffmpeg and the
  same arguments it is **byte-deterministic**, which the chart-determinism
  assertion relies on.
- `assets/` — scratch output directory (git-ignored). Tests generate fixtures
  into pytest temp dirs; nothing here needs to be committed.

Generate one by hand:

```bash
python3 tests/fixtures/generate_fixture.py assets/tone_click.wav --duration 6 --bpm 120
```

Each run also writes a `<file>.meta.json` sidecar (duration, bpm, sample rate,
sha256).
