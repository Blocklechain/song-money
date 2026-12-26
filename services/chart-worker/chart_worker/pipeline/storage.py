"""Object-store adapters (SPEC §17 storage, §24 local-dev adapters).

:class:`R2ObjectStore` is the production adapter over Cloudflare R2 via boto3
(S3-compatible; boto3 is imported lazily so the module loads without it).
:class:`LocalObjectStore` is a **clearly-labelled** filesystem adapter used when
R2 credentials are absent, so the whole pipeline runs locally (SPEC §24). It is
never silently substituted for R2 when credentials *are* present.
"""

from __future__ import annotations

import os
from pathlib import Path

from .logging import get_logger
from .settings import PipelineSettings

_log = get_logger("chart_worker.pipeline.storage")


class LocalObjectStore:
    """Filesystem-backed object store for local development (SPEC §24).

    Objects are files under ``root``; keys map to relative paths. This is a dev
    adapter — it logs that fact on construction so it can never masquerade as
    production R2.
    """

    def __init__(self, root: str | os.PathLike[str]) -> None:
        self._root = Path(root).resolve()
        self._root.mkdir(parents=True, exist_ok=True)
        _log.warning(
            "object_store_local_dev_adapter",
            detail="R2 credentials absent; using filesystem object store (NOT production)",
            root=str(self._root),
        )

    def _path(self, key: str) -> Path:
        # Prevent path traversal outside the root.
        p = (self._root / key.lstrip("/")).resolve()
        if not str(p).startswith(str(self._root)):
            raise ValueError(f"object key escapes storage root: {key!r}")
        return p

    def exists(self, key: str) -> bool:
        return self._path(key).is_file()

    def get_bytes(self, key: str) -> bytes:
        return self._path(key).read_bytes()

    def put_bytes(self, key: str, data: bytes, *, content_type: str) -> None:
        path = self._path(key)
        path.parent.mkdir(parents=True, exist_ok=True)
        # Write atomically via a temp file + rename.
        tmp = path.with_suffix(path.suffix + ".tmp")
        tmp.write_bytes(data)
        tmp.replace(path)

    def delete(self, key: str) -> None:
        self._path(key).unlink(missing_ok=True)


class R2ObjectStore:
    """Cloudflare R2 (S3-compatible) object store, production adapter."""

    def __init__(
        self,
        *,
        endpoint: str,
        access_key_id: str,
        secret_access_key: str,
        bucket: str,
    ) -> None:
        try:
            import boto3  # lazy: a runtime dependency, not needed for import
            from botocore.config import Config
        except ModuleNotFoundError as exc:  # pragma: no cover - env dependent
            raise RuntimeError(
                "boto3 is required for R2 storage but is not installed; "
                "install the chart-worker runtime deps (requirements.txt)"
            ) from exc

        self._bucket = bucket
        self._client = boto3.client(
            "s3",
            endpoint_url=endpoint,
            aws_access_key_id=access_key_id,
            aws_secret_access_key=secret_access_key,
            config=Config(signature_version="s3v4", retries={"max_attempts": 3, "mode": "standard"}),
        )
        _log.info("object_store_r2", bucket=bucket, endpoint=endpoint)

    def exists(self, key: str) -> bool:
        from botocore.exceptions import ClientError

        try:
            self._client.head_object(Bucket=self._bucket, Key=key)
            return True
        except ClientError as exc:  # pragma: no cover - network dependent
            code = exc.response.get("Error", {}).get("Code", "")
            if code in ("404", "NoSuchKey", "NotFound"):
                return False
            raise

    def get_bytes(self, key: str) -> bytes:
        resp = self._client.get_object(Bucket=self._bucket, Key=key)
        return resp["Body"].read()

    def put_bytes(self, key: str, data: bytes, *, content_type: str) -> None:
        self._client.put_object(Bucket=self._bucket, Key=key, Body=data, ContentType=content_type)

    def delete(self, key: str) -> None:
        self._client.delete_object(Bucket=self._bucket, Key=key)


def build_object_store(settings: PipelineSettings) -> LocalObjectStore | R2ObjectStore:
    """Select the storage adapter (SPEC §24), honouring ``R2_MODE``.

    * ``R2_MODE=local-fs`` → the filesystem adapter, rooted at
      ``<R2_LOCAL_DIR>/<R2_BUCKET>`` so it shares EXACTLY the layout of the devx
      ``infrastructure/storage/local_r2_adapter.py`` (same files the API writes
      and the integration tests read). This is why the worker and the tests see
      each other's objects locally. Dev values like a MinIO endpoint are present
      in env even in this mode, so mode — not credential presence — decides.
    * otherwise, the production R2 adapter when every R2 credential is present
      (never silently fall back if the operator intended production), else a
      local-fs fallback under ``LOCAL_STORAGE_DIR`` / the temp dir.
    """
    mode = os.environ.get("R2_MODE", "").strip().lower()
    endpoint = os.environ.get("R2_ENDPOINT", "").strip()
    access = os.environ.get("R2_ACCESS_KEY_ID", "").strip()
    secret = os.environ.get("R2_SECRET_ACCESS_KEY", "").strip()
    bucket = os.environ.get("R2_BUCKET", "").strip() or "songmoney-rhythm-dev"

    if mode == "local-fs":
        local_dir = os.environ.get("R2_LOCAL_DIR", "").strip()
        if local_dir:
            return LocalObjectStore(os.path.join(local_dir, bucket))
        root = settings.local_storage_dir or os.path.join(
            os.environ.get("TMPDIR", "/tmp"), "songmoney-rhythm-objects"
        )
        return LocalObjectStore(root)

    if mode != "local-fs" and endpoint and access and secret and bucket:
        return R2ObjectStore(
            endpoint=endpoint,
            access_key_id=access,
            secret_access_key=secret,
            bucket=bucket,
        )

    root = settings.local_storage_dir or os.path.join(
        os.environ.get("TMPDIR", "/tmp"), "songmoney-rhythm-objects"
    )
    return LocalObjectStore(root)


__all__ = ["LocalObjectStore", "R2ObjectStore", "build_object_store"]
