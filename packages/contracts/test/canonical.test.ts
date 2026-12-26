import { describe, it, expect } from "vitest";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import {
  Chart,
  canonicalChartJson,
  chartContentHash,
  type Chart as ChartType,
} from "../src/index.js";

const here = dirname(fileURLToPath(import.meta.url));
const fixture = JSON.parse(
  readFileSync(join(here, "fixtures", "chart.sample.json"), "utf8"),
) as {
  chart: Omit<ChartType, "content_hash">;
  expected_canonical_json: string;
  expected_content_hash: string;
};

describe("canonical chart hash (cross-language, SPEC §6)", () => {
  it("produces the byte-identical canonical JSON the Python worker emits", () => {
    expect(canonicalChartJson(fixture.chart)).toBe(fixture.expected_canonical_json);
  });

  it("produces the same content_hash as chart_worker.generate.canonical", () => {
    // The expected hash is produced by the Python worker over the SAME fixture
    // (packages/contracts/test/fixtures/chart.sample.json). If TS and Python
    // ever diverge, one of these assertions fails — a real finding.
    expect(chartContentHash(fixture.chart)).toBe(fixture.expected_content_hash);
  });

  it("round-trips: the full chart (with the canonical hash) is schema-valid", () => {
    const full: ChartType = { ...fixture.chart, content_hash: chartContentHash(fixture.chart) };
    const result = Chart.safeParse(full);
    expect(result.success).toBe(true);
  });

  it("is sorted and compact (no insignificant whitespace)", () => {
    const raw = canonicalChartJson(fixture.chart);
    expect(raw).not.toContain(" ");
    expect(raw.indexOf('"algorithm_version"')).toBeLessThan(raw.indexOf('"song_id"'));
  });
});
