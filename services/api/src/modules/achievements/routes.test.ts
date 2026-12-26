/**
 * ACHIEVEMENTS route tests (SPEC §9, §16, §23 — "no client injection"). The
 * endpoint is READ-ONLY: unlocks are granted only by the server-side progression
 * award hook. These tests prove the HTTP surface gives a client no way to set or
 * fake an unlock — there is no write verb, and a request body/query is ignored.
 *
 * The anonymous path never touches the database (the service skips the store when
 * there is no authenticated principal), so these run without `initDb`.
 */
import { describe, it, expect } from "vitest";
import { Hono } from "hono";
import type { AppEnv } from "../../auth-middleware.js";
import routes from "./routes.js";

function app() {
  const a = new Hono<AppEnv>();
  a.route("/achievements", routes);
  return a;
}

describe("GET /achievements (no client injection)", () => {
  it("ignores a client-supplied body + query and returns everything locked", async () => {
    const res = await app().request("/achievements?progress=9999&unlocked=true", {
      method: "GET",
      headers: { "content-type": "application/json" },
    });
    expect(res.status).toBe(200);
    const body = (await res.json()) as {
      unlocked_count: number;
      achievements: { code: string; unlocked: boolean; progress: number; target: number }[];
    };
    expect(body.unlocked_count).toBe(0);
    expect(body.achievements.every((a) => a.unlocked === false)).toBe(true);
    // The client-supplied `progress=9999` is ignored: every bar stays within its
    // server-derived bound (count bars at 0; the level baseline at 1).
    expect(body.achievements.every((a) => a.progress <= a.target)).toBe(true);
    expect(body.achievements.find((a) => a.code === "first_play")!.progress).toBe(0);
  });

  it("exposes no write verb — a client cannot POST/PUT/PATCH/DELETE an unlock", async () => {
    for (const method of ["POST", "PUT", "PATCH", "DELETE"]) {
      const res = await app().request("/achievements", {
        method,
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ code: "first_perfect", unlocked: true, progress: 9999 }),
      });
      expect(res.status).toBe(404);
    }
  });
});
