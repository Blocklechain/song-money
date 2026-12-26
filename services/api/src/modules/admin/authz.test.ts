/**
 * Admin authorization tests (SPEC §23 — admin-only enforcement). Exercises the
 * enforcement middleware with an injected fake authorizer and a tiny Hono app,
 * plus the env-allowlist authorizer path. No Supabase session required. Run:
 *   cd services/api && node --import tsx --test "src/modules/admin/*.test.ts"
 */
import { test } from "vitest";
import assert from "node:assert/strict";
import { Hono } from "hono";
import { AppError } from "@songmoney/shared";
import type { AppEnv, AuthPrincipal } from "../../auth-middleware.js";
import type { ApiErrorResponse } from "@songmoney/contracts";
import { requireAdminPrincipal, supabaseAdminAuthorizer, safeKeyEqual, type AdminAuthorizer } from "./authz.js";

/** Authorizer that treats one id as admin. */
function fakeAuthorizer(adminId: string): AdminAuthorizer {
  return { async isAdmin(userId) { return userId === adminId; } };
}

/** App that optionally attaches a principal, then applies the admin gate. */
function buildApp(authorizer: AdminAuthorizer, principal: AuthPrincipal | null): Hono<AppEnv> {
  const app = new Hono<AppEnv>();
  app.onError((e, c) => {
    const err = e instanceof AppError ? e : AppError.internal(String(e));
    const body: ApiErrorResponse = { error: { code: err.code, message: err.message, details: null } };
    return c.json(body, err.status as 400);
  });
  app.use("*", async (c, next) => {
    if (principal) c.set("auth", principal);
    await next();
  });
  app.use("*", requireAdminPrincipal(authorizer));
  app.get("/secret", (c) => c.json({ ok: true }));
  return app;
}

test("an admin principal passes the gate (200)", async () => {
  const app = buildApp(fakeAuthorizer("admin-1"), { userId: "admin-1", email: undefined });
  const res = await app.request("/secret");
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { ok: true });
});

test("a non-admin principal is forbidden (403)", async () => {
  const app = buildApp(fakeAuthorizer("admin-1"), { userId: "regular-user", email: undefined });
  const res = await app.request("/secret");
  assert.equal(res.status, 403);
  const body = (await res.json()) as ApiErrorResponse;
  assert.equal(body.error.code, "forbidden");
});

test("an unauthenticated request is rejected (401)", async () => {
  const app = buildApp(fakeAuthorizer("admin-1"), null);
  const res = await app.request("/secret");
  assert.equal(res.status, 401);
  const body = (await res.json()) as ApiErrorResponse;
  assert.equal(body.error.code, "unauthorized");
});

test("supabaseAdminAuthorizer honours the ADMIN_USER_IDS allowlist", async () => {
  const prev = process.env["ADMIN_USER_IDS"];
  process.env["ADMIN_USER_IDS"] = "boot-admin-1, boot-admin-2";
  try {
    const authz = supabaseAdminAuthorizer();
    assert.equal(await authz.isAdmin("boot-admin-1"), true);
    assert.equal(await authz.isAdmin("boot-admin-2"), true);
  } finally {
    if (prev === undefined) delete process.env["ADMIN_USER_IDS"];
    else process.env["ADMIN_USER_IDS"] = prev;
  }
});

test("safeKeyEqual compares in constant time and rejects mismatches/lengths", () => {
  assert.equal(safeKeyEqual("secret-key", "secret-key"), true);
  assert.equal(safeKeyEqual("secret-key", "secret-keY"), false);
  assert.equal(safeKeyEqual("short", "longer-value"), false);
});
