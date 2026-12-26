"""Shared fixtures for the pipeline tests (SPEC §23).

Provides a synthesized audio fixture (a metronome-over-drone WAV — an
appropriately-licensed synthetic fixture per SPEC §23) and a fully-seeded
in-memory scenario (song + master asset + rights attestation + upload tokens +
a claimable job) so each test drives the real pipeline against the dev adapters.
"""

from __future__ import annotations

import io
import sys
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path

import numpy as np
import pytest
import soundfile as sf

# Make the chart_worker package importable regardless of the pytest rootdir.
_CHART_WORKER_ROOT = Path(__file__).resolve().parents[3]
if str(_CHART_WORKER_ROOT) not in sys.path:
    sys.path.insert(0, str(_CHART_WORKER_ROOT))

from chart_worker.pipeline import devkit  # noqa: E402
from chart_worker.pipeline.models import AssetKind, AssetRow, AttestationRow, SongRow  # noqa: E402
from chart_worker.pipeline.settings import PipelineSettings  # noqa: E402
from chart_worker.schema import ProcessingJob, ProcessingState  # noqa: E402

SONG_ID = "11111111-1111-4111-8111-111111111111"
ARTIST_ID = "22222222-2222-4222-8222-222222222222"
USER_ID = "33333333-3333-4333-8333-333333333333"
JOB_ID = "44444444-4444-4444-8444-444444444444"


def synth_wav(*, seconds: float = 16.0, bpm: float = 120.0, sr: int = 44100, lead: float = 0.4) -> bytes:
    """A deterministic metronome-over-drone WAV with clear beats + offbeats."""
    n = int(seconds * sr)
    t = np.arange(n) / sr
    drone = 0.05 * np.sin(2 * np.pi * 110 * t)
    env = np.zeros(n)
    beat = 60.0 / bpm
    click_len = int(0.04 * sr)
    k = 0
    while lead + k * beat < seconds:
        on = int((lead + k * beat) * sr)
        if on + click_len <= n:
            env[on : on + click_len] += np.hanning(click_len)
        off = int((lead + k * beat + beat / 2) * sr)
        if off + click_len <= n:
            env[off : off + click_len] += 0.6 * np.hanning(click_len)
        k += 1
    y = drone + env * np.sin(2 * np.pi * 1200 * t) * 0.6
    y[: int(lead * sr)] = 0.0
    peak = max(1e-9, float(np.max(np.abs(y))))
    y = (y / (peak * 1.05)).astype(np.float32)
    buf = io.BytesIO()
    sf.write(buf, y, sr, format="WAV")
    return buf.getvalue()


def silent_wav(*, seconds: float = 4.0, sr: int = 44100) -> bytes:
    buf = io.BytesIO()
    sf.write(buf, np.zeros(int(seconds * sr), dtype=np.float32), sr, format="WAV")
    return buf.getvalue()


@dataclass
class Scenario:
    harness: devkit.DevHarness
    job: ProcessingJob
    master: bytes
    song_id: str = SONG_ID
    artist_id: str = ARTIST_ID
    user_id: str = USER_ID


@pytest.fixture
def make_audio():
    return synth_wav


@pytest.fixture
def make_silent():
    return silent_wav


@pytest.fixture
def scenario_factory():
    """Build a seeded in-memory scenario. Call with overrides for variants."""

    def _build(
        *,
        master: bytes | None = None,
        free_tokens: int = 10,
        purchased_tokens: int = 0,
        content_type: str = "audio/wav",
        state: ProcessingState = ProcessingState.UPLOAD_COMPLETED,
        settings: PipelineSettings | None = None,
        max_attempts: int = 3,
        open_copyright: bool = False,
        attestation: bool = True,
    ) -> Scenario:
        master = synth_wav() if master is None else master
        harness = devkit.build_dev_harness(settings)
        repo = harness.repo
        harness.objects.put_bytes("masters/m.wav", master, content_type=content_type)
        repo.songs[SONG_ID] = SongRow(
            song_id=SONG_ID, artist_id=ARTIST_ID, title="Fixture Track", status="processing"
        )
        repo.artist_users[ARTIST_ID] = USER_ID
        repo.assets.append(
            AssetRow(
                asset_id="master-1", song_id=SONG_ID, artist_id=ARTIST_ID, kind=AssetKind.MASTER,
                storage_key="masters/m.wav", content_type=content_type, size_bytes=len(master),
                uploaded=True,
            )
        )
        if attestation:
            repo.attestations[SONG_ID] = AttestationRow(
                song_id=SONG_ID, artist_id=ARTIST_ID, owns_rights=True,
                authorized_to_publish=True, accepts_terms=True, terms_version="1.0",
            )
        if open_copyright:
            repo.open_copyright.add(SONG_ID)
        repo.grant_upload_tokens(USER_ID, free=free_tokens, purchased=purchased_tokens)

        now = datetime.now(timezone.utc).isoformat()
        job = ProcessingJob(
            job_id=JOB_ID, song_id=SONG_ID, state=state, attempts=0, max_attempts=max_attempts,
            created_at=now, updated_at=now, history=[],
        )
        harness.store.add(job)
        return Scenario(harness=harness, job=job, master=master)

    return _build


@pytest.fixture
def scenario(scenario_factory):
    return scenario_factory()
