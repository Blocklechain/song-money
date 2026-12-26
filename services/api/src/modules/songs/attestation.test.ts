import { describe, expect, it } from "vitest";
import { CreateSongRequest, RightsAttestation } from "@songmoney/contracts";

const palette = { primary: "#7c3aed", secondary: "#06b6d4", accent: "#ec4899", background: "#05060f" };
const visualizer = { mode: "bars", palette, intensity: "standard" } as const;
const master = "11111111-1111-4111-8111-111111111111";

function body(rights: unknown) {
  return { title: "Song", master_asset_id: master, visualizer, rights };
}

describe("rights attestation is MANDATORY (SPEC §15)", () => {
  it("requires all three confirmations to be literally true", () => {
    expect(RightsAttestation.safeParse({
      owns_rights: true,
      authorized_to_publish: true,
      accepts_terms: true,
      terms_version: "2026-01",
    }).success).toBe(true);
  });

  it("rejects a create with no attestation block", () => {
    expect(CreateSongRequest.safeParse({ title: "Song", master_asset_id: master, visualizer }).success).toBe(false);
  });

  it("rejects a create when a confirmation is false", () => {
    const parsed = CreateSongRequest.safeParse(
      body({ owns_rights: false, authorized_to_publish: true, accepts_terms: true, terms_version: "v1" }),
    );
    expect(parsed.success).toBe(false);
  });

  it("rejects a create when a confirmation is missing", () => {
    const parsed = CreateSongRequest.safeParse(
      body({ owns_rights: true, authorized_to_publish: true, terms_version: "v1" }),
    );
    expect(parsed.success).toBe(false);
  });

  it("rejects an empty terms_version", () => {
    const parsed = CreateSongRequest.safeParse(
      body({ owns_rights: true, authorized_to_publish: true, accepts_terms: true, terms_version: "" }),
    );
    expect(parsed.success).toBe(false);
  });

  it("accepts a fully-attested create", () => {
    const parsed = CreateSongRequest.safeParse(
      body({ owns_rights: true, authorized_to_publish: true, accepts_terms: true, terms_version: "2026-01" }),
    );
    expect(parsed.success).toBe(true);
  });
});
