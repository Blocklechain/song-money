/**
 * PORTAL ACCOUNT — typed gateway over the account-privacy API (SPEC §14, §15).
 *
 * The ONE place the account screens talk to `services/api/src/modules/account`.
 * Every call validates its response against the canonical Zod schema from
 * `@songmoney/contracts`, so backend drift surfaces as a thrown error rather
 * than a silently-wrong screen (SPEC §16 server-is-authority; §24 no silent
 * mocks). The gateway is an interface so render tests inject a fake (the
 * `initialSession` seam pattern in lib/session.tsx); the PRODUCTION path is
 * always {@link httpAccountGateway}, which hits the real endpoints.
 */
import {
  AccountDeletionResponse,
  DataExportResponse,
  TermsStatusResponse,
  PrivacyConsent,
  type AcceptTermsInput,
  type ConsentKind,
  type CreateAccountDeletionInput,
} from "@songmoney/contracts";
import { z } from "zod";
import { ApiError, type ApiClient } from "@/lib/api";

const ExportList = z.object({ items: z.array(DataExportResponse) });
const ConsentList = z.object({ items: z.array(PrivacyConsent) });

export interface AccountGateway {
  /** The caller's current/latest deletion request, or null if none (404). */
  getDeletion(): Promise<AccountDeletionResponse | null>;
  requestDeletion(input: CreateAccountDeletionInput): Promise<AccountDeletionResponse>;
  cancelDeletion(): Promise<AccountDeletionResponse>;

  requestExport(): Promise<DataExportResponse>;
  listExports(): Promise<DataExportResponse[]>;

  getTerms(): Promise<TermsStatusResponse>;
  acceptTerms(input: AcceptTermsInput): Promise<TermsStatusResponse>;

  listConsents(): Promise<PrivacyConsent[]>;
  setConsent(kind: ConsentKind, granted: boolean): Promise<PrivacyConsent>;
}

/** Production gateway: real HTTP to services/api through the shared client. */
export function httpAccountGateway(api: ApiClient): AccountGateway {
  return {
    async getDeletion() {
      try {
        return await api.request("/account/deletion", { method: "GET", schema: AccountDeletionResponse });
      } catch (e) {
        if (e instanceof ApiError && e.status === 404) return null;
        throw e;
      }
    },
    requestDeletion(input) {
      return api.request("/account/deletion", { method: "POST", body: input, schema: AccountDeletionResponse });
    },
    cancelDeletion() {
      return api.request("/account/deletion", { method: "DELETE", schema: AccountDeletionResponse });
    },

    requestExport() {
      return api.request("/account/export", { method: "POST", body: {}, schema: DataExportResponse });
    },
    async listExports() {
      return (await api.request("/account/export", { method: "GET", schema: ExportList })).items;
    },

    getTerms() {
      return api.request("/account/terms", { method: "GET", schema: TermsStatusResponse });
    },
    acceptTerms(input) {
      return api.request("/account/terms", { method: "POST", body: input, schema: TermsStatusResponse });
    },

    async listConsents() {
      return (await api.request("/account/consent", { method: "GET", schema: ConsentList })).items;
    },
    setConsent(kind, granted) {
      return api.request("/account/consent", {
        method: "PUT",
        body: { consent_kind: kind, granted },
        schema: PrivacyConsent,
      });
    },
  };
}
