/**
 * Structured logger — line-delimited JSON to stdout/stderr. Dependency-free so
 * every service and package logs in one shape (SPEC §17: structured logging).
 */

export type LogLevel = "debug" | "info" | "warn" | "error";

const LEVEL_ORDER: Record<LogLevel, number> = { debug: 10, info: 20, warn: 30, error: 40 };

export type LogFields = Record<string, unknown>;

export interface Logger {
  readonly level: LogLevel;
  debug(msg: string, fields?: LogFields): void;
  info(msg: string, fields?: LogFields): void;
  warn(msg: string, fields?: LogFields): void;
  error(msg: string, fields?: LogFields): void;
  /** Return a child logger that merges `bindings` into every line. */
  child(bindings: LogFields): Logger;
}

export interface LoggerOptions {
  level?: LogLevel;
  /** Logical name included as `svc` on every line. */
  name?: string;
  /** Static fields merged into every line. */
  base?: LogFields;
  /** Sink; defaults to console. Injectable for tests. */
  write?: (line: string) => void;
}

function defaultWrite(line: string): void {
  // eslint-disable-next-line no-console
  console.log(line);
}

export function createLogger(options: LoggerOptions = {}): Logger {
  const level = options.level ?? "info";
  const write = options.write ?? defaultWrite;
  const base: LogFields = {
    ...(options.name ? { svc: options.name } : {}),
    ...(options.base ?? {}),
  };

  function emit(lineLevel: LogLevel, msg: string, fields?: LogFields): void {
    if (LEVEL_ORDER[lineLevel] < LEVEL_ORDER[level]) return;
    const record: LogFields = {
      ts: new Date().toISOString(),
      level: lineLevel,
      msg,
      ...base,
      ...(fields ?? {}),
    };
    write(safeStringify(record));
  }

  return {
    level,
    debug: (msg, fields) => emit("debug", msg, fields),
    info: (msg, fields) => emit("info", msg, fields),
    warn: (msg, fields) => emit("warn", msg, fields),
    error: (msg, fields) => emit("error", msg, fields),
    child: (bindings) =>
      createLogger({ level, write, base: { ...base, ...bindings } }),
  };
}

function safeStringify(record: LogFields): string {
  try {
    return JSON.stringify(record, errorReplacer);
  } catch {
    return JSON.stringify({ ts: new Date().toISOString(), level: "error", msg: "log_serialize_failed" });
  }
}

function errorReplacer(_key: string, value: unknown): unknown {
  if (value instanceof Error) {
    return { name: value.name, message: value.message, stack: value.stack };
  }
  return value;
}
