# PulseGridVisualizer — mode 8 "pulsegrid" (SPEC §7). An illuminated geometric
# grid: a lattice of cells whose brightness is driven by the SHARED
# VisualizerFrame (bass/mid/treble per column, amplitude floor, a beat ripple that
# expands from the centre). Built on the shared Visualizer base exactly like the
# reference `bars` mode — extend Visualizer, set MODE, draw from current_frame()
# + palette() in _draw(). All SPEC §7 gameplay constraints (behind gameplay,
# input-ignored, readability dim) are enforced ONCE by the base.
#
# Performance: a bounded cell count (cols*rows) of cheap draw_rect calls, scaled
# DOWN by the player's detail_scale()/reduced-effects (SPEC §7/§20). The beat
# ripple is a MOTION effect (suppressed under reduced_motion) and the bright cell
# "bloom" cap is a FLASH source (suppressed under no_flash / reduced-effects).
#
# The frame→brightness mapping is PURE + static (`cell_level`, `grid_dims`,
# `col_band`) so it is unit-tested headless without a renderer (SPEC §23).
extends Visualizer

const MODE := VisualizerMode.PULSEGRID

@export var cols_full: int = 16
@export var rows_full: int = 9
@export var cols_reduced: int = 8
@export var rows_reduced: int = 5
# Base fill alpha (the base node modulate applies the gameplay_dim ceiling on top).
@export var base_alpha: float = 0.5
# How fast the beat ripple ring sweeps across the grid (in ring-radius / second of
# song time). Pure visual envelope — NOT a song clock (SPEC §5).
@export var ripple_speed: float = 1.6

var _cols: int = 16
var _rows: int = 9

func _on_configured() -> void:
	var dims := grid_dims(is_reduced(), detail_scale(), cols_full, rows_full, cols_reduced, rows_reduced)
	_cols = int(dims.x)
	_rows = int(dims.y)
	queue_redraw()

func _draw() -> void:
	var w := size.x
	var h := size.y
	if w <= 0.0 or h <= 0.0 or _cols <= 0 or _rows <= 0:
		return
	var f := current_frame()
	var pal := palette()
	var scale := intensity_scale()
	var motion := not is_motion_reduced()
	var allow_flash := not is_no_flash() and not is_reduced()
	# The expanding ring position derives from the authoritative song time, so it
	# is deterministic and never uses a per-frame delta (SPEC §5).
	var ripple := 0.0
	if motion:
		ripple = fposmod(float(f.t_ms) / 1000.0 * ripple_speed, 1.6)
	var cw := w / float(_cols)
	var ch := h / float(_rows)
	var pad := minf(cw, ch) * 0.14
	for r in _rows:
		for c in _cols:
			var level := cell_level(r, c, _rows, _cols, f.bass, f.mid, f.treble, f.amplitude, f.beat, ripple, scale, motion)
			if level <= 0.02:
				continue
			# Hue sweeps primary → secondary across columns; the accent tips the
			# hottest cells so peaks read without a full-screen strobe.
			var p := float(c) / float(maxi(1, _cols - 1))
			var base := pal.primary.lerp(pal.secondary, p)
			var col := base.lerp(pal.accent, clampf(level - 0.7, 0.0, 1.0))
			col.a = base_alpha * clampf(level, 0.0, 1.0)
			var x := c * cw + pad * 0.5
			var y := r * ch + pad * 0.5
			draw_rect(Rect2(x, y, cw - pad, ch - pad), col)
			# A brighter inner core marks the hottest cells. Potential flash → gated.
			if allow_flash and level > 0.75:
				var core := col
				core.a = minf(1.0, base_alpha + 0.3)
				var inset := minf(cw, ch) * 0.3
				draw_rect(Rect2(x + inset, y + inset, cw - pad - inset * 2.0, ch - pad - inset * 2.0), core)

# ===========================================================================
# PURE helpers — headless-tested (no renderer / AudioServer needed, SPEC §23).
# ===========================================================================

# The grid dimensions for the current settings: the full lattice trimmed by the
# device detail budget, then floored to the reduced lattice under low-power.
# Returns a Vector2i-ish Vector2(cols, rows).
static func grid_dims(reduced: bool, detail: float, cf: int, rf: int, cr: int, rr: int) -> Vector2:
	if reduced:
		return Vector2(cr, rr)
	var cols := int(round(lerpf(float(cr), float(cf), clampf(detail, 0.0, 1.0))))
	var rows := int(round(lerpf(float(rr), float(rf), clampf(detail, 0.0, 1.0))))
	return Vector2(maxi(cr, cols), maxi(rr, rows))

# Triangular band weighting across a column position p∈[0,1]: bass drives the
# left, mid the centre, treble the right (same spectrum shape the bars mode uses).
static func col_band(p: float, bass: float, mid: float, treble: float) -> float:
	var wb := clampf(1.0 - p / 0.5, 0.0, 1.0)
	var wm := clampf(1.0 - absf(p - 0.5) / 0.5, 0.0, 1.0)
	var wt := clampf((p - 0.5) / 0.5, 0.0, 1.0)
	var sum := wb + wm + wt
	if sum <= 0.0:
		return 0.0
	return (bass * wb + mid * wm + treble * wt) / sum

# Brightness 0..1 of cell (row, col). `row` is counted from the TOP (0 = top row).
# A column's band energy lights the grid from the bottom up (row_from_bottom <=
# level); the beat `ripple` ring adds a travelling highlight (motion only);
# `amplitude` lifts a gentle floor so a quiet mix still breathes. Monotonic in the
# band energy, clamped to 0..1, deterministic.
static func cell_level(row: int, col: int, rows: int, cols: int,
		bass: float, mid: float, treble: float, amplitude: float,
		beat: float, ripple: float, scale: float, motion: bool) -> float:
	if rows <= 0 or cols <= 0:
		return 0.0
	var p := float(col) / float(maxi(1, cols - 1))
	var level := col_band(p, bass, mid, treble) * scale
	# Row fill from the bottom: row (rows-1) is the bottom row.
	var row_from_bottom := float(rows - 1 - row) / float(maxi(1, rows - 1))
	var lit := clampf((level - row_from_bottom) * 2.0, 0.0, 1.0)
	# A quiet amplitude floor so the grid never goes fully dark mid-song.
	lit = maxf(lit, amplitude * scale * 0.12)
	# The beat ripple: a ring expanding from the grid centre (motion only).
	if motion and beat > 0.0:
		var cx := (cols - 1) * 0.5
		var cy := (rows - 1) * 0.5
		var denom := maxf(1.0, sqrt(cx * cx + cy * cy))
		var dist := sqrt(pow(col - cx, 2.0) + pow(row - cy, 2.0)) / denom
		var ring := exp(-pow((dist - ripple) / 0.18, 2.0))
		lit += beat * ring * 0.6 * scale
	return clampf(lit, 0.0, 1.0)
