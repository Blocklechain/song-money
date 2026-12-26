# flow_scenes_test.gd — binding smoke test for the flow overlay scenes
# (pause menu + count-in). Runs inside the headless test runner and confirms
# each .tscn parses, its script attaches, and every node path the script's
# @onready handles depend on resolves against the scene graph. It deliberately
# does NOT assert _ready side effects (signal wiring / visibility): the runner
# is a non-processing SceneTree, so NOTIFICATION_READY never fires on added
# nodes here. Runtime wiring runs in the live gameplay tree, and on-device look
# and feel is a human gate (SPEC §23).
extends TestBase

func _root() -> Node:
	return Engine.get_main_loop().root

func test_pause_menu_scene_binds() -> void:
	var scene := load("res://scenes/flow/pause_menu.tscn")
	assert_not_null(scene, "pause_menu.tscn loads")
	var inst = scene.instantiate()
	_root().add_child(inst)
	# The script is attached and the node paths its handlers use must resolve.
	assert_true(inst.get_script() != null, "pause_menu script attached")
	assert_not_null(inst.get_node_or_null("Panel/Buttons/ResumeButton"), "Resume button present")
	assert_not_null(inst.get_node_or_null("Panel/Buttons/RestartButton"), "Restart button present")
	assert_not_null(inst.get_node_or_null("Panel/Buttons/QuitButton"), "Quit button present")
	inst.free()

func test_countdown_overlay_scene_binds() -> void:
	var scene := load("res://scenes/flow/countdown_overlay.tscn")
	assert_not_null(scene, "countdown_overlay.tscn loads")
	var inst = scene.instantiate()
	_root().add_child(inst)
	assert_not_null(inst.get_node_or_null("Count"), "count label present")
	inst.free()
