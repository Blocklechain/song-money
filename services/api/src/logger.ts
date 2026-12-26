/** Process-wide structured logger for the API service. */
import { createLogger, type Logger, type LogLevel } from "@songmoney/shared";

let instance: Logger | null = null;

export function initLogger(level: LogLevel): Logger {
  instance = createLogger({ name: "api", level });
  return instance;
}

export function logger(): Logger {
  if (!instance) {
    // Safe default before initLogger runs (e.g. very early boot errors).
    instance = createLogger({ name: "api", level: "info" });
  }
  return instance;
}
