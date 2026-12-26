import { describe, expect, it } from "vitest";
import { AuthActionAck, PasskeySummary, SongSummary } from "./contracts";
import {
  EMPTY_ATTESTATION,
  TERMS_VERSION,
  isAttestationComplete,
  toRightsAttestation,
} from "./RightsAttestationFields";
import { toExternalLinkInputs } from "./ExternalLinksEditor";

describe("portal-local response schemas", () => {
  it("parses a song summary row", () => {
    const row = SongSummary.parse({
      song_id: "11111111-1111-4111-8111-111111111111",
      title: "Neon Rain",
      genre: null,
      status: "published",
      duration_ms: 210000,
      visualizer_mode: "bars",
      visualizer_intensity: "standard",
      published_at: "2026-12-01T00:00:00.000Z",
      created_at: "2026-11-01T00:00:00.000Z",
      updated_at: "2026-12-01T00:00:00.000Z",
    });
    expect(row.title).toBe("Neon Rain");
  });

  it("rejects an invalid song status", () => {
    expect(() =>
      SongSummary.parse({
        song_id: "11111111-1111-4111-8111-111111111111",
        title: "x",
        genre: null,
        status: "bogus",
        duration_ms: null,
        visualizer_mode: "bars",
        visualizer_intensity: "standard",
        published_at: null,
        created_at: "2026-11-01T00:00:00.000Z",
        updated_at: "2026-11-01T00:00:00.000Z",
      }),
    ).toThrow();
  });

  it("parses a passkey summary and an auth action ack", () => {
    const pk = PasskeySummary.parse({
      credential_id: "abc",
      label: "My iPhone",
      device_type: "singleDevice",
      backed_up: true,
      created_at: "2026-12-01T00:00:00.000Z",
      last_used_at: null,
    });
    expect(pk.label).toBe("My iPhone");
    expect(AuthActionAck.parse({ ok: true, dev_action_link: null }).ok).toBe(true);
  });
});

describe("rights attestation (SPEC §15)", () => {
  it("is incomplete until all three confirmations are checked", () => {
    expect(isAttestationComplete(EMPTY_ATTESTATION)).toBe(false);
    expect(toRightsAttestation(EMPTY_ATTESTATION)).toBeNull();
    const partial = { owns_rights: true, authorized_to_publish: true, accepts_terms: false };
    expect(isAttestationComplete(partial)).toBe(false);
  });

  it("builds a contract object with the terms version once complete", () => {
    const full = { owns_rights: true, authorized_to_publish: true, accepts_terms: true };
    const att = toRightsAttestation(full);
    expect(att).toEqual({
      owns_rights: true,
      authorized_to_publish: true,
      accepts_terms: true,
      terms_version: TERMS_VERSION,
    });
  });
});

describe("external link inputs (SPEC §13)", () => {
  it("keeps only allowlisted-provider rows and infers the provider", () => {
    const inputs = toExternalLinkInputs([
      { url: "https://open.spotify.com/track/abc" },
      { url: "   " },
      { url: "https://evil.example.com/x" },
      { url: "https://soundcloud.com/a/b" },
    ]);
    expect(inputs).toEqual([
      { provider: "spotify", url: "https://open.spotify.com/track/abc" },
      { provider: "soundcloud", url: "https://soundcloud.com/a/b" },
    ]);
  });
});
