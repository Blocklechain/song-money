"""END-TO-END acceptance — Phase 3 (Catalog & Economy). SPEC §8, §10, §16, §24.

Runs against a REAL local Postgres (the isolated ``test_db`` built from the
migrations + seed) with the local-fs R2 dev adapter, and drives the REAL
chart-worker pipeline for every publish (no mocks for publish — SPEC §24).

Phase-3 acceptance (the task's devx-acceptance):

  Player journey
    * A player signs up and receives the FREE signup grants — 100 unlock /
      10 upload tokens — server-authoritatively, exactly once.
    * They browse the catalog and see only PUBLISHED songs.
    * They UNLOCK a song: exactly one unlock token is spent (free bucket first),
      the unlock is DURABLE, a re-unlock does NOT recharge, and replays never
      recharge. The unlock enables play.
    * An empty unlock bucket cannot be overdrawn (the balance CHECK aborts it).

  Artist journey
    * An artist PUBLISHES a song by running the real pipeline to ``published``,
      consuming EXACTLY ONE upload token (once; a re-run never double-spends).
    * A FAILED publish (no upload token) consumes nothing and never publishes.

  Store / IAP (dev verifier, SPEC §24)
    * A dev-sandbox purchase validated server-side credits the PURCHASED bucket,
      and a duplicate transaction id does NOT double-credit.
    * A super-upload purchase grants the durable entitlement idempotently.
    * An invalid / non-sandbox receipt grants nothing.

Every balance assertion READS ``token_accounts`` — the server-authoritative
source of truth — never a client-side or computed value.
"""

from __future__ import annotations

import tempfile
from pathlib import Path

import pytest

from fixtures.generate_fixture import generate
from lib import economy
from lib.economy import InsufficientTokensError
from lib.pg import Pg


# --- helpers -----------------------------------------------------------------
def _master(bpm: int = 120, tone_hz: int = 110, duration_s: float = 6.0) -> bytes:
    with tempfile.TemporaryDirectory() as d:
        out = Path(d) / "master.wav"
        generate(out, duration_s=duration_s, bpm=bpm, tone_hz=tone_hz)
        return out.read_bytes()


def _publish_count(pg: Pg, song_id: str) -> int:
    return pg.scalar_int(
        "select count(*) from public.token_transactions "
        f"where reason='publish_consume' and reference_id='{song_id}'"
    )


@pytest.fixture(scope="module")
def published_song(test_db: Pg, storage) -> dict:
    """Artist with the 10-upload signup grant publishes one song through the
    REAL pipeline. This IS the 'artist publishes consuming one upload token'
    acceptance; catalog/unlock tests reuse the published song."""
    artist = economy.create_user(test_db, is_artist=True, label="PublishArtist")
    economy.signup_grant(test_db, artist["user_id"])
    assert economy.read_balance(test_db, artist["user_id"], "upload").total == 10

    staged = economy.stage_song(
        test_db, storage, _master(), artist_id=artist["artist_id"],
        title="Acceptance Anthem", genre="synthwave", visualizer_mode="bars",
    )
    final = economy.run_worker_until_terminal(test_db, staged["job_id"])
    assert final == "published", f"pipeline did not publish (ended {final!r})"
    assert test_db.scalar(f"select status from public.songs where id='{staged['song_id']}'") == "published"

    # Exactly one upload token consumed, server-authoritatively (10 -> 9).
    bal = economy.read_balance(test_db, artist["user_id"], "upload")
    assert bal.free == 9 and bal.purchased == 0, f"expected free=9, got {bal}"
    assert _publish_count(test_db, staged["song_id"]) == 1

    # Three current charts exist (so a player can actually play after unlock).
    assert test_db.scalar_int(
        f"select count(*) from public.song_charts where song_id='{staged['song_id']}' and is_current"
    ) == 3
    return {**artist, **staged}


# --- signup grants ------------------------------------------------------------
def test_player_signup_grants_are_server_authoritative_and_exactly_once(test_db: Pg):
    player = economy.create_user(test_db, is_artist=False, label="GrantPlayer")

    applied = economy.signup_grant(test_db, player["user_id"])
    assert applied == 2, "both free_grant_definitions rows should apply on first signup"

    unlock = economy.read_balance(test_db, player["user_id"], "unlock")
    upload = economy.read_balance(test_db, player["user_id"], "upload")
    assert (unlock.free, unlock.purchased) == (100, 0)
    assert (upload.free, upload.purchased) == (10, 0)

    # Exactly-once: a retried signup grants nothing more (UNIQUE idempotency key).
    applied_again = economy.signup_grant(test_db, player["user_id"])
    assert applied_again == 0
    assert economy.read_balance(test_db, player["user_id"], "unlock").free == 100
    assert economy.read_balance(test_db, player["user_id"], "upload").free == 10


# --- catalog ------------------------------------------------------------------
def test_catalog_shows_only_published_songs(test_db: Pg, storage, published_song: dict):
    # A second, still-processing song by the same artist must NOT appear.
    # enqueue=False so the shared worker queue never publishes it under us.
    processing = economy.stage_song(
        test_db, storage, _master(bpm=90), artist_id=published_song["artist_id"],
        title="Not Ready Yet", genre="lofi", enqueue=False,
    )

    # The catalog's authoritative visibility predicate (catalog/service.ts):
    # only status='published' rows are ever returned.
    visible = {
        r[0]
        for r in test_db.query("select id from public.songs where status='published'")
    }
    assert published_song["song_id"] in visible
    assert processing["song_id"] not in visible

    # Genre filter + title search (the catalog query's .eq('genre') / .ilike('title')).
    by_genre = test_db.query(
        "select id from public.songs where status='published' and genre='synthwave'"
    )
    assert [published_song["song_id"]] == [r[0] for r in by_genre]
    by_title = test_db.query(
        "select id from public.songs where status='published' and title ilike '%anthem%'"
    )
    assert published_song["song_id"] in {r[0] for r in by_title}


# --- unlocks ------------------------------------------------------------------
def test_unlock_spends_one_token_is_permanent_and_enables_play(test_db: Pg, published_song: dict):
    player = economy.create_user(test_db, is_artist=False, label="UnlockPlayer")
    economy.signup_grant(test_db, player["user_id"])
    song_id = published_song["song_id"]
    assert economy.read_balance(test_db, player["user_id"], "unlock").total == 100
    assert not economy.can_play(test_db, player["user_id"], song_id)

    # First unlock: exactly one token spent from the FREE bucket (100 -> 99).
    out = economy.unlock_song(test_db, player["user_id"], song_id)
    assert out == {"result": "unlocked", "charged": True, "source": "token"}
    bal = economy.read_balance(test_db, player["user_id"], "unlock")
    assert (bal.free, bal.purchased) == (99, 0)
    assert economy.can_play(test_db, player["user_id"], song_id), "unlock must enable play"
    assert test_db.scalar_int(
        f"select count(*) from public.player_song_unlocks where user_id='{player['user_id']}' and song_id='{song_id}'"
    ) == 1

    # Re-unlock is idempotent and NEVER recharges.
    again = economy.unlock_song(test_db, player["user_id"], song_id)
    assert again["result"] == "already_unlocked" and again["charged"] is False
    assert economy.read_balance(test_db, player["user_id"], "unlock").free == 99

    # Replays never recharge: the unlock is permanent regardless of how many
    # times the song is played (there is no per-play debit — SPEC §10).
    for _ in range(3):
        assert economy.can_play(test_db, player["user_id"], song_id)
    assert economy.read_balance(test_db, player["user_id"], "unlock").free == 99


def test_unlock_rejected_when_insufficient_tokens(test_db: Pg, published_song: dict):
    # A player who was NOT granted (zero unlock balance) cannot overdraw: the
    # token_accounts CHECK (>= 0) aborts the debit and no unlock row is written.
    broke = economy.create_user(test_db, is_artist=False, label="BrokePlayer")
    song_id = published_song["song_id"]
    assert economy.read_balance(test_db, broke["user_id"], "unlock").total == 0

    with pytest.raises(InsufficientTokensError):
        economy.unlock_song(test_db, broke["user_id"], song_id)

    assert not economy.can_play(test_db, broke["user_id"], song_id)
    assert economy.read_balance(test_db, broke["user_id"], "unlock").total == 0


# --- artist publish via the real pipeline ------------------------------------
def test_publish_is_idempotent_no_double_spend(test_db: Pg, published_song: dict):
    # Re-running the worker over the already-terminal job is a no-op; the token
    # stays consumed exactly once (free balance stays 9).
    final = economy.run_worker_until_terminal(test_db, published_song["job_id"], timeout_s=30)
    assert final == "published"
    assert economy.read_balance(test_db, published_song["user_id"], "upload").free == 9
    assert _publish_count(test_db, published_song["song_id"]) == 1


def test_publish_token_consumed_once_across_both_paths(test_db: Pg, published_song: dict):
    # REGRESSION (unified publish key): the chart-worker already published this
    # song, consuming exactly one upload token under key
    # `publish_consume:<song>`. The API publish path (the atomic RPC) uses the
    # SAME key, so running it over the same song MUST NOT consume a second token —
    # the debit is an idempotent no-op via UNIQUE(idempotency_key), and the song
    # stays published. Before the key was unified (worker used `publish:<song>`),
    # this second path would have consumed another token (free 9 -> 8).
    song_id = published_song["song_id"]
    user_id = published_song["user_id"]
    assert economy.read_balance(test_db, user_id, "upload").free == 9
    assert _publish_count(test_db, song_id) == 1

    res = economy.api_publish_song(test_db, user_id, song_id)
    assert res.get("token_consumed") is False, "API path must NOT re-consume (unified key dedupe)"
    assert _publish_count(test_db, song_id) == 1, "still exactly one publish_consume row for the song"
    assert economy.read_balance(test_db, user_id, "upload").free == 9, "no second token spent"
    assert test_db.scalar(f"select status from public.songs where id='{song_id}'") == "published"
    # The one ledger row carries the canonical unified key.
    assert test_db.scalar_int(
        f"select count(*) from public.token_transactions "
        f"where idempotency_key='publish_consume:{song_id}'"
    ) == 1


def test_failed_publish_does_not_consume_upload_token(test_db: Pg, storage):
    # An artist with NO upload token: the pipeline reaches the publish step and
    # fails (InsufficientTokensError, non-retryable) WITHOUT consuming a token
    # and WITHOUT publishing the song (SPEC §10).
    artist = economy.create_user(test_db, is_artist=True, label="BrokeArtist")  # no signup_grant
    assert economy.read_balance(test_db, artist["user_id"], "upload").total == 0

    staged = economy.stage_song(
        test_db, storage, _master(), artist_id=artist["artist_id"], title="Doomed Demo",
    )
    final = economy.run_worker_until_terminal(test_db, staged["job_id"])
    assert final == "failed", f"expected the publish to fail, got {final!r}"
    assert test_db.scalar(f"select status from public.songs where id='{staged['song_id']}'") != "published"
    assert _publish_count(test_db, staged["song_id"]) == 0
    assert economy.read_balance(test_db, artist["user_id"], "upload").total == 0


# --- IAP dev-store purchase path (SPEC §10, §24) -----------------------------
def test_iap_dev_purchase_credits_purchased_bucket_and_dedupes_duplicate(test_db: Pg):
    player = economy.create_user(test_db, is_artist=False, label="BuyerPlayer")
    economy.signup_grant(test_db, player["user_id"])
    assert economy.read_balance(test_db, player["user_id"], "unlock").purchased == 0

    product = economy.find_product(test_db, "song.money.alienbeing.tokens.unlock.10")
    assert product and product["kind"] == "unlock" and product["token_amount"] == 10

    txid = "DEV-TXN-UNLOCK-0001"
    receipt = economy.encode_dev_receipt({"product_id": product["apple_product_id"], "transaction_id": txid})

    first = economy.iap_validate_and_grant(test_db, player["user_id"], product, txid, receipt=receipt)
    assert first["result"] == "granted" and first["granted"] is True
    bal = economy.read_balance(test_db, player["user_id"], "unlock")
    assert (bal.free, bal.purchased, bal.total) == (100, 10, 110)

    # Duplicate transaction id: deduped, no second credit (UNIQUE guards).
    dup = economy.iap_validate_and_grant(test_db, player["user_id"], product, txid, receipt=receipt)
    assert dup["result"] == "duplicate" and dup["granted"] is False
    assert economy.read_balance(test_db, player["user_id"], "unlock").purchased == 10
    assert test_db.scalar_int(
        f"select count(*) from public.purchase_transactions where transaction_id='{txid}'"
    ) == 1
    assert test_db.scalar_int(
        f"select count(*) from public.token_transactions where idempotency_key='purchase:{txid}'"
    ) == 1


def test_iap_super_upload_entitlement_grant_is_idempotent(test_db: Pg):
    artist = economy.create_user(test_db, is_artist=True, label="SuperArtist")
    economy.signup_grant(test_db, artist["user_id"])
    product = economy.find_product(test_db, "song.money.alienbeing.entitlement.super_upload")
    assert product and product["entitlement"] == "super_upload"

    txid = "DEV-TXN-SUPER-0001"
    receipt = economy.encode_dev_receipt({"product_id": product["apple_product_id"], "transaction_id": txid})
    res = economy.iap_validate_and_grant(test_db, artist["user_id"], product, txid, receipt=receipt)
    assert res["result"] == "granted"
    assert test_db.scalar_int(
        f"select count(*) from public.purchase_entitlements "
        f"where user_id='{artist['user_id']}' and entitlement='super_upload' and active"
    ) == 1

    # A replay of the same transaction neither duplicates the entitlement nor errors.
    dup = economy.iap_validate_and_grant(test_db, artist["user_id"], product, txid, receipt=receipt)
    assert dup["result"] == "duplicate"
    assert test_db.scalar_int(
        f"select count(*) from public.purchase_entitlements "
        f"where user_id='{artist['user_id']}' and entitlement='super_upload'"
    ) == 1


def test_iap_invalid_receipt_grants_nothing(test_db: Pg):
    player = economy.create_user(test_db, is_artist=False, label="BadReceiptPlayer")
    economy.signup_grant(test_db, player["user_id"])
    product = economy.find_product(test_db, "song.money.alienbeing.tokens.unlock.10")

    # A non-sandbox / mismatched receipt is rejected by the verifier (no grant).
    bad = economy.iap_validate_and_grant(
        test_db, player["user_id"], product, "DEV-TXN-BAD-0001",
        receipt="totally-not-a-dev-sandbox-receipt",
    )
    assert bad["result"] == "invalid" and bad["granted"] is False
    assert economy.read_balance(test_db, player["user_id"], "unlock").purchased == 0
    assert test_db.scalar_int(
        "select count(*) from public.purchase_transactions where transaction_id='DEV-TXN-BAD-0001'"
    ) == 0


# --- the mandated full loop ---------------------------------------------------
def test_phase3_acceptance_full_loop(test_db: Pg, published_song: dict):
    """signup -> browse -> unlock -> play, against a song an artist published via
    the real pipeline. The single end-to-end narrative the phase must satisfy."""
    player = economy.create_user(test_db, is_artist=False, label="LoopPlayer")
    economy.signup_grant(test_db, player["user_id"])
    song_id = published_song["song_id"]

    # browse: the published song is visible
    assert song_id in {r[0] for r in test_db.query("select id from public.songs where status='published'")}
    # unlock: one token, enables play
    assert economy.read_balance(test_db, player["user_id"], "unlock").free == 100
    economy.unlock_song(test_db, player["user_id"], song_id)
    assert economy.read_balance(test_db, player["user_id"], "unlock").free == 99
    assert economy.can_play(test_db, player["user_id"], song_id)
    # the artist who published it spent exactly one upload token
    assert economy.read_balance(test_db, published_song["user_id"], "upload").free == 9
