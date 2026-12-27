"""Spec planner — turn (genre, count) into diverse, de-duplicated TrackSpecs.

Randomizes instrumentation/BPM/key/tonality/mood/energy/arrangement/duration/seed
within genre-appropriate ranges (spec Phase 2). Deduplicates on the creative-intent
fingerprint so we don't enqueue near-identical jobs.
"""

from __future__ import annotations

import uuid

import numpy as np

from ..config import duration_bounds, generation, genres
from .prompts import build_prompt, make_title
from .spec import TrackSpec


def _pick(rng, pool: list) -> str:
    return str(pool[int(rng.integers(0, len(pool)))])


def plan_specs(genre: str, count: int, *, seed: int = 0) -> list[TrackSpec]:
    cfg = genres()
    if genre not in cfg:
        raise ValueError(f"unknown genre: {genre!r}")
    g = cfg[genre]
    pools = generation()["pools"]
    dmin, dmax = duration_bounds()
    bpm_lo, bpm_hi = int(g["bpm"][0]), int(g["bpm"][1])
    subs = list(g["subgenres"])
    group = str(g.get("group", ""))

    # A genre+seed-scoped RNG keeps planning reproducible across restarts.
    rng = np.random.default_rng((abs(hash(genre)) ^ (seed & 0xFFFFFFFF)) & 0xFFFFFFFF)

    specs: list[TrackSpec] = []
    seen: set[str] = set()
    attempts = 0
    max_attempts = count * 40 + 100
    while len(specs) < count and attempts < max_attempts:
        attempts += 1
        tonality = _pick(rng, pools["tonality"])
        key_root = _pick(rng, pools["key"])
        key = f"{key_root} {tonality}"
        attributes = {
            "tonality": tonality,
            "mood": _pick(rng, pools["mood"]),
            "energy": _pick(rng, pools["energy"]),
            "drum_pattern": _pick(rng, pools["drum_pattern"]),
            "bass": _pick(rng, pools["bass"]),
            "melody": _pick(rng, pools["melody"]),
            "arrangement": _pick(rng, pools["arrangement"]),
            "texture": _pick(rng, pools["texture"]),
        }
        target_bpm = int(rng.integers(bpm_lo, bpm_hi + 1))
        duration_s = int(rng.integers(dmin, dmax + 1))
        subgenre = _pick(rng, subs)
        track_seed = int(rng.integers(1, 2_000_000_000))
        prompt = build_prompt(genre, subgenre, key, target_bpm, duration_s, attributes)
        spec = TrackSpec(
            track_id=str(uuid.uuid4()),
            title=make_title(rng, genre, attributes),
            genre=genre,
            subgenre=subgenre,
            group=group,
            prompt=prompt,
            seed=track_seed,
            target_bpm=target_bpm,
            musical_key=key,
            duration_s=duration_s,
            attributes=attributes,
        )
        dk = spec.dedupe_key()
        if dk in seen:
            continue
        seen.add(dk)
        specs.append(spec)
    return specs


def plan_all(*, per_genre: int | None = None, seed: int = 0) -> dict[str, list[TrackSpec]]:
    """Plan the full catalog: each genre's target (or a capped `per_genre`)."""
    out: dict[str, list[TrackSpec]] = {}
    for genre, g in genres().items():
        n = per_genre if per_genre is not None else int(g["target"])
        out[genre] = plan_specs(genre, n, seed=seed)
    return out
