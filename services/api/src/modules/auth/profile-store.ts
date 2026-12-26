/**
 * Profile + signup-grant persistence (SPEC §14, §10, §19).
 *
 * `profiles` is the application identity row (one per account, player + artist
 * capabilities). Username uniqueness — including CASE-INSENSITIVE uniqueness —
 * is guaranteed by the DB `citext` UNIQUE index (`profiles_username_key`); this
 * layer relies on that index as the real guard and translates its unique
 * violation into a clean `conflict` error. It never performs a check-then-insert
 * race in place of the constraint.
 *
 * Signup token grants (10 upload + 100 unlock, SPEC §10) are issued once per
 * account using the deterministic idempotency key documented in
 * `0003_seed.sql`: `signup_grant:<kind>:<user_id>`. `token_transactions` has a
 * UNIQUE(idempotency_key), so a retried signup can never double-grant.
 */
import type { SupabaseClient } from "@supabase/supabase-js";
import { AppError } from "@songmoney/shared";

export interface ProfileRecord {
  userId: string;
  username: string;
  usernameDisplay: string;
  isArtist: boolean;
  createdAt: string;
}

export type TokenKindKey = "upload" | "unlock";
export interface TokenBalances {
  upload: { free: number; purchased: number };
  unlock: { free: number; purchased: number };
}

export interface ProfileStore {
  /**
   * Insert the profile row. Throws `conflict` when the username is taken
   * (case-insensitively) — surfaced from the DB unique index, not a pre-check.
   */
  createProfile(userId: string, username: string): Promise<ProfileRecord>;
  getProfile(userId: string): Promise<ProfileRecord | null>;
  /** Case-insensitive lookup by username (citext), for username sign-in. */
  getProfileByUsername(username: string): Promise<ProfileRecord | null>;
  deleteProfile(userId: string): Promise<void>;
  /** Idempotent signup grants (SPEC §10). Returns the number of grants applied. */
  grantSignupTokens(userId: string): Promise<number>;
  getTokenBalances(userId: string): Promise<TokenBalances>;
}

const DUP_USERNAME = "That username is already taken";

// =============================================================================
// Supabase (production)
// =============================================================================

export class SupabaseProfileStore implements ProfileStore {
  constructor(private readonly client: SupabaseClient) {}

  async createProfile(userId: string, username: string): Promise<ProfileRecord> {
    const { data, error } = await this.client
      .from("profiles")
      .insert({ id: userId, username, username_display: username })
      .select("id, username, username_display, is_artist, created_at")
      .single();
    if (error) {
      // 23505 = unique_violation (the citext username index, SPEC §14/§19).
      if (error.code === "23505") throw AppError.conflict(DUP_USERNAME);
      throw AppError.internal(`createProfile failed: ${error.message}`);
    }
    return mapRow(data);
  }

  async getProfile(userId: string): Promise<ProfileRecord | null> {
    const { data, error } = await this.client
      .from("profiles")
      .select("id, username, username_display, is_artist, created_at")
      .eq("id", userId)
      .maybeSingle();
    if (error) throw AppError.internal(`getProfile failed: ${error.message}`);
    return data ? mapRow(data) : null;
  }

  async getProfileByUsername(username: string): Promise<ProfileRecord | null> {
    // `username` is citext, so equality is already case-insensitive.
    const { data, error } = await this.client
      .from("profiles")
      .select("id, username, username_display, is_artist, created_at")
      .eq("username", username)
      .maybeSingle();
    if (error) throw AppError.internal(`getProfileByUsername failed: ${error.message}`);
    return data ? mapRow(data) : null;
  }

  async deleteProfile(userId: string): Promise<void> {
    // Normally cascades from auth.users deletion; deleted explicitly too so the
    // profile (and its username) is freed even if backend deletion is deferred.
    const { error } = await this.client.from("profiles").delete().eq("id", userId);
    if (error) throw AppError.internal(`deleteProfile failed: ${error.message}`);
  }

  async grantSignupTokens(userId: string): Promise<number> {
    const { data: defs, error: defErr } = await this.client
      .from("free_grant_definitions")
      .select("kind, amount")
      .eq("active", true);
    if (defErr) throw AppError.internal(`grant lookup failed: ${defErr.message}`);

    let applied = 0;
    for (const def of defs ?? []) {
      const idempotencyKey = `signup_grant:${def.kind}:${userId}`;
      const { error } = await this.client.from("token_transactions").insert({
        user_id: userId,
        kind: def.kind,
        source: "free",
        reason: "signup_grant",
        delta: def.amount,
        balance_after: 0, // overwritten by the token_tx_apply() trigger
        idempotency_key: idempotencyKey,
      });
      if (!error) {
        applied++;
        continue;
      }
      // Already granted (idempotency unique) — exactly-once, not an error.
      if (error.code === "23505") continue;
      throw AppError.internal(`signup grant failed: ${error.message}`);
    }
    return applied;
  }

  async getTokenBalances(userId: string): Promise<TokenBalances> {
    const { data, error } = await this.client
      .from("token_accounts")
      .select("kind, free_balance, purchased_balance")
      .eq("user_id", userId);
    if (error) throw AppError.internal(`balance lookup failed: ${error.message}`);
    const out: TokenBalances = { upload: { free: 0, purchased: 0 }, unlock: { free: 0, purchased: 0 } };
    for (const row of data ?? []) {
      const kind = row.kind as TokenKindKey;
      if (kind === "upload" || kind === "unlock") {
        out[kind] = { free: row.free_balance ?? 0, purchased: row.purchased_balance ?? 0 };
      }
    }
    return out;
  }
}

function mapRow(row: {
  id: string;
  username: string;
  username_display: string;
  is_artist: boolean;
  created_at: string;
}): ProfileRecord {
  return {
    userId: row.id,
    username: row.username,
    usernameDisplay: row.username_display,
    isArtist: row.is_artist,
    createdAt: row.created_at,
  };
}

// =============================================================================
// In-memory (DEVELOPMENT ADAPTER — never production)
// =============================================================================

/**
 * Faithfully reproduces the DB guarantees the production store leans on:
 * case-insensitive username uniqueness (as the citext index would) and
 * exactly-once signup grants keyed by idempotency key.
 */
export class InMemoryProfileStore implements ProfileStore {
  private readonly byId = new Map<string, ProfileRecord>();
  private readonly usernameIndex = new Map<string, string>(); // lower(username) -> userId
  private readonly grantKeys = new Set<string>();
  private readonly balances = new Map<string, TokenBalances>();

  /** The signup grants a fresh account receives (mirrors 0003_seed.sql). */
  static readonly SIGNUP_GRANTS: ReadonlyArray<{ kind: TokenKindKey; amount: number }> = [
    { kind: "upload", amount: 10 },
    { kind: "unlock", amount: 100 },
  ];

  async createProfile(userId: string, username: string): Promise<ProfileRecord> {
    const lower = username.toLowerCase();
    if (this.usernameIndex.has(lower)) throw AppError.conflict(DUP_USERNAME);
    const record: ProfileRecord = {
      userId,
      username: lower, // citext compares case-insensitively; stored canonical
      usernameDisplay: username,
      isArtist: false,
      createdAt: new Date().toISOString(),
    };
    this.byId.set(userId, record);
    this.usernameIndex.set(lower, userId);
    return record;
  }

  async getProfile(userId: string): Promise<ProfileRecord | null> {
    return this.byId.get(userId) ?? null;
  }

  async getProfileByUsername(username: string): Promise<ProfileRecord | null> {
    const id = this.usernameIndex.get(username.toLowerCase());
    return id ? (this.byId.get(id) ?? null) : null;
  }

  async deleteProfile(userId: string): Promise<void> {
    const rec = this.byId.get(userId);
    if (!rec) return;
    this.byId.delete(userId);
    this.usernameIndex.delete(rec.username.toLowerCase());
    this.balances.delete(userId);
    for (const key of this.grantKeys) if (key.endsWith(`:${userId}`)) this.grantKeys.delete(key);
  }

  async grantSignupTokens(userId: string): Promise<number> {
    const bal = this.balances.get(userId) ?? {
      upload: { free: 0, purchased: 0 },
      unlock: { free: 0, purchased: 0 },
    };
    let applied = 0;
    for (const g of InMemoryProfileStore.SIGNUP_GRANTS) {
      const key = `signup_grant:${g.kind}:${userId}`;
      if (this.grantKeys.has(key)) continue;
      this.grantKeys.add(key);
      bal[g.kind].free += g.amount;
      applied++;
    }
    this.balances.set(userId, bal);
    return applied;
  }

  async getTokenBalances(userId: string): Promise<TokenBalances> {
    return (
      this.balances.get(userId) ?? {
        upload: { free: 0, purchased: 0 },
        unlock: { free: 0, purchased: 0 },
      }
    );
  }
}
