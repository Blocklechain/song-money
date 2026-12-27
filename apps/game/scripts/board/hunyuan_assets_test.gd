# HunyuanAssets — the procedural ↔ Hunyuan-GLB seam, including the baked-texture
# "pop when fully built" variant (<id>_tex.glb).
extends TestBase

func test_path_construction() -> void:
	assert_eq(HunyuanAssets.path_for("skin_orb"),
		"res://assets/models/hunyuan/skin_orb.glb", "base path")
	assert_eq(HunyuanAssets.path_for_textured("landmark_sound_tower"),
		"res://assets/models/hunyuan/landmark_sound_tower_tex.glb", "textured variant path")

func test_textured_path_differs_only_by_suffix() -> void:
	var base := HunyuanAssets.path_for("landmark_starter_stage")
	var tex := HunyuanAssets.path_for_textured("landmark_starter_stage")
	assert_true(base != tex, "textured path is distinct from base")
	assert_true(tex.ends_with("_tex.glb"), "textured variant carries the _tex suffix")

func test_missing_textured_is_unavailable_and_null() -> void:
	# No textured GLB has been generated yet → the seam must report unavailable and
	# instance nothing, so callers fall back to the tinted shape-only mesh.
	assert_false(HunyuanAssets.available_textured("definitely_missing_xyz"),
		"missing id → textured unavailable")
	assert_eq(HunyuanAssets.instance_textured("definitely_missing_xyz"), null,
		"missing id → textured instance is null")
