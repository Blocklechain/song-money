// nebula.gdshader — GPU atmospheric cosmic clouds for the NEBULA visualizer
// (mode 10, SPEC §7). Volumetric-looking fbm cloud fields are a per-pixel effect,
// so they run on the GPU (SPEC §20 "shaders/GPU over CPU"). The CPU side
// (nebula_visualizer.gd) only pushes a drift offset, brightness and octave count
// derived from the SHARED VisualizerFrame — the shader never touches audio/timing.
//
// Readability (SPEC §7): the node opacity is ceilinged to gameplay_dim by the
// base Visualizer, so the cloud fill cannot obscure the notes. `octaves` is
// lowered on low-power devices; `drift` is frozen under reduced_motion (the CPU
// side simply stops advancing it).
shader_type canvas_item;
render_mode blend_mix;

uniform vec4 col_primary : source_color = vec4(0.49, 0.23, 0.93, 1.0);
uniform vec4 col_secondary : source_color = vec4(0.02, 0.71, 0.83, 1.0);
uniform vec4 col_accent : source_color = vec4(0.93, 0.28, 0.6, 1.0);
uniform vec4 col_bg : source_color = vec4(0.02, 0.02, 0.06, 1.0);
uniform vec2 drift = vec2(0.0, 0.0);   // cloud drift offset (song-time derived)
uniform float brightness = 0.6;        // mid/amplitude-driven cloud density
uniform float intensity = 1.0;
uniform int octaves = 4;               // fbm detail; lowered on low-power

float hash(vec2 p) {
	p = fract(p * vec2(123.34, 345.45));
	p += dot(p, p + 34.345);
	return fract(p.x * p.y);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash(i);
	float b = hash(i + vec2(1.0, 0.0));
	float c = hash(i + vec2(0.0, 1.0));
	float d = hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fbm(vec2 p, int oct) {
	float sum = 0.0;
	float amp = 0.5;
	for (int i = 0; i < 6; i++) {
		if (i >= oct) {
			break;
		}
		sum += amp * value_noise(p);
		p *= 2.0;
		amp *= 0.5;
	}
	return sum;
}

void fragment() {
	vec2 uv = UV * 3.0 + drift;
	float n = fbm(uv, octaves);
	// Warp for a swirlier, more organic cloud.
	float n2 = fbm(uv * 1.7 + vec2(n, -n) + drift * 0.5, octaves);
	float density = clamp((n * 0.6 + n2 * 0.4) * (0.6 + brightness) * intensity, 0.0, 1.0);
	// Colour the clouds through the palette by depth/density.
	vec3 deep = mix(col_bg.rgb, col_primary.rgb, 0.6);
	vec3 mid = mix(deep, col_secondary.rgb, smoothstep(0.3, 0.7, density));
	vec3 rgb = mix(mid, col_accent.rgb, smoothstep(0.7, 1.0, density));
	rgb = mix(col_bg.rgb, rgb, smoothstep(0.1, 0.5, density));
	float a = clamp(density * 0.9, 0.0, 1.0);
	COLOR = vec4(rgb, a);
}
