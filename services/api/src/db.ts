/**
 * Supabase service-role client (server only). This client bypasses RLS, so it
 * must never be exposed to clients and is used only by trusted server code.
 * User-scoped operations should still assert ownership explicitly (SPEC §14,
 * §19). Env-driven (SPEC §17).
 */
import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import type { ApiConfig } from "./env.js";

let instance: SupabaseClient | null = null;

export function initDb(config: ApiConfig): SupabaseClient {
  instance = createClient(config.supabase.url, config.supabase.serviceRoleKey, {
    auth: {
      autoRefreshToken: false,
      persistSession: false,
    },
  });
  return instance;
}

export function db(): SupabaseClient {
  if (!instance) {
    throw new Error("Supabase client not initialized — call initDb(config) at boot");
  }
  return instance;
}
