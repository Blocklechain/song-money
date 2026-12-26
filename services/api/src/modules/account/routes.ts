/**
 * Account module — Phase-7 account lifecycle + privacy/terms (SPEC §14, §15).
 * Mounted at `/account` by the folder auto-loader (src/router.ts).
 *
 *   POST   /account/deletion    request account deletion (grace period begins)
 *   GET    /account/deletion    the caller's current/latest deletion request
 *   DELETE /account/deletion    cancel a deletion request (within grace)
 *   POST   /account/export      request a "download my data" export
 *   GET    /account/export      the caller's export requests
 *   GET    /account/terms       per-policy acceptance posture (current vs accepted)
 *   POST   /account/terms       accept current Terms / Privacy versions
 *   GET    /account/consent     the caller's privacy-consent toggles
 *   PUT    /account/consent     set a single privacy-consent toggle
 *
 * Every route requires an authenticated principal (§14). The SERVER owns all
 * deletion/export/terms state (§27); clients only reflect it.
 *
 * SKELETON: handlers are wired, but the service/store they call throw honest
 * not-implemented errors for the Phase-7 build agent to fill (SPEC §27).
 */
import { Hono } from "hono";
import {
  CreateAccountDeletionInput,
  CreateDataExportInput,
  AcceptTermsInput,
  SetConsentInput,
} from "@songmoney/contracts";
import type { AppEnv } from "../../auth-middleware.js";
import { requireAuth, getAuth } from "../../auth-middleware.js";
import { validateBody } from "../../validate.js";
import { supabaseAccountStore } from "./store.js";
import * as svc from "./service.js";

const store = supabaseAccountStore();
const routes = new Hono<AppEnv>();

// --- Account deletion -------------------------------------------------------

routes.post("/deletion", requireAuth, async (c) => {
  const auth = getAuth(c);
  const body = await validateBody(c, CreateAccountDeletionInput);
  const res = await svc.requestDeletion(store, auth.userId, body);
  return c.json(res, 201);
});

routes.get("/deletion", requireAuth, async (c) => {
  const auth = getAuth(c);
  return c.json(await svc.getDeletion(store, auth.userId));
});

routes.delete("/deletion", requireAuth, async (c) => {
  const auth = getAuth(c);
  return c.json(await svc.cancelDeletion(store, auth.userId));
});

// --- Data export ------------------------------------------------------------

routes.post("/export", requireAuth, async (c) => {
  const auth = getAuth(c);
  await validateBody(c, CreateDataExportInput);
  const res = await svc.requestExport(store, auth.userId);
  return c.json(res, 201);
});

routes.get("/export", requireAuth, async (c) => {
  const auth = getAuth(c);
  return c.json(await svc.listExports(store, auth.userId));
});

// --- Policy / terms ---------------------------------------------------------

routes.get("/terms", requireAuth, async (c) => {
  const auth = getAuth(c);
  return c.json(await svc.getTermsStatus(store, auth.userId));
});

routes.post("/terms", requireAuth, async (c) => {
  const auth = getAuth(c);
  const body = await validateBody(c, AcceptTermsInput);
  return c.json(await svc.acceptTerms(store, auth.userId, body));
});

// --- Privacy consent --------------------------------------------------------

routes.get("/consent", requireAuth, async (c) => {
  const auth = getAuth(c);
  return c.json(await svc.listConsents(store, auth.userId));
});

routes.put("/consent", requireAuth, async (c) => {
  const auth = getAuth(c);
  const body = await validateBody(c, SetConsentInput);
  return c.json(await svc.setConsent(store, auth.userId, body));
});

export default routes;
