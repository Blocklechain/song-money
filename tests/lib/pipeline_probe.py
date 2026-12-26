"""Capability probes — what parts of the pipeline are implemented *right now*.

Phase 1 is built by several agents in parallel (SPEC §22). The devx end-to-end
test is written against the real pipeline, but must SKIP (never fake a pass,
SPEC §24) when a component it drives has not landed yet. These probes let the
test report precisely which real component is missing.
"""

from __future__ import annotations

import os
from pathlib import Path


def _repo_root() -> Path:
    return Path(os.environ.get("REPO_ROOT", Path(__file__).resolve().parents[2]))


def worker_pipeline_status() -> tuple[bool, str]:
    """(implemented, reason).

    The foundation ships the queue interface + CLI as explicit stubs
    (NotImplementedError / a "run loop not implemented" SystemExit). We detect
    that sentinel in source so the probe needs no heavy worker venv.
    """
    root = _repo_root() / "services" / "chart-worker" / "chart_worker"
    cli = root / "cli.py"
    jobs = root / "jobs.py"
    if not cli.exists() or not jobs.exists():
        return False, "chart-worker source not found"

    cli_src = cli.read_text(encoding="utf-8")
    if "run loop not implemented" in cli_src:
        return False, (
            "chart-worker run loop is the Phase-1 foundation stub "
            "(cli.py raises 'run loop not implemented') — the audio-processing "
            "agent implements the claim->process->transition loop + pipeline steps"
        )

    jobs_src = jobs.read_text(encoding="utf-8")
    # claim_next still raising NotImplementedError => queue mechanics unimplemented.
    if "def claim_next" in jobs_src:
        after = jobs_src.split("def claim_next", 1)[1]
        head = after[: after.find("def ", 1)] if "def " in after[1:] else after
        if "NotImplementedError" in head:
            return False, (
                "PostgresJobStore.claim_next is still NotImplementedError "
                "(queue mechanics not implemented by the audio-processing agent)"
            )

    return True, "worker pipeline appears implemented"


def api_modules_present() -> tuple[bool, list[str]]:
    """(any_modules, module_names) under services/api/src/modules/."""
    modules_dir = _repo_root() / "services" / "api" / "src" / "modules"
    names: list[str] = []
    if modules_dir.is_dir():
        for child in sorted(modules_dir.iterdir()):
            if child.is_dir() and (
                (child / "routes.ts").exists() or (child / "routes.js").exists()
            ):
                names.append(child.name)
    return (len(names) > 0, names)
