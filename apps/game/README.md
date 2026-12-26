# apps/game — Mobile Game (Godot 4.7)

**Phase 2 — project skeleton in place.** The architecture seam (project config,
autoloads, core data classes, headless test harness) is built; gameplay
subsystems (Conductor/Judge/ScoreKeeper/GameFlow) are loadable stubs for the
named build agents to implement. See [`ARCHITECTURE.md`](ARCHITECTURE.md) for the
autoload API contract and [`scripts/README.md`](scripts/README.md) for the
per-agent task map.

The primary product surface (SPEC §2A, §4, §5, §7): a Godot 4.7 four-lane touch
rhythm game, iOS-first, Android-ready. Owns the dedicated audio timing clock
(§5), input-judgment engine, the ten reactive visualizers (§7), results/scoring
UI (§4), and the StoreKit IAP bridge (§10).

## Run the tests (headless)

```
godot --headless --path apps/game --script res://tests/run_tests.gd
```

Exit code 0 = all passed, 1 = any failure/load error. Open the project with
Godot **4.7.2**.

This app does **not** depend on the TypeScript packages at runtime. It consumes
a generated/mirrored contract (JSON schema / GDScript constants) produced from
`packages/contracts` so the chart format and enums stay in sync without pulling
TS into the Godot build (SPEC §17).

See `docs/CHART_FORMAT.md` and `docs/SCORING.md`.
