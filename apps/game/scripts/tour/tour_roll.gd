# TourRoll — the board "roll" math: a mulberry32-family PRNG + skill beat-tap
# steps + looping position (docs/design/world-tour-meta.md §3.3). Deterministic,
# pure, no tree — fully unit-testable.
#
# This drives the OFFLINE board and any client-side animation prediction. The
# LIVE board is always authoritative: the client places the token at the position
# the SERVER returns, so this never needs to be byte-identical to the server's JS
# — only a valid, deterministic 32-bit roller. All ops are kept inside 32 bits so
# GDScript's 64-bit ints never overflow.
class_name TourRoll
extends RefCounted

const MAX_ROLL_STEPS := 6
const U32 := 4294967296.0
const MASK := 0xFFFFFFFF

# 32-bit-safe unsigned multiply returning the low 32 bits (no int64 overflow):
# split each operand into 16-bit halves so no partial product exceeds 2^32.
static func _imul(a: int, b: int) -> int:
	a &= MASK
	b &= MASK
	var a_lo := a & 0xFFFF
	var a_hi := (a >> 16) & 0xFFFF
	var b_lo := b & 0xFFFF
	var b_hi := (b >> 16) & 0xFFFF
	var lo := a_lo * b_lo
	var mid := (a_lo * b_hi + a_hi * b_lo) & MASK
	return (lo + ((mid << 16) & MASK)) & MASK

# mulberry32 state is a 1-element array so next_() can advance it in place.
static func seed_state(seed: int) -> Array:
	return [seed & MASK]

static func next_(state: Array) -> float:
	var a := (int(state[0]) + 0x6D2B79F5) & MASK
	state[0] = a
	var t := _imul(a ^ ((a >> 15) & MASK), (1 | a) & MASK)
	t = ((t + _imul(t ^ ((t >> 7) & MASK), (61 | t) & MASK)) & MASK) ^ t
	t &= MASK
	return float((t ^ ((t >> 14) & MASK)) & MASK) / U32

# Steps to advance: base 1..4 (seeded by board seed ^ nonce), + up to 2 for
# on-beat tap accuracy, capped at MAX_ROLL_STEPS.
static func roll_steps(seed: int, nonce: int, tap_accuracy: float) -> int:
	var mixed := ((seed & MASK) ^ _imul(nonce, 0x9E3779B1)) & MASK
	var st := seed_state(mixed)
	var base := 1 + int(floor(next_(st) * 4.0)) # 1..4
	var acc := clampf(tap_accuracy, 0.0, 1.0)
	var bonus := 2 if acc >= 0.85 else (1 if acc >= 0.6 else 0)
	return mini(MAX_ROLL_STEPS, base + bonus)

# Advance along a looping board of `tile_count` tiles.
static func next_position(current: int, steps: int, tile_count: int) -> int:
	if tile_count <= 1:
		return 0
	return (current + steps) % tile_count
