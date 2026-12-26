/**
 * Env loader — small typed readers over `process.env`. No framework, no dotenv
 * dependency (the process is expected to have env already populated by the
 * shell, the platform, or a `--env-file` flag). Fails loud and early for
 * missing required config rather than limping along with `undefined`.
 */

export type EnvSource = Record<string, string | undefined>;

export class EnvError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "EnvError";
  }
}

function raw(source: EnvSource, key: string): string | undefined {
  const v = source[key];
  if (v === undefined) return undefined;
  const trimmed = v.trim();
  return trimmed.length === 0 ? undefined : trimmed;
}

/** Required string — throws EnvError if missing/empty. */
export function requireStr(key: string, source: EnvSource = process.env): string {
  const v = raw(source, key);
  if (v === undefined) {
    throw new EnvError(`Missing required environment variable: ${key}`);
  }
  return v;
}

/** Optional string with a default. */
export function str(key: string, fallback: string, source: EnvSource = process.env): string {
  return raw(source, key) ?? fallback;
}

/** Optional string, possibly undefined. */
export function optionalStr(key: string, source: EnvSource = process.env): string | undefined {
  return raw(source, key);
}

/** Required integer. */
export function requireInt(key: string, source: EnvSource = process.env): number {
  return parseIntStrict(key, requireStr(key, source));
}

/** Optional integer with a default. */
export function int(key: string, fallback: number, source: EnvSource = process.env): number {
  const v = raw(source, key);
  return v === undefined ? fallback : parseIntStrict(key, v);
}

/** Optional boolean with a default. Accepts 1/0, true/false, yes/no, on/off. */
export function bool(key: string, fallback: boolean, source: EnvSource = process.env): boolean {
  const v = raw(source, key);
  if (v === undefined) return fallback;
  const lowered = v.toLowerCase();
  if (["1", "true", "yes", "on"].includes(lowered)) return true;
  if (["0", "false", "no", "off"].includes(lowered)) return false;
  throw new EnvError(`Invalid boolean for ${key}: "${v}"`);
}

/** Comma-separated list, trimmed and de-blanked. */
export function list(key: string, fallback: string[], source: EnvSource = process.env): string[] {
  const v = raw(source, key);
  if (v === undefined) return fallback;
  return v
    .split(",")
    .map((s) => s.trim())
    .filter((s) => s.length > 0);
}

/** Value must be one of `allowed`. */
export function enumStr<T extends string>(
  key: string,
  allowed: readonly T[],
  fallback: T,
  source: EnvSource = process.env,
): T {
  const v = raw(source, key);
  if (v === undefined) return fallback;
  if (!allowed.includes(v as T)) {
    throw new EnvError(`Invalid value for ${key}: "${v}". Expected one of: ${allowed.join(", ")}`);
  }
  return v as T;
}

function parseIntStrict(key: string, v: string): number {
  if (!/^-?\d+$/.test(v)) {
    throw new EnvError(`Invalid integer for ${key}: "${v}"`);
  }
  return Number.parseInt(v, 10);
}
