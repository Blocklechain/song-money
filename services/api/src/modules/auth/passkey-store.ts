/**
 * Passkey (WebAuthn) persistence (SPEC §14).
 *
 * Two record kinds:
 *  - **credentials** — a registered authenticator's public key + signature
 *    counter + metadata. The counter MUST be persisted and advanced on every
 *    assertion to defeat replay (per `@simplewebauthn` guidance).
 *  - **challenges** — a short-lived, single-use server challenge bound to a
 *    ceremony id. Consumed (deleted) on verify; expired challenges are rejected.
 *
 * Production storage is Postgres tables `webauthn_credentials` and
 * `webauthn_challenges` (DDL in the module README; added to migrations via the
 * delivery's root-level-needs list since this agent may not edit
 * `supabase/migrations`). The in-memory implementation is a labeled development
 * adapter used by tests and offline dev.
 *
 * Public keys are stored as base64url text — portable, and the exact bytes the
 * verifier needs — rather than as driver-specific binary.
 */
import type { SupabaseClient } from "@supabase/supabase-js";
import { AppError } from "@songmoney/shared";
import { isoBase64URL } from "@simplewebauthn/server/helpers";
import type { AuthenticatorTransportFuture } from "@simplewebauthn/server";

export type CeremonyType = "registration" | "authentication";

export interface StoredChallenge {
  ceremonyId: string;
  userId: string | null;
  challenge: string;
  type: CeremonyType;
}

export interface StoredCredential {
  credentialId: string;
  userId: string;
  publicKey: Uint8Array;
  counter: number;
  deviceType: string;
  backedUp: boolean;
  transports: AuthenticatorTransportFuture[] | null;
  label: string | null;
  createdAt: string;
  lastUsedAt: string | null;
}

export interface NewCredential {
  credentialId: string;
  userId: string;
  publicKey: Uint8Array;
  counter: number;
  deviceType: string;
  backedUp: boolean;
  transports: AuthenticatorTransportFuture[] | null;
  label: string | null;
}

export interface CredentialDescriptor {
  id: string;
  transports: AuthenticatorTransportFuture[] | undefined;
}

export interface PasskeyStore {
  saveChallenge(c: StoredChallenge, ttlSeconds: number): Promise<void>;
  /** Fetch and DELETE a challenge (single use). Null if missing/expired. */
  consumeChallenge(ceremonyId: string): Promise<StoredChallenge | null>;
  addCredential(c: NewCredential): Promise<StoredCredential>;
  getCredential(credentialId: string): Promise<StoredCredential | null>;
  listByUser(userId: string): Promise<StoredCredential[]>;
  listDescriptors(userId: string): Promise<CredentialDescriptor[]>;
  advanceCounter(credentialId: string, newCounter: number): Promise<void>;
  deleteCredential(userId: string, credentialId: string): Promise<boolean>;
}

// =============================================================================
// Supabase (production)
// =============================================================================

export class SupabasePasskeyStore implements PasskeyStore {
  constructor(private readonly client: SupabaseClient) {}

  async saveChallenge(c: StoredChallenge, ttlSeconds: number): Promise<void> {
    const expiresAt = new Date(Date.now() + ttlSeconds * 1000).toISOString();
    const { error } = await this.client.from("webauthn_challenges").insert({
      id: c.ceremonyId,
      user_id: c.userId,
      challenge: c.challenge,
      ceremony_type: c.type,
      expires_at: expiresAt,
    });
    if (error) throw AppError.internal(`saveChallenge failed: ${error.message}`);
  }

  async consumeChallenge(ceremonyId: string): Promise<StoredChallenge | null> {
    // Atomic single-use: DELETE ... RETURNING. A row returned here cannot be
    // returned to a concurrent request.
    const { data, error } = await this.client
      .from("webauthn_challenges")
      .delete()
      .eq("id", ceremonyId)
      .select("id, user_id, challenge, ceremony_type, expires_at")
      .maybeSingle();
    if (error) throw AppError.internal(`consumeChallenge failed: ${error.message}`);
    if (!data) return null;
    if (new Date(data.expires_at).getTime() < Date.now()) return null;
    return {
      ceremonyId: data.id,
      userId: data.user_id,
      challenge: data.challenge,
      type: data.ceremony_type as CeremonyType,
    };
  }

  async addCredential(c: NewCredential): Promise<StoredCredential> {
    const { data, error } = await this.client
      .from("webauthn_credentials")
      .insert({
        user_id: c.userId,
        credential_id: c.credentialId,
        public_key: isoBase64URL.fromBuffer(c.publicKey),
        counter: c.counter,
        device_type: c.deviceType,
        backed_up: c.backedUp,
        transports: c.transports,
        label: c.label,
      })
      .select("*")
      .single();
    if (error) {
      if (error.code === "23505") throw AppError.conflict("This passkey is already registered");
      throw AppError.internal(`addCredential failed: ${error.message}`);
    }
    return mapCredential(data);
  }

  async getCredential(credentialId: string): Promise<StoredCredential | null> {
    const { data, error } = await this.client
      .from("webauthn_credentials")
      .select("*")
      .eq("credential_id", credentialId)
      .maybeSingle();
    if (error) throw AppError.internal(`getCredential failed: ${error.message}`);
    return data ? mapCredential(data) : null;
  }

  async listByUser(userId: string): Promise<StoredCredential[]> {
    const { data, error } = await this.client
      .from("webauthn_credentials")
      .select("*")
      .eq("user_id", userId)
      .order("created_at", { ascending: true });
    if (error) throw AppError.internal(`listByUser failed: ${error.message}`);
    return (data ?? []).map(mapCredential);
  }

  async listDescriptors(userId: string): Promise<CredentialDescriptor[]> {
    const creds = await this.listByUser(userId);
    return creds.map((c) => ({ id: c.credentialId, transports: c.transports ?? undefined }));
  }

  async advanceCounter(credentialId: string, newCounter: number): Promise<void> {
    const { error } = await this.client
      .from("webauthn_credentials")
      .update({ counter: newCounter, last_used_at: new Date().toISOString() })
      .eq("credential_id", credentialId);
    if (error) throw AppError.internal(`advanceCounter failed: ${error.message}`);
  }

  async deleteCredential(userId: string, credentialId: string): Promise<boolean> {
    const { data, error } = await this.client
      .from("webauthn_credentials")
      .delete()
      .eq("user_id", userId)
      .eq("credential_id", credentialId)
      .select("credential_id");
    if (error) throw AppError.internal(`deleteCredential failed: ${error.message}`);
    return (data?.length ?? 0) > 0;
  }
}

function mapCredential(row: {
  credential_id: string;
  user_id: string;
  public_key: string;
  counter: number;
  device_type: string;
  backed_up: boolean;
  transports: string[] | null;
  label: string | null;
  created_at: string;
  last_used_at: string | null;
}): StoredCredential {
  return {
    credentialId: row.credential_id,
    userId: row.user_id,
    publicKey: isoBase64URL.toBuffer(row.public_key),
    counter: row.counter,
    deviceType: row.device_type,
    backedUp: row.backed_up,
    transports: (row.transports as AuthenticatorTransportFuture[] | null) ?? null,
    label: row.label,
    createdAt: row.created_at,
    lastUsedAt: row.last_used_at,
  };
}

// =============================================================================
// In-memory (DEVELOPMENT ADAPTER — never production)
// =============================================================================

export class InMemoryPasskeyStore implements PasskeyStore {
  private readonly challenges = new Map<string, StoredChallenge & { expiresAt: number }>();
  private readonly credentials = new Map<string, StoredCredential>();

  async saveChallenge(c: StoredChallenge, ttlSeconds: number): Promise<void> {
    this.challenges.set(c.ceremonyId, { ...c, expiresAt: Date.now() + ttlSeconds * 1000 });
  }

  async consumeChallenge(ceremonyId: string): Promise<StoredChallenge | null> {
    const row = this.challenges.get(ceremonyId);
    if (!row) return null;
    this.challenges.delete(ceremonyId); // single-use
    if (row.expiresAt < Date.now()) return null;
    return { ceremonyId: row.ceremonyId, userId: row.userId, challenge: row.challenge, type: row.type };
  }

  async addCredential(c: NewCredential): Promise<StoredCredential> {
    if (this.credentials.has(c.credentialId)) {
      throw AppError.conflict("This passkey is already registered");
    }
    const stored: StoredCredential = {
      ...c,
      createdAt: new Date().toISOString(),
      lastUsedAt: null,
    };
    this.credentials.set(c.credentialId, stored);
    return stored;
  }

  async getCredential(credentialId: string): Promise<StoredCredential | null> {
    return this.credentials.get(credentialId) ?? null;
  }

  async listByUser(userId: string): Promise<StoredCredential[]> {
    return [...this.credentials.values()]
      .filter((c) => c.userId === userId)
      .sort((a, b) => a.createdAt.localeCompare(b.createdAt));
  }

  async listDescriptors(userId: string): Promise<CredentialDescriptor[]> {
    return (await this.listByUser(userId)).map((c) => ({
      id: c.credentialId,
      transports: c.transports ?? undefined,
    }));
  }

  async advanceCounter(credentialId: string, newCounter: number): Promise<void> {
    const cred = this.credentials.get(credentialId);
    if (cred) {
      cred.counter = newCounter;
      cred.lastUsedAt = new Date().toISOString();
    }
  }

  async deleteCredential(userId: string, credentialId: string): Promise<boolean> {
    const cred = this.credentials.get(credentialId);
    if (!cred || cred.userId !== userId) return false;
    this.credentials.delete(credentialId);
    return true;
  }
}
