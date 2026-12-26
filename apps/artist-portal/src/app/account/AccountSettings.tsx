"use client";

import { useCallback, useEffect, useState } from "react";
import type {
  AccountDeletionResponse,
  DataExportResponse,
  PrivacyConsent,
  TermsStatusResponse,
} from "@songmoney/contracts";
import { Button, Card, CardBody, CardHeader, Input } from "@/components/ui";
import type { AccountGateway } from "./gateway";

/**
 * Account lifecycle & privacy settings (SPEC §14, §15). One screen for the one
 * account (player + artist): terms/privacy acceptance, granular consent, a
 * "download my data" export, and App-Store-required account DELETION with a
 * clear grace window + username confirmation. The server owns every decision
 * here; this screen only reflects and submits (SPEC §16/§27).
 */
export function AccountSettings({ gateway }: { gateway: AccountGateway }) {
  return (
    <div className="account-settings" style={{ display: "grid", gap: 20 }}>
      <TermsSection gateway={gateway} />
      <ConsentSection gateway={gateway} />
      <ExportSection gateway={gateway} />
      <DeletionSection gateway={gateway} />
    </div>
  );
}

// --- Terms / Privacy acceptance --------------------------------------------

function TermsSection({ gateway }: { gateway: AccountGateway }) {
  const [terms, setTerms] = useState<TermsStatusResponse | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const load = useCallback(() => {
    gateway.getTerms().then(setTerms).catch(() => setError("Could not load policy status."));
  }, [gateway]);
  useEffect(load, [load]);

  const acceptAll = useCallback(async () => {
    if (!terms) return;
    setBusy(true);
    setError(null);
    try {
      const next = await gateway.acceptTerms({
        acceptances: terms.policies.map((p) => ({ kind: p.kind, version: p.current_version })),
      });
      setTerms(next);
    } catch {
      setError("Could not record acceptance. Please try again.");
    } finally {
      setBusy(false);
    }
  }, [gateway, terms]);

  const outstanding = terms?.policies.filter((p) => !p.accepted) ?? [];

  return (
    <Card>
      <CardHeader title="Terms & Privacy" />
      <CardBody>
        {!terms ? (
          <p>Loading…</p>
        ) : (
          <ul style={{ listStyle: "none", padding: 0, display: "grid", gap: 8 }}>
            {terms.policies.map((p) => (
              <li key={p.kind}>
                <strong style={{ textTransform: "capitalize" }}>{p.kind}</strong>{" "}
                <span>v{p.current_version}</span>{" "}
                {p.accepted ? (
                  <span role="status" style={{ color: "var(--ok, green)" }}>
                    accepted
                  </span>
                ) : (
                  <span role="status" style={{ color: "var(--warn, orange)" }}>
                    action needed
                  </span>
                )}
              </li>
            ))}
          </ul>
        )}
        {error && (
          <p className="field__error" role="alert">
            {error}
          </p>
        )}
        {outstanding.length > 0 && (
          <Button onClick={acceptAll} loading={busy}>
            Accept current {outstanding.map((p) => p.kind).join(" & ")}
          </Button>
        )}
      </CardBody>
    </Card>
  );
}

// --- Privacy consent --------------------------------------------------------

const CONSENT_LABELS: Record<PrivacyConsent["consent_kind"], string> = {
  analytics: "Product analytics",
  marketing_email: "Marketing emails",
};

function ConsentSection({ gateway }: { gateway: AccountGateway }) {
  const [consents, setConsents] = useState<PrivacyConsent[] | null>(null);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    gateway.listConsents().then(setConsents).catch(() => setError("Could not load privacy settings."));
  }, [gateway]);

  const toggle = useCallback(
    async (kind: PrivacyConsent["consent_kind"], granted: boolean) => {
      setError(null);
      try {
        const updated = await gateway.setConsent(kind, granted);
        setConsents((prev) => {
          const rest = (prev ?? []).filter((c) => c.consent_kind !== kind);
          return [...rest, updated].sort((a, b) => a.consent_kind.localeCompare(b.consent_kind));
        });
      } catch {
        setError("Could not update that setting.");
      }
    },
    [gateway],
  );

  const kinds: PrivacyConsent["consent_kind"][] = ["analytics", "marketing_email"];
  const value = (kind: PrivacyConsent["consent_kind"]) =>
    consents?.find((c) => c.consent_kind === kind)?.granted ?? false;

  return (
    <Card>
      <CardHeader title="Privacy choices" />
      <CardBody>
        {consents === null ? (
          <p>Loading…</p>
        ) : (
          <div style={{ display: "grid", gap: 10 }}>
            {kinds.map((kind) => (
              <label key={kind} style={{ display: "flex", gap: 10, alignItems: "center" }}>
                <input
                  type="checkbox"
                  checked={value(kind)}
                  aria-label={CONSENT_LABELS[kind]}
                  onChange={(e) => toggle(kind, e.target.checked)}
                />
                {CONSENT_LABELS[kind]}
              </label>
            ))}
          </div>
        )}
        {error && (
          <p className="field__error" role="alert">
            {error}
          </p>
        )}
      </CardBody>
    </Card>
  );
}

// --- Data export ------------------------------------------------------------

function ExportSection({ gateway }: { gateway: AccountGateway }) {
  const [latest, setLatest] = useState<DataExportResponse | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    gateway
      .listExports()
      .then((items) => setLatest(items[0] ?? null))
      .catch(() => setError("Could not load export history."));
  }, [gateway]);

  const request = useCallback(async () => {
    setBusy(true);
    setError(null);
    try {
      setLatest(await gateway.requestExport());
    } catch {
      setError("Could not start the export. Please try again.");
    } finally {
      setBusy(false);
    }
  }, [gateway]);

  return (
    <Card>
      <CardHeader title="Download your data" />
      <CardBody>
        <p className="lede">
          Export a copy of your account data, including your token ledger and purchase records.
        </p>
        {latest?.status === "ready" && latest.download_url ? (
          <p role="status">
            Your export is ready —{" "}
            <a href={latest.download_url} target="_blank" rel="noreferrer">
              download it
            </a>
            {latest.expires_at && <> (link expires {new Date(latest.expires_at).toLocaleString()})</>}.
          </p>
        ) : latest?.status === "expired" ? (
          <p role="status">Your previous export link expired. Request a new one below.</p>
        ) : null}
        {error && (
          <p className="field__error" role="alert">
            {error}
          </p>
        )}
        <Button variant="subtle" onClick={request} loading={busy}>
          {latest ? "Request a new export" : "Request my data export"}
        </Button>
      </CardBody>
    </Card>
  );
}

// --- Account deletion -------------------------------------------------------

function DeletionSection({ gateway }: { gateway: AccountGateway }) {
  const [deletion, setDeletion] = useState<AccountDeletionResponse | null>(null);
  const [confirm, setConfirm] = useState("");
  const [reason, setReason] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    gateway.getDeletion().then(setDeletion).catch(() => setError("Could not load deletion status."));
  }, [gateway]);

  const request = useCallback(async () => {
    setBusy(true);
    setError(null);
    try {
      setDeletion(
        await gateway.requestDeletion({
          confirm_username: confirm.trim(),
          ...(reason.trim() ? { reason: reason.trim() } : {}),
        }),
      );
    } catch (e) {
      setError(e instanceof Error ? e.message : "Could not request deletion.");
    } finally {
      setBusy(false);
    }
  }, [gateway, confirm, reason]);

  const cancel = useCallback(async () => {
    setBusy(true);
    setError(null);
    try {
      setDeletion(await gateway.cancelDeletion());
    } catch {
      setError("Could not cancel the deletion request.");
    } finally {
      setBusy(false);
    }
  }, [gateway]);

  const active = deletion?.status === "grace_period";

  return (
    <Card>
      <CardHeader title="Delete account" />
      <CardBody>
        <div style={{ display: "grid", gap: 10 }}>
          <p>
            Deleting your account <strong>erases your personal information</strong> (profile, email, gameplay and
            progression). To meet legal requirements we{" "}
            <strong>retain an anonymized record</strong> of your token ledger, purchases and any moderation
            history — these no longer identify you.
          </p>

          {active ? (
            <div role="status" style={{ display: "grid", gap: 8 }}>
              <p>
                Deletion is scheduled. Your account and data will be erased after{" "}
                <strong>{new Date(deletion!.grace_until).toLocaleString()}</strong>. You can still cancel until
                then.
              </p>
              {error && (
                <p className="field__error" role="alert">
                  {error}
                </p>
              )}
              <Button variant="subtle" onClick={cancel} loading={busy}>
                Cancel deletion
              </Button>
            </div>
          ) : deletion?.status === "purged" ? (
            <p role="status">This account has been deleted.</p>
          ) : (
            <div style={{ display: "grid", gap: 10 }}>
              <Input
                label="Type your username to confirm"
                value={confirm}
                onChange={(e) => setConfirm(e.target.value)}
                autoComplete="off"
              />
              <Input
                label="Reason (optional)"
                value={reason}
                onChange={(e) => setReason(e.target.value)}
                autoComplete="off"
              />
              {error && (
                <p className="field__error" role="alert">
                  {error}
                </p>
              )}
              <Button variant="danger" onClick={request} loading={busy} disabled={!confirm.trim()}>
                Request account deletion
              </Button>
            </div>
          )}
        </div>
      </CardBody>
    </Card>
  );
}
