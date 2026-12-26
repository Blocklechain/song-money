"use client";

import { useCallback, useEffect, useState } from "react";
import { Button, Card, CardBody, CardHeader, Input, useToast } from "@/components/ui";
import { ApiError } from "@/lib/api";
import { useApi } from "@/lib/session";
import {
  isPasskeySupported,
  listPasskeys,
  registerPasskey,
  removePasskey,
} from "./passkey-api";
import type { PasskeySummary } from "./contracts";

/**
 * Passkey management for the profile screen (SPEC §14). Lists the account's
 * registered passkeys and runs the add/remove ceremonies. Hidden when the
 * browser has no WebAuthn support (passkeys are offered only "where supported").
 */
export function PasskeyManager() {
  const api = useApi();
  const toast = useToast();
  const [supported, setSupported] = useState(false);
  const [passkeys, setPasskeys] = useState<PasskeySummary[] | null>(null);
  const [label, setLabel] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  // Feature detection must run client-side (window/navigator).
  useEffect(() => {
    setSupported(isPasskeySupported());
  }, []);

  const refresh = useCallback(async () => {
    try {
      setPasskeys(await listPasskeys(api));
      setError(null);
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not load passkeys.");
    }
  }, [api]);

  useEffect(() => {
    void refresh();
  }, [refresh]);

  const onRegister = useCallback(async () => {
    setBusy(true);
    try {
      const pk = await registerPasskey(api, label.trim() || undefined);
      toast.show(`Passkey "${pk.label ?? pk.device_type}" added.`, { tone: "success" });
      setLabel("");
      await refresh();
    } catch (err) {
      // User cancellation (NotAllowedError) is a non-error no-op.
      if (err instanceof DOMException && err.name === "NotAllowedError") return;
      toast.show(err instanceof Error ? err.message : "Could not add a passkey.", { tone: "error" });
    } finally {
      setBusy(false);
    }
  }, [api, label, refresh, toast]);

  const onRemove = useCallback(
    async (credentialId: string) => {
      try {
        await removePasskey(api, credentialId);
        toast.show("Passkey removed.", { tone: "success" });
        await refresh();
      } catch (err) {
        const msg = err instanceof ApiError ? err.message : "Could not remove the passkey.";
        toast.show(msg, { tone: "error" });
      }
    },
    [api, refresh, toast],
  );

  return (
    <Card>
      <CardHeader
        title="Passkeys"
        subtitle="Sign in without a password using Face ID, Touch ID, or a security key."
      />
      <CardBody>
        {!supported ? (
          <p className="lede">This device or browser does not support passkeys.</p>
        ) : (
          <>
            {error && (
              <p className="field__error" role="alert">
                {error}
              </p>
            )}
            {passkeys && passkeys.length === 0 && <p className="lede">No passkeys registered yet.</p>}
            {passkeys && passkeys.length > 0 && (
              <ul className="passkey-list">
                {passkeys.map((pk) => (
                  <li key={pk.credential_id} className="passkey-list__item">
                    <div>
                      <strong>{pk.label ?? pk.device_type}</strong>
                      <span className="passkey-list__meta">
                        {pk.backed_up ? "Synced" : "Device-bound"} · added{" "}
                        {new Date(pk.created_at).toLocaleDateString()}
                      </span>
                    </div>
                    <Button
                      variant="danger"
                      size="sm"
                      onClick={() => void onRemove(pk.credential_id)}
                      aria-label={`Remove passkey ${pk.label ?? pk.device_type}`}
                    >
                      Remove
                    </Button>
                  </li>
                ))}
              </ul>
            )}
            <div className="passkey-add">
              <Input
                label="New passkey label (optional)"
                placeholder="e.g. My iPhone"
                value={label}
                onChange={(e) => setLabel(e.target.value)}
                maxLength={60}
              />
              <Button onClick={onRegister} loading={busy}>
                Add a passkey
              </Button>
            </div>
          </>
        )}
      </CardBody>
    </Card>
  );
}
