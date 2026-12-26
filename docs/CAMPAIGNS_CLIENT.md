# Campaign client foundation (apps/game) — integration notes

Phase-6 GODOT CAMPAIGN CLIENT FOUNDATION. This lays the read-only client + scene
seams for in-game campaign pages and campaign home rows (SPEC §11). The
game-campaign-ui build agent fills the UI into the mount points; the lead's
integration pass wires the three cross-folder seams below (each is already
functional at runtime via an additive shim, so nothing is blocked — the diffs
just replace the shims with the first-class versions).

## Files added (all inside apps/game)

- `scripts/campaign/campaign_dto.gd` — `CampaignDTO` mirror (Summary, Campaign,
  Track, Goal, ListResponse) + pure status/time-remaining derivation + per-song
  visualizer-override resolution.
- `scripts/campaign/campaign_service.gd` — `CampaignService` read-only facade
  (`fetch_active_campaigns`, `fetch_campaign`, `fetch_campaign_leaderboard`).
- `scripts/campaign/campaign_nav.gd` — `CampaignNav` nav reservation + pending
  handoff + campaign→gameplay (visualizer) handoff.
- `scripts/campaign/fixtures/*.json` — offline fixtures (campaigns_active,
  campaign_detail, campaign_leaderboard).
- `scenes/campaign/campaign_page.{gd,tscn}` — campaign page scene stub (mount
  points).
- `scenes/campaign/campaign_home_rows.{gd,tscn}` — featured + free-unlock home-row seam.
- Tests: `scripts/campaign/campaign_dto_test.gd`,
  `scripts/campaign/campaign_service_test.gd`,
  `scenes/campaign/campaign_scenes_test.gd`.

## rootLevelNeed 1 — GameFlow nav state + pending var (lead-owned `scripts/flow/game_flow.gd`)

The campaign page runs today via `GameFlow.register_view(17, …)` + a GameFlow
metadata slot (see `CampaignNav`). Replace the shim with the first-class version:

```gdscript
# enum State — append at the END (every existing value preserved; PLAYING stays 7):
#   … PROGRESSION, ACHIEVEMENTS, CHALLENGES, CAMPAIGN }   # CAMPAIGN == 17
#   (must equal CampaignNav.STATE_CAMPAIGN)

# pending_* handoffs — add alongside the existing ones:
var pending_campaign_id: String = ""

# _VIEWS — add:
State.CAMPAIGN: "res://scenes/campaign/campaign_page.tscn",

# quit_to_menu() / _on_continue return paths — clear it like pending_difficulty:
pending_campaign_id = ""
```

`CampaignNav` already prefers a real `pending_campaign_id` property the moment it
exists (falling back to the metadata slot otherwise), so no client change is
needed after this diff. Optionally call `CampaignNav.ensure_registered(GameFlow)`
once in `boot.gd` instead of relying on the scenes' self-arm.

## rootLevelNeed 2 — Api autoload campaign endpoints (lead-owned `scripts/net/api_client.gd`)

`CampaignService` already calls these via `has_method`, and serves bundled
fixtures until they exist (exactly like the catalog/leaderboard/progression
offline reads). Add the three READ-only endpoints (public reads; active campaigns
are public — SPEC §11):

```gdscript
func get_campaigns(query: Dictionary = {}) -> ApiResult        # GET /campaigns
func get_campaign(campaign_id: String) -> ApiResult            # GET /campaigns/:id
func get_campaign_leaderboard(campaign_id: String, query: Dictionary = {}) -> ApiResult
                                                                # GET /campaigns/:id/leaderboard
```

For offline parity, add fixtures to `scripts/net/fixtures` and serve them via the
existing `_offline_fixture(name)` path (or leave the campaign fixtures in
`scripts/campaign/fixtures`, which the facade already uses when the Api lacks the
method). No facade change is required once the methods land.

## rootLevelNeed 3 — contracts campaign shapes (contracts owner)

`packages/contracts` has no `campaign.ts` / `dto/campaigns.ts` yet. `CampaignDTO`
mirrors the SPEC §11 + migration-0001 tables (snake_case, on-wire). When the zod
shapes land, reconcile the field names BYTE-FOR-BYTE (same "mirrored contract"
rule as CatalogDTO/ProgressionDTO — SPEC §17). Fields in use:
`id, artist{artist_id,display_name}, title, description, cover_url, status
(draft|scheduled|active|expired), featured, starts_at, ends_at, server_time,
track_count, free_unlock_count, visualizer{mode,intensity,palette},
tracklist[{position,free_unlock,visualizer_override,song:<catalog Song>}],
goals[{id,kind,title,description,params,reward_badge}], external_links[]`.
The list/detail responses MUST include a SERVER `server_time` so the client
derives countdowns/status from the server clock, never the device clock.

## Per-song visualizer override → VisualizerHost (Phase-5 path, no game.gd change)

Resolution (`CampaignDTO.resolve_visualizer(campaign, track)`): track override >
campaign default > `{}`. The returned `{mode,intensity,palette}` dict is the SAME
shape the Phase-5 gameplay scene feeds `VisualizerHost` through
`GameFlow.pending_visualizer` (`game.gd._apply_visualizer_config` →
`VisualizerRuntimeConfig.from_song`). `CampaignNav.play_track(...)` sets
`pending_song_id` / `pending_difficulty` / `pending_visualizer` (all EXISTING
GameFlow vars) then `to_state(PLAYING)`, so a campaign's per-song override flows
through the existing host path with no change to lead-owned gameplay files.

## Verify

```
cd /Volumes/ExtremePro/songmoney-rhythm
godot --headless --path apps/game --script res://tests/run_tests.gd
# == 456 passed, 0 failed, 456 total (0 load errors) ==  (exit 0)
```

Note: new `class_name` scripts must be registered in Godot's global class cache
once (`godot --headless --path apps/game --editor --quit`, or
`godot --headless --path apps/game --import`) before the headless `--script`
runner can resolve them.

---

# Finished in-game campaign UI (game-campaign-ui build)

Built ON the foundation above (imports `CampaignDTO`/`CampaignService`/
`CampaignNav`, reuses `SmTheme` + the `GameFlow` nav pattern + `ShareFormatter`/
`Difficulty`). All reads stay READ-ONLY and SERVER-AUTHORITATIVE; time-remaining
and status derive strictly from the payload's SERVER `server_time`, never the
device clock. Offline/dev reads come from the bundled fixtures and are labelled
"sample data".

## Files added / filled (all inside apps/game)

- `scripts/campaign/campaign_format.gd` — NEW `CampaignFormat` static helper:
  server-time-only `status_chip` / `status_color` / `time_remaining_label` /
  `duration_text` / `counts_line`. Shared by the page + home rows so both format
  identically (SPEC §17).
- `scenes/campaign/campaign_page.gd` — FILLED: the foundation's minimal render
  replaced with the finished page — artwork frame, title, artist, status chip +
  live countdown, description, Play CTA, ordered tracklist (free-unlock badge,
  resolved per-song visualizer, per-difficulty Play), goals (cosmetic rewards),
  and the campaign-specific leaderboard. Mount names + public methods unchanged;
  added `track_visualizer_mode()` / `track_visualizer_label()`.
- `scenes/campaign/campaign_home_rows.gd` — FILLED: finished featured +
  free-unlock discovery cards (status chip, countdown, counts) in horizontal
  strips; card tap → `open_campaign` handoff. Mount names + public API unchanged.
- `scenes/campaign/campaign_ui_test.gd` — NEW: 8 acceptance tests (rich-section
  composition, time-remaining/status display, per-song visualizer resolution +
  gameplay handoff, home-card render + handoff). The foundation smoke test
  (`campaign_scenes_test.gd`) is untouched and still passes.

## rootLevelNeed 4 — embed the home rows in the home/discover screen (lead-owned)

`CampaignHomeRows` is a reusable widget, NOT its own nav state (SPEC §8/§11 — the
rows live inside the home/discover surface). It self-arms the campaign-page nav
registration and runs fully today in isolation, but nothing mounts it into the
player's home yet. The lead's integration pass should instance it near the top of
the discover/home screen (lead-owned `scenes/catalog/catalog.gd` or the home
screen), e.g.:

```gdscript
var rows := preload("res://scenes/campaign/campaign_home_rows.tscn").instantiate()
add_child(rows)   # above the catalog grid; it fetches + renders on _ready
```

No campaign-folder change is needed once embedded; the widget fetches active
campaigns itself and handles its own offline/empty states.
