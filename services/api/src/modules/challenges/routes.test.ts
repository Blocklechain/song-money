/**
 * CHALLENGES route tests (SPEC §9, §16, §23 — "no client injection"). The
 * endpoint is READ-ONLY: challenge progress is advanced only by the server-side
 * progression award hook. These tests prove the HTTP surface gives a client no
 * way to set progress — there is no write verb, and a request body/query is
 * ignored. The anonymous path never touches the database, so these run without
 * `initDb`.
 */
import { describe, it, expect } from "vitest";
import { Hono } from "hono";
import type { AppEnv } from "../../auth-middleware.js";
import routes from "./routes.js";

function app() {
  const a = new Hono<AppEnv>();
  a.route("/challenges", routes);
  return a;
}

describe("GET /challenges (no client injection)", () => {
  it("ignores a client-supplied query and returns zeroed progress + a server clock", async () => {
    const res = await app().request("/challenges?progress=9999&completed=true", { method: "GET" });
    expect(res.status).toBe(200);
    const body = (await res.json()) as {
      server_time: string;
      daily: { progress: number; status: string }[];
      weekly: { progress: number; status: string }[];
    };
    expect(typeof body.server_time).toBe("string");
    expect(Number.isNaN(Date.parse(body.server_time))).toBe(false);
    expect(body.daily[0]!.progress).toBe(0);
    expect(body.weekly[0]!.progress).toBe(0);
  });

  it("exposes no write verb — a client cannot POST/PUT/PATCH/DELETE progress", async () => {
    for (const method of ["POST", "PUT", "PATCH", "DELETE"]) {
      const res = await app().request("/challenges", {
        method,
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ challenge_id: "x", progress: 9999, completed: true }),
      });
      expect(res.status).toBe(404);
    }
  });
});
