# TerrainVisualizer — mode 9 "terrain" (SPEC §7). A reactive procedural landscape:
# layered ridgelines (far → near) whose silhouettes rise and fall with the SHARED
# VisualizerFrame — bass swells the far mountains, mid/treble ripple the near
# ridges, the beat gives a short lift, and the whole range scrolls with the
# authoritative song time. Built on the shared Visualizer base like the reference
# `bars` mode; all SPEC §7 gameplay constraints are enforced by the base.
#
# Performance: a bounded set of layers, each a single filled polygon of
# `samples` points (cheap draw_colored_polygon), both scaled DOWN by the player's
# detail_scale()/reduced-effects (SPEC §7/§20). The scroll is a MOTION effect
# (frozen under reduced_motion); the bright ridge rim is a FLASH source (gated by
# no_flash / reduced-effects).
#
# The height field (`ridge_height`), layer count and sample count are PURE +
# static so the frame→silhouette mapping is unit-tested headless (SPEC §23).
extends Visualizer

const MODE := VisualizerMode.TERRAIN

@export var layers_full: int = 5
@export var layers_reduced: int = 2
@export var samples_full: int = 64
@export var samples_reduced: int = 20
@export var base_alpha: float = 0.6
# Scroll rate of the landscape in "x-units / second" of song time. A visual
# envelope only — never a song clock (SPEC §5).
@export var scroll_speed: float = 0.18

var _layers: int = 5
var _samples: int = 64

func _on_configured() -> void:
	_layers = layer_count(is_reduced(), detail_scale(), layers_full, layers_reduced)
	_samples = sample_count(is_reduced(), detail_scale(), samples_full, samples_reduced)
	queue_redraw()

func _draw() -> void:
	var w := size.x
	var h := size.y
	if w <= 0.0 or h <= 0.0 or _layers <= 0:
		return
	var f := current_frame()
	var pal := palette()
	var scale := intensity_scale()
	var allow_flash := not is_no_flash() and not is_reduced()
	# Scroll phase from the authoritative song time (0 and still under reduced
	# motion), so the range is deterministic and never uses a per-frame delta.
	var phase := 0.0
	if not is_motion_reduced():
		phase = float(f.t_ms) / 1000.0 * scroll_speed
	# Far layers sit higher on the screen and are tinted toward the background;
	# near layers sit lower and brighter — classic depth stacking.
	for layer in _layers:
		var depth := float(layer) / float(maxi(1, _layers - 1))  # 0 far … 1 near
		var baseline := h * lerpf(0.42, 0.98, depth)
		var span := h * lerpf(0.18, 0.5, depth)
		var pts := PackedVector2Array()
		pts.append(Vector2(0.0, h))
		for s in (_samples + 1):
			var xn := float(s) / float(_samples)
			var hgt := ridge_height(xn, layer, _layers, phase, f.bass, f.mid, f.treble, f.amplitude, f.beat, scale)
			var y := baseline - hgt * span
			pts.append(Vector2(xn * w, y))
		pts.append(Vector2(w, h))
		# Colour: far ridges lean to the background/secondary, near ridges to the
		# primary, with the accent tipped in by overall energy.
		var col := pal.background.lerp(pal.secondary, 0.3).lerp(pal.primary, depth)
		col = col.lerp(pal.accent, clampf(f.amplitude * scale * 0.4, 0.0, 0.5))
		col.a = base_alpha * lerpf(0.55, 1.0, depth)
		draw_colored_polygon(pts, col)
		# A thin bright rim on the nearest ridge reads the treble detail; it is a
		# potential flash source so it is gated (SPEC §7/§3).
		if allow_flash and layer == _layers - 1:
			var rim := pal.accent
			rim.a = minf(1.0, base_alpha + 0.25)
			var line := PackedVector2Array()
			for s in (_samples + 1):
				line.append(pts[s + 1])
			draw_polyline(line, rim, maxf(1.0, h * 0.004), true)

# ===========================================================================
# PURE helpers — headless-tested (no renderer / AudioServer needed, SPEC §23).
# ===========================================================================

static func layer_count(reduced: bool, detail: float, full: int, low: int) -> int:
	if reduced:
		return low
	return int(round(lerpf(float(low), float(full), clampf(detail, 0.0, 1.0))))

static func sample_count(reduced: bool, detail: float, full: int, low: int) -> int:
	if reduced:
		return low
	return int(round(lerpf(float(low), float(full), clampf(detail, 0.0, 1.0))))

# Height fraction 0..1 of the ridge for layer `layer` at horizontal position
# `xn`∈[0,1]. A deterministic sum-of-sines "procedural noise" (no RNG, so it is
# stable frame-to-frame and testable) whose amplitude is driven by the band
# energies: far layers (low index) ride the bass, near layers ride mid/treble.
# `phase` scrolls the range; a short beat lift is added. Clamped to 0..1.
static func ridge_height(xn: float, layer: int, layers: int, phase: float,
		bass: float, mid: float, treble: float, amplitude: float, beat: float,
		scale: float) -> float:
	var depth := float(layer) / float(maxi(1, layers - 1))  # 0 far … 1 near
	# Band mix shifts from bass (far) to treble (near).
	var band := lerpf(bass, treble, depth) * 0.6 + mid * 0.4
	band = band * scale
	# A per-layer phase offset decorrelates the ridges so they never move as one.
	var off := float(layer) * 1.7
	var x := xn * TAU
	var n := 0.5
	n += 0.30 * sin(x * 1.0 + phase * 1.0 + off)
	n += 0.18 * sin(x * 2.3 + phase * 1.6 + off * 1.3)
	n += 0.10 * sin(x * 4.7 + phase * 2.1 + off * 0.7)
	n = clampf(n, 0.0, 1.0)
	# The silhouette height is a low resting range lifted by the band energy and a
	# short beat kick, so silence yields gentle low hills, not a flat line.
	var height := (0.12 + 0.75 * band) * n + beat * 0.1 * scale * depth
	return clampf(height, 0.0, 1.0)
