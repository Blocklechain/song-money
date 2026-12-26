/**
 * Typed client for the song.money Rhythm API (services/api) used by the Artist
 * Portal (SPEC §2B / §17).
 *
 * Contracts are the single source of truth: every request body and every
 * response is validated against the canonical Zod schema from
 * `@songmoney/contracts`, so a backend drift surfaces here as a thrown error
 * rather than a silently-wrong screen. There is NO mock/fixtures mode — the
 * portal shows real server state or an honest error (SPEC §16: the server is
 * the sole authority; SPEC §24: never silently substitute mocks).
 *
 * The three portal build agents (auth/upload, campaigns, analytics) reuse this
 * client: get it from `useApi()` (bound to the signed-in session's bearer
 * token) and call `client.request(path, { schema, ... })` with the DTO schema
 * for that endpoint. Do NOT hand-roll fetch calls or re-type response shapes.
 */
import {
  ApiErrorResponse,
  AuthResponse,
  MeResponse,
  SignoutResponse,
  type AuthSession,
  type SigninRequest,
  type SignupRequest,
} from "@songmoney/contracts";
import { config } from "./config";

/** A minimal structural schema (zod-compatible) the client can parse through. */
export interface Parseable<T> {
  parse: (value: unknown) => T;
}

/** Thrown for any non-2xx API response. Carries the machine-readable code. */
export class ApiError extends Error {
  readonly status: number;
  readonly code: string;
  readonly details: unknown;

  constructor(status: number, code: string, message: string, details: unknown = null) {
    super(message);
    this.name = "ApiError";
    this.status = status;
    this.code = code;
    this.details = details;
  }

  /** True for 401 — the caller should drop the session and re-authenticate. */
  get isUnauthorized(): boolean {
    return this.status === 401 || this.code === "unauthorized";
  }
}

/** Thrown when the network request itself fails (offline, DNS, CORS, …). */
export class NetworkError extends Error {
  constructor(message: string, options?: { cause?: unknown }) {
    super(message, options);
    this.name = "NetworkError";
  }
}

export type HttpMethod = "GET" | "POST" | "PATCH" | "PUT" | "DELETE";

export interface RequestOptions<T> {
  method?: HttpMethod;
  /** JSON body (serialized automatically). */
  body?: unknown;
  /** Response schema to validate against. Omit for empty / ignored responses. */
  schema?: Parseable<T>;
  /** Extra query params. */
  query?: Record<string, string | number | boolean | undefined | null>;
  /** Per-call bearer override (defaults to the client's token provider). */
  token?: string | null;
  /** AbortSignal for cancellation. */
  signal?: AbortSignal;
}

export type TokenProvider = () => string | null | undefined;

function buildQuery(query: RequestOptions<unknown>["query"]): string {
  if (!query) return "";
  const sp = new URLSearchParams();
  for (const [k, v] of Object.entries(query)) {
    if (v !== undefined && v !== null && v !== "") sp.set(k, String(v));
  }
  const s = sp.toString();
  return s ? `?${s}` : "";
}

/**
 * The portal's API client. One instance per session (see {@link useApi}); the
 * `tokenProvider` closes over the current access token so callers never thread
 * it manually.
 */
export class ApiClient {
  private readonly baseUrl: string;
  private readonly tokenProvider: TokenProvider;

  constructor(tokenProvider: TokenProvider = () => null, baseUrl: string = config.apiBaseUrl) {
    this.tokenProvider = tokenProvider;
    this.baseUrl = baseUrl;
  }

  async request<T>(path: string, opts: RequestOptions<T> = {}): Promise<T> {
    const url = `${this.baseUrl}${path}${buildQuery(opts.query)}`;
    const headers: Record<string, string> = { accept: "application/json" };
    const token = opts.token !== undefined ? opts.token : this.tokenProvider();
    if (token) headers.authorization = `Bearer ${token}`;
    if (opts.body !== undefined) headers["content-type"] = "application/json";

    let res: Response;
    try {
      res = await fetch(url, {
        method: opts.method ?? (opts.body !== undefined ? "POST" : "GET"),
        headers,
        body: opts.body !== undefined ? JSON.stringify(opts.body) : undefined,
        signal: opts.signal,
      });
    } catch (cause) {
      throw new NetworkError(`request failed: ${opts.method ?? "GET"} ${url}`, { cause });
    }

    if (!res.ok) {
      throw await this.toApiError(res);
    }

    if (res.status === 204 || !opts.schema) {
      // Nothing to parse (or caller does not care about the body).
      return undefined as T;
    }
    const json: unknown = await res.json().catch(() => null);
    return opts.schema.parse(json);
  }

  private async toApiError(res: Response): Promise<ApiError> {
    let code = "internal";
    let message = `API error ${res.status}`;
    let details: unknown = null;
    try {
      const parsed = ApiErrorResponse.safeParse(await res.json());
      if (parsed.success) {
        code = parsed.data.error.code;
        message = parsed.data.error.message;
        details = parsed.data.error.details;
      }
    } catch {
      // Non-JSON error body — keep the generic message.
    }
    return new ApiError(res.status, code, message, details);
  }

  // ── Auth (SPEC §14) — the scaffold owns these; the auth build agent wires
  //    the UI on top of them via the session context. ───────────────────────

  signup(body: SignupRequest): Promise<AuthResponse> {
    return this.request("/auth/signup", { method: "POST", body, schema: AuthResponse });
  }

  signin(body: SigninRequest): Promise<AuthResponse> {
    return this.request("/auth/signin", { method: "POST", body, schema: AuthResponse });
  }

  me(token?: string): Promise<MeResponse> {
    return this.request("/auth/me", { method: "GET", schema: MeResponse, token });
  }

  signout(token?: string): Promise<SignoutResponse> {
    return this.request("/auth/signout", { method: "POST", schema: SignoutResponse, token });
  }
}

/** True once a session is at or past its expiry (`expires_at` is epoch seconds). */
export function isSessionExpired(session: Pick<AuthSession, "expires_at">): boolean {
  return session.expires_at * 1000 <= Date.now();
}
