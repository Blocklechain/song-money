# SmBackground — a reusable, premium, animated full-screen environment layer.
#
# song.money has NO plain-black backgrounds (visual direction across every spec):
# this replaces the flat `ColorRect.color = <near-black>` fill that the front-of-
# house screens used. It is a single ColorRect driven by a cheap `canvas_item`
# shader — a soft diagonal gradient between two brand colours with two slowly
# drifting luminous "light fields" in an accent colour and a gentle vignette for
# depth. It is TIME-driven (no per-frame CPU work) and holds NO tree reference, so
# it is safe to instance headlessly in a unit test.
#
# Use it in place of a flat near-black fill:
#     add_child(SmBackground.make())                    # brand default
#     add_child(SmBackground.make(top, bottom, accent)) # a per-screen/region palette
#
# For a layer that must sit BEHIND another back layer (e.g. the gameplay
# VisualizerHost at z_index -10), pass a lower z: `SmBackground.make(..., -20)`.
class_name SmBackground
extends RefCounted

# Brand default palette — a rich violet→indigo field with a magenta glow. Colourful
# and dimensional, never near-black. Callers override per screen/region.
const DEFAULT_TOP := Color("2a1150")
const DEFAULT_BOTTOM := Color("120833")
const DEFAULT_ACCENT := Color("ec4899")

const SHADER_CODE := """
shader_type canvas_item;
uniform vec3 col_top : source_color = vec3(0.16, 0.06, 0.31);
uniform vec3 col_bottom : source_color = vec3(0.07, 0.03, 0.20);
uniform vec3 col_accent : source_color = vec3(0.92, 0.28, 0.60);
uniform float speed = 0.04;
void fragment() {
	vec2 uv = UV;
	// diagonal base gradient (top-left bright → bottom-right deep)
	float d = clamp((uv.x * 0.35 + uv.y * 0.65), 0.0, 1.0);
	vec3 col = mix(col_top, col_bottom, d);
	// two slow-drifting luminous light fields in the accent colour
	float t = TIME * speed;
	vec2 p1 = vec2(0.28 + 0.16 * sin(t * 1.3), 0.22 + 0.12 * cos(t));
	vec2 p2 = vec2(0.74 + 0.16 * cos(t * 0.8), 0.78 + 0.12 * sin(t * 1.1));
	float g1 = smoothstep(0.55, 0.0, distance(uv, p1));
	float g2 = smoothstep(0.65, 0.0, distance(uv, p2));
	col += col_accent * (g1 * 0.22 + g2 * 0.16);
	// soft vignette for depth
	float vig = smoothstep(1.15, 0.35, distance(uv, vec2(0.5)));
	col *= mix(0.80, 1.06, vig);
	COLOR = vec4(col, 1.0);
}
"""

# Build a full-rect, input-transparent animated background ColorRect.
static func make(top: Color = DEFAULT_TOP, bottom: Color = DEFAULT_BOTTOM,
		accent: Color = DEFAULT_ACCENT, z: int = 0) -> ColorRect:
	var cr := ColorRect.new()
	cr.name = "SmBackground"
	cr.set_anchors_preset(Control.PRESET_FULL_RECT)
	cr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cr.z_index = z
	var mat := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = SHADER_CODE
	mat.shader = sh
	mat.set_shader_parameter("col_top", Vector3(top.r, top.g, top.b))
	mat.set_shader_parameter("col_bottom", Vector3(bottom.r, bottom.g, bottom.b))
	mat.set_shader_parameter("col_accent", Vector3(accent.r, accent.g, accent.b))
	cr.material = mat
	return cr
