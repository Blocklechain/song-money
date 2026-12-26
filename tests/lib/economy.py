"""Phase-3 economy + pipeline test harness (devx).

These helpers drive the song.money Rhythm backend economy against a REAL local
Postgres (SPEC §10) and the REAL chart-worker pipeline (SPEC §18), with the
local-fs R2 dev adapter for object storage (SPEC §24). They are used by the
Phase-3 acceptance e2e (``tests/e2e/test_e2e_phase3_economy.py``) and the dev
catalog seeder (``tests/fixtures/catalog_songs.py``).

What is REAL vs. a labelled harness
-----------------------------------
* **Publish is the real pipeline, never a mock.** A song reaches ``published``
  only by running ``services/chart-worker`` over an enqueued job, which runs the
  real analysis + chart generation and consumes exactly one upload token inside
  the worker's atomic publish transaction
  (``repository.PostgresPipelineRepository.publish_song``). We never flip a song
  to ``published`` or write a ``publish_consume`` ledger row by hand.
* **Balances are server-authoritative.** Every token movement is a single
  ``token_transactions`` INSERT; the ``token_tx_apply()`` BEFORE trigger derives
  ``balance_after`` and credits the ``token_accounts`` bucket, and the
  ``token_accounts`` CHECK (>= 0) aborts an overdraw. We only ever READ balances
  from ``token_accounts`` — never compute them in the test.
* The signup-grant / unlock / IAP-grant helpers emit the **same SQL the API
  service modules emit** (the exact ``reason`` values and deterministic
  ``idempotency_key`` strings from ``services/api/src/modules/*``), so the DB's
  authoritative guarantees — UNIQUE(idempotency_key), UNIQUE(transaction_id),
  UNIQUE(user_id, song_id), the trigger and the CHECK — are what is exercised.
  The matching TypeScript *decision* logic (dev receipt verifier, grant outcome)
  is exercised directly in ``services/api/src/modules/iap/devstore.e2e.test.ts``.

No cloud credentials are needed: the dev receipt verifier accepts only
self-describing ``DEV-SANDBOX.*`` tokens (SPEC §24), and no real Apple purchase
is ever fabricated.
"""

from __future__ import annotations

import base64
import json
import os
import subprocess
import time
import uuid
from dataclasses import dataclass
from pathlib import Path

from lib.pg import Pg, PgError

REPO_ROOT = Path(os.environ.get("REPO_ROOT", Path(__file__).resolve().parents[2]))
DIFFICULTIES = ("easy", "medium", "hard")
WORKER_TIMEOUT_S = 180

# Deterministic idempotency keys — byte-identical to the API/worker source.
#   auth/profile-store.ts        -> signup_grant:<kind>:<user>
#   unlocks/service.ts           -> unlock_consume:<user>:<song>
#   chart-worker publish +       -> publish_consume:<song>   (UNIFIED — both the
#   entitlements/publish.ts          worker publish step AND the API publish path
#                                    use this one key, so neither can double-spend)
#   iap/store.ts                 -> purchase:<transaction_id>


class InsufficientTokensError(RuntimeError):
    """A debit was rejected by the token_accounts CHECK (>= 0) — the DB-level,
    server-authoritative non-negative-balance guard (SPEC §10)."""


@dataclass(frozen=True)
class Balance:
    kind: str
    free: int
    purchased: int

    @property
    def total(self) -> int:
        return self.free + self.purchased


# --- low-level insert that tolerates the DB's own idempotency guards ----------
def _unique_violation(err: PgError) -> bool:
    s = str(err)
    return "23505" in s or "duplicate key value violates unique constraint" in s


def _check_violation(err: PgError) -> bool:
    s = str(err)
    return "23514" in s or "violates check constraint" in s or "new row for relation" in s


def try_insert(pg: Pg, sql: str) -> bool:
    """Run an INSERT; return True if it landed, False on a UNIQUE violation.

    A UNIQUE violation is how the ledger's exactly-once guarantee manifests: the
    statement aborts and the BEFORE trigger's balance update is rolled back with
    it, so a duplicate grant/credit never double-counts. A CHECK violation
    (overdraw) is surfaced as :class:`InsufficientTokensError`.
    """
    try:
        pg.execute(sql)
        return True
    except PgError as err:
        if _unique_violation(err):
            return False
        if _check_violation(err):
            raise InsufficientTokensError(str(err)) from err
        raise


# --- identities ---------------------------------------------------------------
def create_user(pg: Pg, *, is_artist: bool, label: str) -> dict:
    """Create an auth user + profile (dev shim), optionally with an artist
    profile. Returns {user_id, artist_id?}. Mirrors what Supabase Auth + the
    API signup flow leave behind (SPEC §14); no Auth gateway runs locally."""
    user_id = str(uuid.uuid4())
    uname = (label[:1] or "u") + user_id.replace("-", "")[:18]
    pg.execute(
        f"insert into auth.users (id, email) values ('{user_id}','{user_id}@test.local')"
    )
    pg.execute(
        "insert into public.profiles (id, username, username_display, is_artist) "
        f"values ('{user_id}','{uname}','{uname}', {str(is_artist).lower()})"
    )
    out = {"user_id": user_id}
    if is_artist:
        artist_id = pg.scalar(
            "insert into public.artist_profiles (user_id, display_name) "
            f"values ('{user_id}','{label}') returning id"
        )
        out["artist_id"] = artist_id
    return out


# --- balances (read-only; server-authoritative) -------------------------------
def read_balance(pg: Pg, user_id: str, kind: str) -> Balance:
    rows = pg.query(
        "select free_balance, purchased_balance from public.token_accounts "
        f"where user_id='{user_id}' and kind='{kind}'"
    )
    if not rows:
        return Balance(kind=kind, free=0, purchased=0)
    free, purchased = rows[0]
    return Balance(kind=kind, free=int(free), purchased=int(purchased))


# --- signup free grants (SPEC §10) --------------------------------------------
def signup_grant(pg: Pg, user_id: str) -> int:
    """Apply the free signup grants exactly as ``auth/profile-store.ts``:
    one ``token_transactions`` row per ACTIVE ``free_grant_definitions`` row with
    key ``signup_grant:<kind>:<user>``. Exactly-once: a re-run hits the UNIQUE
    idempotency key and is a no-op (the credit is NOT repeated). Returns the
    number of grants newly applied."""
    defs = pg.query(
        "select kind, amount from public.free_grant_definitions where active order by kind"
    )
    applied = 0
    for kind, amount in defs:
        key = f"signup_grant:{kind}:{user_id}"
        landed = try_insert(
            pg,
            "insert into public.token_transactions "
            "(user_id, kind, source, reason, delta, balance_after, idempotency_key) "
            f"values ('{user_id}','{kind}','free','signup_grant',{int(amount)},0,'{key}')",
        )
        if landed:
            applied += 1
    return applied


# --- unlocks (SPEC §10) -------------------------------------------------------
def existing_unlock(pg: Pg, user_id: str, song_id: str) -> str | None:
    return pg.scalar(
        "select source from public.player_song_unlocks "
        f"where user_id='{user_id}' and song_id='{song_id}'"
    )


def unlock_song(pg: Pg, user_id: str, song_id: str) -> dict:
    """Unlock a published song for a player — the ordered, idempotent sequence
    from ``unlocks/service.ts``: return early if already unlocked (never
    recharge); else debit one unlock token (free bucket first) then write the
    permanent unlock row. Raises :class:`InsufficientTokensError` if the debit
    is rejected by the balance CHECK."""
    already = existing_unlock(pg, user_id, song_id)
    if already is not None:
        return {"result": "already_unlocked", "charged": False, "source": already}

    bal = read_balance(pg, user_id, "unlock")
    source = "free" if bal.free > 0 else "purchased"
    key = f"unlock_consume:{user_id}:{song_id}"
    landed = try_insert(
        pg,
        "insert into public.token_transactions "
        "(user_id, kind, source, reason, delta, balance_after, idempotency_key, reference_id) "
        f"values ('{user_id}','unlock','{source}','unlock_consume',-1,0,'{key}','{song_id}')",
    )
    # UNIQUE idempotency key => a concurrent request already charged; still finish
    # the unlock row below (idempotent via UNIQUE(user, song)).
    try_insert(
        pg,
        "insert into public.player_song_unlocks (user_id, song_id, source) "
        f"values ('{user_id}','{song_id}','token')",
    )
    return {"result": "unlocked", "charged": landed, "source": "token"}


def can_play(pg: Pg, user_id: str, song_id: str) -> bool:
    """The play gate (SPEC §10): a permanent unlock row enables play."""
    return existing_unlock(pg, user_id, song_id) is not None


# --- publish via the API path (the SECURITY DEFINER RPC) ----------------------
def api_publish_song(pg: Pg, user_id: str, song_id: str) -> dict:
    """Invoke the API publish path's atomic RPC ``public.publish_song`` exactly as
    ``services/api/src/modules/entitlements/service.ts::publishSong`` does.

    The RPC debits one upload token (key ``publish_consume:<song>``) and flips the
    song to ``published`` in ONE transaction. Because that key is IDENTICAL to the
    chart-worker publish step's key, running this after the worker already
    published the song is an idempotent no-op on the debit (UNIQUE), proving the
    two publish paths can never double-spend. Returns the RPC's
    ``{token_consumed, published_at}`` jsonb as a dict."""
    row = pg.scalar(
        f"select public.publish_song('{song_id}'::uuid, '{user_id}'::uuid)"
    )
    return json.loads(row) if isinstance(row, str) else (row or {})


# --- IAP dev-store receipts (SPEC §10, §24) -----------------------------------
# Byte-compatible with the TypeScript DevReceiptVerifier
# (services/api/src/modules/iap/verifier.ts): DEV-SANDBOX.<base64url(json)>.
_DEV_PREFIX = "DEV-SANDBOX."


def encode_dev_receipt(payload: dict) -> str:
    raw = json.dumps(payload, separators=(",", ":")).encode("utf-8")
    b64 = base64.urlsafe_b64encode(raw).decode("ascii").rstrip("=")
    return _DEV_PREFIX + b64


def verify_dev_receipt(token: str | None, product_id: str, transaction_id: str) -> dict:
    """Mirror of ``DevReceiptVerifier.verify`` — accept ONLY a self-describing
    ``DEV-SANDBOX.*`` token whose encoded ids match the request. Returns the
    normalized VerifiedTransaction shape (environment is always 'sandbox')."""
    payload = None
    if token and token.startswith(_DEV_PREFIX):
        b64 = token[len(_DEV_PREFIX):]
        pad = "=" * (-len(b64) % 4)
        try:
            payload = json.loads(base64.urlsafe_b64decode(b64 + pad).decode("utf-8"))
        except Exception:
            payload = None
    matches = bool(
        payload
        and payload.get("product_id") == product_id
        and payload.get("transaction_id") == transaction_id
    )
    return {
        "valid": matches,
        "product_id": product_id,
        "transaction_id": transaction_id,
        "environment": "sandbox",
        "revocation": (payload or {}).get("revocation"),
    }


def find_product(pg: Pg, apple_product_id: str) -> dict | None:
    rows = pg.query(
        "select sku, apple_product_id, kind, entitlement, token_amount, price_usd_cents, active "
        f"from public.token_products where apple_product_id='{apple_product_id}' and active"
    )
    if not rows:
        return None
    sku, apid, kind, entitlement, amount, cents, active = rows[0]
    return {
        "sku": sku,
        "apple_product_id": apid,
        "kind": None if kind == "" else kind,
        "entitlement": None if entitlement == "" else entitlement,
        "token_amount": None if amount == "" else int(amount),
        "price_usd_cents": int(cents),
    }


def iap_validate_and_grant(
    pg: Pg, user_id: str, product: dict, transaction_id: str, *, receipt: str
) -> dict:
    """Server-side verify + idempotent grant, mirroring ``iap/service.ts`` +
    ``iap/store.ts`` + the pure ``decideIapOutcome``. Dedupe is enforced by the
    DB (UNIQUE(transaction_id) on purchase_transactions + UNIQUE(idempotency_key)
    ``purchase:<txid>`` on the credit), so a replayed receipt never double-credits."""
    verified = verify_dev_receipt(receipt, product["apple_product_id"], transaction_id)
    existing_status = pg.scalar(
        f"select status from public.purchase_transactions where transaction_id='{transaction_id}'"
    )

    # decideIapOutcome
    if not verified["valid"]:
        return {"result": "invalid", "granted": False}
    if verified["revocation"] == "refunded":
        outcome = "refunded"
    elif verified["revocation"] == "revoked":
        outcome = "revoked"
    elif existing_status == "verified":
        return {"result": "duplicate", "granted": False}
    else:
        outcome = "granted"

    if outcome in ("refunded", "revoked"):
        pg.execute(
            f"update public.purchase_transactions set status='{outcome}' "
            f"where transaction_id='{transaction_id}'"
        )
        if product["entitlement"]:
            pg.execute(
                "update public.purchase_entitlements set active=false "
                f"where user_id='{user_id}' and entitlement='{product['entitlement']}'"
            )
        elif product["kind"] and product["token_amount"]:
            reason = "refund" if outcome == "refunded" else "revocation"
            try_insert(
                pg,
                "insert into public.token_transactions "
                "(user_id, kind, source, reason, delta, balance_after, idempotency_key) "
                f"values ('{user_id}','{product['kind']}','purchased','{reason}',"
                f"{-int(product['token_amount'])},0,'{reason}:{transaction_id}')",
            )
        return {"result": outcome, "granted": False}

    # granted: record the verified purchase (upsert), then credit idempotently.
    purchase_id = pg.scalar(
        "insert into public.purchase_transactions "
        "(user_id, platform, product_id, transaction_id, status, raw_receipt) "
        f"values ('{user_id}','apple','{product['apple_product_id']}','{transaction_id}',"
        "'verified','{\"environment\":\"sandbox\"}'::jsonb) "
        "on conflict (transaction_id) do update set status='verified' returning id"
    )
    if product["entitlement"]:
        try_insert(
            pg,
            "insert into public.purchase_entitlements (user_id, entitlement, purchase_id, active) "
            f"values ('{user_id}','{product['entitlement']}','{purchase_id}', true)",
        )
    elif product["kind"] and product["token_amount"]:
        key = f"purchase:{transaction_id}"
        try_insert(
            pg,
            "insert into public.token_transactions "
            "(user_id, kind, source, reason, delta, balance_after, idempotency_key, reference_id) "
            f"values ('{user_id}','{product['kind']}','purchased','purchase',"
            f"{int(product['token_amount'])},0,'{key}','{purchase_id}')",
        )
    return {"result": "granted", "granted": True, "purchase_id": purchase_id}


# --- the REAL chart-worker pipeline -------------------------------------------
def _worker_bin() -> list[str] | None:
    venv_bin = REPO_ROOT / "services" / "chart-worker" / ".venv" / "bin" / "chart-worker"
    if venv_bin.is_file():
        return [str(venv_bin)]
    venv_py = REPO_ROOT / "services" / "chart-worker" / ".venv" / "bin" / "python"
    if venv_py.is_file():
        return [str(venv_py), "-m", "chart_worker.cli"]
    return None


def worker_env(pg: Pg) -> dict:
    env = dict(os.environ)
    env["DATABASE_URL"] = pg.url
    return env


def run_worker_until_terminal(pg: Pg, job_id: str, *, timeout_s: int = WORKER_TIMEOUT_S) -> str:
    """Drive the REAL worker (--once cycles) until the job is terminal
    (published/failed). Skips the test if the worker venv is absent."""
    import pytest

    worker = _worker_bin()
    if worker is None:
        pytest.skip(
            "chart-worker venv not found — run `scripts/run-worker.sh --once` once to build it"
        )
    env = worker_env(pg)
    deadline = time.time() + timeout_s
    last = pg.scalar(f"select state from public.processing_jobs where id='{job_id}'") or "upload_completed"
    while time.time() < deadline:
        subprocess.run(
            worker + ["--once"],
            cwd=str(REPO_ROOT / "services" / "chart-worker"),
            env=env,
            capture_output=True,
            text=True,
            timeout=timeout_s,
        )
        last = pg.scalar(f"select state from public.processing_jobs where id='{job_id}'") or last
        if last in ("published", "failed"):
            return last
        time.sleep(1)
    return last


# --- staging a song for the pipeline ------------------------------------------
def stage_song(
    pg: Pg,
    storage,
    master_bytes: bytes,
    *,
    artist_id: str,
    title: str,
    genre: str | None = None,
    visualizer_mode: str = "bars",
    with_attestation: bool = True,
    enqueue: bool = True,
) -> dict:
    """Reproduce the state the API upload+create-song flow leaves behind: a song
    row (status 'processing'), the master object in the R2 adapter, a rights
    attestation, and (when ``enqueue``) a processing job. Labelled harness — it
    never does the analysis/charting itself (that is the worker's real work).

    ``enqueue=False`` stages an in-flight song WITHOUT a job, so the shared
    worker queue never picks it up — used to represent a not-yet-published song
    for catalog-visibility assertions."""
    import hashlib

    master_hash = hashlib.sha256(master_bytes).hexdigest()
    song_id = str(uuid.uuid4())
    asset_id = str(uuid.uuid4())
    storage_key = f"masters/{song_id}.wav"
    storage.put_object(storage_key, master_bytes, content_type="audio/wav")

    genre_sql = "null" if genre is None else f"'{genre}'"
    pg.execute(
        "insert into public.songs (id, artist_id, title, genre, status, visualizer_mode, content_hash) "
        f"values ('{song_id}','{artist_id}','{title}',{genre_sql},'processing','{visualizer_mode}','{master_hash}')"
    )
    pg.execute(
        "insert into public.song_assets "
        "(id, song_id, artist_id, kind, storage_key, content_type, size_bytes, content_hash, uploaded) "
        f"values ('{asset_id}','{song_id}','{artist_id}','master','{storage_key}','audio/wav',"
        f"{len(master_bytes)},'{master_hash}', true)"
    )
    if with_attestation:
        pg.execute(
            "insert into public.song_rights_attestations "
            "(song_id, artist_id, owns_rights, authorized_to_publish, accepts_terms, terms_version) "
            f"values ('{song_id}','{artist_id}', true, true, true, '2026-01')"
        )
    job_id = None
    if enqueue:
        job_id = pg.scalar(
            "insert into public.processing_jobs (song_id, state) "
            f"values ('{song_id}','upload_completed') returning id"
        )
    return {"song_id": song_id, "asset_id": asset_id, "job_id": job_id, "storage_key": storage_key}
