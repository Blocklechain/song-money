import { describe, expect, it, vi } from "vitest";
import { render, screen, waitFor, fireEvent, type RenderResult } from "@testing-library/react";
import type { ReactElement } from "react";
import type {
  AccountDeletionResponse,
  DataExportResponse,
  PrivacyConsent,
  TermsStatusResponse,
} from "@songmoney/contracts";
import { LoadingBarProvider, ToastProvider } from "@/components/ui";
import { AccountSettings } from "./AccountSettings";
import type { AccountGateway } from "./gateway";

/**
 * Account settings render tests (SPEC §14/§15). The screen is driven by an
 * injected fake {@link AccountGateway} (the gateway-interface seam), so the real
 * HTTP client is never called — a pure render/interaction test of the UI logic.
 */

function renderUI(ui: ReactElement): RenderResult {
  return render(
    <LoadingBarProvider>
      <ToastProvider>{ui}</ToastProvider>
    </LoadingBarProvider>,
  );
}

const TERMS_UNACCEPTED: TermsStatusResponse = {
  policies: [
    { kind: "terms", current_version: "2026-01-01", accepted_version: null, accepted: false },
    { kind: "privacy", current_version: "2026-01-01", accepted_version: null, accepted: false },
  ],
};
const TERMS_ACCEPTED: TermsStatusResponse = {
  policies: [
    { kind: "terms", current_version: "2026-01-01", accepted_version: "2026-01-01", accepted: true },
    { kind: "privacy", current_version: "2026-01-01", accepted_version: "2026-01-01", accepted: true },
  ],
};

function makeGateway(overrides: Partial<AccountGateway> = {}): AccountGateway {
  return {
    getDeletion: vi.fn().mockResolvedValue(null),
    requestDeletion: vi.fn(),
    cancelDeletion: vi.fn(),
    requestExport: vi.fn(),
    listExports: vi.fn().mockResolvedValue([]),
    getTerms: vi.fn().mockResolvedValue(TERMS_UNACCEPTED),
    acceptTerms: vi.fn().mockResolvedValue(TERMS_ACCEPTED),
    listConsents: vi.fn().mockResolvedValue([]),
    setConsent: vi.fn(),
    ...overrides,
  };
}

describe("AccountSettings", () => {
  it("is honest about what deletion erases vs retains", async () => {
    renderUI(<AccountSettings gateway={makeGateway()} />);
    expect(await screen.findByText(/erases your personal information/i)).toBeInTheDocument();
    expect(screen.getByText(/retain an anonymized record/i)).toBeInTheDocument();
  });

  it("re-prompts for terms and records acceptance", async () => {
    const gw = makeGateway();
    renderUI(<AccountSettings gateway={gw} />);

    const acceptBtn = await screen.findByRole("button", { name: /accept current terms & privacy/i });
    fireEvent.click(acceptBtn);

    await waitFor(() => expect(gw.acceptTerms).toHaveBeenCalledOnce());
    expect(gw.acceptTerms).toHaveBeenCalledWith({
      acceptances: [
        { kind: "terms", version: "2026-01-01" },
        { kind: "privacy", version: "2026-01-01" },
      ],
    });
    // After acceptance the action button is gone.
    await waitFor(() =>
      expect(screen.queryByRole("button", { name: /accept current/i })).not.toBeInTheDocument(),
    );
  });

  it("requests a data export and surfaces the signed download link", async () => {
    const ready: DataExportResponse = {
      id: "00000000-0000-4000-8000-000000000001",
      user_id: "00000000-0000-4000-8000-0000000000aa",
      status: "ready",
      requested_at: new Date().toISOString(),
      ready_at: new Date().toISOString(),
      download_url: "https://dev.invalid/signed/export.json",
      expires_at: new Date(Date.now() + 3_600_000).toISOString(),
    };
    const gw = makeGateway({ requestExport: vi.fn().mockResolvedValue(ready) });
    renderUI(<AccountSettings gateway={gw} />);

    fireEvent.click(await screen.findByRole("button", { name: /request my data export/i }));
    const link = await screen.findByRole("link", { name: /download it/i });
    expect(link).toHaveAttribute("href", ready.download_url);
  });

  it("confirms username before requesting deletion, then shows the grace window", async () => {
    const pending: AccountDeletionResponse = {
      id: "00000000-0000-4000-8000-000000000002",
      user_id: "00000000-0000-4000-8000-0000000000aa",
      status: "grace_period",
      reason: null,
      requested_at: new Date().toISOString(),
      grace_until: new Date(Date.now() + 30 * 86_400_000).toISOString(),
      purged_at: null,
      cancelled_at: null,
    };
    const gw = makeGateway({ requestDeletion: vi.fn().mockResolvedValue(pending) });
    renderUI(<AccountSettings gateway={gw} />);

    const deleteBtn = await screen.findByRole("button", { name: /request account deletion/i });
    expect(deleteBtn).toBeDisabled(); // no username typed yet

    fireEvent.change(screen.getByLabelText(/type your username to confirm/i), {
      target: { value: "rhythmsmith" },
    });
    expect(deleteBtn).toBeEnabled();
    fireEvent.click(deleteBtn);

    await waitFor(() => expect(gw.requestDeletion).toHaveBeenCalledWith({ confirm_username: "rhythmsmith" }));
    expect(await screen.findByText(/deletion is scheduled/i)).toBeInTheDocument();
    expect(screen.getByRole("button", { name: /cancel deletion/i })).toBeInTheDocument();
  });

  it("shows an existing grace-period request on load and can cancel it", async () => {
    const active: AccountDeletionResponse = {
      id: "00000000-0000-4000-8000-000000000003",
      user_id: "00000000-0000-4000-8000-0000000000aa",
      status: "grace_period",
      reason: null,
      requested_at: new Date().toISOString(),
      grace_until: new Date(Date.now() + 30 * 86_400_000).toISOString(),
      purged_at: null,
      cancelled_at: null,
    };
    const cancelled: AccountDeletionResponse = { ...active, status: "cancelled", cancelled_at: new Date().toISOString() };
    const gw = makeGateway({
      getDeletion: vi.fn().mockResolvedValue(active),
      cancelDeletion: vi.fn().mockResolvedValue(cancelled),
    });
    renderUI(<AccountSettings gateway={gw} />);

    const cancelBtn = await screen.findByRole("button", { name: /cancel deletion/i });
    fireEvent.click(cancelBtn);
    await waitFor(() => expect(gw.cancelDeletion).toHaveBeenCalledOnce());
    // Back to the request form after cancelling.
    await waitFor(() =>
      expect(screen.getByRole("button", { name: /request account deletion/i })).toBeInTheDocument(),
    );
  });
});
