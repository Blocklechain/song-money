/**
 * Signup terms-gate tests (SPEC §15). Account creation must be blocked unless
 * the user accepts the current Terms + Privacy versions. The predicate is pure
 * and server-authoritative — the client cannot proceed without `accept_terms`.
 */
import { describe, it, expect } from "vitest";
import { AppError } from "@songmoney/shared";
import { assertSignupAcceptsTerms } from "../terms-gate.js";

describe("assertSignupAcceptsTerms (SPEC §15 signup gate)", () => {
  it("rejects when accept_terms is missing", () => {
    expect(() => assertSignupAcceptsTerms({})).toThrowError(AppError);
    try {
      assertSignupAcceptsTerms({});
    } catch (e) {
      expect((e as AppError).code).toBe("forbidden");
    }
  });

  it("rejects when accept_terms is false", () => {
    expect(() => assertSignupAcceptsTerms({ accept_terms: false })).toThrowError(/accept/i);
  });

  it("passes when accept_terms is true", () => {
    expect(() => assertSignupAcceptsTerms({ accept_terms: true })).not.toThrow();
  });
});
