/**
 * TEST-ONLY in-memory stand-in for the Supabase/Postgres client, faithful to the
 * parts of `0001_init.sql` the economy depends on (SPEC §10, §23). It is NOT a
 * dev adapter for product behaviour and is never wired into a running service —
 * it exists purely so the unlock/wallet behaviour tests can exercise the REAL
 * `service.ts` code paths (ordering, idempotency, concurrency convergence, the
 * non-negative-balance guard) deterministically, with no Postgres and no cloud
 * credentials.
 *
 * Modelled invariants, matching the migration exactly:
 *   - `token_accounts` UNIQUE(user_id, kind), free/purchased each CHECK (>= 0).
 *   - `token_transactions` UNIQUE(idempotency_key); a BEFORE-INSERT trigger
 *     (`token_tx_apply`) upserts the account, applies the signed delta to the
 *     chosen bucket, and ABORTS the whole insert if the bucket would go negative.
 *   - `player_song_unlocks` UNIQUE(user_id, song_id).
 * Postgres SQLSTATEs are mirrored: 23505 unique-violation, 23514 check-violation.
 *
 * Atomicity under "concurrency": every terminal (`_run`) is fully synchronous, so
 * when tests interleave calls with `Promise.all`, each insert's unique-check +
 * balance-mutation is an indivisible critical section relative to other
 * microtasks — exactly like the row-locking the real trigger relies on.
 */

export type TokenKind = "upload" | "unlock";
export type TokenSourceBucket = "free" | "purchased";

interface Row {
  [key: string]: unknown;
}

interface TokenAccountRow extends Row {
  user_id: string;
  kind: TokenKind;
  free_balance: number;
  purchased_balance: number;
}

interface TokenTxRow extends Row {
  user_id: string;
  kind: TokenKind;
  source: TokenSourceBucket;
  delta: number;
  balance_after: number;
  idempotency_key: string;
}

interface UnlockRow extends Row {
  user_id: string;
  song_id: string;
  source: string;
  created_at: string;
}

export interface FakeStore {
  songs: Row[];
  token_accounts: TokenAccountRow[];
  token_transactions: TokenTxRow[];
  player_song_unlocks: UnlockRow[];
  purchase_entitlements: Row[];
}

interface DbError {
  code: string;
  message: string;
}
interface DbResult {
  data: unknown;
  error: DbError | null;
}

const UNIQUE_VIOLATION = "23505";
const CHECK_VIOLATION = "23514";

/** Emulate the `token_tx_apply()` BEFORE-INSERT trigger + the two UNIQUE/CHECK
 *  guards on `token_transactions`/`token_accounts`. Returns the persisted result
 *  or a Postgres-shaped error WITHOUT mutating state on failure (as an aborted
 *  INSERT would leave nothing behind). */
function insertTokenTransaction(store: FakeStore, row: TokenTxRow): DbResult {
  // UNIQUE(idempotency_key): exactly-once ledger application.
  if (store.token_transactions.some((t) => t.idempotency_key === row.idempotency_key)) {
    return { data: null, error: { code: UNIQUE_VIOLATION, message: "duplicate key value violates unique constraint" } };
  }

  // Trigger: ensure the (user_id, kind) account exists.
  let account = store.token_accounts.find((a) => a.user_id === row.user_id && a.kind === row.kind);
  if (!account) {
    account = { user_id: row.user_id, kind: row.kind, free_balance: 0, purchased_balance: 0 };
    store.token_accounts.push(account);
  }

  // Trigger: apply the signed delta to the chosen bucket, then enforce CHECK >= 0.
  const bucket: TokenSourceBucket = row.source;
  const next = (bucket === "free" ? account.free_balance : account.purchased_balance) + row.delta;
  if (next < 0) {
    // The account CHECK aborts the whole INSERT — no ledger row, no balance change.
    return { data: null, error: { code: CHECK_VIOLATION, message: "new row violates check constraint" } };
  }
  if (bucket === "free") account.free_balance = next;
  else account.purchased_balance = next;

  // balance_after is DERIVED by the trigger (overriding any client value).
  const persisted: TokenTxRow = { ...row, balance_after: next };
  store.token_transactions.push(persisted);
  return { data: [persisted], error: null };
}

/** UNIQUE(user_id, song_id): permanent unlocks never duplicate. */
function insertPlayerSongUnlock(store: FakeStore, row: UnlockRow): DbResult {
  if (store.player_song_unlocks.some((u) => u.user_id === row.user_id && u.song_id === row.song_id)) {
    return { data: null, error: { code: UNIQUE_VIOLATION, message: "duplicate key value violates unique constraint" } };
  }
  const persisted = { ...row, created_at: row.created_at ?? new Date().toISOString() };
  store.player_song_unlocks.push(persisted);
  return { data: [persisted], error: null };
}

/** A minimal, thenable query builder matching the chains `service.ts` uses:
 *  `.from(t).select(c).eq(...).maybeSingle()`, `.from(t).select(c).eq(...)`,
 *  `.from(t).insert(row)`. Awaiting it runs the terminal exactly once. */
class FakeQuery implements PromiseLike<DbResult> {
  private filters: Array<[string, unknown]> = [];
  private op: "select" | "insert" = "select";
  private single = false;
  private insertRow: Row | null = null;

  constructor(
    private store: FakeStore,
    private table: keyof FakeStore,
  ) {}

  select(_columns?: string): this {
    this.op = "select";
    return this;
  }
  insert(row: Row): this {
    this.op = "insert";
    this.insertRow = row;
    return this;
  }
  eq(column: string, value: unknown): this {
    this.filters.push([column, value]);
    return this;
  }
  maybeSingle(): this {
    this.single = true;
    return this;
  }

  private rows(): Row[] {
    const all = this.store[this.table] as Row[];
    return all.filter((r) => this.filters.every(([c, v]) => r[c] === v));
  }

  private run(): DbResult {
    if (this.op === "insert") {
      const row = this.insertRow as Row;
      if (this.table === "token_transactions") return insertTokenTransaction(this.store, row as TokenTxRow);
      if (this.table === "player_song_unlocks") return insertPlayerSongUnlock(this.store, row as UnlockRow);
      (this.store[this.table] as Row[]).push(row);
      return { data: [row], error: null };
    }
    const matched = this.rows();
    if (this.single) return { data: matched[0] ?? null, error: null };
    return { data: matched, error: null };
  }

  then<R1 = DbResult, R2 = never>(
    onfulfilled?: ((value: DbResult) => R1 | PromiseLike<R1>) | null,
    onrejected?: ((reason: unknown) => R2 | PromiseLike<R2>) | null,
  ): PromiseLike<R1 | R2> {
    // Synchronous terminal → an indivisible critical section under interleaving.
    return Promise.resolve(this.run()).then(onfulfilled, onrejected);
  }
}

export interface FakeDb {
  from(table: keyof FakeStore): FakeQuery;
  _store: FakeStore;
}

/** Build a fresh fake client over an (optionally seeded) store. */
export function makeFakeDb(seed: Partial<FakeStore> = {}): FakeDb {
  const store: FakeStore = {
    songs: seed.songs ?? [],
    token_accounts: seed.token_accounts ?? [],
    token_transactions: seed.token_transactions ?? [],
    player_song_unlocks: seed.player_song_unlocks ?? [],
    purchase_entitlements: seed.purchase_entitlements ?? [],
  };
  return {
    from: (table) => new FakeQuery(store, table),
    _store: store,
  };
}

/** Convenience: a published song row. */
export function publishedSong(id: string): Row {
  return { id, status: "published" };
}

/** Convenience: a token_accounts row. */
export function account(userId: string, kind: TokenKind, free: number, purchased: number): TokenAccountRow {
  return { user_id: userId, kind, free_balance: free, purchased_balance: purchased };
}
