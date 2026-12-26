/**
 * SPEC §23: username uniqueness (incl. case-insensitive), signup token grants,
 * sign-in by username/email, and failed-signup compensation.
 */
import { describe, it, expect } from "vitest";
import { AppError } from "@songmoney/shared";
import { memoryRuntime } from "./helpers.js";

function signup(rt = memoryRuntime()) {
  return rt;
}

describe("signup — username uniqueness (SPEC §14)", () => {
  it("rejects a duplicate username case-insensitively", async () => {
    const rt = signup();
    await rt.authService.signup({ username: "Alice", email: "alice@example.com", password: "correct horse 1" });

    await expect(
      rt.authService.signup({ username: "alice", email: "other@example.com", password: "correct horse 2" }),
    ).rejects.toMatchObject({ code: "conflict" });

    await expect(
      rt.authService.signup({ username: "ALICE", email: "third@example.com", password: "correct horse 3" }),
    ).rejects.toBeInstanceOf(AppError);
  });

  it("allows distinct usernames", async () => {
    const rt = signup();
    const a = await rt.authService.signup({ username: "artist_one", email: "a@example.com", password: "a strong pass" });
    const b = await rt.authService.signup({ username: "artist_two", email: "b@example.com", password: "a strong pass" });
    expect(a.user.user_id).not.toEqual(b.user.user_id);
    expect(a.user.username).toBe("artist_one");
  });

  it("does not leave an orphaned credential user after a username conflict", async () => {
    const rt = memoryRuntime();
    await rt.authService.signup({ username: "dupe", email: "first@example.com", password: "a strong pass" });
    await expect(
      rt.authService.signup({ username: "DUPE", email: "second@example.com", password: "a strong pass" }),
    ).rejects.toMatchObject({ code: "conflict" });
    // Compensation deleted the second credential user so its email is reusable.
    expect(await rt.backend.findUserByEmail("second@example.com")).toBeNull();
  });
});

describe("signup — free grants (SPEC §10)", () => {
  it("grants 10 upload + 100 unlock free tokens exactly once", async () => {
    const rt = memoryRuntime();
    const res = await rt.authService.signup({ username: "grantee", email: "g@example.com", password: "a strong pass" });
    const balances = await rt.profiles.getTokenBalances(res.user.user_id);
    expect(balances.upload.free).toBe(10);
    expect(balances.unlock.free).toBe(100);

    // Re-running the grant is idempotent (no double credit).
    const applied = await rt.profiles.grantSignupTokens(res.user.user_id);
    expect(applied).toBe(0);
    const after = await rt.profiles.getTokenBalances(res.user.user_id);
    expect(after.upload.free).toBe(10);
  });

  it("new account is a player AND artist-capable (is_artist flag, one system)", async () => {
    const rt = memoryRuntime();
    const res = await rt.authService.signup({ username: "capflags", email: "c@example.com", password: "a strong pass" });
    expect(res.user.is_artist).toBe(false); // artist capability flips when an artist profile is created
    expect(res.session.token_type).toBe("bearer");
    expect(res.session.access_token).toBeTruthy();
  });
});

describe("signin (SPEC §14)", () => {
  it("authenticates by email and by username, case-insensitively", async () => {
    const rt = memoryRuntime();
    await rt.authService.signup({ username: "LoginUser", email: "login@example.com", password: "a strong pass" });

    const byEmail = await rt.authService.signin({ identifier: "login@example.com", password: "a strong pass" });
    expect(byEmail.user.username).toBe("LoginUser");

    const byUsername = await rt.authService.signin({ identifier: "loginuser", password: "a strong pass" });
    expect(byUsername.user.user_id).toBe(byEmail.user.user_id);
  });

  it("rejects a wrong password and an unknown identifier", async () => {
    const rt = memoryRuntime();
    await rt.authService.signup({ username: "pwuser", email: "pw@example.com", password: "a strong pass" });
    await expect(rt.authService.signin({ identifier: "pw@example.com", password: "wrong pass!!" })).rejects.toMatchObject({
      code: "unauthorized",
    });
    await expect(rt.authService.signin({ identifier: "ghost", password: "a strong pass" })).rejects.toMatchObject({
      code: "unauthorized",
    });
  });
});

describe("account deletion (SPEC §14)", () => {
  it("deletes only with a matching username confirmation", async () => {
    const rt = memoryRuntime();
    const res = await rt.authService.signup({ username: "deleteme", email: "d@example.com", password: "a strong pass" });

    await expect(rt.authService.deleteAccount(res.user.user_id, "wrong")).rejects.toMatchObject({
      code: "bad_request",
    });

    const id = await rt.authService.deleteAccount(res.user.user_id, "DeleteMe");
    expect(id).toBe(res.user.user_id);
    expect(await rt.profiles.getProfile(res.user.user_id)).toBeNull();
    // Username is freed for reuse after deletion.
    const again = await rt.authService.signup({ username: "deleteme", email: "d2@example.com", password: "a strong pass" });
    expect(again.user.username).toBe("deleteme");
  });
});
