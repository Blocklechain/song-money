/**
 * Development storage adapter (SPEC §24: a clearly-labeled dev adapter when a
 * production credential is absent — NEVER a silent mock). Stores objects on the
 * local filesystem and hands out presigned-style URLs that point back at the
 * API's dev object route (served by the uploads module). Every operation logs
 * `adapter=dev` via the caller so it is obvious this is not production storage.
 *
 * The presigned URL is signed with an HMAC + expiry so the dev PUT/GET route
 * can reject tampered or expired links, mirroring the real presign contract.
 */
import { createHmac, timingSafeEqual } from "node:crypto";
import { mkdir, readFile, stat, writeFile } from "node:fs/promises";
import { dirname, join, normalize, resolve, sep } from "node:path";
import { AppError } from "@songmoney/shared";
import type {
  DevStorageConfig,
  ObjectStat,
  PresignGetArgs,
  PresignPutArgs,
  PresignedDownload,
  PresignedUpload,
  StorageClient,
} from "./types.js";

const DEV_ROUTE = "/uploads/_dev/objects";

export class DevStorageClient implements StorageClient {
  readonly adapter = "dev" as const;
  private readonly cfg: DevStorageConfig;
  private readonly root: string;

  constructor(cfg: DevStorageConfig) {
    this.cfg = cfg;
    this.root = resolve(cfg.dir, cfg.bucket);
  }

  /** Resolve a key to an absolute path, refusing traversal outside the root. */
  private pathFor(key: string): string {
    const full = normalize(join(this.root, key));
    if (full !== this.root && !full.startsWith(this.root + sep)) {
      throw AppError.badRequest("Invalid storage key");
    }
    return full;
  }

  private sign(method: string, key: string, expiresAtMs: number): string {
    return createHmac("sha256", this.cfg.signingSecret)
      .update(`${method}\n${key}\n${expiresAtMs}`, "utf8")
      .digest("hex");
  }

  /** Verify a dev presign token (used by the dev object route). */
  verify(method: string, key: string, expiresAtMs: number, sig: string): void {
    if (!Number.isFinite(expiresAtMs) || Date.now() > expiresAtMs) {
      throw AppError.unauthorized("Dev storage link expired");
    }
    const expected = this.sign(method, key, expiresAtMs);
    const a = Buffer.from(expected, "hex");
    const b = Buffer.from(sig, "hex");
    if (a.length !== b.length || !timingSafeEqual(a, b)) {
      throw AppError.unauthorized("Dev storage signature mismatch");
    }
  }

  private buildUrl(method: "PUT" | "GET", key: string, expiresInSeconds: number): { url: string; expiresAt: string } {
    const expiresAtMs = Date.now() + expiresInSeconds * 1000;
    const sig = this.sign(method, key, expiresAtMs);
    const base = this.cfg.apiBaseUrl.replace(/\/+$/, "");
    const url =
      `${base}${DEV_ROUTE}/${encodeURIComponent(key)}` +
      `?method=${method}&exp=${expiresAtMs}&sig=${sig}`;
    return { url, expiresAt: new Date(expiresAtMs).toISOString() };
  }

  async presignPut(args: PresignPutArgs): Promise<PresignedUpload> {
    const expires = args.expiresInSeconds ?? this.cfg.presignTtlSeconds;
    const { url, expiresAt } = this.buildUrl("PUT", args.key, expires);
    return { url, method: "PUT", headers: { "Content-Type": args.contentType }, expiresAt };
  }

  async presignGet(args: PresignGetArgs): Promise<PresignedDownload> {
    const expires = args.expiresInSeconds ?? this.cfg.presignTtlSeconds;
    const { url, expiresAt } = this.buildUrl("GET", args.key, expires);
    return { url, expiresAt };
  }

  async stat(key: string): Promise<ObjectStat> {
    try {
      const s = await stat(this.pathFor(key));
      const ct = await this.readContentType(key);
      return { exists: true, sizeBytes: s.size, contentType: ct };
    } catch (e) {
      if ((e as NodeJS.ErrnoException).code === "ENOENT") {
        return { exists: false, sizeBytes: null, contentType: null };
      }
      throw e;
    }
  }

  private metaPath(key: string): string {
    return this.pathFor(key) + ".meta";
  }

  private async readContentType(key: string): Promise<string | null> {
    try {
      return (await readFile(this.metaPath(key), "utf8")).trim() || null;
    } catch {
      return null;
    }
  }

  async putObject(key: string, body: Buffer | string, contentType: string): Promise<void> {
    const full = this.pathFor(key);
    await mkdir(dirname(full), { recursive: true });
    await writeFile(full, typeof body === "string" ? Buffer.from(body, "utf8") : body);
    await writeFile(this.metaPath(key), contentType, "utf8");
  }

  async getObject(key: string): Promise<{ body: Buffer; contentType: string } | null> {
    try {
      const body = await readFile(this.pathFor(key));
      const contentType = (await this.readContentType(key)) ?? "application/octet-stream";
      return { body, contentType };
    } catch (e) {
      if ((e as NodeJS.ErrnoException).code === "ENOENT") return null;
      throw e;
    }
  }

  publicUrl(key: string): string | null {
    if (!this.cfg.publicBaseUrl) return null;
    const base = this.cfg.publicBaseUrl.replace(/\/+$/, "");
    return `${base}/${key}`;
  }
}
