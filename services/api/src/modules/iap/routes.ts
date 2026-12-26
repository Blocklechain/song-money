/**
 * Apple IAP endpoints (SPEC §10), mounted at `/iap`.
 *
 *   GET  /iap/products   the active store catalog (prices + what each grants)
 *   POST /iap/validate   verify a StoreKit receipt server-side and grant the
 *                        right bucket idempotently (dedupe by transaction id)
 *
 * All digital purchases are Apple IAP only. No client success flag is trusted;
 * a grant happens only after server-side verification succeeds.
 */
import { Hono } from "hono";
import { IapValidateRequest } from "@songmoney/contracts";
import type { AppEnv } from "../../auth-middleware.js";
import { getAuth, requireAuth } from "../../auth-middleware.js";
import { validateBody } from "../../validate.js";
import { getStoreCatalog, validateAndGrant } from "./service.js";

const routes = new Hono<AppEnv>();

/** GET /iap/products — public catalog (no auth required to browse prices). */
routes.get("/products", async (c) => {
  return c.json(await getStoreCatalog());
});

/** POST /iap/validate — verify + grant for the authenticated caller. */
routes.post("/validate", requireAuth, async (c) => {
  const { userId } = getAuth(c);
  const body = await validateBody(c, IapValidateRequest);
  const result = await validateAndGrant(userId, body);
  return c.json(result);
});

export default routes;
