"use client";

import type { RightsAttestation } from "@songmoney/contracts";

/**
 * The accepted terms version recorded with the attestation (SPEC §15). Bump
 * when the publishing terms change; the server stores it immutably on the
 * `song_rights_attestations` row for the audit trail.
 */
export const TERMS_VERSION = "2026-12-01";

export interface AttestationState {
  owns_rights: boolean;
  authorized_to_publish: boolean;
  accepts_terms: boolean;
}

export const EMPTY_ATTESTATION: AttestationState = {
  owns_rights: false,
  authorized_to_publish: false,
  accepts_terms: false,
};

/** True when every confirmation is checked (publish is otherwise blocked). */
export function isAttestationComplete(s: AttestationState): boolean {
  return s.owns_rights && s.authorized_to_publish && s.accepts_terms;
}

/** Build the contract object once every box is checked, else null. */
export function toRightsAttestation(s: AttestationState): RightsAttestation | null {
  if (!isAttestationComplete(s)) return null;
  return {
    owns_rights: true,
    authorized_to_publish: true,
    accepts_terms: true,
    terms_version: TERMS_VERSION,
  };
}

/**
 * The MANDATORY rights attestation (SPEC §15). A checkbox alone does not
 * establish ownership — these record the artist's explicit confirmations for
 * the audit trail, and publishing is blocked until all three are checked. UGC
 * is still moderated and subject to the DMCA takedown path.
 */
export function RightsAttestationFields({
  value,
  onChange,
}: {
  value: AttestationState;
  onChange: (next: AttestationState) => void;
}) {
  return (
    <fieldset className="attestation">
      <legend className="attestation__legend">Rights attestation (required)</legend>
      <label className="attestation__row">
        <input
          type="checkbox"
          checked={value.owns_rights}
          onChange={(e) => onChange({ ...value, owns_rights: e.target.checked })}
        />
        <span>I own or control all rights to this master recording.</span>
      </label>
      <label className="attestation__row">
        <input
          type="checkbox"
          checked={value.authorized_to_publish}
          onChange={(e) => onChange({ ...value, authorized_to_publish: e.target.checked })}
        />
        <span>I am authorized to publish it on song.money Rhythm.</span>
      </label>
      <label className="attestation__row">
        <input
          type="checkbox"
          checked={value.accepts_terms}
          onChange={(e) => onChange({ ...value, accepts_terms: e.target.checked })}
        />
        <span>
          I accept the publishing terms and understand uploads are moderated and subject to
          takedown.
        </span>
      </label>
      <p className="attestation__note">
        A rights attestation alone does not establish ownership or waive legal responsibility
        (SPEC §15).
      </p>
    </fieldset>
  );
}
