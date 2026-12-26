# apps/game — Godot Architecture (Phase 2 skeleton)

**Owner:** architecture/integration lead. **Engine:** Godot **4.7.2** (pinned,
SPEC §17). **Target:** iOS-first, Android-ready; portrait, four-lane touch
rhythm game (SPEC §2A, §4). This document is the **contract** every Phase-2
build agent implements against. Do not change an autoload name, a public method
signature, a signal, or its documented semantics without updating this file —
the whole client is wired through these seams.

Standalone project: ignore the surrounding `blockle/AGENTS.md`. Chart format and
enums are mirrored from `packages/contracts` (`docs/CHART_FORMAT.md`); the Godot
client never depends on the TypeScript runtime (SPEC §17).

## Folder layout

```
apps/game/
  project.godot          # Godot 4.7, mobile renderer, portrait, autoloads, input map  (OWNED: lead)
  icon.svg
  scenes/                # scene tree (.tscn). boot.tscn is main_scene.
    boot.tscn / boot.gd  # entry; confirms autoloads, arms GameFlow navigation, → splash
    flow/splash.tscn     # cinematic splash; brief, then → song select
    flow/song_select.tscn# minimal song + difficulty select (one bundled fixture) → gameplay
    game/game.tscn       # assembled gameplay loop (count-in → play → results)
  scripts/
    core/                # shared data + two owned autoloads (OWNED: lead)
      chart.gd           # class_name Chart
      chart_note.gd      # class_name ChartNote
      difficulty.gd      # class_name Difficulty  (enum + string mirror)
      note_kind.gd       # class_name NoteKind    (enum + string mirror)
      chart_loader.gd    # class_name ChartLoader (JSON -> validated Chart)
      judgment_windows.gd# class_name JudgmentWindows (Resource)
      game_config.gd     # class_name GameConfig (Resource; persisted settings)
      calibration_store.gd  # autoload CalibrationStore (owns GameConfig IO)
      signal_bus.gd      # autoload SignalBus (cross-subsystem signals)
    conductor/conductor.gd   # autoload Conductor   (STUB -> audio-timing agent)
    judgment/judge.gd        # autoload Judge       (STUB -> gameplay agent)
    scoring/score_keeper.gd  # autoload ScoreKeeper (STUB -> scoring agent)
    flow/game_flow.gd        # autoload GameFlow    (STUB -> gameplay/UI agent)
    net/                 # REST client, download cache, auth (Phase 3+)
  assets/                # audio/art/shaders
  tests/                 # headless test harness + *_test.gd suites
    run_tests.gd  test_base.gd  fixtures/chart.sample.json
```

## Autoloads (singletons)

Registered in `project.godot` **in this order** (initialisation order matters —
`SignalBus` and `CalibrationStore` come first so the subsystems can read them in
their own `_ready`):

| Autoload | Script | Owner | Status |
|---|---|---|---|
| `SignalBus` | `scripts/core/signal_bus.gd` | lead | **implemented** |
| `CalibrationStore` | `scripts/core/calibration_store.gd` | lead | **implemented** |
| `Conductor` | `scripts/conductor/conductor.gd` | audio-timing agent | **implemented** (Phase 2) |
| `Judge` | `scripts/judgment/judge.gd` | gameplay agent | **implemented** (Phase 2) |
| `ScoreKeeper` | `scripts/scoring/score_keeper.gd` | scoring agent | **implemented** (Phase 2) |
| `GameFlow` | `scripts/flow/game_flow.gd` | gameplay/UI agent | **implemented** (Phase 2) |

> Autoload scripts intentionally carry **no `class_name`** — the autoload already
> exposes a global (`Conductor`, `Judge`, …) and a matching `class_name` would
> collide. Access them by the autoload name. All six are implemented as of
> Phase 2; keep the documented signatures/semantics when changing them.

---

### `Conductor` — authoritative music clock (SPEC §5, CRITICAL)

Audio-position-driven, **drift-free**, correct across pause/resume/restart/seek.
Frame time (`_process` delta) is **never** the clock. Derive it from the audio
playback position and compensate for output latency + chart offset + device
calibration:

```
raw   = AudioStreamPlayer.get_playback_position()
      + AudioServer.get_time_since_last_mix()
      - AudioServer.get_output_latency()
song_time_ms = raw*1000 - chart.offset_ms + CalibrationStore.audio_latency_ms()
```

`song_time_ms()` must be a **pure read** so timing can be unit-tested without a
renderer (SPEC §5, §23). No drift over a full song.

**Public API**

| Member | Signature | Semantics |
|---|---|---|
| `song_time_ms()` | `-> float` | Authoritative song position (ms), offset- and latency-compensated. Call every frame / from tests. |
| `raw_audio_time_ms()` | `-> float` | Uncompensated audio position (ms); diagnostics/calibration. |
| `start(chart, audio)` | `(Chart, AudioStream) -> void` | Reset clock, begin playback; emits `started` once audio is actually mixing. |
| `pause()` | `-> void` | Pause audio + freeze clock; emits `paused`. |
| `resume()` | `-> void` | Resume from the paused position; emits `resumed`. |
| `restart()` | `-> void` | Restart current chart from 0. |
| `seek(ms)` | `(float) -> void` | Move audio + clock to `ms`; emits `seeked(ms)`. |
| `stop()` | `-> void` | Stop + clear `is_playing`/`is_paused`. |
| `is_playing` | `bool` | read-only state. |
| `is_paused` | `bool` | read-only state. |
| `chart` | `Chart` | current chart (read-only to consumers). |

**Signals:** `started(chart)`, `finished(chart)`, `beat(beat_index:int)`
(optional pulse source), `paused()`, `resumed()`, `seeked(song_time_ms:float)`.

### `Judge` — input-judgment engine (SPEC §4)

Maps a lane tap at a given `song_time_ms` to the nearest eligible chart note and
a `JudgmentWindows.Judgment`; expires unhit notes as MISS. Core math must be a
**pure function** of `(chart, JudgmentWindows, input time)` for renderer-free
tests (SPEC §23).

| Member | Signature | Semantics |
|---|---|---|
| `setup(chart, windows)` | `(Chart, JudgmentWindows) -> void` | Arm for a chart; reset per-note hit state. |
| `judge_hit(lane, song_time_ms)` | `(int, float) -> Dictionary` | Consume nearest eligible note in `lane`. Returns `{judgment:int, note_index:int, delta_ms:float}`; `note_index == -1`, `judgment == NONE` when nothing is in range. Emits `note_judged`. |
| `process_time(song_time_ms)` | `(float) -> void` | Expire notes past `t_ms + miss window` as MISS (emit `note_missed`). Call once per frame. |
| `windows` | `JudgmentWindows` | active window set. |

**Signals:** `note_judged(lane:int, judgment:int, delta_ms:float, note_index:int)`,
`note_missed(lane:int, note_index:int)`. (`judgment` is a `JudgmentWindows.Judgment`.)

### `ScoreKeeper` — scoring + combo + accuracy (SPEC §4, docs/SCORING.md)

Deterministic given the judged events; normalized against `chart.max_score` so
two players on the same `chart_id` compare meaningfully (SPEC §4, §16). This is
the **local/presentational** mirror — the ranked score is recomputed
server-side; the client score is never trusted.

| Member | Signature | Semantics |
|---|---|---|
| `reset(chart)` | `(Chart) -> void` | Zero all counters for a new attempt; store `chart.max_score` denominator. |
| `apply(judgment)` | `(int) -> void` | Fold one `JudgmentWindows.Judgment` into score/combo/accuracy/tallies; emit signals. |
| `grade()` | `-> String` | Letter grade `D`..`S` (thresholds in SCORING.md). |
| `is_full_combo()` | `-> bool` | No misses. |
| `is_perfect_play()` | `-> bool` | All Perfects. |
| `score`/`combo`/`max_combo` | `int` | read-only state. |
| `accuracy` | `float` | 0..1. |
| `counts` | `Dictionary` | `{perfect,great,good,miss}`. |

**Signals:** `score_changed(score:int)`, `combo_changed(combo:int)`,
`combo_broken(at_combo:int)`.

### `GameFlow` — scene/flow state machine + gameplay loop (SPEC §2A, §4)

Two deliberately separate layers: the high-level **screen** (`State`) the player
is on, and the inner **gameplay loop** (`PlayState`) while on the PLAYING screen.
GameFlow owns the count-in (a UI pre-roll, **not** the music clock — SPEC §5),
the "Conductor end AND every note resolved" completion rule, and the active-
attempt context (chart + audio). It reaches the subsystems only through their
documented public API.

**Screen layer (original contract)**

| Member | Signature | Semantics |
|---|---|---|
| `State` | enum | `BOOT, SPLASH, MENU, DISCOVER, SONG_SELECT, DIFFICULTY_SELECT, CALIBRATION, PLAYING, RESULTS` + (Phase 3, appended) `SONG_DETAIL, WALLET, STORE`. New members are appended so every pre-existing value is unchanged. |
| `to_state(next)` | `(int) -> void` | Set `state`, emit `state_changed` + `SignalBus.flow_state_changed`; when navigation is armed, swap in the state's full-screen view (below). |
| `start_song(chart, audio)` | `(Chart, AudioStream) -> void` | Arm Judge + ScoreKeeper, move the screen to `PLAYING`, begin the count-in. |
| `state` | `int` | current `State` (read-only). |
| **Signal** `state_changed(from, to)` | `(int, int)` | screen transition. |

**Gameplay-loop layer (additive — Phase 2)**

| Member | Signature | Semantics |
|---|---|---|
| `PlayState` | enum | `IDLE, COUNTDOWN, PLAYING, PAUSED, COMPLETE` — the inner loop while on the PLAYING screen. |
| `play_state` | `int` | current `PlayState` (read-only). |
| `last_results` | `Dictionary` | the most recent completed-attempt summary (see below); `{}` until a song completes. Read by the results screen. |
| `pause()` / `resume()` | `-> void` | freeze / unfreeze via `Conductor`; `PLAYING ⇄ PAUSED`. Guarded (no-op unless valid). |
| `restart()` | `-> void` | restart the current attempt from the top (valid from PLAYING/PAUSED/COMPLETE); re-runs the count-in. |
| `quit_to_menu()` | `-> void` | abandon the attempt, `PlayState → IDLE`, screen `→ SONG_SELECT`. |
| **Signal** `play_state_changed(from, to)` | `(int, int)` | inner-loop transition. |
| **Signal** `countdown_tick(count)` | `(int)` | count-in tick: `3 → 2 → 1 → 0` (`0` == "GO", the instant playback begins). UI only. |
| **Signal** `song_complete(summary)` | `(Dictionary)` | song finished **and** every note resolved; `summary` == `last_results`. GameFlow also moves the screen to `RESULTS`. |

`last_results` / `song_complete` summary keys: `chart_id, song_id, difficulty,
note_count, notes_resolved, score, accuracy, grade, max_combo, counts,
full_combo, perfect_play`.

**Navigation (scene-swap) layer**

`to_state` swaps full-screen view scenes only once **armed** by
`enable_navigation()` (called once by `boot.gd` in the running game; never by
tests, so `to_state` stays signals + state in headless suites). Views per state:
`SPLASH → scenes/flow/splash.tscn`, `SONG_SELECT → scenes/flow/song_select.tscn`,
`PLAYING → scenes/game/game.tscn`. `RESULTS` has **no** view — the gameplay scene
presents results internally, so `to_state(RESULTS)` performs no swap. The swap is
skipped when the target view is already showing (so `start_song`'s own
`to_state(PLAYING)` never reloads the gameplay scene mid-attempt).

| Member | Signature | Semantics |
|---|---|---|
| `enable_navigation()` | `-> void` | arm live scene swapping (idempotent). |
| `is_navigation_enabled()` | `-> bool` | whether `to_state` swaps scenes. |
| `pending_difficulty` | `String` | difficulty the song-select screen chose; read by the gameplay scene's `_ready` to autostart that chart. |

Launch path: `boot.tscn` (main scene) → `splash` → `song_select` →
`game.tscn` (plays the chosen difficulty → internal results overlay) →
`song_select`.

### `CalibrationStore` — persisted settings (SPEC §5) — **implemented**

Owns a `GameConfig`, reads/writes `user://calibration.json`, broadcasts
`SignalBus.calibration_changed(config)` on every mutation.

Methods: `load_config()`, `save_config() -> bool`, `reset()`,
`set_audio_latency_ms(v)`, `set_visual_offset_ms(v)`, `set_note_speed(v)`,
`set_reduced_effects(b)`, and reads `audio_latency_ms()`, `visual_offset_ms()`,
`note_speed()`. Property `config: GameConfig`.

### `SignalBus` — cross-subsystem signals — **implemented**

The star hub so subsystems never hard-reference each other. Signals:
`song_started/finished`, `beat`, `song_paused/resumed/restarted/seeked`,
`note_judged`, `note_missed`, `score_changed`, `combo_changed`, `combo_broken`,
`flow_state_changed`, `calibration_changed`. (Conductor/Judge/ScoreKeeper also
expose their own local signals; whether a subsystem re-emits onto SignalBus is
its choice, but UI/visualizers should prefer subscribing to SignalBus.)

## Core data classes (`scripts/core/`)

Snake_case fields byte-identical to `packages/contracts` / `docs/CHART_FORMAT.md`
so server JSON deserializes without remapping.

- **`Chart`** — full immutable chart; `const LANE_COUNT := 4`; `to_dict()`.
- **`ChartNote`** — `t_ms, lane, kind, d_ms`; `end_ms()`, `is_hold()`, `to_dict()`, `from_dict()`.
- **`Difficulty`** — `Tier{EASY,MEDIUM,HARD}` + string mirror/validation.
- **`NoteKind`** — `Kind{TAP,HOLD}` + string mirror/validation.
- **`ChartLoader`** — `load_from_file(path)`, `parse(json)`, `from_dict(dict)`,
  each returning `{ok:bool, chart:Chart|null, error:String}`. Enforces every
  CHART_FORMAT.md validity rule (note_count, lane bounds, within-duration, sort,
  no duplicates, hex content_hash, valid difficulty/kind) so the client never
  trusts an invalid chart (SPEC §6).
- **`JudgmentWindows`** (Resource) — configurable Perfect/Great/Good/Miss ms
  windows; defaults 25 / 55 / 95 / 140 ms (documented in the script and
  docs/SCORING.md); `judge(delta_ms) -> Judgment`, `hit_window_ms()`.
- **`GameConfig`** (Resource) — `audio_latency_ms`, `visual_offset_ms`,
  `note_speed`, `reduced_effects`; `to_dict()`/`from_dict()`/`clamp_values()`.

## Input map (`project.godot [input]`)

`lane_0 lane_1 lane_2 lane_3` (keyboard D/F/J/K for desktop dev; real device
input is multitouch mapped to lane regions by the gameplay scene), `touch`
(generic `InputEventScreenTouch`), `pause` (Esc), `confirm` (Enter). Keep these
action names stable — Judge and the gameplay scene bind to them.

## Display / renderer

Mobile renderer (`rendering_method=mobile`), portrait
(`window/handheld/orientation=1`), 1080×1920 design resolution,
`stretch/mode=canvas_items`, `aspect=expand` (readable across phone aspect
ratios). `emulate_touch_from_mouse=true` for desktop dev.

> Orientation note (Phase-7 iOS-export pass): this setting is a Godot-4 **int
> enum** (`1` = Portrait), not the legacy string `"portrait"`. The iOS exporter
> coerces `int(value)`, and `int("portrait")` is `0` = Landscape — so the string
> form shipped the portrait game as **landscape** in the generated Info.plist.
> It is now the integer `1`; the headless iOS export emits a single
> `UISupportedInterfaceOrientations = UIInterfaceOrientationPortrait`.

## Phase 3 — Catalog & Economy (game-side foundation)

Built ON the Phase-2 nav layer + autoloads; the gameplay/PLAYING path is
untouched. Everything here lives under `apps/game` and talks to the backend only
through `services/api` DTOs (`@songmoney/contracts`) — mirrored, never redefined.

### New autoloads (registered after `GameFlow` in `project.godot`)

| Autoload | Script | Role |
|---|---|---|
| `Api` | `scripts/net/api_client.gd` | The single HTTP gateway (catalog/wallet/unlocks/IAP/entitlements/auth). Returns an `ApiResult` per call. Base URL from `ApiConfig` (env `SONGMONEY_API_BASE_URL` → `user://api_config.json` → LOCAL-DEV default `http://localhost:8787`). Persists the auth session to `user://session.json`. OFFLINE/FIXTURE mode serves bundled fixtures via `OfflineBackend` (labelled `Source.FIXTURE`) and **refuses** `validate_purchase` (receipts verify server-side only — SPEC §10). Lazy-init (does not rely on `_ready`). |
| `Catalog` | `scripts/catalog/catalog_service.gd` | Typed facade over discovery: `fetch_page(opts)`, `fetch_song(id)`, `fetch_preview(id)` → `CatalogDTO` mirrors. `build_query(opts)` is pure. |
| `Economy` | `scripts/economy/economy_service.gd` | Typed facade over the token economy: `refresh_wallet()`, `unlock(song_id)`, `load_store()`, `purchase(product)`; holds the `StoreProvider`. Caches the last server wallet (presentational; server-authoritative). |

> The three services' network methods are coroutines — always `await` them. In
> OFFLINE mode they resolve without suspending, so `await` completes in the same
> call (this is what makes the headless suites deterministic).

### DTO mirrors (`scripts/net/dto/`, snake_case, like the Phase-2 `Chart`)

Grouped under one `class_name` each with inner classes + static `from_dict`:
`CatalogDTO` (`ArtistRef, Popularity, UnlockStatus, DifficultyInfo, Song,
SongDetail, SongPreview, ListPage`), `WalletDTO` (`Balance, Entitlement,
Wallet`), `StoreDTO` (`Product, StoreCatalog, Grant, ValidateResult`),
`EconomyDTO` (`UnlockResult, SuperUpload, PublishEligibility, PublishResult`),
`AuthDTO` (`User, Session, AuthResult`). `DtoUtil` holds defensive readers.

### IAP seam (`scripts/economy/store_provider.gd`)

`StoreProvider` turns a chosen product into a verification **request body**;
the **server** decides the outcome (never the client — SPEC §10).
`DevStoreProvider` (clearly labelled) builds a `DEV-SANDBOX.<base64url>` receipt
for local dev against a dev server; `AppleStoreProvider` is the production
StoreKit stub and reports `is_available() == false` until the iOS plugin is
wired (the reality gate) — it never mocks a real purchase as success.

### GameFlow nav EXTENSION (additive)

`State` gains `SONG_DETAIL, WALLET, STORE` (appended). `_VIEWS` gains the four
Phase-3 view slots; `register_view(state, path)` + `_view_for(state)` let later
build agents add screens without editing `game_flow.gd`. `RESULTS` still has no
view. New handoff var `pending_song_id` (mirrors `pending_difficulty`): the
catalog card sets it and `to_state(SONG_DETAIL)`; the detail screen reads it in
`_ready`. Views: `DISCOVER → scenes/catalog/catalog.tscn`, `SONG_DETAIL →
scenes/catalog/song_detail.tscn`, `WALLET → scenes/economy/wallet.tscn`, `STORE
→ scenes/economy/store.tscn`.

Nav map (additive to the Phase-2 launch path):
`DISCOVER ⇄ SONG_DETAIL`, `DISCOVER → WALLET`, `DISCOVER/WALLET → STORE`,
`SONG_DETAIL --(unlocked, play)--> PLAYING` (reuses `pending_difficulty`).

### Shared UI components (`scripts/ui/`, SPEC §2/§3)

`SmTheme` (brand tokens + style helpers), `SongCard`, `BalancePill`,
`BuyButton`, `LockBadge` — composed by the build agents into the four scenes
above (which are functional-but-minimal foundations wired to the services).

### Tests (added)

`scripts/net/dto_mirror_test.gd`, `scripts/net/api_client_test.gd`,
`scripts/economy/store_provider_test.gd`,
`scripts/economy/economy_service_test.gd` (the free-grant unlock acceptance:
sign in → 100 free tokens → unlock spends one → idempotent replay never
recharges → IAP never fabricated offline), `scenes/catalog/catalog_nav_test.gd`,
`scripts/ui/ui_components_test.gd`. Suite total: **180 passed, 0 failed, exit 0**
(was 134).

## Phase 4 — Leaderboards (game-side foundation)

Built ON the Phase-2 play loop + autoloads and the Phase-3 net layer; the
gameplay/PLAYING path is unchanged (one additive, observation-only line — see
the recorder hook below). Everything lives under `apps/game` and talks to the
backend only through the Phase-4 contracts (`@songmoney/contracts`:
`sessions.ts`, `scores.ts`, `leaderboards.ts`) — mirrored, never redefined. The
leaderboard score is the SERVER recompute of the submitted input events against
the pinned published chart; the client score is never trusted for ranking
(SPEC §16). Nothing here runs per-note on the network: a ranked session is opened
once at play start and the whole event log is submitted once at completion.

### ApiClient additions (`scripts/net/api_client.gd`, autoload `Api`)

| Method | Endpoint | Auth | Offline (FIXTURE) |
|---|---|---|---|
| `open_ranked_session(song_id, difficulty, chart_version) -> ApiResult` | `POST /sessions` | required | **refused** (`unprocessable`) — ranked needs a live server (SPEC §16) |
| `get_ranked_session(session_id) -> ApiResult` | `GET /sessions/:id` | required | refused |
| `submit_score(session_id, input_events, client_reported) -> ApiResult` | `POST /scores` | required | **refused** — recomputed + ranked server-side |
| `get_leaderboard(query) -> ApiResult` | `GET /leaderboards` | public | served from bundled fixture (`Source.FIXTURE`) |
| `get_player_profile(handle) -> ApiResult` | `GET /leaderboards/players/:handle` | public | fixture |
| `get_shareable_result(submission_id) -> ApiResult` | `GET /scores/:id/share` | public | fixture |

Ranked WRITES are refused offline for the same honesty reason as
`validate_purchase` — a session or score is never fabricated without a live
server. Public READS serve bundled fixtures (`scripts/net/fixtures/*.json`:
`leaderboard_global`, `player_profile`, `shareable_result`) via the new
`_offline_fixture(name)` helper so the board/profile screens render headless.

### DTO mirrors (`scripts/net/dto/`, snake_case, on-wire identical)

One `class_name` per contract file, inner classes + static `from_dict` /
request `to_dict` (same convention as the Phase-3 mirrors):

- **`SessionDTO`** (`sessions.ts`) — `StartRequest` (`to_dict`), `RankedSession`
  (`from_dict`, `is_open()`, `matches_chart(chart)` — the competitive-integrity
  guard: content hash + note count must match the chart actually played). Status
  consts `STATUS_OPEN/SUBMITTED/INVALID`.
- **`ScoreDTO`** (`scores.ts`) — `TapEvent` (the contract `InputEvent`, renamed to
  avoid Godot's native `InputEvent`; on-wire `{lane, t_ms}`), `JudgmentCounts`,
  `ClientReportedScore` (`from_summary` builds it from a GameFlow/ScoreKeeper
  summary), `Submission`, `RecomputeResult`, `SubmissionResult`
  (`is_accepted()`/`is_flagged()`), `ShareableResult`. Consts `GRADES`,
  `MAX_INPUT_EVENTS`, `OUTCOME_*`, `REASON_*`.
- **`LeaderboardDTO`** (`leaderboards.ts`) — `build_query(opts)` (pure, enforces the
  scope→filter rules), `Entry`, `Page` (`has_more()`), `ProfileStats`,
  `BestEntry`, `PlayerProfile`, `ModerationResult`. Consts `SCOPE_*`,
  `RANK_TIERS`, `DEFAULT_LIMIT`/`MAX_LIMIT`, `MOD_*`.

### Service seams (non-autoload `class_name`; a screen instances them)

`project.godot` (autoload registration) is owned by the lead, so the Phase-4
facades are plain `class_name` classes a ranked-play flow / screen instances
(`SessionService.new()`), unlike the Phase-3 `Catalog`/`Economy` autoloads.

- **`SessionService`** (`scripts/session/session_service.gd`) — `open(...)`,
  `fetch(session_id)`, `submit(submission)`, `submit_recording(recorder, summary)`.
  Surfaces `last_error()`/`last_code()`; never decides a ranked outcome.
- **`LeaderboardService`** (`scripts/leaderboard/leaderboard_service.gd`) —
  `fetch(opts)`, `fetch_next(page, opts)`, `fetch_player(handle)`,
  `fetch_shareable(id)`, static `build_query(opts)`; `last_source()` so a screen
  can honestly label a fixture-served board.

### Session / record seam — the recorder hook (additive, observation-only)

The client half of competitive integrity. `SessionRecorder`
(`scripts/session/session_recorder.gd`, `class_name`) captures the ordered tap
log `{lane, t_ms}` a play produces:

| Member | Semantics |
|---|---|
| `begin(binding)` | arm a fresh recording (a restart re-arms clean) |
| `bind_session(RankedSession)` | attach the server session id + pinned chart identity |
| `record(lane, t_ms)` | append one tap (rounds to int); no-op unless recording |
| `finish()` / `clear()` | stop keeping the buffer / discard it |
| `build_submission(summary) -> Submission` | assemble a submission (null without a bound session) |
| `events()` / `events_as_dicts()` / `event_count()` / `overflowed()` | reads; capped at `MAX_EVENTS` |

**Ownership + wiring.** `GameFlow` OWNS the recorder (`GameFlow.recorder`,
created in a new additive `_ready` / `ensure_recorder()`). It subscribes the
recorder to GameFlow's OWN `play_state_changed` signal (`_recorder_on_play_state`),
so recording follows the existing loop with **no change to any Phase-2 method
body**: COUNTDOWN → `begin(_recorder_binding())` (bound to the active chart),
COMPLETE → `finish()` (keeps the buffer to submit), IDLE → `clear()`.

**The hook into the input/judgment path** is a single additive line in
`scenes/game/game.gd` `_on_lane_pressed`: `GameFlow.record_tap(lane, event_time_ms)`
is called BEFORE `Judge.judge_hit(...)` with the identical `(lane, Conductor
song-time)`. It is a no-op unless a recording is armed, so Phase-2 gameplay
behaviour is unchanged. A ranked flow opens a session (`SessionService.open`),
binds it (`recorder.bind_session`), then on `song_complete` submits
`recorder.build_submission(GameFlow.last_results)`.

### GameFlow nav EXTENSION (additive)

`State` gains `LEADERBOARD, PLAYER_PROFILE` (appended at the end — every
pre-existing value preserved: `PLAYING=7`, `STORE=11`, `LEADERBOARD=12`,
`PLAYER_PROFILE=13`). `_VIEWS` gains the two slots (`LEADERBOARD →
scenes/leaderboard/leaderboard.tscn`, `PLAYER_PROFILE →
scenes/leaderboard/player_profile.tscn` — a later build agent creates the
scenes; until then the swap no-ops gracefully). New handoff vars (mirroring
`pending_song_id`): `pending_leaderboard_scope`, `pending_profile_handle`.

### Tests (added, SPEC §23 "leaderboard correctness" / score recompute)

`scripts/net/phase4_dto_mirror_test.gd`, `scripts/net/phase4_api_client_test.gd`
(ranked writes refused offline, public reads fixture-served),
`scripts/session/session_recorder_test.gd`,
`scripts/session/session_service_test.gd`,
`scripts/leaderboard/leaderboard_service_test.gd`,
`scripts/flow/phase4_flow_test.gd` (nav states preserved + recorder wiring).
Suite total: **272 passed, 0 failed, exit 0** (was 228).

## Phase 5 — Progression & Visualizers (game-side foundation)

Built ON the Phase-2 play loop + autoloads and the Phase-3/4 net layer; the
gameplay/PLAYING path is unchanged. Everything lives under `apps/game` and the
contracts are mirrored from `packages/contracts` (`visualizer.ts`,
`visualizer-analysis.ts`, `progression.ts`, `dto/progression.ts`) — never
redefined. This phase delivers the **shared visualizer framework** (the stable
API the two visualizer build-agents implement their disjoint mode sets against),
the **progression client + DTO mirrors**, the **progression/achievements/
challenges nav + screens**, and the **shared accessibility/perf config**.

> **Server-authoritative (SPEC §9/§16):** XP / levels / ranks / stars /
> achievements / challenges are granted ONLY by the server on an ACCEPTED ranked
> submission. The client is READ-ONLY — it has no "set progression" path, and the
> one award it ever sees rides back inside the `submit_score` response. No
> pay-to-win, no gambling/loot boxes.

### The shared VISUALIZER FRAMEWORK API (`scripts/visualizer/`)

All ten modes (SPEC §7: `bars waveform radial particles tunnel starfield liquid
pulsegrid terrain nebula`, default `bars`) implement ONE base interface and are
driven by ONE shared audio-input frame computed once from the Phase-2
`AudioEffectSpectrumAnalyzer` tap. A mode build-agent only writes a mode file;
the inputs, the config, and the SPEC §7 gameplay constraints are the framework's.

| Class (`class_name`) | Role |
|---|---|
| `VisualizerMode` | the ten mode strings (`ALL`, `DEFAULT=bars`, `is_valid`, `normalize`) — the registry key. Mirrors `visualizer.ts`. |
| `VisualizerFrame` | **THE audio-input contract.** One frame of the shared drive: `bass, mid, treble, amplitude, beat, transient` (all 0..1) + `t_ms` (authoritative Conductor song-time, SPEC §5 — never a frame timer). `zero()/make()/from_dict()/to_dict()/energy()`. Mirrors `VisualizerAudioFrame`. |
| `VisualizerSettings` | **THE player accessibility/perf config** (below). Mirrors `VisualizerSettings`. |
| `VisualizerRuntimeConfig` | artist choice (`mode`+`palette`+`intensity`) clamped by player `settings`; `from_song(cfg, settings)`, `effective_intensity()`. Mirrors `VisualizerRuntimeConfig`. |
| `VisualizerFrameSource` | computes ONE `VisualizerFrame` per step from the single spectrum tap: composes `SpectrumSource` (bass/mid/treble/amplitude) + adds `beat` (decaying pulse poked on the Conductor `beat`) and `transient` (amplitude-rise onset). Pure `decay()`/`transient_from()` are headless-tested. |
| `Visualizer` (extends `Control`) | **the base every mode extends.** Enforces the SPEC §7 non-negotiables ONCE: behind gameplay (`z_index<0`), input-transparent (`mouse_filter=IGNORE`), readability (opacity ceilinged to `gameplay_dim`). A mode only: `const MODE := VisualizerMode.<X>` + draw from `current_frame()`/`palette()` in `_draw()` (or override `render_frame()` for node-driven modes). |
| `VisualizerRegistry` | factory keyed by mode string: `create(mode) -> Visualizer`. Resolves explicit registration → convention file `res://scripts/visualizer/<mode>_visualizer.gd` or `res://scenes/visualizer/<mode>_visualizer.tscn` → graceful **fallback to `bars`** (so an unimplemented mode never crashes a scene). `bars` is pre-registered to the reference impl. |
| `VisualizerHost` (extends `Control`) | the mount point a gameplay scene adds. Owns the ONE `VisualizerFrameSource`, computes the shared frame each `_process` and pushes it to the active mode, creates modes via the registry, wires the Conductor `beat` + calibration signals, and re-reads settings. `set_runtime_config()/set_from_song()/set_mode()`; idempotent `ensure_ready()`. |

**Base `Visualizer` public API (the stable seam):** `configure(VisualizerRuntimeConfig)`,
`render_frame(VisualizerFrame)`, `mode()`, and the reads `current_frame()`,
`palette()`, `settings()`, `effective_intensity()`, `intensity_scale()`,
`detail_scale()`, `is_reduced()`, `is_motion_reduced()`, `is_no_flash()`,
`gameplay_dim()`, `clamp_alpha()`, plus the overridable hook `_on_configured()`.

**The audio-input contract (`VisualizerFrame`):** `bass`, `mid`, `treble`,
`amplitude`, `beat`, `transient` ∈ [0,1]; `t_ms` int (Conductor clock). A mode
reads ONLY this frame — it never samples the AudioServer and never times off
frame `delta` (SPEC §5/§7). The `bars` reference impl synthesises its bar field
from the three band energies (`band_level_at`, pure + tested), proving a rich
look is possible from the minimal shared inputs.

**Drive modes.** Host-driven (default): the host pushes shared frames. Autonomous
(`autonomous=true`, set on `bars_visualizer.tscn` so the Phase-2 direct mount in
`scenes/game/game.gd` still animates unchanged): the base self-samples via its own
`VisualizerFrameSource`. The reference `bars` mode is refactored onto the base and
works in both.

> **Two build-agents, disjoint mode sets, one API.** Each remaining mode is a new
> file `scripts/visualizer/<mode>_visualizer.gd` that `extends Visualizer`, sets
> `const MODE`, and draws from `current_frame()`. The registry picks it up by
> convention — no edit to the host, the registry, or `project.godot`. Until a mode
> lands, `create()` falls back to `bars` so gameplay is never broken.

### Shared accessibility / perf config (`VisualizerSettings`)

Player-side, persisted to **`user://visualizer_settings.json`** (its OWN file —
Phase 5 does not mutate the lead-owned Phase-2 `GameConfig`; it seeds
`reduced_effects` from `CalibrationStore` so the existing single toggle keeps
working). Read by every visualizer via `VisualizerSettings.load_shared()`.

| Config key | Meaning |
|---|---|
| `reduced_effects` (bool) | master low-power/simplified switch; also forces the lowest effective intensity. |
| `reduced_motion` (bool) | no full-screen shake/parallax/rotation/zoom pulses (SPEC §3). |
| `no_flash` (bool) | photosensitivity: no strobe/full-screen flash; clamp per-frame brightness. |
| `max_intensity` (`subtle`/`standard`/`intense`) | hard ceiling; effective intensity = min(artist, ceiling), never raised. |
| `gameplay_dim` (0..1) | opacity ceiling for the visualizer behind the playfield (readability). |
| `perf_tier` (`low`/`medium`/`high`) | device budget; scales particle/segment counts via `detail_scale()`; `low` ⇒ low-power. |

### Progression client + DTO mirrors

- **`ProgressionDTO`** (`scripts/net/dto/progression_dto.gd`) — mirror of
  `progression.ts` + `dto/progression.ts`. Ports the PURE curve BYTE-FOR-BYTE
  (`xp_to_reach_level`, `level_for_xp` exact inverse, `rank_tier_for_level`,
  `star_rating_for`, `xp_into_level`/`xp_for_level`; `LEVEL_XP_BASE=500`,
  `EXPONENT=1.5`, `MAX_LEVEL=100`, 8 `RANK_TIERS`) so client and server agree.
  Read-only mirrors: `ProgressionState`/`Totals`, `SongStarRecord`,
  `Achievement`/`AchievementProgress`/`AchievementUnlock`,
  `Challenge`/`ChallengeProgress`/`ChallengeAdvance`, `XpBreakdown`,
  `ProgressionAwardResult`, and the response wrappers (`ProgressionResponse`,
  `AchievementsResponse`, `ChallengesResponse`).
- **`Api` additions** (`scripts/net/api_client.gd`) — four READ endpoints:
  `get_progression()` (GET /progression/me, auth), `get_player_progression(handle)`
  (GET /progression/:handle, public), `get_achievements()`, `get_challenges()`.
  Offline: served from bundled fixtures (`progression_me`, `achievements`,
  `challenges`), labelled `Source.FIXTURE`; `/progression/me` still needs a session.
  **No write endpoint** — awards are server-side.
- **`ProgressionService`** (`scripts/progression/progression_service.gd`, plain
  `class_name`, instanced like the Phase-4 services) — typed facade:
  `fetch_me()/fetch_player()/fetch_achievements()/fetch_challenges()`,
  `last_error()/last_code()/last_was_fixture()`, pure display helpers
  (`level_for_xp`/`rank_for_level`/`level_progress`), and the READ-ONLY static
  `parse_award(submit_response)` that shapes the server-decided award for the
  results screen (null for a flagged submission — SPEC §16).

### GameFlow nav EXTENSION (additive)

`State` gains `PROGRESSION, ACHIEVEMENTS, CHALLENGES` (appended at the END so
every pre-existing value is preserved: `PLAYING=7`, `LEADERBOARD=12`,
`PLAYER_PROFILE=13`, `PROGRESSION=14`, `ACHIEVEMENTS=15`, `CHALLENGES=16`).
`_VIEWS` gains the three slots (`scenes/progression/{progression,achievements,
challenges}.tscn` — functional-but-minimal foundations wired to
`ProgressionService`, rendering server-authoritative state). RESULTS still has no
view. `pending_profile_handle` is reused for a specific player's progression.

### Tests (added, SPEC §23)

`scripts/net/dto/progression_dto_test.gd` (curve goldens + exact-inverse at every
level + rank ladder + star rule + mirror parsing), `scripts/net/phase5_api_client_test.gd`
(progression/achievements/challenges fixture-served offline, `/me` auth, no write
endpoint), `scripts/progression/progression_service_test.gd` (typed reads,
read-only award parse, no write method), `scripts/visualizer/visualizer_framework_test.gd`
(mode enum, frame clamp/roundtrip, frame-source pure math, settings clamp +
effective-intensity-never-raised + persist, runtime config, registry creates all
ten with fallback, base enforces behind/input-ignore/dim), `scripts/visualizer/visualizer_host_test.gd`
(mounts default, behind + input-transparent, drives 120 frames without error,
mode-switch fallback, applies per-song config), `scripts/flow/phase5_flow_test.gd`
(nav states appended preserving order). Suite total: **360 passed, 0 failed,
exit 0** (was 303).

> **Honest acceptance gate (SPEC §21/§23).** Proven headlessly: every visualizer
> loads + runs frames without error, respects reduced-effects/low-power + the
> intensity ceiling, and cannot block gameplay (behind gameplay, input-ignored,
> opacity-ceilinged); progression math is byte-identical to the contract and the
> client is read-only/server-authoritative. **NOT proven here (a human + per-device
> gate):** the subjective "feels polished, visually distinctive, rewarding" look of
> each visualizer, real-device GPU/thermal/battery performance per `perf_tier`, and
> motion/flash comfort — these need on-device review and remain open.

## Tests (SPEC §23)

Zero-dependency harness — no GUT. `tests/test_base.gd` provides asserts and
collects failures; `tests/run_tests.gd` is a `SceneTree` script that discovers
every `*_test.gd` under `res://`, runs each `test_*` method on a fresh instance,
prints a PASS/FAIL summary, and quits **0** (all pass) / **1** (any failure or
load error).

```
godot --headless --path apps/game --script res://tests/run_tests.gd
```

Suites span core data, the Conductor timing engine, Judge, ScoreKeeper, the
GameFlow loop, the flow/nav scenes, the visualizer, and the full
**acceptance playthrough** (`acceptance_playthrough_test.gd` — one real fixture
song start-to-finish on all three difficulties within a 30 ms drift bound).
Verified: **134 passed, 0 failed, exit 0**.

## Verification snapshot

- `godot --headless --path apps/game --import` → all global classes registered,
  icon imported, **no script errors**.
- `godot --headless --path apps/game --script res://tests/run_tests.gd` →
  **134 passed, 0 failed, 134 total, exit 0**.
- Pinned engine: `Godot Engine v4.7.2.stable.official`.
- On-device look / feel / audio sync remain a human gate (SPEC §23).
