/**
 * Common schema primitives reused across every contract. Keep these canonical:
 * ids, timestamps, pagination, and the standard API error envelope.
 */
import { z } from "zod";

/** UUID v4 (Supabase/Postgres primary keys). */
export const Uuid = z.string().uuid();
export type Uuid = z.infer<typeof Uuid>;

/** ISO-8601 timestamp string. */
export const IsoTimestamp = z.string().datetime({ offset: true });
export type IsoTimestamp = z.infer<typeof IsoTimestamp>;

/** Lowercase hex content hash (sha-256 → 64 chars). */
export const ContentHash = z.string().regex(/^[0-9a-f]{64}$/, "expected lowercase sha-256 hex");
export type ContentHash = z.infer<typeof ContentHash>;

/**
 * Case-insensitive username (SPEC §14). 3–30 chars, letters/digits/._- ,
 * must start with a letter or digit. Uniqueness (incl. case-insensitive) is
 * enforced at the DB level; this only shapes the input.
 */
export const Username = z
  .string()
  .min(3)
  .max(30)
  .regex(/^[a-zA-Z0-9][a-zA-Z0-9._-]{2,29}$/, "invalid username");
export type Username = z.infer<typeof Username>;

export const Email = z.string().email().max(254);
export type Email = z.infer<typeof Email>;

/** Password policy for signup (SPEC §14). */
export const Password = z.string().min(10).max(200);
export type Password = z.infer<typeof Password>;

/** Standard pagination request. */
export const PageQuery = z.object({
  limit: z.number().int().min(1).max(100).default(20),
  cursor: z.string().min(1).max(512).optional(),
});
export type PageQuery = z.infer<typeof PageQuery>;

/** Standard paginated envelope. */
export function paginated<T extends z.ZodTypeAny>(item: T) {
  return z.object({
    items: z.array(item),
    nextCursor: z.string().nullable(),
  });
}

/** Machine-readable API error codes (mirror of @songmoney/shared AppError). */
export const ApiErrorCode = z.enum([
  "bad_request",
  "unauthorized",
  "forbidden",
  "not_found",
  "conflict",
  "validation_failed",
  "rate_limited",
  "unprocessable",
  "internal",
]);
export type ApiErrorCode = z.infer<typeof ApiErrorCode>;

/** Standard error response body returned by every API endpoint on failure. */
export const ApiErrorResponse = z.object({
  error: z.object({
    code: ApiErrorCode,
    message: z.string(),
    details: z.unknown().nullable().default(null),
  }),
});
export type ApiErrorResponse = z.infer<typeof ApiErrorResponse>;

/**
 * Letter grade D..S (SPEC §4). Mirrors the `score_submissions.grade` CHECK.
 * Lives in `common` (a leaf module) so both the scores DTO and the progression
 * contracts can reference it without a circular import (the scores response now
 * embeds a progression award, so scores → progression must be acyclic).
 */
export const Grade = z.enum(["S", "A", "B", "C", "D"]);
export type Grade = z.infer<typeof Grade>;
