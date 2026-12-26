/**
 * Error-reporter seam tests — the console adapter forwards to the logger, the
 * no-op drops, and the env builder is honest: a DSN with no transport warns and
 * falls back rather than pretending to deliver remotely.
 */
import { describe, it, expect } from "vitest";
import { createLogger } from "@songmoney/shared";
import {
  createConsoleErrorReporter,
  createNoopErrorReporter,
  createErrorReporterFromEnv,
} from "./errors.js";

function captureLogger() {
  const lines: Array<Record<string, unknown>> = [];
  const log = createLogger({ level: "debug", write: (l) => lines.push(JSON.parse(l)) });
  return { log, lines };
}

describe("error reporters", () => {
  it("console reporter forwards to the logger with context", () => {
    const { log, lines } = captureLogger();
    createConsoleErrorReporter(log).capture(new Error("x"), { path: "/boom" });
    const line = lines.find((l) => l.msg === "error_reporter.capture")!;
    expect(line).toBeDefined();
    expect(line.path).toBe("/boom");
  });

  it("no-op reporter does nothing and never throws", () => {
    expect(() => createNoopErrorReporter().capture(new Error("x"))).not.toThrow();
  });

  it("fromEnv returns a no-op when disabled", () => {
    const { log, lines } = captureLogger();
    createErrorReporterFromEnv(log, { ERROR_REPORTING_ENABLED: "false" }).capture(new Error("x"));
    expect(lines.find((l) => l.msg === "error_reporter.capture")).toBeUndefined();
  });

  it("fromEnv warns (not fakes) when a DSN is set with no transport", () => {
    const { log, lines } = captureLogger();
    const reporter = createErrorReporterFromEnv(log, { ERROR_REPORTING_DSN: "https://example/123" });
    expect(lines.find((l) => l.msg === "error_reporting.dsn_set_but_no_transport")).toBeDefined();
    // still a working console reporter
    reporter.capture(new Error("x"));
    expect(lines.find((l) => l.msg === "error_reporter.capture")).toBeDefined();
  });
});
