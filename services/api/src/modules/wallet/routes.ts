/**
 * Wallet endpoint (SPEC §10), mounted at `/wallet`.
 *
 *   GET /wallet   the authenticated caller's server-authoritative balances
 *                 (free vs purchased, per token kind) + durable entitlements.
 *
 * Balances are NEVER derived from client input.
 */
import { Hono } from "hono";
import type { AppEnv } from "../../auth-middleware.js";
import { getAuth, requireAuth } from "../../auth-middleware.js";
import { readWallet } from "./service.js";

const routes = new Hono<AppEnv>();

routes.get("/", requireAuth, async (c) => {
  const { userId } = getAuth(c);
  return c.json(await readWallet(userId));
});

export default routes;
