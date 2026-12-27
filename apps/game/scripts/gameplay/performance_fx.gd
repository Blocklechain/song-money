# PerformanceFx — a full-screen background effect in the gameplay scene that
# reacts to how the player is doing (NOT a sound):
#   * sustained good play ("doing well") → a soft glowing edge pulse whose energy
#     tracks the current combo;
#   * a missed note → a red, staticky glitch flash that decays quickly.
#
# It sits BEHIND the lanes (z below the playfield, above the music visualizer) so
# it reads as the room reacting, never obscuring the notes. Procedural shader —
# no assets. Driven by the gameplay scene via register_hit()/register_miss().
class_name PerformanceFx
extends ColorRect

const SHADER := """
shader_type canvas_item;
uniform float glitch : hint_range(0.0, 1.0) = 0.0;
uniform float vibe   : hint_range(0.0, 1.0) = 0.0;
uniform vec4 miss_col : source_color = vec4(1.0, 0.12, 0.16, 1.0);
uniform vec4 good_col : source_color = vec4(0.30, 1.0, 0.80, 1.0);

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }

void fragment() {
	vec2 uv = UV;
	float edge = smoothstep(0.18, 0.78, distance(uv, vec2(0.5)));
	// doing well: a glowing edge/vignette pulse
	float g = vibe * edge;
	// miss: blocky red static + scanline tear
	float blocks = step(0.5, hash(floor(uv * vec2(42.0, 26.0)) + floor(TIME * 20.0)));
	float sl = step(0.5, fract(uv.y * 130.0 + TIME * 34.0));
	float st = glitch * mix(0.35, 1.0, blocks) * mix(0.55, 1.0, sl);
	vec3 col = good_col.rgb * g + miss_col.rgb * st;
	float a = clamp(g * 0.5 + st * 0.8, 0.0, 0.92);
	COLOR = vec4(col, a);
}
"""

var _glitch := 0.0
var _vibe := 0.0
var _vibe_target := 0.0
var _mat: ShaderMaterial = null

func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	color = Color(0, 0, 0, 0)          # the shader draws everything
	z_index = -5                        # behind the lanes, above the music visualizer
	var sh := Shader.new()
	sh.code = SHADER
	_mat = ShaderMaterial.new()
	_mat.shader = sh
	material = _mat

# A clean hit — brighten the "doing well" glow; combo pushes it higher.
func register_hit(combo: int) -> void:
	_vibe_target = clampf(float(combo) / 22.0, 0.0, 1.0)
	_vibe = maxf(_vibe, minf(1.0, _vibe_target + 0.15))

# A miss — fire the red static glitch and knock the positive glow down.
func register_miss() -> void:
	_glitch = 1.0
	_vibe_target = 0.0
	_vibe *= 0.4

func _process(delta: float) -> void:
	_glitch = maxf(0.0, _glitch - delta * 3.0)          # ~0.33s decay
	_vibe = lerpf(_vibe, _vibe_target, clampf(delta * 2.5, 0.0, 1.0))
	if _mat != null:
		_mat.set_shader_parameter("glitch", _glitch)
		_mat.set_shader_parameter("vibe", _vibe)

# Test/driver hooks.
func glitch_value() -> float:
	return _glitch

func vibe_target() -> float:
	return _vibe_target
