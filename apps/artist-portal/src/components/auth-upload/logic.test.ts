import { describe, expect, it } from "vitest";
import {
  PROCESSING_STATE_LABELS,
  batchPercent,
  canConfirmDeletion,
  detectProvider,
  isPublishable,
  pipelineProgress,
  statusTone,
} from "./logic";
import { sanitizeNext } from "./nav-helpers";

describe("pipeline progress", () => {
  it("maps a mid-pipeline state to its step and fraction", () => {
    const p = pipelineProgress("audio_analysis", 8);
    expect(p.step).toBe(8);
    expect(p.total).toBe(15);
    expect(p.fraction).toBeCloseTo(8 / 15);
    expect(p.failed).toBe(false);
    expect(p.published).toBe(false);
    expect(p.readyToPublish).toBe(false);
  });

  it("derives the step from the state when none is supplied", () => {
    expect(pipelineProgress("ready_for_publication", null).step).toBe(14);
    expect(pipelineProgress("ready_for_publication", null).readyToPublish).toBe(true);
  });

  it("treats failed as zero progress and flags it", () => {
    const p = pipelineProgress("failed", null);
    expect(p.failed).toBe(true);
    expect(p.fraction).toBe(0);
  });

  it("marks published as complete", () => {
    const p = pipelineProgress("published", 15);
    expect(p.published).toBe(true);
    expect(p.fraction).toBe(1);
  });

  it("has a label for every pipeline state", () => {
    expect(PROCESSING_STATE_LABELS.chart_hard).toMatch(/hard/i);
    expect(PROCESSING_STATE_LABELS.failed).toBe("Failed");
  });
});

describe("status helpers", () => {
  it("only ready songs are publishable", () => {
    expect(isPublishable("ready")).toBe(true);
    expect(isPublishable("processing")).toBe(false);
    expect(isPublishable("published")).toBe(false);
  });

  it("maps statuses to tones", () => {
    expect(statusTone("published")).toBe("success");
    expect(statusTone("failed")).toBe("error");
    expect(statusTone("ready")).toBe("info");
    expect(statusTone("processing")).toBe("muted");
  });
});

describe("account deletion gate", () => {
  it("requires an exact username match", () => {
    expect(canConfirmDeletion("rhythmsmith", "rhythmsmith")).toBe(true);
    expect(canConfirmDeletion("RhythmSmith", "rhythmsmith")).toBe(false);
    expect(canConfirmDeletion("", "rhythmsmith")).toBe(false);
    expect(canConfirmDeletion("rhythmsmith ", "rhythmsmith")).toBe(false);
  });
});

describe("provider detection (API-free, SPEC §13)", () => {
  it("recognizes allowlisted Spotify / SoundCloud hosts", () => {
    expect(detectProvider("https://open.spotify.com/track/abc")).toBe("spotify");
    expect(detectProvider("https://soundcloud.com/artist/track")).toBe("soundcloud");
    expect(detectProvider("https://m.soundcloud.com/artist")).toBe("soundcloud");
  });

  it("rejects non-allowlisted hosts and garbage", () => {
    expect(detectProvider("https://evil.example.com/track")).toBeNull();
    expect(detectProvider("not a url")).toBeNull();
    // Guards against a look-alike host suffix attack.
    expect(detectProvider("https://open.spotify.com.evil.com/x")).toBeNull();
  });
});

describe("batch percent", () => {
  it("clamps and rounds overall progress to an integer percent", () => {
    expect(batchPercent(0)).toBe(0);
    expect(batchPercent(0.5)).toBe(50);
    expect(batchPercent(1)).toBe(100);
    expect(batchPercent(1.5)).toBe(100);
    expect(batchPercent(-1)).toBe(0);
  });
});

describe("safe next-path redirect (open-redirect guard)", () => {
  it("allows a same-origin absolute path", () => {
    expect(sanitizeNext("/upload")).toBe("/upload");
    expect(sanitizeNext(encodeURIComponent("/songs?x=1"))).toBe("/songs?x=1");
  });

  it("rejects protocol-relative and absolute external targets", () => {
    expect(sanitizeNext("//evil.com")).toBe("/");
    expect(sanitizeNext("https://evil.com")).toBe("/");
    expect(sanitizeNext("javascript:alert(1)")).toBe("/");
    expect(sanitizeNext(null)).toBe("/");
    expect(sanitizeNext("")).toBe("/");
  });
});
