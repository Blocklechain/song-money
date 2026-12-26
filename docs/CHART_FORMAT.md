# Chart Format — song.money Rhythm

The authoritative on-disk/on-wire shape of a generated rhythm chart (SPEC §6).
The **schema of record** is `packages/contracts` (`Chart`, `ChartNote`); the
Python worker mirrors it in `chart_worker/schema.py` and the Godot client
consumes a generated mirror (JSON schema / GDScript constants). All three MUST
agree.

## JSON shape

```json
{
  "chart_id": "11111111-1111-4111-8111-111111111111",
  "song_id": "22222222-2222-4222-8222-222222222222",
  "difficulty": "easy",
  "algorithm_version": "1.0.0",
  "chart_version": 1,
  "audio_duration_ms": 183000,
  "offset_ms": 120,
  "lanes": 4,
  "notes": [
    { "t_ms": 500, "lane": 0, "kind": "tap" },
    { "t_ms": 1000, "lane": 2, "kind": "tap" }
  ],
  "max_score": 1000000,
  "note_count": 2,
  "content_hash": "<sha-256 hex, 64 chars>"
}
```

## Fields

| Field | Type | Meaning |
|---|---|---|
| `chart_id` | uuid | Unique id of this chart row. |
| `song_id` | uuid | The song this chart belongs to. |
| `difficulty` | `easy` \| `medium` \| `hard` | Difficulty tier (SPEC §6). |
| `algorithm_version` | string | Generator identity; determinism key. Bump on any change that alters output for the same audio. |
| `chart_version` | int ≥ 1 | Monotonic per `(song, difficulty)` publish version. Published charts are immutable (SPEC §6); re-generation creates a new version. |
| `audio_duration_ms` | int ≥ 1 | Duration of the analyzed (transcoded) audio. |
| `offset_ms` | int | Sync offset applied before note times (leading silence / calibration). May be negative. |
| `lanes` | `4` | Fixed four-lane layout (SPEC §4). Explicit so clients never assume. |
| `notes` | ChartNote[] | The note events, **sorted ascending by `t_ms`**. |
| `max_score` | int ≥ 0 | Maximum achievable raw score, for normalized comparison (SPEC §4). |
| `note_count` | int ≥ 0 | MUST equal `notes.length`. |
| `content_hash` | sha-256 hex | Identity + cache key over the canonical serialization. |

### ChartNote

| Field | Type | Meaning |
|---|---|---|
| `t_ms` | int ≥ 0 | Hit time in ms from the start of offset-corrected audio. |
| `lane` | int 0..3 | Target lane. |
| `kind` | `tap` \| `hold` | `tap` only in algorithm v1; `hold` reserved. |
| `d_ms` | int ≥ 0, optional | Hold duration; omitted/0 for taps. |

## Validity rules (enforced by the schema — SPEC §6)

A chart is **rejected** (server) and **never trusted** (client) unless:

1. `note_count === notes.length`.
2. `lanes === 4`; every `lane` is in `0..3`.
3. Every `t_ms ≥ 0` and `t_ms ≤ audio_duration_ms` (no notes outside audio).
4. For holds, `t_ms + d_ms ≤ audio_duration_ms`.
5. Notes are sorted ascending by `t_ms` (enables streaming playback; no re-sort
   on device).
6. No duplicate note at the same `(t_ms, lane)` (no unintended overlaps).
7. `content_hash` is 64 lowercase hex chars.

Additional **generation-time quality requirements** (SPEC §6) that the chart
generator enforces but the schema does not re-check per note: no impossible
input sequences, no excessive density, no long identical-lane runs unless
musically justified, musically meaningful difficulty progression, deterministic
lane assignment via a seeded generator. These are verified by the worker's
quality-validation step (pipeline state 12) and covered by chart-determinism /
chart-validity tests (SPEC §23).

## The one chart engine (`algorithm_version = 1.0.0`)

There is exactly **one** analysis + generation engine (SPEC §6, §22):

- **Analysis (pipeline state 8):** `chart_worker.analysis.analyze_audio` — a
  **librosa** feature extractor (tempo, beat grid, estimated downbeats, onsets +
  transient strength, coarse spectral bands, leading-silence offset, coarse
  sections) at a pinned `ANALYSIS_SAMPLE_RATE` and fixed frame parameters.
- **Generation (pipeline states 9–11):** `chart_worker.generate.generate_all_charts`
  — a quality-aware generator (difficulty-specific density/spacing, timbre-
  correlated lanes, bounded same-lane runs, occasional chords) that takes the
  `AudioAnalysis` and emits three schema-valid charts.
- **Canonical hash:** `chart_worker.generate.canonical.content_hash` is the one
  serializer, mirrored byte-for-byte by `packages/contracts` `chartContentHash`
  (`src/canonical.ts`) and guarded by the shared fixture test
  (`packages/contracts/test/fixtures/chart.sample.json`, exercised from both TS
  and Python).

The pipeline (`chart_worker.pipeline`) owns only the ffmpeg
transcode/preview/probe, the §18 state machine, the ports, and persistence — it
calls the engine above and has **no** generator of its own. (A superseded
inline numpy analyzer + duplicate generator were removed during integration.)

**Why librosa, not a numpy analyzer:** librosa's beat/onset/STFT routines are
deterministic for a given input array + parameters (no RNG), verified
reproducible across repeated runs on the same machine (identical `content_hash`
over 3× full generation on one fixture; see the determinism tests). The
transcode that feeds it is byte-deterministic for identical input + ffmpeg
settings, so the whole audio→chart path is reproducible.

## Determinism (SPEC §6)

Same audio + same `algorithm_version` ⇒ a chart whose **audio-derived structure
is byte-identical** (note timings, counts, offset, duration) and whose
`content_hash` is reproducible for the **same** `(song_id, difficulty,
chart_version)`. Lane assignment uses a PRNG seeded from a stable key that
includes `song_id` + `difficulty` + `algorithm_version`, so two *different*
songs that happen to share identical audio get the same note timings but their
own lane patterns — while regenerating the *same* song is byte-identical. Charts
are generated once on the server, cached, and distributed; the device never
re-analyzes.

`algorithm_version` is **`1.0.0`** for this engine. Any change to the analysis
parameters, the generator, or the canonical serializer that alters output for
the same audio MUST bump it (and is a chart-format change).

## Content hash

`content_hash = sha256( canonical_json )`, where `canonical_json` is the chart
object **excluding** `content_hash` itself, with object keys sorted and no
insignificant whitespace, UTF-8 encoded. The TS and Python mirrors MUST produce
the identical canonical form so a chart generated by the worker verifies under
the TS schema. (Canonicalizer is provided by the chart-generation agent and
covered by a cross-language fixture test.)

## Versioning & immutability

- A published `(song, difficulty, chart_version)` is immutable. Gameplay
  sessions bind to a specific `chart_id`/`chart_version` so leaderboards compare
  like with like (SPEC §16).
- Re-generation (new algorithm version, artist re-upload) produces a new
  `chart_version`; the previous versions remain in `chart_versions` history.
