# visualizer_host_test.gd — the VisualizerHost mount point (SPEC §7/§23). The
# host computes the ONE shared frame per render step and drives whichever mode is
# active, sits behind gameplay, ignores input, and swaps modes (with a graceful
# bars fallback for modes a build-agent has not landed yet). Driving real frames
# proves the framework "loads + runs frames without error" headlessly; the live
# visual look is a separate on-device gate.
extends TestBase

func _mount_host() -> VisualizerHost:
	var host := VisualizerHost.new()
	host.ensure_ready()   # idempotent setup → mounts the active mode (no tree needed)
	return host

func _drop(host: VisualizerHost) -> void:
	host.free()

func test_host_mounts_default_mode() -> void:
	var host := _mount_host()
	assert_not_null(host.active_visualizer(), "a mode is mounted on ready")
	assert_eq(host.active_mode(), "bars", "default mode is bars")
	_drop(host)

func test_host_is_behind_and_input_transparent() -> void:
	var host := _mount_host()
	assert_eq(host.mouse_filter, Control.MOUSE_FILTER_IGNORE, "host never intercepts taps")
	assert_true(host.z_index < 0, "host sits behind gameplay")
	# The mounted mode also inherits the behind/ignore constraints.
	var vis := host.active_visualizer()
	assert_eq(vis.mouse_filter, Control.MOUSE_FILTER_IGNORE)
	assert_true(vis.z_index < 0)
	_drop(host)

func test_host_drives_frames_without_error() -> void:
	var host := _mount_host()
	# Drive many render steps; the host samples the shared source and pushes a
	# frame to the active mode each tick. No audio headless → rest frames, no crash.
	for i in 120:
		host._process(0.016)
	assert_not_null(host.active_visualizer(), "still alive after 120 frames")
	_drop(host)

func test_host_switches_mode_with_fallback() -> void:
	var host := _mount_host()
	# This originally used "waveform" as a VALID-but-unimplemented mode to exercise
	# the graceful bars fallback. Now that all ten modes are implemented (the two
	# visualizer mode-set agents have landed), no canonical mode falls back, so the
	# fallback for a genuinely-unknown mode is asserted via an UNKNOWN string
	# (normalize → bars). See rootLevelNeeds: the framework owner should keep a
	# dedicated, implementation-independent fallback test rather than a mode string.
	host.set_mode("waveform")   # now implemented → mounts its own impl
	assert_not_null(host.active_visualizer())
	assert_eq(host.active_mode(), "waveform", "an implemented mode mounts its own impl")
	host.set_mode("not-a-real-mode")   # unknown → graceful degrade to bars
	assert_eq(host.active_mode(), "bars", "unknown mode falls back to bars")
	# A couple of frames on the freshly-mounted mode must not error.
	host._process(0.016)
	host._process(0.016)
	_drop(host)

func test_host_applies_runtime_config() -> void:
	var host := _mount_host()
	var cfg := VisualizerRuntimeConfig.from_song({
		"mode": "bars", "intensity": "subtle",
		"palette": {"primary": "#ff0000"},
	}, VisualizerSettings.new())
	host.set_runtime_config(cfg)
	var vis := host.active_visualizer()
	assert_eq(vis.palette().primary, Color("ff0000"), "per-song palette applied to the mode")
	assert_eq(vis.effective_intensity(), "subtle")
	_drop(host)

func test_host_from_song_picks_mode() -> void:
	var host := _mount_host()
	host.set_from_song({"mode": "bars", "palette": {"accent": "#00ff00"}})
	assert_eq(host.active_mode(), "bars")
	assert_eq(host.active_visualizer().palette().accent, Color("00ff00"))
	_drop(host)
