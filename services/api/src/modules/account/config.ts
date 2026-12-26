/**
 * Account-module configuration (SPEC §14 account lifecycle, §17 env-based config,
 * §19 — windows/caps are CONFIG, not constants). Read from `process.env` with
 * safe dev defaults so the module builds, runs and is tested locally WITHOUT any
 * production credentials (SPEC §27). A deployment overrides these via env.
 */
export interface AccountConfig {
  /**
   * Grace window, in days, between a user requesting deletion and the
   * irreversible purge becoming due. The user may cancel until then. Config,
   * not a constant (SPEC §19). `0` makes the purge immediately due (used only
   * where an operator deliberately disables the window).
   */
  deletionGraceDays: number;
  /**
   * Lifetime, in hours, of a generated data-export download link. After this
   * the signed URL stops working and the user re-requests (SPEC §14).
   */
  exportTtlHours: number;
}

function envInt(env: NodeJS.ProcessEnv, key: string, fallback: number, min: number): number {
  const v = env[key];
  if (v === undefined || v === "") return fallback;
  const n = Number.parseInt(v, 10);
  return Number.isFinite(n) && n >= min ? n : fallback;
}

/** Load + validate the account-module configuration from the environment. */
export function loadAccountConfig(env: NodeJS.ProcessEnv = process.env): AccountConfig {
  return {
    deletionGraceDays: envInt(env, "ACCOUNT_DELETION_GRACE_DAYS", 30, 0),
    exportTtlHours: envInt(env, "ACCOUNT_DATA_EXPORT_TTL_HOURS", 24, 1),
  };
}

let cached: AccountConfig | null = null;

/** Process-wide account config (lazily loaded once; override in tests). */
export function accountConfig(): AccountConfig {
  if (!cached) cached = loadAccountConfig();
  return cached;
}

/** Test seam: inject a config (or clear with `null` to reload from env). */
export function setAccountConfig(cfg: AccountConfig | null): void {
  cached = cfg;
}
