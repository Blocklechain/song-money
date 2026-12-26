"""Storage access for the tests — reads assets the pipeline stored.

Supports both local-dev R2 backends (SPEC §24), selected by ``R2_MODE``:
  * ``local-fs`` -> the filesystem adapter (infrastructure/storage/local_r2_adapter.py)
  * ``minio``    -> MinIO / real R2 over the S3 API (requires boto3)

The acceptance test uses this to assert that derived assets (transcoded audio,
preview, charts) the worker wrote actually exist in the configured store.
"""

from __future__ import annotations

import importlib.util
import os
from pathlib import Path
from typing import Protocol


class StorageClient(Protocol):
    mode: str

    def object_exists(self, key: str) -> bool: ...
    def list_objects(self, prefix: str = "") -> list[str]: ...
    def get_object(self, key: str) -> bytes: ...
    def put_object(self, key: str, data: bytes, *, content_type: str = ...) -> None: ...
    def ensure_bucket(self) -> None: ...


def _repo_root() -> Path:
    return Path(os.environ.get("REPO_ROOT", Path(__file__).resolve().parents[2]))


class _LocalFsClient:
    mode = "local-fs"

    def __init__(self) -> None:
        import sys

        adapter_path = _repo_root() / "infrastructure" / "storage" / "local_r2_adapter.py"
        spec = importlib.util.spec_from_file_location("local_r2_adapter", adapter_path)
        assert spec and spec.loader, f"cannot load adapter at {adapter_path}"
        mod = importlib.util.module_from_spec(spec)
        # Register before exec so the module's @dataclass can resolve its own
        # namespace via sys.modules[cls.__module__].
        sys.modules[spec.name] = mod
        spec.loader.exec_module(mod)
        self._store = mod.LocalR2.from_env()

    def object_exists(self, key: str) -> bool:
        return self._store.object_exists(key)

    def list_objects(self, prefix: str = "") -> list[str]:
        return self._store.list_objects(prefix)

    def get_object(self, key: str) -> bytes:
        return self._store.get_object(key)

    def put_object(self, key: str, data: bytes, *, content_type: str = "application/octet-stream") -> None:
        self._store.put_object(key, data, content_type=content_type)

    def ensure_bucket(self) -> None:
        self._store.ensure_bucket()


class _S3Client:
    mode = "minio"

    def __init__(self) -> None:
        import boto3  # only needed in minio mode

        self._bucket = os.environ.get("R2_BUCKET", "songmoney-rhythm-dev")
        self._s3 = boto3.client(
            "s3",
            endpoint_url=os.environ["R2_ENDPOINT"],
            aws_access_key_id=os.environ["R2_ACCESS_KEY_ID"],
            aws_secret_access_key=os.environ["R2_SECRET_ACCESS_KEY"],
            region_name="auto",
        )

    def ensure_bucket(self) -> None:
        import botocore

        try:
            self._s3.head_bucket(Bucket=self._bucket)
        except botocore.exceptions.ClientError:
            self._s3.create_bucket(Bucket=self._bucket)

    def object_exists(self, key: str) -> bool:
        import botocore

        try:
            self._s3.head_object(Bucket=self._bucket, Key=key)
            return True
        except botocore.exceptions.ClientError:
            return False

    def list_objects(self, prefix: str = "") -> list[str]:
        out: list[str] = []
        token = None
        while True:
            kwargs = {"Bucket": self._bucket, "Prefix": prefix}
            if token:
                kwargs["ContinuationToken"] = token
            resp = self._s3.list_objects_v2(**kwargs)
            out += [o["Key"] for o in resp.get("Contents", [])]
            if not resp.get("IsTruncated"):
                break
            token = resp.get("NextContinuationToken")
        return out

    def get_object(self, key: str) -> bytes:
        return self._s3.get_object(Bucket=self._bucket, Key=key)["Body"].read()

    def put_object(self, key: str, data: bytes, *, content_type: str = "application/octet-stream") -> None:
        self._s3.put_object(Bucket=self._bucket, Key=key, Body=data, ContentType=content_type)


def get_storage_client() -> StorageClient:
    mode = os.environ.get("R2_MODE", "local-fs").strip()
    if mode == "minio":
        return _S3Client()
    return _LocalFsClient()
