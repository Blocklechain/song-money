/**
 * API bootstrap (SPEC §17). Loads config, wires the structured logger, the
 * Supabase service-role client, global error handling + CORS, a `/health`
 * probe, and the folder-based module auto-loader. Modules are NOT implemented
 * here — each lives in its own `src/modules/<name>/` folder.
 */
import { serve } from "@hono/node-server";
import { Hono } from "hono";
import { cors } from "hono/cors";
import { AppError } from "@songmoney/shared";
import type { ApiErrorResponse } from "@songmoney/contracts";
import { loadConfig } from "./env.js";
import { initLogger, logger } from "./logger.js";
import { initDb } from "./db.js";
import { loadModules } from "./router.js";
import type { AppEnv } from "./auth-middleware.js";
import { metricsMiddleware } from "./observability/middleware.js";
import { initErrorReporter, createErrorReporterFromEnv } from "./observability/errors.js";

export async function createApp(): Promise<Hono<AppEnv>> {
  const config = loadConfig();
  const log = initLogger(config.logLevel);
  initDb(config);

  // Observability (SPEC §20/§21): install the per-request metrics + error-capture
  // reporter so `/health/metrics` reflects real traffic. Additive and early in the
  // chain so every request (including CORS preflight) is timed and counted.
  initErrorReporter(createErrorReporterFromEnv(log));

  const app = new Hono<AppEnv>();

  app.use("*", metricsMiddleware());

  app.use(
    "*",
    cors({
      origin: config.corsOrigins,
      allowMethods: ["GET", "POST", "PATCH", "DELETE", "OPTIONS"],
      allowHeaders: ["Authorization", "Content-Type", "Idempotency-Key"],
    }),
  );

  // Uniform error envelope (mirrors @songmoney/contracts ApiErrorResponse).
  app.onError((e, c) => {
    const appErr = e instanceof AppError ? e : AppError.internal(e.message);
    if (appErr.status >= 500) {
      log.error("unhandled error", { error: e, path: c.req.path });
    } else {
      log.warn("request error", { code: appErr.code, path: c.req.path });
    }
    const body: ApiErrorResponse = {
      error: { code: appErr.code, message: appErr.message, details: appErr.details ?? null },
    };
    return c.json(body, appErr.status as 400);
  });

  app.notFound((c) => {
    const body: ApiErrorResponse = {
      error: { code: "not_found", message: "Not found", details: null },
    };
    return c.json(body, 404);
  });

  app.get("/health", (c) => c.json({ status: "ok", service: "api", ts: new Date().toISOString() }));

  const mounted = await loadModules(app);
  log.info("api ready", { modules: mounted });

  return app;
}

async function main(): Promise<void> {
  const config = loadConfig();
  const app = await createApp();
  serve({ fetch: app.fetch, hostname: config.host, port: config.port }, (info) => {
    logger().info("listening", { host: config.host, port: info.port });
  });
}

// Run only when invoked directly (not when imported by tests).
if (import.meta.url === `file://${process.argv[1]}`) {
  main().catch((e) => {
    logger().error("fatal boot error", { error: e });
    process.exit(1);
  });
}
