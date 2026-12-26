# run_tests.gd — headless test runner (SPEC §23).
#
# Discovers every `*_test.gd` under res:// (excluding the engine's .godot dir),
# runs each method named `test_*` on a fresh instance, prints a PASS/FAIL summary,
# and quits with exit code 0 (all passed) or 1 (any failure / load error).
#
# Run it:
#   godot --headless --path apps/game --script res://tests/run_tests.gd
#
# This is a SceneTree script: Godot makes it the main loop, calls _initialize(),
# and we call quit(code) when done. No external test framework is required.
extends SceneTree

const TEST_SUFFIX := "_test.gd"

func _initialize() -> void:
	var exit_code := _run()
	quit(exit_code)

func _run() -> int:
	var files := _discover("res://")
	files.sort()

	var total := 0
	var passed := 0
	var failed := 0
	var load_errors := 0

	print("== song.money Rhythm — headless tests ==")
	for path in files:
		var script: Script = load(path)
		if script == null:
			printerr("  LOAD-ERROR  %s (could not load script)" % path)
			load_errors += 1
			continue
		var methods := _test_methods(script)
		if methods.is_empty():
			continue
		print("-- %s" % path)
		for method_name in methods:
			total += 1
			var instance = script.new()
			instance.failures.clear()
			instance.before_each()
			instance.call(method_name)
			instance.after_each()
			if instance.failures.is_empty():
				passed += 1
				print("   PASS  %s" % method_name)
			else:
				failed += 1
				print("   FAIL  %s" % method_name)
				for f in instance.failures:
					print("           - %s" % f)

	print("== %d passed, %d failed, %d total (%d load errors) ==" % [passed, failed, total, load_errors])
	return 0 if (failed == 0 and load_errors == 0) else 1

# Returns the names of `test_*` methods declared on `script` (not inherited
# helpers), sorted for deterministic ordering.
func _test_methods(script: Script) -> Array:
	var names: Array = []
	for m in script.get_script_method_list():
		var n: String = m.get("name", "")
		if n.begins_with("test_") and not names.has(n):
			names.append(n)
	names.sort()
	return names

# Recursively collects res:// paths ending in `_test.gd`.
func _discover(root: String) -> Array:
	var out: Array = []
	var dir := DirAccess.open(root)
	if dir == null:
		return out
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if name == "." or name == "..":
			name = dir.get_next()
			continue
		# Skip the engine import cache.
		if name == ".godot":
			name = dir.get_next()
			continue
		var full := root.path_join(name)
		if dir.current_is_dir():
			out.append_array(_discover(full))
		elif name.ends_with(TEST_SUFFIX):
			out.append(full)
		name = dir.get_next()
	dir.list_dir_end()
	return out
