"""END-TO-END acceptance — Phase 6 (Artist Campaigns & Analytics). SPEC §11, §12,
§20, §21 Phase 6, §24.

Runs against a REAL local Postgres (the isolated ``test_db`` built from the full
migration chain, now including ``0009_campaigns_analytics.sql``) and exercises the
REAL server-authoritative STORE/RPC path — so ``publish_campaign``,
``sweep_campaign_statuses`` and ``aggregate_analytics`` actually execute.

The §21 Phase-6 acceptance narrative, proven here against real Postgres:

  * an artist publishes an EP as a campaign SCHEDULED for the future
    (``publish_campaign`` persists the tracklist + goals + free-unlock window);
  * the campaign AUTO-ACTIVATES by SERVER TIME — a sweep before the window keeps
    it ``scheduled`` (so it never leaks into public discovery), a sweep inside the
    window flips it to ``active``, and after the window to ``expired`` — with NO
    cron: the status is a pure function of the stored lifecycle + the server clock
    (``sweep_campaign_statuses`` mirrors ``campaignStatusFromServerTime``);
  * ENGAGEMENT is recorded as raw analytics events and the analytics READ (the
    ``aggregate_analytics`` roll-up into ``analytics_aggregates``) REFLECTS it,
    bucketed on the UTC day — the campaign-scope counts match the events emitted.

Only the thin DB-access glue is in Python (as the Phase-4/5 e2e do); every
server-authoritative DECISION runs the production SQL RPCs. The TypeScript
orchestration layer that sits above these RPCs (free-unlock enforcement in
``unlocks``, the analytics emit producers, the effective-status discovery filter,
the campaign-goal participation hook, and the on-the-fly analytics read fallback)
is proven by the api workspace unit/behaviour tests — it cannot run here because
the TS stores speak to Supabase/PostgREST, which is not up in the no-docker path
(see the module docstring note in the task report).
"""

from __future__ import annotations

import copy
import json
import uuid
from pathlib import Path

import pytest

from lib import economy, leaderboards
from lib.pg import Pg

FIXTURE = Path(__file__).resolve().parent.parent / "fixtures" / "phase4" / "parity_cases.json"

# Campaign schedule window (UTC) + a sweep instant inside it.
STARTS_AT = "2026-06-10T00:00:00.000Z"
ENDS_AT = "2026-06-20T00:00:00.000Z"
BEFORE_START = "2026-06-05T00:00:00.000Z"
INSIDE_WINDOW = "2026-06-15T00:00:00.000Z"
AFTER_END = "2026-06-25T00:00:00.000Z"
# A single UTC day inside the window on which engagement happens.
ENGAGE_DAY = "2026-06-15"
ENGAGE_TS = "2026-06-15T10:00:00.000Z"


def _sql_str(v) -> str:
    """Quote a python value as a SQL literal (or NULL), escaping single quotes."""
    if v is None:
        return "null"
    return "'" + str(v).replace("'", "''") + "'"


def _jsonb(v) -> str:
    return "'" + json.dumps(v).replace("'", "''") + "'::jsonb"


@pytest.fixture(scope="module")
def camp_db(test_db: Pg) -> Pg:
    """The session ``test_db`` must carry the Phase-6 campaigns/analytics schema."""
    present = test_db.query(
        "select count(*) from information_schema.tables where table_schema='public' "
        "and table_name in ('campaigns','campaign_songs','campaign_goals',"
        "'campaign_participation','analytics_events','analytics_aggregates','featured_placement_requests')"
    )
    assert int(present[0][0]) == 7, "0009 did not create the campaigns/analytics schema"
    for fn in ("publish_campaign", "sweep_campaign_statuses", "aggregate_analytics"):
        got = test_db.query(f"select count(*) from pg_proc where proname='{fn}'")
        assert int(got[0][0]) >= 1, f"0009 RPC missing: {fn}"
    return test_db


@pytest.fixture()
def ep(camp_db: Pg) -> dict:
    """A fresh artist with a published two-track EP (distinct song/chart ids)."""
    parity = json.loads(FIXTURE.read_text(encoding="utf-8"))
    artist = economy.create_user(camp_db, is_artist=True, label="EpArtist")
    songs = []
    for _ in range(2):
        chart = copy.deepcopy(parity["chart"])
        chart["song_id"] = str(uuid.uuid4())
        chart["chart_id"] = str(uuid.uuid4())
        songs.append(leaderboards.seed_published_song(camp_db, chart, artist["artist_id"]))
    return {"artist": artist, "songs": songs}


def _publish_scheduled_campaign(pg: Pg, artist_id: str, song_ids: list[str]) -> str:
    """Publish an EP campaign via the REAL publish_campaign RPC; returns its id."""
    songs = [
        {"song_id": sid, "position": i, "free_unlock": True, "visualizer_override": None}
        for i, sid in enumerate(song_ids)
    ]
    goals = [{"kind": "full_combo", "params": {}, "reward_badge": "fc"}]
    row = pg.scalar(
        "select public.publish_campaign("
        f"null, {_sql_str(artist_id)}, {_sql_str('Neon EP')}, null, null, "
        f"{_sql_str(STARTS_AT)}::timestamptz, {_sql_str(ENDS_AT)}::timestamptz, "
        "null, null, null::jsonb, "
        f"{_sql_str(STARTS_AT)}::timestamptz, {_sql_str(ENDS_AT)}::timestamptz, "
        f"{_sql_str('active')}, {_jsonb(songs)}, {_jsonb(goals)}, false, null)->>'id'"
    )
    assert row, "publish_campaign returned no id"
    return row


def test_publish_persists_tracklist_goals_and_free_unlock_window(ep: dict, camp_db: Pg) -> None:
    song_ids = [s["song_id"] for s in ep["songs"]]
    cid = _publish_scheduled_campaign(camp_db, ep["artist"]["artist_id"], song_ids)

    # Tracklist persisted, ordered, with free_unlock flagged on every track (§11).
    rows = camp_db.query(
        "select position, free_unlock from public.campaign_songs "
        f"where campaign_id='{cid}' order by position"
    )
    assert [(int(r[0]), r[1] in ("t", "true")) for r in rows] == [(0, True), (1, True)]

    # Free-unlock window + a goal persisted.
    win = camp_db.query(
        "select free_unlock_starts_at, free_unlock_ends_at from public.campaigns where id=" + _sql_str(cid)
    )
    assert win[0][0] and win[0][1], "free-unlock window not persisted"
    goals = camp_db.query(f"select kind from public.campaign_goals where campaign_id='{cid}'")
    assert [g[0] for g in goals] == ["full_combo"]


def test_campaign_auto_activates_and_expires_by_server_time(ep: dict, camp_db: Pg) -> None:
    song_ids = [s["song_id"] for s in ep["songs"]]
    cid = _publish_scheduled_campaign(camp_db, ep["artist"]["artist_id"], song_ids)

    def sweep_then_status(now_iso: str) -> str:
        camp_db.execute(f"select public.sweep_campaign_statuses('{now_iso}'::timestamptz)")
        return camp_db.scalar(f"select status from public.campaigns where id='{cid}'")

    # Before the window: scheduled (must NOT be publicly active — no leak, §11/F).
    assert sweep_then_status(BEFORE_START) == "scheduled"
    # Inside the window: auto-activated by server time.
    assert sweep_then_status(INSIDE_WINDOW) == "active"
    # After the window: expired (read-only history).
    assert sweep_then_status(AFTER_END) == "expired"


def test_engagement_is_recorded_and_the_analytics_read_reflects_it(ep: dict, camp_db: Pg) -> None:
    artist_id = ep["artist"]["artist_id"]
    song_id = ep["songs"][0]["song_id"]
    cid = _publish_scheduled_campaign(camp_db, artist_id, [s["song_id"] for s in ep["songs"]])

    # Raw engagement events (what the TS emit producers record server-side), all on
    # one UTC day inside the window, keyed to the campaign + song + artist.
    events = [
        ("impression", 3),
        ("page_view", 1),
        ("unlock", 2),
        ("play_start", 4),
        ("play_complete", 2),
        ("campaign_participation", 1),
    ]
    for kind, n in events:
        for _ in range(n):
            camp_db.execute(
                "insert into public.analytics_events (event_type, artist_id, song_id, campaign_id, occurred_at) "
                f"values ('{kind}','{artist_id}','{song_id}','{cid}','{ENGAGE_TS}'::timestamptz)"
            )

    # Run the REAL async roll-up for that UTC day.
    camp_db.execute(f"select public.aggregate_analytics('{ENGAGE_DAY}'::date)")

    # The analytics READ (campaign-scope aggregates) reflects the engagement, by
    # the canonical metric names + the UTC day bucket.
    got = {
        r[0]: int(r[1])
        for r in camp_db.query(
            "select metric, value from public.analytics_aggregates "
            f"where scope='campaign' and scope_id='{cid}' and period='{ENGAGE_DAY}'"
        )
    }
    assert got.get("impressions") == 3
    assert got.get("page_views") == 1
    assert got.get("unlocks") == 2
    assert got.get("gameplay_starts") == 4
    assert got.get("completed_plays") == 2
    assert got.get("campaign_participation") == 1
