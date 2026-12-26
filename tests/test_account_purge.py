"""Account-deletion purge RPC tests (SPEC §14, §15; §23 DB-level invariants).

Runs the REAL `public.purge_account(uuid)` from migration 0010 against a fresh,
isolated Postgres built by the `test_db` fixture (dev auth shim + all migrations),
and proves the retention contract the App Store + the law require:

  * PII is ANONYMIZED in place (the profile row survives as a tombstone because
    the append-only token ledger references it and forbids deleting ledger rows).
  * Personal data (privacy consents, export requests, gameplay) is DELETED.
  * Legally-retained records SURVIVE, still pointing at the tombstone: the
    append-only token_transactions ledger, purchase_transactions, the
    moderation_actions audit, and the terms-acceptance consent proof.
  * The deletion request becomes terminal (`purged`).

This complements the TypeScript fake-store proof in
services/api/src/modules/account/service.test.ts.
"""

from __future__ import annotations

import uuid

from lib.pg import Pg


def _seed_user(pg: Pg, username: str) -> str:
    uid = str(uuid.uuid4())
    pg.execute(f"insert into auth.users (id, email) values ('{uid}', '{uid}@real.local')")
    pg.execute(
        "insert into public.profiles (id, username, username_display) "
        f"values ('{uid}', '{username}', '{username}')"
    )
    return uid


def test_purge_anonymizes_pii_and_retains_ledger_and_moderation(test_db: Pg):
    pg = test_db
    uid = _seed_user(pg, "deleteme")

    # --- legally-retained records ---
    # Append-only ledger row (the trigger derives balance_after + creates the account).
    pg.execute(
        "insert into public.token_transactions "
        "(user_id, kind, source, reason, delta, balance_after, idempotency_key) "
        f"values ('{uid}', 'upload', 'free', 'signup_grant', 10, 0, 'seed-{uid}')"
    )
    pg.execute(
        "insert into public.purchase_transactions "
        "(user_id, product_id, transaction_id, status) "
        f"values ('{uid}', 'com.songmoney.tokens.small', 'txn-{uid}', 'verified')"
    )
    # Moderation audit authored by this user (actor), target is the user themself.
    pg.execute(
        "insert into public.moderation_actions (actor_id, action, target_type, target_id) "
        f"values ('{uid}', 'dismiss_report', 'user', '{uid}')"
    )
    # Terms-acceptance consent proof (policy_versions seeded by 0010).
    pg.execute(
        "insert into public.terms_acceptances (user_id, policy_kind, policy_version) "
        f"values ('{uid}', 'terms', '2026-01-01')"
    )

    # --- residual device PII (rights attestation) + behavioral analytics ---
    # The user is an artist with one song and a rights attestation carrying the
    # ip_address + user_agent captured at upload, plus an analytics event.
    aid = str(uuid.uuid4())
    pg.execute(
        "insert into public.artist_profiles (id, user_id, display_name) "
        f"values ('{aid}', '{uid}', 'Uploader')"
    )
    sid = str(uuid.uuid4())
    pg.execute(
        "insert into public.songs (id, artist_id, title, status) "
        f"values ('{sid}', '{aid}', 'My Track', 'published')"
    )
    pg.execute(
        "insert into public.song_rights_attestations "
        "(song_id, artist_id, owns_rights, authorized_to_publish, accepts_terms, "
        " terms_version, ip_address, user_agent) "
        f"values ('{sid}', '{aid}', true, true, true, '2026-01-01', "
        "'203.0.113.7', 'Mozilla/5.0 (uploader)')"
    )
    pg.execute(
        "insert into public.analytics_events (event_type, song_id, artist_id, user_id) "
        f"values ('play_start', '{sid}', '{aid}', '{uid}')"
    )

    # --- personal data that must be deleted ---
    pg.execute(
        "insert into public.privacy_consents (user_id, consent_kind, granted) "
        f"values ('{uid}', 'analytics', true)"
    )
    pg.execute(f"insert into public.data_export_requests (user_id) values ('{uid}')")

    # --- the deletion request (grace window) ---
    pg.execute(
        "insert into public.account_deletion_requests (user_id, grace_until) "
        f"values ('{uid}', now())"
    )

    # Run the real purge.
    summary = pg.scalar(f"select public.purge_account('{uid}')::text")
    assert summary is not None and '"anonymized": true' in summary

    # PII anonymized in place (row survives — ledger references it).
    assert pg.scalar_int(f"select count(*) from public.profiles where id = '{uid}'") == 1
    username = pg.scalar(f"select username from public.profiles where id = '{uid}'")
    assert username is not None and username.startswith("deleted_"), username
    email = pg.scalar(f"select email from auth.users where id = '{uid}'")
    assert email is not None and email.startswith("deleted+") and email.endswith("@deleted.invalid")

    # Personal data deleted.
    assert pg.scalar_int(f"select count(*) from public.privacy_consents where user_id = '{uid}'") == 0
    assert pg.scalar_int(f"select count(*) from public.data_export_requests where user_id = '{uid}'") == 0

    # Legally-retained records survive, still referencing the tombstone.
    assert pg.scalar_int(f"select count(*) from public.token_transactions where user_id = '{uid}'") == 1
    assert pg.scalar_int(f"select count(*) from public.purchase_transactions where user_id = '{uid}'") == 1
    assert pg.scalar_int(f"select count(*) from public.moderation_actions where target_id = '{uid}'") == 1
    assert pg.scalar_int(f"select count(*) from public.terms_acceptances where user_id = '{uid}'") == 1

    # Rights attestation: the row SURVIVES (legal publish record) but the residual
    # device PII (ip_address + user_agent) is scrubbed to NULL.
    assert pg.scalar_int(
        f"select count(*) from public.song_rights_attestations where artist_id = '{aid}'"
    ) == 1
    assert pg.scalar_int(
        "select count(*) from public.song_rights_attestations "
        f"where artist_id = '{aid}' and (ip_address is not null or user_agent is not null)"
    ) == 0

    # Analytics: the event SURVIVES (aggregate signal) but is de-linked from the
    # deleted user (user_id nulled); the song/artist dimensions are untouched.
    assert pg.scalar_int(f"select count(*) from public.analytics_events where user_id = '{uid}'") == 0
    assert pg.scalar_int(f"select count(*) from public.analytics_events where song_id = '{sid}'") == 1

    # The deletion request is terminal.
    status = pg.scalar(f"select status from public.account_deletion_requests where user_id = '{uid}'")
    assert status == "purged"


def test_purge_is_idempotent_and_errors_on_unknown_user(test_db: Pg):
    pg = test_db
    uid = _seed_user(pg, "twice")
    pg.execute(
        "insert into public.account_deletion_requests (user_id, grace_until) "
        f"values ('{uid}', now())"
    )
    # First purge succeeds.
    pg.scalar(f"select public.purge_account('{uid}')::text")
    # Second purge still succeeds (tombstone already anonymized) — no crash.
    again = pg.scalar(f"select public.purge_account('{uid}')::text")
    assert again is not None and '"anonymized": true' in again

    # An unknown user id raises (no_data_found) rather than silently no-op'ing.
    missing = str(uuid.uuid4())
    try:
        pg.scalar(f"select public.purge_account('{missing}')::text")
        raised = False
    except Exception:
        raised = True
    assert raised, "purge_account must raise for an unknown profile"
