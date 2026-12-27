# EventMiniGame — pure logic for the board's 3 musical event mini-games (one per
# event tile). Deterministic challenge generation (seeded), scoring, and reward
# math live here so the games are unit-testable headlessly; the scene
# (scenes/board/event_game.gd) only presents them + plays the tones.
#
# The three kinds (all musical, all distinct from Play Music):
#   1 ECHO        — melodic memory: repeat a growing sequence of note pads (Simon).
#   2 KEEP_THE_BEAT — tap on each pulse of a short groove; scored on timing.
#   3 PITCH_MATCH — ear-training: hear a target note, pick the matching pad.
class_name EventMiniGame
extends RefCounted

const KIND_ECHO := 1
const KIND_BEAT := 2
const KIND_PITCH := 3

const KIND_NAMES := {1: "Echo", 2: "Keep the Beat", 3: "Pitch Match"}
const KIND_BLURB := {
	1: "Repeat the melody",
	2: "Tap on every beat",
	3: "Match the note you hear",
}

# One octave of C-major (Hz) — the shared musical palette for every event.
const SCALE := [261.63, 293.66, 329.63, 349.23, 392.00, 440.00, 493.88, 523.25]
# Four pad colors (reused by Echo + Pitch Match pads).
const PAD_COLORS := ["#ff2d95", "#4cc9f0", "#ffd166", "#80ffd1"]

static func kind_name(kind: int) -> String:
	return String(KIND_NAMES.get(kind, "Event"))

static func kind_blurb(kind: int) -> String:
	return String(KIND_BLURB.get(kind, ""))

static func pad_frequency(pad: int) -> float:
	# Pads 0..3 map to C, E, G, C' (a bright major arpeggio).
	var arp := [0, 2, 4, 7]
	var idx: int = arp[clampi(pad, 0, 3)]
	return SCALE[idx]

# --- Kind 1: ECHO ----------------------------------------------------------
# A deterministic sequence of pad indices (0..pads-1) of the given length.
static func echo_sequence(seed: int, length: int, pads: int = 4) -> Array:
	var st := TourRoll.seed_state(seed & TourRoll.MASK)
	var seq: Array = []
	for i in range(maxi(0, length)):
		seq.append(int(TourRoll.next_(st) * pads) % pads)
	return seq

# Count how many leading inputs match the expected sequence (the round the player
# reached). Used both live (per tap) and for final scoring.
static func echo_correct_prefix(expected: Array, input: Array) -> int:
	var n := mini(expected.size(), input.size())
	var c := 0
	for i in range(n):
		if int(expected[i]) == int(input[i]):
			c += 1
		else:
			break
	return c

# Score 0..1 = fraction of the full sequence echoed back correctly.
static func echo_score(expected: Array, input: Array) -> float:
	if expected.is_empty():
		return 0.0
	return float(echo_correct_prefix(expected, input)) / float(expected.size())

# --- Kind 2: KEEP THE BEAT -------------------------------------------------
static func beat_times(count: int, interval_ms: float, offset_ms: float = 0.0) -> Array:
	var out: Array = []
	for i in range(maxi(0, count)):
		out.append(offset_ms + float(i) * interval_ms)
	return out

# Greedy nearest-match score: each beat earns max(0, 1 - err/window) from its
# closest unused tap (0 if none within the window). Returns mean over beats 0..1.
static func beat_score(beats: Array, taps: Array, window_ms: float) -> float:
	if beats.is_empty():
		return 0.0
	var used := {}
	var total := 0.0
	for bt in beats:
		var best := -1
		var best_err := window_ms + 1.0
		for i in range(taps.size()):
			if used.has(i):
				continue
			var err: float = abs(float(taps[i]) - float(bt))
			if err < best_err:
				best_err = err
				best = i
		if best >= 0 and best_err <= window_ms:
			used[best] = true
			total += maxf(0.0, 1.0 - best_err / window_ms)
	return total / float(beats.size())

# --- Kind 3: PITCH MATCH ---------------------------------------------------
# `n` rounds, each {choices:[3 scale-indices], answer:int index-into-choices}.
static func pitch_rounds(seed: int, n: int, choices: int = 3) -> Array:
	var st := TourRoll.seed_state(seed & TourRoll.MASK)
	var out: Array = []
	for r in range(maxi(0, n)):
		var picks: Array = []
		var guard := 0
		while picks.size() < choices and guard < 100:
			var idx := int(TourRoll.next_(st) * SCALE.size()) % SCALE.size()
			if not picks.has(idx):
				picks.append(idx)
			guard += 1
		var answer := int(TourRoll.next_(st) * picks.size()) % picks.size()
		out.append({"choices": picks, "answer": answer})
	return out

static func pitch_score(rounds: Array, answers: Array) -> float:
	if rounds.is_empty():
		return 0.0
	var correct := 0
	var n := mini(rounds.size(), answers.size())
	for i in range(n):
		if int(answers[i]) == int((rounds[i] as Dictionary)["answer"]):
			correct += 1
	return float(correct) / float(rounds.size())

# --- Reward ----------------------------------------------------------------
const BASE_COINS := {1: 140, 2: 110, 3: 150}

# Score 0..1 → {coins, dice, score}. Dice are the premium payout (good play only).
static func reward(kind: int, score: float) -> Dictionary:
	var s := clampf(score, 0.0, 1.0)
	var coins := int(round(float(BASE_COINS.get(kind, 120)) * s))
	var dice := 0
	if s >= 0.85:
		dice = 2
	elif s >= 0.5:
		dice = 1
	return {"coins": coins, "dice": dice, "score": s}
