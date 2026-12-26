/**
 * Result / error types — a small, dependency-free way to pass fallible outcomes
 * around without throwing across module boundaries. No business logic here.
 */

export type Ok<T> = { readonly ok: true; readonly value: T };
export type Err<E> = { readonly ok: false; readonly error: E };
export type Result<T, E = AppError> = Ok<T> | Err<E>;

export function ok<T>(value: T): Ok<T> {
  return { ok: true, value };
}

export function err<E>(error: E): Err<E> {
  return { ok: false, error };
}

export function isOk<T, E>(r: Result<T, E>): r is Ok<T> {
  return r.ok;
}

export function isErr<T, E>(r: Result<T, E>): r is Err<E> {
  return !r.ok;
}

/** Unwrap or throw — use only at edges where throwing is acceptable. */
export function unwrap<T, E>(r: Result<T, E>): T {
  if (r.ok) return r.value;
  throw r.error instanceof Error ? r.error : new Error(String(r.error));
}

/**
 * Stable, serializable application error. Carries a machine-readable `code`,
 * an HTTP-ish `status` for API edges, and optional structured `details`.
 */
export type ErrorCode =
  | "bad_request"
  | "unauthorized"
  | "forbidden"
  | "not_found"
  | "conflict"
  | "validation_failed"
  | "rate_limited"
  | "unprocessable"
  | "internal";

const CODE_STATUS: Record<ErrorCode, number> = {
  bad_request: 400,
  unauthorized: 401,
  forbidden: 403,
  not_found: 404,
  conflict: 409,
  validation_failed: 422,
  rate_limited: 429,
  unprocessable: 422,
  internal: 500,
};

export class AppError extends Error {
  readonly code: ErrorCode;
  readonly status: number;
  readonly details: unknown;

  constructor(code: ErrorCode, message: string, details?: unknown) {
    super(message);
    this.name = "AppError";
    this.code = code;
    this.status = CODE_STATUS[code];
    this.details = details ?? null;
  }

  toJSON(): { code: ErrorCode; message: string; details: unknown } {
    return { code: this.code, message: this.message, details: this.details };
  }

  static badRequest(message: string, details?: unknown): AppError {
    return new AppError("bad_request", message, details);
  }
  static unauthorized(message = "Unauthorized"): AppError {
    return new AppError("unauthorized", message);
  }
  static forbidden(message = "Forbidden"): AppError {
    return new AppError("forbidden", message);
  }
  static notFound(message = "Not found"): AppError {
    return new AppError("not_found", message);
  }
  static conflict(message: string, details?: unknown): AppError {
    return new AppError("conflict", message, details);
  }
  static validation(message: string, details?: unknown): AppError {
    return new AppError("validation_failed", message, details);
  }
  static rateLimited(message = "Too many requests", details?: unknown): AppError {
    return new AppError("rate_limited", message, details);
  }
  static internal(message = "Internal error", details?: unknown): AppError {
    return new AppError("internal", message, details);
  }
}
