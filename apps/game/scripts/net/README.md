# scripts/net — network layer (Phase 3)

The game's REST client for the song.money API (SPEC §17). Implemented in Phase 3.

- `api_client.gd` — autoload **`Api`**: catalog / wallet / unlocks / IAP store +
  verification / entitlements / auth. Every call returns an `ApiResult`.
- `api_config.gd` — base URL + OFFLINE/FIXTURE flag (`ApiConfig`). Base URL:
  env `SONGMONEY_API_BASE_URL` → `user://api_config.json` → LOCAL-DEV default
  `http://localhost:8787`.
- `api_result.gd` — the uniform `{ok,status,code,message,data,source}` envelope.
- `offline_backend.gd` — **DEV/FIXTURE-ONLY** stand-in: serves bundled
  `fixtures/*.json` for reads and simulates the FREE-GRANT token economy
  (SPEC §10) for headless/offline dev. Tagged `Source.FIXTURE`. It **refuses**
  the IAP path — a real Apple purchase is verified server-side only, never
  mocked as success here.
- `dto/` — Godot DTO mirrors of `@songmoney/contracts` (snake_case), parsed via
  `from_dict`. See ARCHITECTURE.md "Phase 3".
- `fixtures/` — bundled sample responses for OFFLINE mode + tests.

Nothing here runs during a song: gameplay needs no continuous connectivity once
an authorized song + chart are cached (SPEC §20). Keep this directory free of
gameplay-timing code. The typed catalog/economy facades live in
`scripts/catalog` and `scripts/economy`.

## Phase 4 (leaderboards)

`api_client.gd` gained the ranked-session / score / leaderboard calls
(`open_ranked_session`, `get_ranked_session`, `submit_score`, `get_leaderboard`,
`get_player_profile`, `get_shareable_result`). Ranked WRITES are **refused**
offline (never fabricate a ranked result — SPEC §16); public leaderboard READS
serve bundled fixtures (`fixtures/leaderboard_global.json`, `player_profile.json`,
`shareable_result.json`) via `_offline_fixture`. The Phase-4 DTO mirrors are
`dto/session_dto.gd` (`SessionDTO`), `dto/score_dto.gd` (`ScoreDTO`) and
`dto/leaderboard_dto.gd` (`LeaderboardDTO`). The typed session/leaderboard facades
and the ranked input recorder live in `scripts/session` and `scripts/leaderboard`;
see `ARCHITECTURE.md` "Phase 4".
