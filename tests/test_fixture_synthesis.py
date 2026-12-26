"""Audio fixture synthesis tests (SPEC §23 test fixtures).

Proves the ffmpeg-synthesized fixture the acceptance test feeds the pipeline is
(a) a valid audio file of the expected shape and (b) byte-deterministic, so the
chart-determinism assertion downstream is meaningful. Runs today — depends only
on ffmpeg/ffprobe.
"""

from __future__ import annotations

import json
import shutil
import subprocess

import pytest

from fixtures.generate_fixture import SAMPLE_RATE, generate

pytestmark = pytest.mark.skipif(
    not shutil.which("ffmpeg") or not shutil.which("ffprobe"),
    reason="ffmpeg/ffprobe not on PATH",
)


def _probe(path: str) -> dict:
    out = subprocess.run(
        [
            "ffprobe", "-v", "error",
            "-show_entries", "format=duration",
            "-show_entries", "stream=sample_rate,channels,codec_name",
            "-of", "json", path,
        ],
        capture_output=True, text=True, check=True,
    ).stdout
    return json.loads(out)


def test_fixture_has_expected_audio_shape(tmp_path):
    out = tmp_path / "tone_click.wav"
    meta = generate(out, duration_s=6.0, bpm=120)

    assert out.is_file() and meta["size_bytes"] > 0
    assert meta["original"] is True
    assert meta["sample_rate"] == SAMPLE_RATE

    info = _probe(str(out))
    assert abs(float(info["format"]["duration"]) - 6.0) < 0.05
    stream = info["streams"][0]
    assert int(stream["sample_rate"]) == SAMPLE_RATE
    assert int(stream["channels"]) == 1
    assert stream["codec_name"] == "pcm_s16le"


def test_fixture_sidecar_metadata_written(tmp_path):
    out = tmp_path / "tone_click.wav"
    meta = generate(out, duration_s=4.0, bpm=140)
    sidecar = out.with_suffix(out.suffix + ".meta.json")
    assert sidecar.is_file()
    loaded = json.loads(sidecar.read_text())
    assert loaded["sha256"] == meta["sha256"]
    assert loaded["bpm"] == 140


def test_fixture_is_byte_deterministic(tmp_path):
    a = tmp_path / "a.wav"
    b = tmp_path / "b.wav"
    meta_a = generate(a, duration_s=6.0, bpm=120)
    meta_b = generate(b, duration_s=6.0, bpm=120)
    # Same ffmpeg + same args => identical bytes (determinism SPEC §6).
    assert a.read_bytes() == b.read_bytes()
    assert meta_a["sha256"] == meta_b["sha256"]


def test_different_params_differ(tmp_path):
    a = tmp_path / "a.wav"
    b = tmp_path / "b.wav"
    generate(a, duration_s=6.0, bpm=120)
    generate(b, duration_s=6.0, bpm=90)
    assert a.read_bytes() != b.read_bytes()
