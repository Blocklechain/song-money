# song.money — "World Tour" board meta (design + implementation plan)

Status: **PROPOSAL.** A meta-game layer that wraps the existing 4-lane rhythm
game (SPEC §4–5) in a 3D board you travel through, Monopoly-GO-style but
music-first. This document is the plan; nothing here is built yet. It respects
every hard constraint in [`../SPEC.md`](../SPEC.md): **server is the sole
authority**, **Apple IAP only / no crypto**, **artist-uploaded audio + keyless
Spotify/SoundCloud links**, **no DAW / auto-charting only**.

---

## 1. The pitch

You're on **tour**. The game world is a series of neon **cities** (each city = a
3D board). You hop **venue to venue**; every venue is a **gig** — a rhythm battle
against a real artist's song. Win gigs to earn **Rep**, fill the city's milestone
meter, beat the **headliner** (boss gig), and **travel to the next city** (the
board changes). You spend **Encores** (energy) to move, and Encores recharge over
time — the retention loop. You level up, boards get wilder, the music gets harder.

**Why this beats a Monopoly-GO reskin:** every tile is music, the "roll" itself is
a rhythmic skill-tap (not pure luck), boards are musical worlds with reactive
visuals, and the whole thing doubles as an **artist-discovery funnel** — each gig
promotes a real artist (post-gig Spotify/SoundCloud link, keyless, per spec).

**Design pillars**
1. *The gig is the game.* The board exists to frame and feed great rhythm battles.
2. *Skill over slot machine.* Rolls, routes, and rewards reward play, not just spend.
3. *Server owns truth.* Energy, board state, rewards — all server-authoritative.
4. *Artists win when players play.* The meta drives plays to real artists; free
   practice is never energy-gated (see §11).

---

## 2. The core loop

```
          ┌─────────────────────────────────────────────┐
          │  CITY (3D board)                            │
          │                                             │
  spend   │   tile → tile → tile → … → HEADLINER        │  clear city →
 Encore ──┼─▶ land on a VENUE tile                      ├──▶ TRAVEL
 (energy) │        │                                    │   (new board,
          │        ▼                                    │    theme, music)
          │   GIG = rhythm battle (existing game)       │
          │        │  server-verified score → grade     │
          │        ▼                                    │
          │   REWARD: Rep + tokens + XP + board-currency │
          │        │                                    │
          │        ▼ fill milestone meter → chest/reward │
          └─────────────────────────────────────────────┘
```

One "session" = spend a few Encores, play a few gigs, nudge the milestone meter,
maybe clear a city. Short, repeatable, satisfying — then the energy wall invites
you back later (or to buy a refill).

---

## 3. Systems

### 3.1 Encores (energy / recharge) — the retention spine
- **Encores** are the move currency. Each board advance costs 1 (tunable).
- **Regen:** +1 every *R* minutes up to a soft cap *C* (server-authoritative,
  time-accrued like a token ledger — client only displays a countdown).
- **Refills:** full refill on a timer; extra via **Apple IAP** or spending
  **Unlock tokens** (ties into the existing economy, §11). Watch-to-earn is
  *out* (no ad SDK in spec) unless we add rewarded video later as a deliberate call.
- **Overflow banking:** winning gigs can grant bonus Encores so skilled players
  stay in flow — skill partially offsets the wall (pillar 2).

### 3.2 The 3D board
- A looped/branching **path of tiles** rendered in stylized 3D (Godot 4 3D).
- Your **avatar/token** hops tile-to-tile with squash-stretch juice.
- **Tile types:** Venue (gig), Rep bonus, Chest, Event (mini-modifier), Fork
  (choose a route), Headliner (boss). Layout comes from a server **board template**
  (seeded, so every client renders the same board identically).
- **Camera:** smooth isometric follow with punch-in on landings and a sweeping
  establishing shot on city entry.

### 3.3 The roll (skill, not dice)
- Instead of random dice, advancing is a **beat-tap roll**: a short meter sweeps;
  tap on-beat for a bigger/accurate move, with a small luck band. Rewards timing
  without punishing casual taps. (Server validates the roll result from the input,
  same philosophy as score recompute.)

### 3.4 Gig encounters (bridge to the existing rhythm game)
- Landing on a Venue hands off to the **existing GameFlow** (SPEC §5): pick song →
  play the 4-lane chart → results. We reuse everything already shipped (Conductor,
  Judge, ScoreKeeper, visualizers).
- The **result flows back to the board**: server verifies the score (reuse
  `submit_score` recompute), computes the **payout**, returns it; the board animates
  the reward and advances meta state. No new charting — gigs use auto-charted songs.

### 3.5 Rewards & board currency
- **Rep** (board currency): fills the city milestone meter → chests (tokens,
  cosmetics, Encores). Resets per city.
- **Payout scales with grade** (S/A/B/C/D) and gig difficulty — so *playing well*
  matters, reinforcing the competitive-integrity ethos.
- **Chests** are deterministic or disclosed-odds (App Store gacha rules, §12).

### 3.6 Progression & leveling (reuse existing)
- Gigs grant **XP** into the existing progression system (ranks Rookie→Legend,
  stars, achievements, daily/weekly challenges — already built). Level gates
  harder cities and unlocks board tiers.

### 3.7 Changing boards (the "world tour")
- Each city is a **themed board template** (Synthwave City, Vaporwave Coast, Neon
  Tokyo, Bass Cavern, …) with its own palette, music bed, VFX, and tile layout.
- Clearing the headliner → **travel cinematic** → next city. Boards also rotate
  as **seasons/LiveOps** events. Templates are server-defined data, so new boards
  ship without a client update where possible.

### 3.8 Random song picker & difficulty scaling
- Each Venue draws a song: **weighted random** from the catalog, themed to the
  city and **scaled to player level** (easy charts early, harder later; headliners
  are hard). Server picks (so it can balance, feature artists, and avoid repeats).
- A **"Beat This!" daily**: a random featured song to beat for a streak bonus.

### 3.9 Graphics / killer visuals
- Reuse the visualizer/shader tech (10 visualizers already built) for **reactive
  board elements**: tiles and set-pieces pulse to the music bed; the headliner tile
  glows with intensity.
- Bloom/glow post, neon materials, particle bursts on landings/rewards, a
  **board-change cinematic** per city, and the brand palette (violet/cyan/magenta).

### 3.10 Audio design (lots of effects)
- **SFX bank:** needle-drop roll, tile land, Rep chime, chest open, combo stinger,
  level-up fanfare, city-travel swell, UI ticks. Layered + lightly randomized so it
  never feels repetitive.
- **Music:** per-city **ambient loop** on the board; artist songs during gigs
  (reuse the audio-authoritative Conductor). A proper mix bus (music/SFX/UI sliders).

### 3.11 Social / PvP-lite (optional, phase G)
- Async, low-stakes, Monopoly-GO-flavored but opt-in: **leave a "beat" challenge**
  on a venue for friends, **ghost races** (beat a friend's recorded run on a song),
  and board-wide **co-op events** (community fills a shared meter). No real-time
  PvP v1; all server-arbitrated. Respects blocking/moderation already built.

---

## 4. Server-authority model (non-negotiable)

New, all server-owned (append-only / recomputed where it affects value):
- **`energy_state`** — per-player Encores with last-accrual timestamp; regen
  computed server-side on read (never trust client clock).
- **`board_state`** — current city, tile position, board seed, Rep, milestone
  progress, RNG seed. One source of truth; client reflects.
- **`board_templates`** — city definitions (tiles, theme, music bed id, reward
  tables). Data-driven.
- **`tour_rewards` / ledger** — every payout recorded; derived from a
  server-verified gig score (reuse `submit_score`), so rewards can't be forged.
- **RPCs (SECURITY DEFINER):** `spend_energy_and_move`, `resolve_gig`
  (score→reward, atomic), `open_chest` (disclosed odds, server RNG),
  `travel_to_next_city`, `claim_milestone`. Rate-limited like the rest (SPEC §16).
- **Anti-cheat:** client sends inputs/claims; server recomputes and is the only
  writer of Encores, Rep, position, and rewards — identical stance to leaderboards.

---

## 5. Client architecture (Godot)

- New autoload **`TourState`** (mirrors server board/energy; never authoritative).
- Scenes: `tour_board.tscn` (3D board + camera + avatar), `tile.tscn` variants,
  `roll_ui.tscn`, `gig_handoff` (reuses GameFlow `pending_*` handoff already in the
  codebase), `reward_popup.tscn`, `city_travel.tscn` (cinematic), `tour_hud.tscn`
  (Encores, Rep, milestone meter).
- Bridges cleanly to the existing `_VIEWS` GameFlow registry: `Board → Gig
  (existing game) → Results → back to Board` via `register_view()` + `pending_*`.
- Reuses: Conductor, Judge, ScoreKeeper, VisualizerHost, api_client, SignalBus.

---

## 6. Implementation phases (each a "huge workflow," like the original build)

| Phase | Theme | Ships | Acceptance |
|---|---|---|---|
| **A** | **Server foundation** | energy ledger + regen, board_state, board_templates, `spend_energy_and_move`/`resolve_gig`/`open_chest`/`travel`/`claim_milestone` RPCs, contracts | e2e vs real Postgres: move→gig→reward→milestone→travel, all server-authoritative; anti-cheat tests |
| **B** | **Board core (client)** | 3D board scene, tile system, avatar hop, skill-roll, Encore HUD — all reflecting server | headless + on-device: board renders from a server seed, moves cost energy, position matches server |
| **C** | **Gig integration** | Board tile → existing rhythm game → server-verified score → reward → return | full round-trip e2e; reuses GameFlow with zero regression to existing 488 tests |
| **D** | **Graphics & juice** | 3D theming, reactive board VFX, landing/reward particles, city-travel cinematic, camera polish | visual harness per board theme; 60fps budget on target device |
| **E** | **Audio** | SFX bank + per-city ambient beds + stingers + mix bus | audio QA pass; no clipping; mix sliders persist |
| **F** | **Song picker & scaling** | server weighted/level-scaled picker, headliner boss gigs, "Beat This!" daily | picker balance tests; difficulty curve validated |
| **G** | **Meta & social** | multiple cities/seasons, milestone chests, cosmetics, optional async PvP-lite | season rotation; chest odds disclosed; blocking honored |
| **H** | **Economy, IAP & LiveOps** | Encore refills (IAP + unlock-token path), reward balancing, remote board config, telemetry | reward-economy sim; App Store compliance pass; server-driven tuning |

Phases A→C deliver a **playable vertical slice** (one city, real gigs, real
rewards). D onward is depth and polish.

---

## 7. Decisions (locked 2026-12-26)

1. **Energy philosophy:** **Light-touch.** Encores gate *board moves only*;
   playing songs straight from the catalog stays **unlimited and free** — artists
   never lose plays to an energy wall. (Guardrail, §8.)
2. **Gig win grants:** **Score + XP + Rep, with unlock tokens as occasional chest
   rewards.** The existing upload/unlock token economy stays intact.
3. **PvP-lite (async):** **In v1.** The social layer (leave-a-challenge, ghost
   races, shared co-op meters) ships before launch — its tables land in the Phase A
   server model, the features build in Phase G, and G is now in-scope for v1.
4. **Next step:** **Build Phase A (server foundation) now.**

---

## 8. Risks & guardrails

- **Artist fairness:** keep free catalog play un-gated; the meta *adds* plays, it
  doesn't ration them. This is a core-value guardrail, not a nice-to-have.
- **App Store:** disclosed odds on any randomized paid reward (chests); IAP-only;
  no crypto; UGC moderation already in place.
- **Scope:** this is effectively a second game layer — real effort. The phased
  slice (A→C) de-risks it: prove the loop is fun on-device before building depth.
- **Performance:** 3D + reactive VFX + audio on a phone — set a 60fps budget early
  (Phase D) and a low-spec fallback, like the visualizer accessibility tiers.
- **Server load:** board/energy reads are frequent — cache regen math, keep RPCs cheap.

## §8 — Phase H: economy, IAP & liveops (status 2026-12-26)

The recharge **system** already ships (Phase A: server-clock Encore regen; chests
grant Encores). Phase H adds the monetization + liveops layer around it.

### Liveops (shipped, tested)
`scripts/tour/tour_liveops.gd` (`TourLiveops`) selects live content from config +
a server clock: `is_live`, `active_events`, `seconds_remaining`, `featured`
(soonest-ending wins; evergreen fallback). Seasonal co-op events (`tour_coop_events`,
`starts_at`/`ends_at`, 0011) and limited city boards (`tour_board_templates.active`)
rotate with NO client update — just data. Pure + deterministic (`now` injected), 8
tests.

### IAP — Encore refill (GATED, behind the existing seam)
Monetization = **refill Encores to cap**, sold through the Phase-3/7 `StoreProvider`
/ `ReceiptVerifier` seam. NOT hard-coded to any Apple product here.
- Proposed product id (dotted, Alienbeing prefix, to register in App Store Connect):
  `song.money.alienbeing.tour.encores.refill` (consumable).
- Grant path: purchase → receipt verified server-side → a server-authoritative
  energy top-up (a `tour_refill_energy` RPC in a future migration), idempotent by
  the receipt/transaction id — same write-before-send + idempotency stance as the
  token economy (0006) and gig rewards (0011).
- **No pay-to-win:** energy gates only board *moves*; catalog free-play is ungated,
  and ranked leaderboard scores are recomputed server-side from raw input events
  (SPEC §16), so buying Encores can never buy a score.

### User-gated to go live (consistent with the rest of the project)
Live Supabase + apply migrations (incl. the future `tour_refill_energy`), register
the consumable IAP in App Store Connect, seed real city boards + seasonal co-op
events. Until then everything runs on the FIXTURE offline board + time regen.
