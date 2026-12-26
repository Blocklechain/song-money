/**
 * SPEC §23: authorization. Exercises the reusable helpers other modules depend
 * on — profile loading, artist-capability gating, and account ownership —
 * against the memory-backed runtime singleton.
 */
import { describe, it, expect, beforeEach } from "vitest";
import type { Context } from "hono";
import type { AppEnv } from "../../../auth-middleware.js";
import { getAuthRuntime, resetAuthRuntime } from "../runtime.js";
import { loadProfile, getProfile, requireArtist, requireSelf, requireSelfParam } from "../authorization.js";

/** Minimal Hono-context stub carrying an authenticated principal + params. */
function ctx(userId: string | null, params: Record<string, string> = {}): Context<AppEnv> {
  return {
    get: (k: string) => (k === "auth" && userId ? { userId, email: `${userId}@example.com` } : undefined),
    req: { param: (name: string) => params[name] },
  } as unknown as Context<AppEnv>;
}

const noop = async (): Promise<void> => undefined;

beforeEach(() => {
  process.env.AUTH_BACKEND = "memory";
  resetAuthRuntime();
});

describe("loadProfile / getProfile", () => {
  it("loads the caller's profile and caches it on the context", async () => {
    const rt = getAuthRuntime();
    const created = await rt.profiles.createProfile("u-1", "owner_one");
    const c = ctx("u-1");
    const loaded = await loadProfile(c);
    expect(loaded.userId).toBe(created.userId);
    expect(getProfile(c).usernameDisplay).toBe("owner_one");
  });

  it("throws not_found when the authenticated user has no profile", async () => {
    getAuthRuntime();
    await expect(loadProfile(ctx("ghost"))).rejects.toMatchObject({ code: "not_found" });
  });

  it("throws if getProfile is called before loadProfile", () => {
    expect(() => getProfile(ctx("u-x"))).toThrow();
  });
});

describe("requireArtist (SPEC §14 capability flag)", () => {
  it("rejects a non-artist and allows an artist", async () => {
    const rt = getAuthRuntime();
    const player = await rt.profiles.createProfile("u-player", "just_a_player");
    await expect(requireArtist(ctx("u-player"), noop)).rejects.toMatchObject({ code: "forbidden" });

    // Flip the capability on the same account (one account, not two systems).
    player.isArtist = true;
    let ran = false;
    await requireArtist(ctx("u-player"), async () => {
      ran = true;
    });
    expect(ran).toBe(true);
  });
});

describe("requireSelf / requireSelfParam (ownership)", () => {
  it("allows the owner and rejects another account", () => {
    expect(() => requireSelf(ctx("u-1"), "u-1")).not.toThrow();
    expect(() => requireSelf(ctx("u-1"), "u-2")).toThrowError(/your own account/i);
  });

  it("gates by route param", async () => {
    let ran = false;
    await requireSelfParam("userId")(ctx("u-1", { userId: "u-1" }), async () => {
      ran = true;
    });
    expect(ran).toBe(true);

    await expect(requireSelfParam("userId")(ctx("u-1", { userId: "u-9" }), noop)).rejects.toMatchObject({
      code: "forbidden",
    });
  });
});
