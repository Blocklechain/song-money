# scripts/ — the autoload seam contract

This is the quick index for build agents. The **authoritative** API contract
(methods, signals, semantics, ownership) lives in
[`../ARCHITECTURE.md`](../ARCHITECTURE.md). Read it before implementing a stub.

## What is already done (owned by the architecture lead — do not change silently)

- `core/signal_bus.gd` — **SignalBus** autoload (cross-subsystem signal hub).
- `core/calibration_store.gd` — **CalibrationStore** autoload (persists GameConfig
  to `user://calibration.json`, broadcasts `calibration_changed`).
- `core/chart.gd`, `core/chart_note.gd`, `core/difficulty.gd`, `core/note_kind.gd`
  — data classes mirroring `packages/contracts` / `docs/CHART_FORMAT.md`.
- `core/chart_loader.gd` — JSON → validated `Chart` (every SPEC §6 validity rule).
- `core/judgment_windows.gd`, `core/game_config.gd` — Resources.

## What you implement (each is a loadable STUB today; keep the signatures)

| File | Autoload | Agent | Contract |
|---|---|---|---|
| `conductor/conductor.gd` | `Conductor` | audio-timing | ARCHITECTURE.md § Conductor — audio-position-driven, drift-free music clock (SPEC §5). |
| `judgment/judge.gd` | `Judge` | gameplay | ARCHITECTURE.md § Judge — pure hit→judgment mapping (SPEC §4). |
| `scoring/score_keeper.gd` | `ScoreKeeper` | scoring | ARCHITECTURE.md § ScoreKeeper — deterministic, normalized score (SPEC §4). |
| `flow/game_flow.gd` | `GameFlow` | gameplay/UI | ARCHITECTURE.md § GameFlow — scene/flow state machine (SPEC §2A). |

## Rules

1. Access autoloads by name (`Conductor.song_time_ms()`), never `preload` them.
2. Autoload scripts have **no `class_name`** (would collide with the global).
3. Keep timing/judgment/scoring logic a **pure function** of its inputs so it is
   testable without a renderer (SPEC §5, §23). Put a `*_test.gd` beside your work.
4. Do not change a public signature/signal/semantics without updating
   `ARCHITECTURE.md` in the same change — other agents compile against it.
5. `net/` holds the REST/download/auth layer (Phase 3+); no gameplay-timing code.

## Run the tests

```
godot --headless --path apps/game --script res://tests/run_tests.gd
```
Exit 0 = all passed; exit 1 = a failure or load error.
