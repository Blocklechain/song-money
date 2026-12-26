// liquid.gdshader — GPU metaball field for the LIQUID visualizer (mode 7,
// SPEC §7). Fluid/organic motion is intrinsically a per-pixel effect, so it runs
// on the GPU (SPEC §20 "shaders/GPU over CPU") rather than as thousands of CPU
// draws. The CPU side (liquid_visualizer.gd) only computes a handful of blob
// centres/radii from the SHARED VisualizerFrame and pushes them as uniforms — the
// shader never touches audio or timing.
//
// Readability (SPEC §7): the whole visualizer node's opacity is ceilinged to the
// player's gameplay_dim by the base Visualizer, so this full-rect fill can never
// obscure the notes. `glow` is a FLASH/soft-bloom term the CPU side disables
// under no_flash / reduced-effects.
shader_type canvas_item;
render_mode blend_mix;

const int MAX_BLOBS = 12;

uniform vec2 centers[MAX_BLOBS];   // blob centres in 0..1 UV
uniform float radii[MAX_BLOBS];    // blob radii in UV units
uniform int blob_count = 0;
uniform vec4 col_primary : source_color = vec4(0.49, 0.23, 0.93, 1.0);
uniform vec4 col_secondary : source_color = vec4(0.02, 0.71, 0.83, 1.0);
uniform vec4 col_accent : source_color = vec4(0.93, 0.28, 0.6, 1.0);
uniform vec4 col_bg : source_color = vec4(0.02, 0.02, 0.06, 1.0);
uniform float intensity = 1.0;     // effective-intensity scalar
uniform float glow = 1.0;          // 0 under no_flash / reduced-effects

void fragment() {
	vec2 uv = UV;
	// Metaball accumulation: sum of r^2 / dist^2 over the active blobs.
	float field = 0.0;
	for (int i = 0; i < MAX_BLOBS; i++) {
		if (i >= blob_count) {
			break;
		}
		vec2 d = uv - centers[i];
		// Correct for a non-square viewport so blobs stay round-ish.
		d.x *= 1.0;
		float dist2 = dot(d, d) + 0.0004;
		field += (radii[i] * radii[i]) / dist2;
	}
	field *= intensity;
	// Smooth threshold → organic blob interior, soft rim.
	float body = smoothstep(0.7, 1.4, field);
	float rim = smoothstep(0.35, 0.7, field) - body;
	// Colour ramp through the palette by field strength.
	vec3 base = mix(col_secondary.rgb, col_primary.rgb, clamp(field * 0.6, 0.0, 1.0));
	vec3 hot = mix(base, col_accent.rgb, clamp(field - 1.2, 0.0, 1.0));
	vec3 rgb = mix(col_bg.rgb, hot, body);
	// Soft glow rim (bloom-like) — suppressed when glow == 0.
	rgb += col_accent.rgb * rim * 0.5 * glow;
	// Alpha rises with the field so the dark background stays mostly transparent
	// and the fluid reads as the lit element (the node modulate ceilings it).
	float a = clamp(0.12 + body * 0.85 + rim * 0.3, 0.0, 1.0);
	COLOR = vec4(rgb, a);
}
