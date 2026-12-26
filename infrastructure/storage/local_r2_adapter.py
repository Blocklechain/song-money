#!/usr/bin/env python3
"""Filesystem-backed object store — LOCAL DEV ADAPTER for Cloudflare R2.

============================================================================
THIS IS A CLEARLY-LABELLED DEVELOPMENT ADAPTER (SPEC §24), NOT PRODUCTION CODE.
============================================================================
In every real environment the API and chart-worker store objects in Cloudflare
R2 over the S3 API. When Docker (and therefore the MinIO S3 stand-in) is not
available on a developer's machine, this module provides a drop-in local object
store so the setup scripts and the integration tests can still round-trip
assets. It stores each object as a plain file under ``R2_LOCAL_DIR`` with a
``.meta.json`` sidecar for the content-type and size.

It deliberately does NOT emulate S3 over HTTP, presigned URLs, or multipart
uploads — those are exercised against MinIO/real R2. It only provides the
put/get/head/list primitives the local tooling needs, and every instance logs
``adapter=local-fs`` so it can never be mistaken for the real thing.

Usage (library)::

    from local_r2_adapter import LocalR2
    store = LocalR2.from_env()                 # reads R2_LOCAL_DIR / R2_BUCKET
    store.put_object("masters/x.wav", data, content_type="audio/wav")
    assert store.object_exists("masters/x.wav")

Usage (CLI, for shell scripts)::

    python3 local_r2_adapter.py ensure-bucket
    python3 local_r2_adapter.py put <key> <file> [content-type]
    python3 local_r2_adapter.py get <key> <out-file>
    python3 local_r2_adapter.py stat <key>
    python3 local_r2_adapter.py ls [prefix]
"""

from __future__ import annotations

import json
import os
import sys
from dataclasses import dataclass
from pathlib import Path


@dataclass(frozen=True)
class ObjectHead:
    key: str
    size_bytes: int
    content_type: str


class LocalR2:
    """A filesystem object store rooted at ``<root>/<bucket>``."""

    def __init__(self, root: str | Path, bucket: str) -> None:
        self.root = Path(root).resolve()
        self.bucket = bucket
        self.base = self.root / bucket
        # Loud, unmissable labelling (stderr so it never pollutes CLI stdout).
        print(
            f"[local_r2_adapter] adapter=local-fs (DEV ONLY) base={self.base}",
            file=sys.stderr,
        )

    @classmethod
    def from_env(cls) -> "LocalR2":
        root = os.environ.get("R2_LOCAL_DIR", ".localdev/r2")
        bucket = os.environ.get("R2_BUCKET", "songmoney-rhythm-dev")
        return cls(root, bucket)

    # --- key / path mapping (no traversal outside the bucket) ----------------
    def _path_for(self, key: str) -> Path:
        key = key.lstrip("/")
        if not key:
            raise ValueError("empty object key")
        p = (self.base / key).resolve()
        if self.base not in p.parents and p != self.base:
            raise ValueError(f"key escapes bucket root: {key!r}")
        return p

    def _meta_for(self, key: str) -> Path:
        p = self._path_for(key)
        return p.with_name(p.name + ".meta.json")

    # --- primitives ----------------------------------------------------------
    def ensure_bucket(self) -> None:
        self.base.mkdir(parents=True, exist_ok=True)

    def put_object(
        self, key: str, data: bytes, *, content_type: str = "application/octet-stream"
    ) -> ObjectHead:
        p = self._path_for(key)
        p.parent.mkdir(parents=True, exist_ok=True)
        tmp = p.with_name(p.name + ".tmp")
        tmp.write_bytes(data)
        tmp.replace(p)  # atomic within the same filesystem
        head = ObjectHead(key=key, size_bytes=len(data), content_type=content_type)
        self._meta_for(key).write_text(
            json.dumps(
                {"key": key, "size_bytes": head.size_bytes, "content_type": content_type}
            )
        )
        return head

    def put_file(self, key: str, file_path: str | Path, *, content_type: str) -> ObjectHead:
        return self.put_object(key, Path(file_path).read_bytes(), content_type=content_type)

    def get_object(self, key: str) -> bytes:
        return self._path_for(key).read_bytes()

    def object_exists(self, key: str) -> bool:
        return self._path_for(key).is_file()

    def head_object(self, key: str) -> ObjectHead | None:
        p = self._path_for(key)
        if not p.is_file():
            return None
        meta_path = self._meta_for(key)
        content_type = "application/octet-stream"
        if meta_path.is_file():
            try:
                content_type = json.loads(meta_path.read_text()).get(
                    "content_type", content_type
                )
            except (ValueError, OSError):
                pass
        return ObjectHead(key=key, size_bytes=p.stat().st_size, content_type=content_type)

    def list_objects(self, prefix: str = "") -> list[str]:
        if not self.base.exists():
            return []
        out: list[str] = []
        for f in sorted(self.base.rglob("*")):
            if not f.is_file() or f.name.endswith(".meta.json") or f.name.endswith(".tmp"):
                continue
            rel = f.relative_to(self.base).as_posix()
            if rel.startswith(prefix):
                out.append(rel)
        return out


def _main(argv: list[str]) -> int:
    store = LocalR2.from_env()
    if not argv:
        print(__doc__)
        return 2
    cmd, rest = argv[0], argv[1:]
    if cmd == "ensure-bucket":
        store.ensure_bucket()
        print(str(store.base))
        return 0
    if cmd == "put":
        key, file_path = rest[0], rest[1]
        content_type = rest[2] if len(rest) > 2 else "application/octet-stream"
        head = store.put_file(key, file_path, content_type=content_type)
        print(f"{head.key} {head.size_bytes} {head.content_type}")
        return 0
    if cmd == "get":
        key, out_file = rest[0], rest[1]
        Path(out_file).write_bytes(store.get_object(key))
        print(out_file)
        return 0
    if cmd == "stat":
        head = store.head_object(rest[0])
        if head is None:
            print("NOT FOUND", file=sys.stderr)
            return 1
        print(f"{head.key} {head.size_bytes} {head.content_type}")
        return 0
    if cmd == "ls":
        prefix = rest[0] if rest else ""
        for k in store.list_objects(prefix):
            print(k)
        return 0
    print(f"unknown command: {cmd}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(_main(sys.argv[1:]))
