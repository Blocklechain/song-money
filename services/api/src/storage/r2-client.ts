/**
 * Production storage adapter: Cloudflare R2 over the S3 API, using the
 * self-contained SigV4 presigner (no AWS SDK dependency). Path-style
 * addressing: https://<endpoint>/<bucket>/<key>. Region is always "auto".
 */
import { AppError } from "@songmoney/shared";
import { presignUrl } from "./sigv4.js";
import type {
  ObjectStat,
  PresignGetArgs,
  PresignPutArgs,
  PresignedDownload,
  PresignedUpload,
  R2Config,
  StorageClient,
} from "./types.js";

const REGION = "auto";
const SERVICE = "s3";

export class R2StorageClient implements StorageClient {
  readonly adapter = "r2" as const;
  private readonly cfg: R2Config;

  constructor(cfg: R2Config) {
    this.cfg = cfg;
  }

  private objectPath(key: string): string {
    // Path-style: /<bucket>/<key>. Keys never start with "/".
    return `/${this.cfg.bucket}/${key}`;
  }

  private creds() {
    return {
      accessKeyId: this.cfg.accessKeyId,
      secretAccessKey: this.cfg.secretAccessKey,
      region: REGION,
      service: SERVICE,
    };
  }

  async presignPut(args: PresignPutArgs): Promise<PresignedUpload> {
    const expires = args.expiresInSeconds ?? this.cfg.presignTtlSeconds;
    const url = presignUrl({
      method: "PUT",
      endpoint: this.cfg.endpoint,
      path: this.objectPath(args.key),
      expiresInSeconds: expires,
      credentials: this.creds(),
    });
    return {
      url,
      method: "PUT",
      // Content-Type is advisory for the client; it is not a signed header, so
      // the PUT succeeds whether or not the client sends it. R2 records it.
      headers: { "Content-Type": args.contentType },
      expiresAt: new Date(Date.now() + expires * 1000).toISOString(),
    };
  }

  async presignGet(args: PresignGetArgs): Promise<PresignedDownload> {
    const expires = args.expiresInSeconds ?? this.cfg.presignTtlSeconds;
    const query = args.responseContentType
      ? { "response-content-type": args.responseContentType }
      : undefined;
    const url = presignUrl({
      method: "GET",
      endpoint: this.cfg.endpoint,
      path: this.objectPath(args.key),
      expiresInSeconds: expires,
      credentials: this.creds(),
      ...(query ? { query } : {}),
    });
    return { url, expiresAt: new Date(Date.now() + expires * 1000).toISOString() };
  }

  async stat(key: string): Promise<ObjectStat> {
    const url = presignUrl({
      method: "HEAD",
      endpoint: this.cfg.endpoint,
      path: this.objectPath(key),
      expiresInSeconds: 60,
      credentials: this.creds(),
    });
    const res = await fetch(url, { method: "HEAD" });
    if (res.status === 404) return { exists: false, sizeBytes: null, contentType: null };
    if (!res.ok) {
      throw AppError.internal(`R2 HEAD failed (${res.status})`);
    }
    const len = res.headers.get("content-length");
    return {
      exists: true,
      sizeBytes: len ? Number.parseInt(len, 10) : null,
      contentType: res.headers.get("content-type"),
    };
  }

  async putObject(key: string, body: Buffer | string, contentType: string): Promise<void> {
    const { url } = await this.presignPut({ key, contentType, expiresInSeconds: 120 });
    const res = await fetch(url, {
      method: "PUT",
      body: typeof body === "string" ? Buffer.from(body, "utf8") : body,
      headers: { "Content-Type": contentType },
    });
    if (!res.ok) {
      throw AppError.internal(`R2 PUT failed (${res.status})`);
    }
  }

  async getObject(key: string): Promise<{ body: Buffer; contentType: string } | null> {
    const { url } = await this.presignGet({ key, expiresInSeconds: 120 });
    const res = await fetch(url, { method: "GET" });
    if (res.status === 404) return null;
    if (!res.ok) {
      throw AppError.internal(`R2 GET failed (${res.status})`);
    }
    const buf = Buffer.from(await res.arrayBuffer());
    return { body: buf, contentType: res.headers.get("content-type") ?? "application/octet-stream" };
  }

  publicUrl(key: string): string | null {
    if (!this.cfg.publicBaseUrl) return null;
    const base = this.cfg.publicBaseUrl.replace(/\/+$/, "");
    return `${base}/${key}`;
  }
}
