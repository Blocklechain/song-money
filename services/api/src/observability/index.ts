/**
 * Observability seam (SPEC §20/§21). A thin, additive, vendor-neutral set of
 * hooks for metrics, error reporting, and readiness. No business logic; nothing
 * here rewrites an existing feature module or the bootstrap.
 *
 * Wire-up (optional, operator/lead): see docs/OBSERVABILITY.md.
 */
export * from "./metrics.js";
export * from "./errors.js";
export * from "./middleware.js";
export * from "./readiness.js";
