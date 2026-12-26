# app/analytics/ — Artist analytics

**Owner: `analytics` build agent.**

A professional dashboard proving promotional value (SPEC §12): impressions,
page views, preview plays, unique listeners, unlocks, gameplay starts, completed
plays, completion rate, difficulty distribution, score distribution, repeat
plays, campaign participation, Spotify/SoundCloud link clicks, and profile
views — with date-range filtering, time-series charts, per-song / per-campaign
breakdowns, and CSV export.

Every figure is a **server-recorded aggregate** read from the API; the client
never computes or trusts analytics totals (SPEC §16). Do **not** claim an
outbound click caused a stream/follow/purchase; distinguish platform-observed
engagement from external activity. Use `useApi()` + the analytics DTOs from
`@songmoney/contracts`. For charts, follow the project's dataviz conventions.
