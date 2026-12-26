/**
 * IAP module configuration (SPEC §10, §24). Read directly from `process.env`
 * here rather than the shared `env.ts` (which this module does not own — mirrors
 * the auth module's `config.ts` convention). Defaults are dev-safe; production
 * requires Apple credentials and forbids the dev verifier.
 */

export interface IapVerifierConfig {
  /** Which receipt verifier to use. */
  verifier: "dev" | "apple";
  isProduction: boolean;
  appleConfigured: boolean;
  apple: {
    bundleId: string | null;
    issuerId: string | null;
    keyId: string | null;
    privateKey: string | null;
    environment: "production" | "sandbox";
  };
}

function env(key: string): string | null {
  const v = process.env[key];
  return v && v.trim().length > 0 ? v.trim() : null;
}

export function loadIapConfig(): IapVerifierConfig {
  const isProduction = process.env.NODE_ENV === "production";
  const apple = {
    bundleId: env("APPLE_IAP_BUNDLE_ID"),
    issuerId: env("APPLE_IAP_ISSUER_ID"),
    keyId: env("APPLE_IAP_KEY_ID"),
    privateKey: env("APPLE_IAP_PRIVATE_KEY"),
    environment: (env("APPLE_IAP_ENVIRONMENT") as "production" | "sandbox" | null) ?? "sandbox",
  };
  const appleConfigured = Boolean(apple.bundleId && apple.issuerId && apple.keyId && apple.privateKey);

  // Default to the real adapter in production, the dev adapter otherwise.
  const requested = env("IAP_VERIFIER");
  const verifier: "dev" | "apple" = requested === "apple" || (requested === null && isProduction) ? "apple" : "dev";

  return { verifier, isProduction, appleConfigured, apple };
}
