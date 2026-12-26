/**
 * Runtime validation helper (SPEC §17: shared request/response schemas +
 * runtime validation). Parses untrusted input with a zod schema and raises a
 * typed AppError (validation_failed) with field-level details on failure.
 */
import type { Context } from "hono";
import type { z } from "zod";
import { AppError } from "@songmoney/shared";

function toDetails(error: z.ZodError): Array<{ path: string; message: string }> {
  return error.issues.map((issue) => ({
    path: issue.path.join("."),
    message: issue.message,
  }));
}

/** Validate an already-parsed value against a schema. */
export function validate<T extends z.ZodTypeAny>(schema: T, value: unknown): z.infer<T> {
  const result = schema.safeParse(value);
  if (!result.success) {
    throw AppError.validation("Request validation failed", toDetails(result.error));
  }
  return result.data;
}

/** Read and validate a JSON request body. */
export async function validateBody<T extends z.ZodTypeAny>(c: Context, schema: T): Promise<z.infer<T>> {
  let raw: unknown;
  try {
    raw = await c.req.json();
  } catch {
    throw AppError.badRequest("Expected a JSON request body");
  }
  return validate(schema, raw);
}

/** Validate the query string against a schema. */
export function validateQuery<T extends z.ZodTypeAny>(c: Context, schema: T): z.infer<T> {
  return validate(schema, c.req.query());
}
