import { describe, expect, it } from "vitest";
import { availableUploads, canReserveUploads, RESERVING_SONG_STATUSES } from "./reservations";

describe("upload-token reservation math (SPEC §10)", () => {
  it("available = balance - reserved, floored at 0", () => {
    expect(availableUploads({ balance: 10, reserved: 3 })).toBe(7);
    expect(availableUploads({ balance: 2, reserved: 5 })).toBe(0);
  });

  it("allows reserving when tokens are available", () => {
    expect(canReserveUploads({ balance: 10, reserved: 0 }, 1)).toBe(true);
    expect(canReserveUploads({ balance: 10, reserved: 9 }, 1)).toBe(true);
    expect(canReserveUploads({ balance: 10, reserved: 5 }, 5)).toBe(true);
  });

  it("refuses to over-reserve past the balance", () => {
    expect(canReserveUploads({ balance: 10, reserved: 10 }, 1)).toBe(false);
    expect(canReserveUploads({ balance: 10, reserved: 6 }, 5)).toBe(false);
  });

  it("rejects non-positive counts", () => {
    expect(canReserveUploads({ balance: 10, reserved: 0 }, 0)).toBe(false);
  });

  it("reservation is released on failure, not permanently consumed (SPEC §10)", () => {
    // 10 free tokens, 1 song in-flight (reserved). Available = 9.
    const balance = 10;
    let reserved = 1;
    expect(availableUploads({ balance, reserved })).toBe(9);

    // The in-flight song FAILS → it leaves the reserving set. The balance is
    // UNCHANGED (no publish_consume ledger row was ever written), so the token
    // is returned to the pool: availability goes back up.
    reserved = 0;
    expect(availableUploads({ balance, reserved })).toBe(10);
    expect(canReserveUploads({ balance, reserved }, 1)).toBe(true);
  });

  it("only processing/ready songs hold a reservation", () => {
    expect([...RESERVING_SONG_STATUSES]).toEqual(["processing", "ready"]);
    // published / failed / unpublished / removed do NOT reserve.
    expect(RESERVING_SONG_STATUSES.includes("published" as never)).toBe(false);
    expect(RESERVING_SONG_STATUSES.includes("failed" as never)).toBe(false);
  });
});
