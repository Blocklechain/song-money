"""ACE-Step 1.5 generation backend — the real model, via its local REST server.

VERIFIED from the official repo (github.com/ACE-Step/ACE-Step-1.5) before writing:
  * Install: clone the repo + `uv sync` (NO PyPI package). The Apple-Silicon path
    is the MLX backend, launched with `./start_api_server_macos.sh` (sets
    ACESTEP_LM_BACKEND=mlx) — a REST server on 127.0.0.1:8001.
  * Default model (what we use): `acestep-v15-turbo` (2B DiT) + VAE +
    Qwen3-Embedding-0.6B text encoder + a 5Hz LM. Requirements: VRAM ≥4GB
    (DiT-only) / ≥6GB (LM+DiT), ~10GB disk — a comfortable fit for a 16GB M2
    (the XL/4B checkpoints need ≥16–20GB and are NOT used here).
  * License: weights MIT (text-encoder Qwen3 Apache-2.0); commercial use of the
    model + generated audio permitted, conditioned on originality + AI disclosure +
    no named-artist imitation (the factory's prompts enforce the last).

Rather than import ACE-Step cross-venv, this talks to its REST server over
localhost: POST /release_task → poll /query_result → GET /v1/audio. That matches
the "load the model once (the server), generate one track at a time" model and
keeps the factory in its own environment. Start the server first:

    cd <repo> && ACESTEP_CHECKPOINTS_DIR=<ExtremePro checkpoints> ./start_api_server_macos.sh

Then set FACTORY_BACKEND=acestep (or backend: acestep in generation.yaml).
"""

from __future__ import annotations

import json
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

from ..config import generation
from ..generation.spec import TrackSpec
from .base import MusicBackend


class AceStepBackend(MusicBackend):
    name = "ace-step-1.5"

    def __init__(self) -> None:
        cfg = generation().get("acestep", {})
        self.base_url = str(cfg.get("base_url", "http://127.0.0.1:8001")).rstrip("/")
        self.model = str(cfg.get("checkpoint", "acestep-v15-turbo"))
        self.thinking = bool(cfg.get("thinking", True))   # use 5Hz LM for quality
        self.api_key = str(cfg.get("api_key", "") or "")
        self.timeout_s = float(cfg.get("timeout_s", 900))
        self.poll_s = float(cfg.get("poll_s", 3.0))
        self.version = self.model

    # -- HTTP helpers -------------------------------------------------------
    def _post(self, path: str, body: dict) -> dict:
        if self.api_key:
            body = {**body, "ai_token": self.api_key}
        data = json.dumps(body).encode("utf-8")
        req = urllib.request.Request(
            f"{self.base_url}{path}", data=data,
            headers={"Content-Type": "application/json"}, method="POST",
        )
        with urllib.request.urlopen(req, timeout=60) as resp:
            return json.loads(resp.read().decode("utf-8"))

    def _get_bytes(self, path: str) -> bytes:
        with urllib.request.urlopen(f"{self.base_url}{path}", timeout=120) as resp:
            return resp.read()

    # -- lifecycle ----------------------------------------------------------
    def load(self) -> None:
        """Verify the REST server is reachable + the model is available. The model
        itself is loaded by the server process (started separately)."""
        try:
            with urllib.request.urlopen(f"{self.base_url}/v1/models", timeout=10) as resp:
                _ = resp.read()
        except (urllib.error.URLError, OSError) as exc:
            raise RuntimeError(
                "ACE-Step REST server not reachable at "
                f"{self.base_url}. Start it first on this Mac:\n"
                "  cd <ACE-Step-1.5 repo> && "
                "ACESTEP_CHECKPOINTS_DIR=<ExtremePro checkpoints> ./start_api_server_macos.sh\n"
                f"(underlying error: {exc})"
            ) from exc

    def unload(self) -> None:
        return  # server lifecycle is external

    # -- generation ---------------------------------------------------------
    def generate(self, spec: TrackSpec, out_path: Path) -> Path:
        # Instrumental = empty lyrics (no vocals/spoken word). bpm/key/duration go
        # in both top-level + metas for naming-convention safety.
        body = {
            "prompt": spec.prompt,
            "lyrics": "",
            "thinking": self.thinking,
            "audio_format": "wav",
            "duration": spec.duration_s,
            "audio_duration": spec.duration_s,
            "model": self.model,
            "metas": {
                "bpm": spec.target_bpm,
                "duration": spec.duration_s,
                "keyscale": spec.musical_key,
            },
        }
        released = self._post("/release_task", body)
        task_id = _extract_task_id(released)
        if not task_id:
            raise RuntimeError(f"ACE-Step /release_task gave no task_id: {released}")

        file_url = self._poll(task_id)
        audio = self._get_bytes(file_url)
        if not audio:
            raise RuntimeError(f"ACE-Step returned empty audio for task {task_id}")
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_bytes(audio)
        return out_path

    def _poll(self, task_id: str) -> str:
        deadline = time.monotonic() + self.timeout_s
        while time.monotonic() < deadline:
            res = self._post("/query_result", {"task_ids": [task_id]})
            status, file_url, err = _parse_query_result(res, task_id)
            if status == 1 and file_url:
                return file_url
            if status == 2:
                raise RuntimeError(f"ACE-Step task {task_id} failed: {err}")
            time.sleep(self.poll_s)
        raise RuntimeError(f"ACE-Step task {task_id} timed out after {self.timeout_s}s")


def _extract_task_id(payload: dict) -> str:
    data = payload.get("data", payload)
    if isinstance(data, dict):
        return str(data.get("task_id") or data.get("taskId") or "")
    return ""


def _parse_query_result(payload: dict, task_id: str) -> tuple[int, str, str]:
    """Return (status, file_url, error). status: 0 pending, 1 ok, 2 failed."""
    data = payload.get("data", payload)
    entries = data.get("results") if isinstance(data, dict) else None
    if entries is None and isinstance(data, list):
        entries = data
    if not entries:
        return 0, "", ""
    entry = entries[0]
    status = int(entry.get("status", 0))
    file_url = ""
    raw = entry.get("result")
    if raw:
        try:
            items = json.loads(raw) if isinstance(raw, str) else raw
            if items:
                file_url = str(items[0].get("file", ""))
        except (ValueError, TypeError, AttributeError):
            file_url = ""
    return status, file_url, str(entry.get("error", ""))
