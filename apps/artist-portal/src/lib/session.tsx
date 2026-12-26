"use client";

/**
 * Artist-portal session layer (SPEC §14 / §16).
 *
 * The server (`services/api`, backed by Supabase Auth) is the sole authority on
 * identity. This context only *reflects* a server-issued session: it persists
 * the opaque `{ access_token, refresh_token, expires_at }` and the `AuthUser`
 * the API returned, exposes a bearer-bound {@link ApiClient}, and re-verifies
 * against `GET /auth/me` on load. It never grants, computes, or fabricates auth.
 *
 * The auth build agent builds the sign-in / sign-up / passkey UI in `app/(auth)/`
 * on top of these primitives (`signIn`, `signUp`, `establish`, `signOut`); every
 * other route reads `useSession()` / `useApi()`. The route guard lives in
 * {@link AppChrome} (see components/AppChrome.tsx), which gates everything except
 * {@link PUBLIC_PATH_PREFIXES}.
 */
import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useRef,
  useState,
  type ReactNode,
} from "react";
import type { AuthResponse, AuthSession, AuthUser, SigninRequest, SignupRequest } from "@songmoney/contracts";
import { ApiClient, ApiError, isSessionExpired } from "./api";

const STORAGE_KEY = "songmoney.artist-portal.session.v1";

/**
 * Unauthenticated path prefixes the route guard lets through. The auth build
 * agent appends any new public route (e.g. `/recover`) here — this is the one
 * shared seam the guard reads, documented so ownership stays clear.
 */
export const PUBLIC_PATH_PREFIXES = ["/sign-in", "/sign-up", "/recover", "/verify-email"] as const;

export function isPublicPath(pathname: string): boolean {
  return PUBLIC_PATH_PREFIXES.some((p) => pathname === p || pathname.startsWith(`${p}/`));
}

export type SessionStatus = "loading" | "authenticated" | "unauthenticated";

interface PersistedSession {
  session: AuthSession;
  user: AuthUser;
}

export interface SessionContextValue {
  status: SessionStatus;
  user: AuthUser | null;
  session: AuthSession | null;
  /** A bearer-bound API client for the current session (SPEC §17). */
  api: ApiClient;
  /** Username/email + password sign-in (SPEC §14). */
  signIn: (body: SigninRequest) => Promise<AuthUser>;
  /** Account creation (SPEC §14). */
  signUp: (body: SignupRequest) => Promise<AuthUser>;
  /** Persist an already-issued session (e.g. after a passkey ceremony). */
  establish: (response: AuthResponse) => AuthUser;
  /** Revoke the session server-side (best-effort) and clear local state. */
  signOut: () => Promise<void>;
}

const SessionContext = createContext<SessionContextValue | null>(null);

function readPersisted(): PersistedSession | null {
  if (typeof window === "undefined") return null;
  try {
    const raw = window.localStorage.getItem(STORAGE_KEY);
    if (!raw) return null;
    return JSON.parse(raw) as PersistedSession;
  } catch {
    return null;
  }
}

function writePersisted(value: PersistedSession | null): void {
  if (typeof window === "undefined") return;
  try {
    if (value) window.localStorage.setItem(STORAGE_KEY, JSON.stringify(value));
    else window.localStorage.removeItem(STORAGE_KEY);
  } catch {
    // Storage disabled (private mode): keep session in-memory only.
  }
}

export function SessionProvider({
  children,
  /** Test/SSR seam: start from a known session instead of localStorage. */
  initialSession = null,
}: {
  children: ReactNode;
  initialSession?: PersistedSession | null;
}) {
  const [state, setState] = useState<PersistedSession | null>(initialSession);
  const [status, setStatus] = useState<SessionStatus>(initialSession ? "authenticated" : "loading");

  // The client reads the current token through a ref so a single instance stays
  // valid across token changes (no client churn, no stale closures).
  const tokenRef = useRef<string | null>(initialSession?.session.access_token ?? null);
  const api = useMemo(() => new ApiClient(() => tokenRef.current), []);

  const apply = useCallback((next: PersistedSession | null) => {
    tokenRef.current = next?.session.access_token ?? null;
    setState(next);
    setStatus(next ? "authenticated" : "unauthenticated");
    writePersisted(next);
  }, []);

  // Hydrate + verify on mount (skipped when seeded for tests/SSR).
  useEffect(() => {
    if (initialSession) return;
    let cancelled = false;
    const persisted = readPersisted();
    if (!persisted || isSessionExpired(persisted.session)) {
      apply(null);
      return;
    }
    tokenRef.current = persisted.session.access_token;
    // Optimistically trust the stored session, then confirm with the server.
    setState(persisted);
    setStatus("authenticated");
    void api
      .me(persisted.session.access_token)
      .then((me) => {
        if (!cancelled) apply({ session: persisted.session, user: me.user });
      })
      .catch((err) => {
        if (cancelled) return;
        // Only drop the session on a definitive auth rejection; a transient
        // network error keeps the optimistic session so the console stays usable.
        if (err instanceof ApiError && err.isUnauthorized) apply(null);
      });
    return () => {
      cancelled = true;
    };
  }, [api, apply, initialSession]);

  const establish = useCallback(
    (response: AuthResponse): AuthUser => {
      apply({ session: response.session, user: response.user });
      return response.user;
    },
    [apply],
  );

  const signIn = useCallback(
    async (body: SigninRequest): Promise<AuthUser> => establish(await api.signin(body)),
    [api, establish],
  );

  const signUp = useCallback(
    async (body: SignupRequest): Promise<AuthUser> => establish(await api.signup(body)),
    [api, establish],
  );

  const signOut = useCallback(async (): Promise<void> => {
    const token = tokenRef.current;
    apply(null);
    if (token) {
      // Best-effort server revoke; local state is already cleared.
      await api.signout(token).catch(() => undefined);
    }
  }, [api, apply]);

  const value = useMemo<SessionContextValue>(
    () => ({
      status,
      user: state?.user ?? null,
      session: state?.session ?? null,
      api,
      signIn,
      signUp,
      establish,
      signOut,
    }),
    [status, state, api, signIn, signUp, establish, signOut],
  );

  return <SessionContext.Provider value={value}>{children}</SessionContext.Provider>;
}

export function useSession(): SessionContextValue {
  const ctx = useContext(SessionContext);
  if (!ctx) throw new Error("useSession must be used within <SessionProvider>");
  return ctx;
}

/** The bearer-bound API client for the current session (SPEC §17). */
export function useApi(): ApiClient {
  return useSession().api;
}
