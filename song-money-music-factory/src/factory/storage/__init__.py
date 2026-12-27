"""Cloudflare R2 upload (spec Phase 9).

S3-compatible uploads to R2 using ONLY environment credentials (never hardcoded,
never committed, never shipped in the game client). Idempotent object keys,
Content-Type + cache headers, upload retries, and post-upload verification.
Defaults to DRY-RUN so nothing is written to a real bucket without explicit
credentials AND intent — and only approved tracks are ever uploaded (the caller
enforces review state).
"""

from __future__ import annotations

import mimetypes
import os
import time
from pathlib import Path
from typing import Any

_REQUIRED = ["R2_ACCOUNT_ID", "R2_ACCESS_KEY_ID", "R2_SECRET_ACCESS_KEY",
             "R2_BUCKET_NAME", "R2_ENDPOINT"]

_CONTENT_TYPE = {".m4a": "audio/mp4", ".json": "application/json"}
# Audio is immutable (idempotent keys) → cache hard; metadata changes rarely.
_CACHE = {".m4a": "public, max-age=31536000, immutable",
          ".json": "public, max-age=3600"}


def r2_configured() -> bool:
    return all(os.environ.get(k) for k in _REQUIRED)


def missing_env() -> list[str]:
    return [k for k in _REQUIRED if not os.environ.get(k)]


def _client():
    import boto3  # lazy
    from botocore.config import Config

    return boto3.client(
        "s3",
        endpoint_url=os.environ["R2_ENDPOINT"],
        aws_access_key_id=os.environ["R2_ACCESS_KEY_ID"],
        aws_secret_access_key=os.environ["R2_SECRET_ACCESS_KEY"],
        region_name="auto",
        config=Config(retries={"max_attempts": 5, "mode": "standard"},
                      signature_version="s3v4"),
    )


def _content_type(path: Path) -> str:
    return _CONTENT_TYPE.get(path.suffix) or mimetypes.guess_type(str(path))[0] or "application/octet-stream"


def public_url(key: str) -> str | None:
    base = os.environ.get("R2_PUBLIC_BASE_URL")
    return f"{base.rstrip('/')}/{key}" if base else None


def put_file(key: str, path: Path, *, client=None, bucket: str | None = None,
             retries: int = 3) -> None:
    """Upload one file with content-type + cache headers, then verify via
    head_object. Retries transient failures."""
    cl = client or _client()
    bkt = bucket or os.environ["R2_BUCKET_NAME"]
    last: Exception | None = None
    for attempt in range(retries):
        try:
            with path.open("rb") as fh:
                cl.put_object(
                    Bucket=bkt, Key=key, Body=fh,
                    ContentType=_content_type(path),
                    CacheControl=_CACHE.get(path.suffix, "public, max-age=3600"),
                )
            head = cl.head_object(Bucket=bkt, Key=key)
            if int(head["ContentLength"]) != path.stat().st_size:
                raise IOError(f"size mismatch after upload for {key}")
            return
        except Exception as exc:  # pragma: no cover - network path
            last = exc
            time.sleep(1.5 * (attempt + 1))
    raise IOError(f"upload failed for {key}: {last}")


def upload_track(track_dir: Path, object_keys: dict[str, str], *, dry_run: bool = True) -> dict[str, Any]:
    """Upload a track's assets (audio/preview/metadata/charts) to R2 under its
    idempotent keys. In dry-run (default, or when R2 is unconfigured) nothing is
    sent — it returns the plan so the pipeline is fully exercisable offline."""
    files = _local_files(track_dir, object_keys)
    if dry_run or not r2_configured():
        return {"dry_run": True, "configured": r2_configured(),
                "planned": {k: str(p) for k, p in files.items()},
                "public_urls": {k: public_url(key) for k, key in object_keys.items()}}
    cl = _client()
    for slot, key in object_keys.items():
        local = files.get(slot)
        if local is None or not local.is_file():
            raise FileNotFoundError(f"missing local asset for {slot}: {local}")
        put_file(key, local, client=cl)
    return {"dry_run": False, "uploaded": list(object_keys.values()),
            "public_urls": {k: public_url(key) for k, key in object_keys.items()}}


def _local_files(track_dir: Path, object_keys: dict[str, str]) -> dict[str, Path]:
    out: dict[str, Path] = {
        "audio": track_dir / "audio.m4a",
        "preview": track_dir / "preview.m4a",
        "metadata": track_dir / "metadata.json",
    }
    for slot in object_keys:
        if slot.startswith("chart_"):
            diff = slot[len("chart_"):]
            out[slot] = track_dir / "charts" / f"{diff}.json"
    return out


__all__ = ["r2_configured", "missing_env", "upload_track", "put_file", "public_url"]
