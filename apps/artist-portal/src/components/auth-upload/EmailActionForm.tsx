"use client";

import Link from "next/link";
import { useCallback, useState, type FormEvent } from "react";
import { Button, Card, CardBody, Input } from "@/components/ui";
import { useApi } from "@/lib/session";
import { AuthActionAck } from "./contracts";

/**
 * Shared email-only action form for password recovery and verification resend
 * (SPEC §14). The API returns a non-committal acknowledgement that never
 * reveals whether the email exists (no account enumeration); in dev it includes
 * a labeled `dev_action_link` so local flows are testable without SMTP.
 */
export function EmailActionForm({
  path,
  title,
  lede,
  submitLabel,
  successMessage,
}: {
  path: "/auth/recover" | "/auth/verify-email/resend";
  title: string;
  lede: string;
  submitLabel: string;
  successMessage: string;
}) {
  const api = useApi();
  const [email, setEmail] = useState("");
  const [busy, setBusy] = useState(false);
  const [done, setDone] = useState(false);
  const [devLink, setDevLink] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  const onSubmit = useCallback(
    async (e: FormEvent) => {
      e.preventDefault();
      setBusy(true);
      setError(null);
      try {
        const ack = await api.request(path, {
          method: "POST",
          body: { email: email.trim() },
          schema: AuthActionAck,
          token: null,
        });
        setDone(true);
        setDevLink(ack.dev_action_link);
      } catch {
        setError("Could not reach the server. Please try again.");
      } finally {
        setBusy(false);
      }
    },
    [api, path, email],
  );

  return (
    <Card>
      <CardBody>
        <h1 className="auth-title">{title}</h1>
        <p className="lede">{lede}</p>

        {done ? (
          <>
            <p className="auth-success" role="status">
              {successMessage}
            </p>
            {devLink && (
              <p className="auth-devlink">
                Dev link:{" "}
                <a href={devLink} target="_blank" rel="noreferrer">
                  {devLink}
                </a>
              </p>
            )}
          </>
        ) : (
          <form onSubmit={onSubmit} className="auth-form" noValidate>
            <Input
              label="Email"
              type="email"
              autoComplete="email"
              value={email}
              onChange={(e) => setEmail(e.target.value)}
              required
            />
            {error && (
              <p className="field__error" role="alert">
                {error}
              </p>
            )}
            <Button type="submit" block loading={busy} disabled={!email}>
              {submitLabel}
            </Button>
          </form>
        )}

        <p className="auth-links">
          <Link href="/sign-in">Back to sign in</Link>
        </p>
      </CardBody>
    </Card>
  );
}
