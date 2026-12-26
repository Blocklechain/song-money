/**
 * Error-reporting seam (SPEC §21 phase-7 "monitoring"). A PLUGGABLE hook so
 * unhandled / server-side (5xx) errors can be forwarded to an external error
 * tracker (Sentry / Rollbar / etc.) without the API importing any such SDK.
 *
 * HONESTY (SPEC §24 — never silently substitute a mock for production). The
 * default reporter writes a structured line through the existing logger; it is
 * the labelled dev adapter, NOT a real error tracker. If an operator sets a DSN
 * but no real transport has been wired, `createErrorReporterFromEnv` logs a
 * single loud warning and still falls back to the console reporter — it does
 * NOT pretend the error reached a remote service. Wiring a concrete transport
 * is a documented operator step (infrastructure/monitoring/README.md).
 */
import { bool, type EnvSource } from "@songmoney/shared";
import type { Logger } from "@songmoney/shared";

/** Context attached to a captured error (request path, status, user, etc.). */
export type ErrorContext = Readonly<Record<string, unknown>>;

/** The pluggable error-reporting port. Implementations must never throw. */
export interface ErrorReporter {
  capture(error: unknown, context?: ErrorContext): void;
}

/** Drops everything — used when error reporting is explicitly disabled. */
export function createNoopErrorReporter(): ErrorReporter {
  return { capture() {} };
}

/**
 * The labelled dev adapter: forwards to the structured logger at error level.
 * This is what runs locally and in any environment without a real tracker.
 */
export function createConsoleErrorReporter(log: Logger): ErrorReporter {
  return {
    capture(error, context) {
      log.error("error_reporter.capture", {
        reporter: "console",
        error,
        ...(context ?? {}),
      });
    },
  };
}

/**
 * Build the reporter from config. In dev (no DSN) → console reporter. With a
 * DSN set but no concrete transport compiled in, we log ONE warning so the
 * operator knows the console fallback is in effect, then use the console
 * reporter. `ERROR_REPORTING_ENABLED=false` → no-op.
 */
export function createErrorReporterFromEnv(log: Logger, source: EnvSource = process.env): ErrorReporter {
  if (!bool("ERROR_REPORTING_ENABLED", true, source)) {
    return createNoopErrorReporter();
  }
  const dsn = source.ERROR_REPORTING_DSN?.trim();
  if (dsn) {
    log.warn("error_reporting.dsn_set_but_no_transport", {
      detail:
        "ERROR_REPORTING_DSN is set but no external transport is compiled in. " +
        "Falling back to the console reporter — wire a concrete SDK in observability/errors.ts to deliver remotely.",
    });
  }
  return createConsoleErrorReporter(log);
}

// --- process-wide singleton --------------------------------------------------

let reporter: ErrorReporter = createNoopErrorReporter();

/** Replace the process error reporter (call once at boot). */
export function initErrorReporter(next: ErrorReporter): void {
  reporter = next;
}

/** The current error reporter. */
export function errorReporter(): ErrorReporter {
  return reporter;
}
