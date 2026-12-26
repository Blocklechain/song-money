/**
 * Optional observability middleware (ADDITIVE). Times every request, records a
 * request counter + latency histogram into the metrics sink, and forwards
 * server-side errors to the error reporter.
 *
 * WIRING (rootLevelNeed — see docs/OBSERVABILITY.md). This middleware is NOT
 * auto-wired: the bootstrap (services/api/src/index.ts) is owned by the
 * integration lead and this agent does not edit it. To enable full
 * per-request metrics the lead adds ONE line near the top of `createApp`:
 *
 *     import { metricsMiddleware } from "./observability/middleware.js";
 *     app.use("*", metricsMiddleware());
 *
 * Until then, metrics are still available for anything that records directly
 * (e.g. the `health` module), and the seam is fully unit-tested here.
 */
import { createMiddleware } from "hono/factory";
import type { AppEnv } from "../auth-middleware.js";
import { metrics } from "./metrics.js";
import { errorReporter } from "./errors.js";

/** Low-cardinality route label: the matched pattern, never the raw path with ids. */
function routeLabel(c: { req: { routePath?: string; path: string } }): string {
  // Hono exposes the matched pattern as routePath (e.g. "/catalog/:id").
  return c.req.routePath && c.req.routePath !== "/*" ? c.req.routePath : c.req.path;
}

function statusClass(status: number): string {
  return `${Math.floor(status / 100)}xx`;
}

export interface MetricsMiddlewareOptions {
  /** Metric name prefix. Default "http". */
  prefix?: string;
}

/**
 * Hono middleware that records `<prefix>_requests_total` (counter) and
 * `<prefix>_request_duration_ms` (histogram), labelled by method / route /
 * status class, and captures 5xx errors through the error reporter.
 *
 * Hono's `compose` catches a handler throw at the point it is thrown, runs the
 * app's `onError`, and sets `c.error` + the final response — `next()` therefore
 * resolves normally here. So this middleware observes the outcome AFTER the fact
 * (reading `c.error` and the finalised `c.res.status`); it does not re-throw and
 * does not interfere with the existing global error envelope.
 */
export function metricsMiddleware(options: MetricsMiddlewareOptions = {}) {
  const prefix = options.prefix ?? "http";
  return createMiddleware<AppEnv>(async (c, next) => {
    const start = performance.now();
    const method = c.req.method;
    await next();
    const durationMs = performance.now() - start;
    const status = c.res.status;
    const labels = { method, route: routeLabel(c), status: statusClass(status) };
    metrics().increment(`${prefix}_requests_total`, 1, labels);
    metrics().observe(`${prefix}_request_duration_ms`, durationMs, labels);

    // `c.error` is set by Hono when a downstream handler threw (already handled
    // by onError). Forward server-side failures to the error reporter.
    if (c.error && status >= 500) {
      errorReporter().capture(c.error, { path: c.req.path, method, status });
    }
  });
}
