# The gameplay performance-feedback background: miss → red glitch, clean hits →
# combo-scaled "doing well" glow.
extends TestBase

func test_miss_fires_glitch_and_drops_glow() -> void:
	var fx := PerformanceFx.new()
	fx.register_hit(20)
	assert_true(fx.vibe_target() > 0.5, "a big combo lights the glow")
	fx.register_miss()
	assert_eq(fx.glitch_value(), 1.0, "a miss fires the red glitch")
	assert_eq(fx.vibe_target(), 0.0, "a miss kills the positive glow target")
	fx.free()

func test_hit_glow_scales_with_combo() -> void:
	var fx := PerformanceFx.new()
	fx.register_hit(0)
	var low := fx.vibe_target()
	fx.register_hit(22)
	assert_true(fx.vibe_target() >= low, "more combo → more glow")
	assert_true(fx.vibe_target() <= 1.0, "glow target is clamped")
	fx.free()
