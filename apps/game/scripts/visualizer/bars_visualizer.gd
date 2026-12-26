# BarsVisualizer — mode 1 "bars" (SPEC §7, the DEFAULT) and the REFERENCE
# implementation of the shared Visualizer framework (Phase 5). Every other mode
# is built the same way: extend `Visualizer`, set `MODE`, and draw from the
# shared `current_frame()` + `palette()` in `_draw()`.
#
# A frequency-bar field rising from the bottom of the screen, driven entirely by
# the SHARED VisualizerFrame (bass/mid/treble energy + beat pulse) — it no longer
# samples audio itself in the host-driven path; the host computes the one shared
# frame and pushes it. (The .tscn sets `autonomous = true` so a direct mount, as
# the Phase-2 gameplay scene still uses, self-drives via the base's own frame
# source and looks identical.)
#
# All SPEC §7 constraints (behind gameplay, input ignored, readability dim,
# reduced-effects / no-flash / intensity) are enforced by the base — this file
# only decides how the bars look.
extends Visualizer

const MODE := VisualizerMode.BARS

@export var band_count_full: int = 48
@export var band_count_reduced: int = 16
# Fraction of the screen height the tallest bar may reach.
@export var max_height_fraction: float = 0.42
# Base fill alpha (the base node's modulate already applies the gameplay_dim
# readability ceiling on top of this, SPEC §7).
@export var base_alpha: float = 0.72

var _band_count: int = 48

func _on_configured() -> void:
	# Band density scales with the reduced-effects / low-power settings (SPEC §7).
	_band_count = band_count_reduced if is_reduced() else band_count_full
	queue_redraw()

func _draw() -> void:
	var w := size.x
	var h := size.y
	if w <= 0.0 or h <= 0.0 or _band_count <= 0:
		return
	var f := current_frame()
	var pal := palette()
	var scale := intensity_scale()
	var max_h := h * max_height_fraction
	var slot := w / float(_band_count)
	var gap := slot * (0.22 if not is_reduced() else 0.3)
	var bar_w := maxf(1.0, slot - gap)
	# Beat kick is a motion effect: suppressed when motion is reduced (SPEC §3).
	var pulse := 1.0
	if not is_motion_reduced():
		pulse += f.beat * 0.12 * scale

	for i in _band_count:
		var p := float(i) / float(maxi(1, _band_count - 1))
		var level := clampf(_band_level(p, f) * scale * pulse, 0.0, 1.0)
		var bar_h := level * max_h
		if bar_h < 1.0:
			continue
		var x := i * slot + gap * 0.5
		var y := h - bar_h
		# Hue sweeps primary → secondary across the field; the accent tips the
		# loudest bars so peaks pop without flashing.
		var base := pal.primary.lerp(pal.secondary, p)
		var col := base.lerp(pal.accent, clampf(level - 0.65, 0.0, 1.0))
		col.a = base_alpha
		draw_rect(Rect2(x, y, bar_w, bar_h), col)
		# A brighter cap marks each bar top. It is a potential flash source, so it
		# is skipped under reduced-effects AND under no-flash (SPEC §7/§3).
		if not is_reduced() and not is_no_flash():
			var cap := col
			cap.a = minf(1.0, base_alpha + 0.25)
			draw_rect(Rect2(x, y, bar_w, maxf(2.0, bar_h * 0.06)), cap)

# Map a horizontal position p∈[0,1] to a bar level from the three band energies:
# bass drives the left, mid the centre, treble the right (triangular weights), so
# the familiar spectrum shape emerges from the shared inputs. PURE + static so it
# is unit-tested headless without a renderer (SPEC §23).
static func band_level_at(p: float, bass: float, mid: float, treble: float) -> float:
	var wb := clampf(1.0 - p / 0.5, 0.0, 1.0)
	var wm := clampf(1.0 - absf(p - 0.5) / 0.5, 0.0, 1.0)
	var wt := clampf((p - 0.5) / 0.5, 0.0, 1.0)
	var sum := wb + wm + wt
	if sum <= 0.0:
		return 0.0
	return (bass * wb + mid * wm + treble * wt) / sum

func _band_level(p: float, f: VisualizerFrame) -> float:
	return band_level_at(p, f.bass, f.mid, f.treble)
