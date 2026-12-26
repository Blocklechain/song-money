# SignalBus (autoload singleton) — the single cross-subsystem event hub.
#
# Registered as the autoload `SignalBus`. Subsystems that must not hold hard
# references to each other (Conductor, Judge, ScoreKeeper, GameFlow, UI,
# visualizers) emit and connect here instead. This keeps the dependency graph a
# star, not a web, and lets tests drive subsystems by firing/observing signals.
#
# NOTE: no `class_name` on purpose — an autoload already exposes the global name
# `SignalBus`, and a matching `class_name` would collide. Access it as `SignalBus`.
#
# Ownership: this contract (the signal set + payloads) is owned by the
# architecture lead. Build agents connect/emit; they must not add signals here
# without updating ARCHITECTURE.md.
extends Node

# --- Timing / Conductor (SPEC §5) ------------------------------------------
# Emitted once audio playback has actually begun for the active chart.
signal song_started(chart: Chart)
# Emitted when the song reaches its end (audio finished / final note passed).
signal song_finished(chart: Chart)
# Beat tick from the Conductor's beat grid (optional; visualizer/UI pulse).
signal beat(beat_index: int)
# Playback was paused / resumed / restarted / seeked.
signal song_paused()
signal song_resumed()
signal song_restarted()
signal song_seeked(song_time_ms: float)

# --- Judgment (SPEC §4) -----------------------------------------------------
# A note was judged for a player hit. `judgment` is a JudgmentWindows.Judgment.
signal note_judged(lane: int, judgment: int, delta_ms: float, note_index: int)
# A note expired unhit.
signal note_missed(lane: int, note_index: int)

# --- Scoring (SPEC §4) ------------------------------------------------------
signal score_changed(score: int)
signal combo_changed(combo: int)
signal combo_broken(at_combo: int)

# --- Flow (SPEC §2A) --------------------------------------------------------
# GameFlow state transition; `from` / `to` are GameFlow.State values.
signal flow_state_changed(from_state: int, to_state: int)

# --- Calibration / config (SPEC §5) ----------------------------------------
# User calibration/config changed; payload is the live GameConfig.
signal calibration_changed(config: GameConfig)
