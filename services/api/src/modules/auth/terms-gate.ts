/**
 * Signup terms gate (SPEC §15, App Store Guideline §15). Account creation
 * requires the user to accept the current Terms of Service + Privacy Policy.
 * This is the pure, server-authoritative predicate the signup route enforces
 * BEFORE any account is created; the actual acceptance versions are chosen by
 * the server (see account/service.ts `acceptCurrentPolicies`), never the client.
 */
import { AppError } from "@songmoney/shared";
import type { SignupRequest } from "@songmoney/contracts";

/**
 * Throw 403 unless the signup request explicitly accepts the current policies.
 * `accept_terms` is optional in the wire schema (backward compat) but MUST be
 * `true` for the server to proceed.
 */
export function assertSignupAcceptsTerms(body: Pick<SignupRequest, "accept_terms">): void {
  if (body.accept_terms !== true) {
    throw AppError.forbidden(
      "You must accept the current Terms of Service and Privacy Policy to create an account",
    );
  }
}
