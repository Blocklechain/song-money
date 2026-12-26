# VisualizerMode — Godot mirror of the ten visualizer modes (SPEC §7, Phase 5),
# mirroring `packages/contracts/src/visualizer.ts` VisualizerMode (string enum,
# catalog order). The modes are identified by their on-wire string, so a per-song
# VisualizerConfig deserializes straight into this (no remapping).
#
# This is the KEY the VisualizerRegistry factory is keyed by: every one of the
# ten modes is created with `VisualizerRegistry.create(mode)`. `bars` is the
# default (SPEC §7).
class_name VisualizerMode
extends RefCounted

const BARS := "bars"            # 1 (default)
const WAVEFORM := "waveform"    # 2
const RADIAL := "radial"        # 3
const PARTICLES := "particles"  # 4
const TUNNEL := "tunnel"        # 5
const STARFIELD := "starfield"  # 6
const LIQUID := "liquid"        # 7
const PULSEGRID := "pulsegrid"  # 8
const TERRAIN := "terrain"      # 9
const NEBULA := "nebula"        # 10

# All ten modes in catalog order (index 0 == the default `bars`).
const ALL := [
	BARS, WAVEFORM, RADIAL, PARTICLES, TUNNEL,
	STARFIELD, LIQUID, PULSEGRID, TERRAIN, NEBULA,
]

const DEFAULT := BARS

# True when `mode` is one of the ten canonical modes.
static func is_valid(mode: String) -> bool:
	return ALL.has(mode)

# `mode` if valid, else the default (`bars`) — so an unknown/empty artist choice
# degrades to the brand default rather than failing (SPEC §7 "Default = Bars").
static func normalize(mode: String) -> String:
	return mode if is_valid(mode) else DEFAULT
