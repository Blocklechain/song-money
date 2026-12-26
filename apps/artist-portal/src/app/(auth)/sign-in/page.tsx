"use client";

import "@/components/auth-upload/portal.css";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useCallback, useEffect, useState, type FormEvent } from "react";
import { Button, Card, CardBody, Input } from "@/components/ui";
import { ApiError } from "@/lib/api";
import { useSession } from "@/lib/session";
import {
  authenticateWithPasskey,
  isPasskeySupported,
} from "@/components/auth-upload/passkey-api";
import { safeNextPath } from "@/components/auth-upload/nav-helpers";

/**
 * Sign-in (SPEC §14): username OR email + password, plus passkey sign-in where
 * the browser supports it. Everything flows through the scaffold's session
 * layer (`useSession`) — the server is the sole identity authority (SPEC §16).
 */
export default function SignInPage() {
  const router = useRouter();
  const { status, signIn, establish, api } = useSession();
  const [identifier, setIdentifier] = useState("");
  const [password, setPassword] = useState("");
  const [busy, setBusy] = useState(false);
  const [passkeyBusy, setPasskeyBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [supported, setSupported] = useState(false);

  useEffect(() => setSupported(isPasskeySupported()), []);

  // Already signed in → leave the auth screen for the intended destination.
  useEffect(() => {
    if (status === "authenticated") router.replace(safeNextPath());
  }, [status, router]);

  const onSubmit = useCallback(
    async (e: FormEvent) => {
      e.preventDefault();
      setBusy(true);
      setError(null);
      try {
        await signIn({ identifier: identifier.trim(), password });
        router.replace(safeNextPath());
      } catch (err) {
        if (err instanceof ApiError) {
          setError(err.status === 401 ? "Incorrect username/email or password." : err.message);
        } else {
          setError("Could not reach the server. Please try again.");
        }
      } finally {
        setBusy(false);
      }
    },
    [identifier, password, signIn, router],
  );

  const onPasskey = useCallback(async () => {
    setPasskeyBusy(true);
    setError(null);
    try {
      const res = await authenticateWithPasskey(api, identifier.trim() || undefined);
      establish(res);
      router.replace(safeNextPath());
    } catch (err) {
      if (err instanceof DOMException && err.name === "NotAllowedError") return; // cancelled
      setError(err instanceof Error ? err.message : "Passkey sign-in failed.");
    } finally {
      setPasskeyBusy(false);
    }
  }, [api, identifier, establish, router]);

  return (
    <Card>
      <CardBody>
        <h1 className="auth-title">Sign in</h1>
        <p className="lede">Welcome back. Manage your uploads, campaigns and analytics.</p>

        <form onSubmit={onSubmit} className="auth-form" noValidate>
          <Input
            label="Username or email"
            autoComplete="username"
            value={identifier}
            onChange={(e) => setIdentifier(e.target.value)}
            required
          />
          <Input
            label="Password"
            type="password"
            autoComplete="current-password"
            value={password}
            onChange={(e) => setPassword(e.target.value)}
            required
          />
          {error && (
            <p className="field__error" role="alert">
              {error}
            </p>
          )}
          <Button type="submit" block loading={busy} disabled={!identifier || !password}>
            Sign in
          </Button>
        </form>

        {supported && (
          <>
            <div className="auth-divider" aria-hidden="true">
              or
            </div>
            <Button variant="ghost" block loading={passkeyBusy} onClick={onPasskey}>
              Sign in with a passkey
            </Button>
          </>
        )}

        <p className="auth-links">
          <Link href="/recover">Forgot password?</Link>
          <span aria-hidden="true"> · </span>
          <Link href="/sign-up">Create an account</Link>
        </p>
      </CardBody>
    </Card>
  );
}
