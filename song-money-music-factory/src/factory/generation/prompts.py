"""Structured prompt + title construction (spec Phase 2).

Prompts are assembled from the spec's musical attributes and the hard rule set in
``generation.yaml`` — diversity comes from structure, not just the seed. No prompt
ever names an artist or an existing song.
"""

from __future__ import annotations

from ..config import generation

_TITLE_WORDS_A = ["Neon", "Midnight", "Velvet", "Crystal", "Golden", "Electric",
                  "Silent", "Scarlet", "Cosmic", "Hollow", "Lunar", "Emerald",
                  "Crimson", "Azure", "Iron", "Paper", "Glass", "Static"]
_TITLE_WORDS_B = ["Pulse", "Horizon", "Circuit", "Mirage", "Cascade", "Drift",
                  "Engine", "Echoes", "Signal", "Current", "Ember", "Vertigo",
                  "Lattice", "Marrow", "Fathom", "Orbit", "Tidal", "Vapor"]


def make_title(rng, genre: str, attributes: dict[str, str]) -> str:
    a = _TITLE_WORDS_A[int(rng.integers(0, len(_TITLE_WORDS_A)))]
    b = _TITLE_WORDS_B[int(rng.integers(0, len(_TITLE_WORDS_B)))]
    return f"{a} {b}"


def build_prompt(genre: str, subgenre: str, key: str, target_bpm: int,
                 duration_s: int, attributes: dict[str, str]) -> str:
    rules = generation().get("rules", [])
    parts = [
        f"An original instrumental {subgenre} ({genre}) track",
        f"around {target_bpm} BPM in {key}",
        f"mood: {attributes.get('mood', 'energetic')}",
        f"energy: {attributes.get('energy', 'medium')}",
        f"drums: {attributes.get('drum_pattern', 'driving')}",
        f"bass: {attributes.get('bass', 'punchy bass')}",
        f"melody: {attributes.get('melody', 'catchy lead hook')}",
        f"arrangement: {attributes.get('arrangement', 'loop-and-evolve')}",
        f"production: {attributes.get('texture', 'clean and tight')}",
        f"about {duration_s} seconds long",
    ]
    prompt = ", ".join(parts) + ". " + " ".join(rules)
    return prompt
