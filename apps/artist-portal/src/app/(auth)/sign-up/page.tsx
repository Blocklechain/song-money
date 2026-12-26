"use client";

import "@/components/auth-upload/portal.css";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useCallback, useEffect, useMemo, useState, type FormEvent } from "react";
import { Email, Password, Username } from "@songmoney/contracts";
import { Button, Card, CardBody, Input } from "@/components/ui";
import { ApiError } from "@/lib/api";
import { useSession } from "@/lib/session";
import { safeNextPath } from "@/components/auth-upload/nav-helpers";

/**
 * Account creation (SPEC §14). One account is both player and artist — there is
 * no separate artist signup. Username rules + case-insensitive uniqueness are
 * enforced at the DB level; here we validate the FORMAT live and surface the
 * server's uniqueness verdict on submit (there is no availability-probe
 * endpoint — see rootLevelNeeds). Signup grants the free upload/unlock tokens
 * server-side (SPEC §10).
 */
export default function SignUpPage() {
  const router = useRouter();
  const { status, signUp } = useSession();
  const [username, setUsername] = useState("");
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [usernameTaken, setUsernameTaken] = useState<string | null>(null);
  // App Store / legal gate (SPEC §15): the server rejects signup unless the
  // user affirmatively accepts the current Terms + Privacy versions.
  const [acceptTerms, setAcceptTerms] = useState(false);

  useEffect(() => {
    if (status === "authenticated") router.replace(safeNextPath());
  }, [status, router]);

  const usernameError = useMemo(() => {
    if (!username) return undefined;
    if (usernameTaken && usernameTaken === username) return "That username is already taken.";
    return Username.safeParse(username).success
      ? undefined
      : "3–30 chars: letters, digits, . _ - and must start with a letter or digit.";
  }, [username, usernameTaken]);

  const emailError = useMemo(
    () => (email && !Email.safeParse(email).success ? "Enter a valid email address." : undefined),
    [email],
  );

  const passwordError = useMemo(
    () =>
      password && !Password.safeParse(password).success
        ? "Use at least 10 characters."
        : undefined,
    [password],
  );

  const canSubmit =
    Username.safeParse(username).success &&
    Email.safeParse(email).success &&
    Password.safeParse(password).success &&
    acceptTerms &&
    usernameTaken !== username;

  const onSubmit = useCallback(
    async (e: FormEvent) => {
      e.preventDefault();
      if (!canSubmit) return;
      setBusy(true);
      setError(null);
      try {
        await signUp({ username, email, password, accept_terms: true });
        router.replace(safeNextPath());
      } catch (err) {
        if (err instanceof ApiError && err.status === 409) {
          // Username (or email) already exists — flag the username field.
          setUsernameTaken(username);
          setError("That username or email is already registered.");
        } else if (err instanceof ApiError) {
          setError(err.message);
        } else {
          setError("Could not reach the server. Please try again.");
        }
      } finally {
        setBusy(false);
      }
    },
    [canSubmit, signUp, username, email, password, router],
  );

  return (
    <Card>
      <CardBody>
        <h1 className="auth-title">Create your account</h1>
        <p className="lede">
          One account is both player and artist. You start with free upload and unlock tokens.
        </p>

        <form onSubmit={onSubmit} className="auth-form" noValidate>
          <Input
            label="Username"
            autoComplete="username"
            value={username}
            onChange={(e) => setUsername(e.target.value)}
            error={usernameError}
            hint={!usernameError ? "This is how players see you." : undefined}
            required
          />
          <Input
            label="Email"
            type="email"
            autoComplete="email"
            value={email}
            onChange={(e) => setEmail(e.target.value)}
            error={emailError}
            required
          />
          <Input
            label="Password"
            type="password"
            autoComplete="new-password"
            value={password}
            onChange={(e) => setPassword(e.target.value)}
            error={passwordError}
            required
          />
          <label className="auth-consent">
            <input
              type="checkbox"
              checked={acceptTerms}
              onChange={(e) => setAcceptTerms(e.target.checked)}
              required
            />
            <span>
              I agree to the{" "}
              <Link href="/legal/terms" target="_blank" rel="noopener noreferrer">
                Terms of Service
              </Link>{" "}
              and{" "}
              <Link href="/legal/privacy" target="_blank" rel="noopener noreferrer">
                Privacy Policy
              </Link>
              .
            </span>
          </label>
          {error && (
            <p className="field__error" role="alert">
              {error}
            </p>
          )}
          <Button type="submit" block loading={busy} disabled={!canSubmit}>
            Create account
          </Button>
        </form>

        <p className="auth-links">
          Already have an account? <Link href="/sign-in">Sign in</Link>
        </p>
      </CardBody>
    </Card>
  );
}
