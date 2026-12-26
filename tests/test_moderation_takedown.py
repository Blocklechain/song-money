"""Atomic moderation-takedown RPC tests (SPEC §15, §18; §23 DB-level invariants).

Runs the REAL `public.moderation_takedown(...)` from migration 0010 against a
fresh isolated Postgres (the `test_db` fixture) and proves the admin enforcement
path is ONE atomic transaction — the authoritative state change, the immutable
`moderation_actions` audit row, and the source-report status flip all commit
together. This is the DB-level backstop for the TypeScript service test
(services/api/src/modules/admin/service.test.ts), which mirrors the RPC in memory.
"""

from __future__ import annotations

import uuid

from lib.pg import Pg


def _profile(pg: Pg, username: str) -> str:
    uid = str(uuid.uuid4())
    pg.execute(f"insert into auth.users (id, email) values ('{uid}', '{uid}@real.local')")
    pg.execute(
        "insert into public.profiles (id, username, username_display) "
        f"values ('{uid}', '{username}', '{username}')"
    )
    return uid


def _artist(pg: Pg, user_id: str) -> str:
    aid = str(uuid.uuid4())
    pg.execute(
        "insert into public.artist_profiles (id, user_id, display_name) "
        f"values ('{aid}', '{user_id}', 'Artist')"
    )
    return aid


def test_moderation_takedown_unpublishes_song_audits_and_flips_report_atomically(test_db: Pg):
    pg = test_db
    admin = _profile(pg, "adminone")
    artistUser = _profile(pg, "artistone")
    reporter = _profile(pg, "reporterone")
    aid = _artist(pg, artistUser)

    sid = str(uuid.uuid4())
    pg.execute(
        "insert into public.songs (id, artist_id, title, status, published_at) "
        f"values ('{sid}', '{aid}', 'Track', 'published', now())"
    )
    rid = str(uuid.uuid4())
    pg.execute(
        "insert into public.reports (id, reporter_id, target_type, target_id, reason, status) "
        f"values ('{rid}', '{reporter}', 'song', '{sid}', 'copyright', 'open')"
    )

    result = pg.scalar(
        f"select public.moderation_takedown('{admin}', 'song', '{sid}', 'unpublish_song', '{rid}', 'dmca')::text"
    )
    assert result is not None and '"report_actioned": true' in result

    # State change: song unpublished + published_at cleared.
    assert pg.scalar(f"select status from public.songs where id = '{sid}'") == "unpublished"
    assert pg.scalar(f"select published_at from public.songs where id = '{sid}'") in (None, "")

    # Exactly one immutable audit row for this takedown.
    assert pg.scalar_int(
        f"select count(*) from public.moderation_actions where target_id = '{sid}' and action = 'unpublish'"
    ) == 1
    assert pg.scalar_int(
        f"select count(*) from public.moderation_actions where report_id = '{rid}'"
    ) == 1

    # The source report was flipped to actioned in the same transaction.
    assert pg.scalar(f"select status from public.reports where id = '{rid}'") == "actioned"


def test_moderation_takedown_hides_and_restores_a_campaign(test_db: Pg):
    pg = test_db
    admin = _profile(pg, "admintwo")
    artistUser = _profile(pg, "artisttwo")
    aid = _artist(pg, artistUser)

    cid = str(uuid.uuid4())
    pg.execute(
        "insert into public.campaigns (id, artist_id, title, status) "
        f"values ('{cid}', '{aid}', 'Promo', 'active')"
    )

    # Hide.
    pg.scalar(f"select public.moderation_takedown('{admin}', 'campaign', '{cid}', 'unpublish_campaign')::text")
    assert pg.scalar(f"select moderation_hidden from public.campaigns where id = '{cid}'") == "t"
    assert pg.scalar_int(
        f"select count(*) from public.moderation_actions where target_id = '{cid}' and action = 'unpublish'"
    ) == 1

    # Restore (reverse path).
    pg.scalar(f"select public.moderation_takedown('{admin}', 'campaign', '{cid}', 'restore')::text")
    assert pg.scalar(f"select moderation_hidden from public.campaigns where id = '{cid}'") == "f"
    assert pg.scalar_int(
        f"select count(*) from public.moderation_actions where target_id = '{cid}' and action = 'restore'"
    ) == 1


def test_moderation_takedown_errors_on_unknown_target(test_db: Pg):
    pg = test_db
    admin = _profile(pg, "adminthree")
    missing = str(uuid.uuid4())
    try:
        pg.scalar(f"select public.moderation_takedown('{admin}', 'song', '{missing}', 'unpublish_song')::text")
        raised = False
    except Exception:
        raised = True
    assert raised, "moderation_takedown must raise for an unknown target"
