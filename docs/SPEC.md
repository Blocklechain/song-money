# song.money Rhythm — Master Product & Engineering Specification

> This is the AUTHORITATIVE product requirements document. Every workflow agent across
> all 7 phases MUST read it first and build to it. Standalone project at
> `/Volumes/ExtremePro/songmoney-rhythm` — NOT part of the surrounding blockle repo;
> ignore blockle/AGENTS.md. Do not reintroduce authenticated Spotify/SoundCloud integrations.

## Mission
Build **song.money Rhythm**, a mobile-first rhythm gaming platform where independent artists
turn their original music into fully playable rhythm games, and players discover new music
through competitive gameplay. The entire catalog is community-powered: artists upload mastered
tracks, an audio-analysis engine auto-generates playable charts, and players compete for high
scores while discovering artists. Aim for the polish of osu!, the competitive feel of Geometry
Dash, the visual energy of Beat Saber, and music-promotion discovery mechanics. It must feel
like a legitimate, commercially polished rhythm game from first launch.

**No cryptocurrency. No blockchain. No DAW. No manual charting requirement. No Spotify or
SoundCloud API credentials.** Funded through Apple IAP: artists pay for publishing/promo tools;
players buy optional song unlocks.

## 1. Product Principles
- Any independent artist can publish a playable song without knowing how to chart music.
- Every published track becomes a genuinely enjoyable rhythm game.
- Players discover music organically through gameplay.
- Artists receive measurable promotional value.
- Gameplay is responsive, satisfying, visually distinctive, competitive.
- Minimal infrastructure cost.
- All core functionality works without third-party music API credentials.
- Architecture supports future expansion without a rewrite.
Prioritize quality of experience over feature quantity. No generic SaaS interfaces, placeholder
gameplay, unnecessary abstractions, or features that exist only visually.

## 2. Product Surfaces (exactly three)
**A. Mobile Game — Godot 4** (primary): cinematic splash; account create/sign-in; discover/browse;
featured releases & campaigns; search/filter/sort; previews; unlocks; difficulty select; rhythm
gameplay; reactive visualizers; score results & personal bests; global & per-song leaderboards;
player profiles; XP/ranks/stars/achievements; unlock-token wallet; Apple IAP store; artist
discovery & external follow links; settings/calibration/accessibility/account deletion. iOS first,
architecture Android-ready.
**B. Artist Portal — Next.js**: onboarding; profile; master uploads; artwork uploads; auto metadata
extraction; auto chart generation; song management; campaign creation/scheduling; visualizer
selection; publishing-token purchases; super-upload; analytics; rights management; reporting/support.
A professional promotion tool, NOT a DAW.
**C. Public Leaderboards — Next.js** (read-only): global/per-song/per-difficulty/campaign rankings;
player profiles where appropriate; shareable URLs; social sharing previews; download-the-game links.
Fast, mobile-friendly, SEO-indexable.

## 3. Brand & Visual Direction
Premium, futuristic, musical, competitive. Deep black/midnight backgrounds; electric violet, cyan,
magenta, warm accents; rich gradients, subtle bloom; selective glass-like UI; smooth transitions;
bold typography; album art as central element; reactive backgrounds; clean minimal nav; high-contrast
gameplay. A music-driven arcade universe, not a financial app.
**Game feel:** satisfying note-hit animations, particle bursts, combo escalation, music-synced screen
pulses, distinct judgment feedback, optional haptics, smooth result transitions, animated rank
progression, rewarding personal-best moments. Avoid excessive shake/flash. Notes must always be
distinguishable from decorative effects.

## 4. Core Rhythm Gameplay
Original touch rhythm game; start with a polished **four-lane tap system** for portrait mobile.
Mechanics: four lanes; tap notes; falling/approaching notes; clear judgment line; multitouch; adjustable
note speed; audio-synced playback; combo; accuracy %; score; pause/restart; countdown; results.
**Judgments:** Perfect / Great / Good / Miss — configurable, documented, consistent windows.
**Scoring:** deterministic, based on judgment, accuracy, combo, max possible score, full-combo,
perfect-play; normalized so performances on the same chart compare meaningfully.
**Result screen:** final score, accuracy, grade (D→S + perfect-play designation), max combo, judgment
counts, personal-best comparison, leaderboard position, XP, stars, artist artwork, Listen/Follow CTA,
retry, continue, share.

## 5. Audio Synchronization (critical)
Do NOT use frame timing as the authoritative music clock. Implement a dedicated playback timing system
accounting for audio playback position, audio-server timing, output latency, frame timing, input
timestamps, chart offsets, device latency, pause/resume, restart. No drift over a full song. Include a
calibration experience (audio latency, visual offset, Bluetooth, manual). Store calibration locally.
Design the timing engine to be testable independently from rendering.

## 6. Automatic Chart Generation
Artists never manually chart. On upload, a background pipeline analyzes audio and generates three
deterministic charts.
- **Easy:** strong anchors, mainly downbeats, low density, comfortable, accessible.
- **Medium:** strong beats + transients, more variation, moderate density, more lane movement.
- **Hard:** detailed onsets, higher density, challenging patterns, controlled bursts / simultaneous notes where appropriate.
**Pipeline:** Python + librosa + audio libs. Analyze tempo, beat grid, onsets, transient strength,
energy, spectral characteristics, duration, sections where practical, silence/leading offsets.
Do NOT turn every onset into a note — build a chart-generation layer considering playability, rhythmic
structure, difficulty, note spacing, lane balance, human reaction time. Charts feel intentionally
designed, not random.
**Quality requirements:** no impossible input sequences; no unintended overlaps; no notes outside audio
duration; no excessive density; no long identical-lane runs unless musically justified; consistent
results for the same audio + algorithm version; musically meaningful difficulty progression;
deterministic lane assignment via a seeded generator.
**Each chart includes:** chart ID, song ID, difficulty, algorithm version, chart version, audio
duration, timing offset, note timestamps, lane assignments, max score, note count, content hash.
Generate once on the server, cache, distribute stored charts. Never re-analyze on device. Published
charts are versioned and immutable for competitive integrity.

## 7. Reactive Visualizer Engine
Every song has an artist-selected visualizer. Modular Godot framework with shared audio-analysis inputs.
**Library:** 1 Bars, 2 Waveform, 3 Radial, 4 Particles, 5 Tunnel, 6 Starfield, 7 Liquid, 8 Pulse Grid,
9 Terrain, 10 Nebula. **Inputs:** bass/mid/treble energy, overall amplitude, beat pulse, transient
intensity. **Artist customization:** primary/secondary/accent/background colors, selection, intensity
preset. Default = Bars. Artists can preview visualizer + palette before publishing. Rendering must never
interfere with gameplay readability, sync, or input. Provide reduced-effects settings for low-power
devices and motion-sensitive users.

## 8. Song Discovery
Meaningful exposure for indie artists. **Home:** featured campaigns, new releases, trending, most played,
rising artists, recently played, continue playing, free-unlock campaigns, daily discovery. **Song cards:**
cover, title, artist, duration, difficulty availability, unlock status, popularity, preview. **Search/filter:**
title, artist, genre, difficulty, release date, popularity, campaign, free-to-unlock. Trending uses
legitimate unique players, recent plays, completion rates, engagement — not raw request counts. Prevent
trivial ranking manipulation.

## 9. Player Progression & Retention
Rewarding progression independent of purchases. XP from completed songs; levels; rank tiers; stars;
achievements; personal bests; full-combo & perfect-play milestones; daily/weekly challenges; discovery
milestones. **Rank ladder example:** Rookie, Pulse, Rhythm, Tempo, Resonance, Harmonic, Virtuoso, Legend.
Reward skill, consistency, exploration. Do NOT sell competitive advantages. **Retention:** daily featured
track, weekly community challenge, rotating campaigns, personal-best challenges, consented new-release
notifications, favorites, recently-played history, followed artists. No manipulative spending, gambling,
loot boxes, or pay-to-win.

## 10. Economy & Monetization
All digital purchases via Apple IAP. No crypto, external payment workarounds, or cash payouts.
**Upload Tokens (artists):** 10 free on account creation; 1 per published song; $1.00 = 1 token. Consumed
ONLY when a song successfully reaches published state; failed processing must not permanently consume a token.
**Unlock Tokens (players):** 100 free on account creation; 1 per unlock; $1.00 = 10 tokens. Unlock is
permanent; replays never cost more.
**Super-Upload — $19.99:** one-time bulk publishing entitlement — upload whole catalog / multiple masters /
artwork; extract available metadata; review titles & artist names; apply shared visualizer settings;
auto-generate all three difficulties; publish eligible songs in a unified workflow with an overall progress
indicator + individual track statuses; resumable, retriable, recoverable; explicit limits for file size,
track count, storage, processing.
**Purchase infra:** server-authoritative balances; immutable transaction ledger; StoreKit; server-side
verification; transaction dedupe; idempotency keys; purchase history; refund/revocation handling; atomic
token spending; durable song entitlements; sandbox testing. Never trust client balance/success flags.
Separate free promotional grants from purchased credits internally.

## 11. Artist Campaigns
Primary promo tool. Promote a single, EP, album, or collection.
**Quick Campaign Maker:** select songs → artwork → title → start/end dates → visualizer+palette → unlock
policy → publish/schedule.
**Advanced Console:** title, cover, description, ordered tracklist, start/end, campaign visualizer defaults,
per-song visualizer overrides, artist profile links, free-unlock windows, goals, campaign-specific
leaderboards, featured-placement requests, analytics.
**Goals** (examples): complete all three tracks; S grade on any track; finish EP on Hard; full combo on the
single; complete every track. Rewards = cosmetic badges, profile achievements, noncompetitive progression.
Campaigns auto-activate/expire by server time; expired campaigns remain read-only history where appropriate.
**Campaign pages (in-game):** artwork, artist info, description, tracklist, time remaining, goals,
leaderboard, Listen/Follow. Featured placement is admin-curated, not auto-granted.

## 12. Artist Analytics
Professional dashboard proving promo value. Track: impressions, page views, preview plays, unique listeners,
unlocks, gameplay starts, completed plays, completion rate, difficulty distribution, average score, score
distribution, repeat plays, campaign participation, Spotify link clicks, SoundCloud link clicks, profile
views. Include date-range filtering, time-series charts, per-song/per-campaign breakdowns, aggregate metrics,
CSV export. Do NOT claim an outbound click caused a stream/follow/purchase. Distinguish platform-observed
engagement from external activity. Aggregate for privacy.

## 13. Spotify & SoundCloud — Strict API-Free Integration (NON-NEGOTIABLE)
Never integrate authenticated Spotify/SoundCloud APIs. Never require developer credentials, OAuth, access
tokens, refresh tokens, or API keys. Artists manually provide public links.
**Supported:** Spotify artist/track/album links; SoundCloud artist/track links; public link validation;
Listen/Follow buttons; public embeds where supported; OPTIONAL metadata enrichment via public, unauthenticated
oEmbed endpoints where available. oEmbed is optional and never required for publishing — on failure the artist
enters info manually. Treat third-party embed HTML/metadata as UNTRUSTED: safe rendering, allowlisted providers.
**Audio ownership:** playable audio ALWAYS comes from the artist's directly uploaded master. Never download
from Spotify/SoundCloud, extract streaming URLs, scrape protected audio, circumvent restrictions, or import
playable audio from third-party streaming services. External links exist solely for discovery/promotion.

## 14. Accounts & Authentication
Supabase Auth: username + password; secure sessions; passkeys where supported by the chosen implementation;
password recovery; email verification; account deletion; artist + player capabilities in one account.
Usernames unique at the DB level, including case-insensitive uniqueness. One account can be both player and
artist — do NOT create separate systems. Passkeys via a supported, production-ready approach, not custom crypto.

## 15. Moderation, Copyright & App Store Readiness
UGC requires moderation from the start. **Upload requirements:** explicit rights attestation; ownership/authorization
confirmation; terms acceptance; file validation; artwork validation; file size limits; content reporting; admin
review; content removal; artist suspension; user blocking; copyright takedown process.
**Admin tooling** (in the artist website backend, protected): review reported content, remove/unpublish songs,
suspend accounts, review campaigns, approve featured placement, manage takedowns, review moderation history,
restore incorrectly removed content. Documented copyright complaint & takedown workflow. A rights-attestation
checkbox alone does not establish ownership or satisfy all legal requirements. Review current App Store
requirements for UGC, digital purchases, privacy, account deletion, reporting, and moderation before submission.

## 16. Competitive Integrity
Leaderboards never trust arbitrary client scores. Practical server-authoritative validation: authenticated
gameplay sessions; chart-version binding; song & difficulty binding; session identifiers; input event recording;
server-side score recomputation; duplicate-submission prevention; impossible-timing detection; rate limiting;
suspicious-score flagging; leaderboard moderation. Client submits enough gameplay events for server validation
against the published chart. Don't claim client gameplay is fully cheat-proof. Keep gameplay responsive — avoid
unnecessary network dependencies during a song.

## 17. Technical Architecture
**Mobile:** Godot 4, GDScript, modular gameplay scenes, dedicated audio clock, input judgment engine,
visualizer framework, local settings/calibration, download caching, iOS export pipeline, StoreKit via a
supported native bridge. Pin the exact stable Godot version after verifying iOS export + purchase compatibility.
(Decision: Godot 4.7.2 verified present on the build machine.)
**Backend:** TypeScript, Hono, REST API, shared request/response schemas, runtime validation, structured
logging, background job orchestration, env-based config.
**Database:** Supabase, PostgreSQL, Supabase Auth, RLS, versioned migrations, DB constraints, atomic transactions.
**Storage:** Cloudflare R2 — original masters (private), transcoded gameplay audio, artwork, previews, generated
charts, versioned assets, appropriate access controls.
**Processing:** Python, librosa, ffmpeg, durable background job queue, retry handling, processing timeouts, job
status tracking, idempotent processing.
**Websites:** Next.js, TypeScript, responsive, shared component library, accessible, server-rendered public
leaderboard pages.
**Monorepo structure:** `apps/game`, `apps/artist-portal`, `apps/leaderboards`, `services/api`,
`services/chart-worker`, `packages/shared`, `packages/contracts`, `packages/ui`, `supabase/migrations`,
`infrastructure`, `docs`, `tests`. Keep shared contracts centralized without forcing the Godot client to depend
on TS runtime code (Godot consumes a generated/mirrored contract, e.g. JSON schema / GDScript constants).

## 18. Upload Processing Pipeline (explicit state machine)
States: 1 upload initiated → 2 upload completed → 3 file validation → 4 rights attestation recorded → 5 metadata
extraction → 6 audio transcoding → 7 preview generation → 8 audio analysis → 9 Easy chart → 10 Medium chart →
11 Hard chart → 12 quality validation → 13 moderation eligibility → 14 ready for publication → 15 published.
Failure states include clear error messages, retry eligibility, job history, cleanup, token protection, recovery
after worker interruption. Asynchronous processing — HTTP requests must not stay open during analysis. Bulk
uploads use the SAME underlying pipeline as individual uploads. (Queue decision: a Postgres `processing_jobs`
table claimed with `FOR UPDATE SKIP LOCKED` — no extra infra per §20.)

## 19. Data Model (normalized tables, at least)
profiles · artist_profiles · songs · song_assets · song_charts · chart_versions · processing_jobs ·
song_rights_attestations · campaigns · campaign_songs · campaign_goals · campaign_participation ·
player_song_unlocks · gameplay_sessions · score_submissions · leaderboard_entries · player_progression ·
achievements · player_achievements · token_accounts · token_transactions · purchase_transactions ·
purchase_entitlements · analytics_events · analytics_aggregates · external_links · reports · moderation_actions
· copyright_requests. Include PKs, FKs, unique constraints, indexes, timestamps, ownership rules, RLS policies,
audit history. Use DB-level guarantees for financial balances, entitlements, username uniqueness (case-insensitive),
and duplicate-purchase prevention.

## 20. Performance & Infrastructure Costs
Economical for a small independent business. Analyze each audio version once; cache charts; serve static assets
via R2/CDN; no unnecessary API calls during gameplay; compress artwork; stream/download authorized audio
efficiently; batch analytics; aggregate analytics async; paginate catalog/leaderboard queries; dedupe identical
uploads where appropriate; enforce upload quotas; avoid unnecessary background infrastructure. Support resumable
uploads and interrupted downloads. Game needs no continuous connectivity once an authorized song + chart are
downloaded (ranked submission & account ops may need a connection).

## 21. Development Phases (seven; each produces working code, tests, docs, acceptance checklist)
1. **Backbone** — repo architecture; shared contracts; Supabase schema; auth; username uniqueness; artist
   profiles; R2 storage; master upload; audio validation; processing queue; ffmpeg pipeline; automatic chart
   generation; rights attestation; moderation scaffolding; local dev environment; integration tests.
   *Acceptance: an uploaded master can be processed into three valid, versioned charts and stored assets.*
2. **Playable Core** — Godot project; four-lane gameplay; audio timing engine; touch input; note rendering;
   judgment; combo; scoring; calibration; results; basic visualizer; complete gameplay loop.
   *Acceptance: one real song plays start-to-finish on all three difficulties with reliable sync.*
3. **Catalog & Economy** — catalog browser; search; previews; unlocks; token wallet; store; free grants; purchase
   ledger; Apple IAP; verification; super-upload entitlement.
   *Acceptance: a player can unlock & play a song; an artist can publish using a valid token entitlement.*
4. **Leaderboards** — ranked sessions; score validation; global/per-song/per-difficulty rankings; public website;
   shareable results; anti-abuse. *Acceptance: valid scores appear consistently in game and on the website.*
5. **Progression & Visualizers** — XP/levels/ranks/stars/achievements/challenges; all ten visualizers; palette
   customization; perf optimization; accessibility. *Acceptance: gameplay feels polished, distinctive, rewarding.*
6. **Artist Campaign Platform** — portal; quick maker; advanced console; scheduling; goals; campaign rankings;
   featured requests; analytics; Spotify/SoundCloud link-outs; optional oEmbed enrichment; bulk upload;
   super-upload processing. *Acceptance: an artist can upload an EP, launch a scheduled campaign, measure engagement.*
7. **Production & App Store** — moderation workflows; reporting/blocking; copyright takedown; account deletion;
   privacy disclosures; terms/policies; monitoring; backups; abuse prevention; load testing; StoreKit sandbox;
   App Store assets; iOS signing; TestFlight; review checklist. *Acceptance: production-ready TestFlight build
   with functioning backend and documented release procedures.*

## 22. Multi-Agent Execution Rules
Specialized agents where parallelism genuinely helps. Roles: architecture/integration; database/auth; backend
API; audio processing; Godot gameplay; visual design/shaders; artist portal; public leaderboards;
payments/entitlements; testing/release. The lead owns shared contracts, architecture, integration, final
acceptance. Per phase: review repo → set acceptance criteria → define shared interfaces → identify dependencies →
assign independent work → integrate → test → resolve failures → update docs → deliver a completion report. Do not
let agents invent conflicting schemas/APIs. Do not mark a feature complete if it is only a placeholder. Do not
fabricate successful tests, deployments, purchases, or integrations.

## 23. Testing Requirements
Automated tests for: username uniqueness; auth/authorization; artist ownership; upload validation; processing
retries; chart determinism; chart validity; timing calculations; score recomputation; token grants; token
spending; duplicate purchases; concurrent transactions; song-unlock persistence; campaign scheduling; leaderboard
correctness; moderation permissions; external-link validation. Use a small set of original/appropriately-licensed
test audio fixtures (synthesized fixtures are fine). Test gameplay timing separately from rendering. Test on real
iOS hardware before declaring the gameplay engine production-ready.

## 24. Deliverables
Repo must contain: complete source; DB migrations; env var templates; local dev instructions; architecture docs;
API docs; chart-format spec; gameplay scoring spec; purchase integration docs; deployment instructions; test
fixtures; automated tests; App Store release checklist; phase completion reports. Provide a working local dev path
without production credentials. Use clearly labeled development adapters where external services are unavailable.
Never silently substitute mock functionality for production functionality.

## 25. External Setup Requirements (owner-provided)
Supabase project; Cloudflare R2 bucket; production hosting; Apple Developer account; App Store Connect app; IAP
product configuration; Apple signing/provisioning; production domain/DNS. Prepare all env templates and setup
instructions in advance. Spotify/SoundCloud credentials must never be required. Do not commit secrets, production
credentials, private keys, or real payment data.

## 26. Current Repository State
`/Volumes/ExtremePro/songmoney-rhythm` — clean slate: product spec, README, .gitignore. The previous partial
implementation was intentionally removed to eliminate unnecessary Spotify/SoundCloud API dependencies. Treat this
spec as authoritative; do not reintroduce authenticated Spotify/SoundCloud integrations.

## 27. Immediate Execution Directive
Begin with **Phase 1 only**. Inspect the repo; establish the monorepo; define the DB schema & shared contracts;
implement the complete upload-to-chart processing pipeline. Make reasonable technical decisions independently;
document important assumptions; avoid unnecessary clarification requests. Build production-quality foundations, not
a superficial prototype. Do not begin later phases until Phase 1 meets its acceptance criterion. At the end of
Phase 1 provide: implemented functionality; repository structure; DB migrations; API endpoints; processing
pipeline details; test results; local startup commands; required environment variables; remaining external setup
steps; known limitations; Phase 2 readiness.

**Objective:** a commercially viable, visually exceptional, artist-powered rhythm game that turns independent
music releases into playable promotional campaigns.
