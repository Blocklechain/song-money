# Boot — the main scene entry point (project.godot main_scene). Confirms the
# autoloads are live, then arms GameFlow's scene-swap navigation and hands off to
# the splash screen. From here the whole front-of-house loop
# (splash → song select → gameplay → results → song select) is driven by
# GameFlow.to_state swapping full-screen views; boot itself is freed on the first
# swap. Navigation is opt-in (enable_navigation) precisely so headless tests,
# which never boot this scene, keep to_state side-effect-free (signals + state).
extends Control

func _ready() -> void:
	print("[boot] song.money Rhythm — Godot %s" % Engine.get_version_info().get("string", "?"))
	print("[boot] autoloads: SignalBus=%s CalibrationStore=%s Conductor=%s Judge=%s ScoreKeeper=%s GameFlow=%s" % [
		get_node_or_null("/root/SignalBus") != null,
		get_node_or_null("/root/CalibrationStore") != null,
		get_node_or_null("/root/Conductor") != null,
		get_node_or_null("/root/Judge") != null,
		get_node_or_null("/root/ScoreKeeper") != null,
		get_node_or_null("/root/GameFlow") != null,
	])
	# Turn on live scene swapping, then enter the splash screen.
	GameFlow.enable_navigation()
	GameFlow.to_state(GameFlow.State.SPLASH)
