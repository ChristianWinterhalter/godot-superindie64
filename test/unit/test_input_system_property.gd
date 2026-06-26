# Property tests for the InputSystem (autoload).
#
# Feature: cid-mobile-platformer
# This file is shared by the InputSystem property tests (Properties 1, 3, 4, ...).
# Each property is implemented as its own `test_*` function; add new properties
# as additional functions and leave existing ones intact.
extends PropertyTest

const InputSystemScript = preload("res://autoloads/input_system.gd")

var _input_system


func before_each() -> void:
	_input_system = InputSystemScript.new()
	add_child_autofree(_input_system)


# Feature: cid-mobile-platformer, Property 1: Input binding completeness
# For any supported device (TOUCH, GAMEPAD, KEYBOARD_MOUSE) and any Game_Action,
# the InputSystem resolves a non-null (non-empty) binding, leaving none unbound.
# Validates: Requirements 2.1, 2.12, 20.5, 20.6
func test_input_binding_completeness() -> void:
	var devices := [
		Types.Device.TOUCH,
		Types.Device.GAMEPAD,
		Types.Device.KEYBOARD_MOUSE,
	]
	var actions := [
		InputSystemScript.GameAction.AIM,
		InputSystemScript.GameAction.CHARGE,
		InputSystemScript.GameAction.LAUNCH_RELEASE,
		InputSystemScript.GameAction.GRAPPLE,
		InputSystemScript.GameAction.INTERACT,
		InputSystemScript.GameAction.ADVANCE_DIALOGUE,
		InputSystemScript.GameAction.PAUSE,
		InputSystemScript.GameAction.CONFIRM,
	]

	for_all(
		[Gen.one_of(devices), Gen.one_of(actions)],
		func(device, action):
			return not _input_system.get_binding(device, action).is_empty()
	)


# Feature: cid-mobile-platformer, Property 3: Stick deadzone
# For any deflection vector, apply_deadzone returns the zero vector iff the
# deflection magnitude is below the Stick_Deadzone (0.20), and otherwise returns
# the deflection unchanged.
# Validates: Requirements 2.11
func test_stick_deadzone() -> void:
	var deadzone := 0.20
	for_all(
		[Gen.vector2_range(-1.0, 1.0)],
		func(deflection):
			var result = InputSystemScript.apply_deadzone(deflection, deadzone)
			if deflection.length() < deadzone:
				return result == Vector2.ZERO
			return result == deflection
	)


# Feature: cid-mobile-platformer, Property 5: Touch-zone partition
# For any landscape mobile screen size, the Left_Touch_Zone and Right_Touch_Zone
# are disjoint, together cover the full screen, each span the full height, and
# each occupy exactly 50% of the screen width.
# Validates: Requirements 20.3, 20.4
func test_touch_zone_partition() -> void:
	# Landscape screens: width in [480, 3840], height in [320, 2160] with
	# width >= height. Build the size from two independent ranges and enforce
	# landscape by ordering the components.
	var size_gen := func(rng: RandomNumberGenerator) -> Vector2:
		var w := rng.randf_range(480.0, 3840.0)
		var h := rng.randf_range(320.0, 2160.0)
		return Vector2(max(w, h), min(w, h))

	for_all(
		[size_gen],
		func(screen_size):
			var left: Rect2 = InputSystemScript.left_touch_zone(screen_size)
			var right: Rect2 = InputSystemScript.right_touch_zone(screen_size)
			var half: float = screen_size.x * 0.5

			# Left zone: anchored at origin, exactly 50% width, full height.
			if not (left.position.x == 0.0 and left.position.y == 0.0):
				return false
			if not is_equal_approx(left.size.x, half):
				return false
			if not is_equal_approx(left.size.y, screen_size.y):
				return false

			# Right zone: anchored at horizontal center, full height, reaching
			# the right edge.
			if not (right.position.x == half and right.position.y == 0.0):
				return false
			if not is_equal_approx(right.size.y, screen_size.y):
				return false
			if not is_equal_approx(right.position.x + right.size.x, screen_size.x):
				return false

			# Each occupies exactly 50% of screen width.
			if not is_equal_approx(left.size.x, half):
				return false
			if not is_equal_approx(right.size.x, half):
				return false
			if not (is_equal_approx(left.size.x, right.size.x)):
				return false

			# Disjoint and contiguous: left ends exactly where right begins, and
			# together they span the full width.
			if not is_equal_approx(left.end.x, right.position.x):
				return false
			if not is_equal_approx(left.size.x + right.size.x, screen_size.x):
				return false

			return true
	)


# Feature: cid-mobile-platformer, Property 2: Tap/Hold classification boundary
# For any press duration d ms, classify_press(d) returns TAP iff d < 200 and
# HOLD iff d >= 200; a TAP emits the Grapple action and a HOLD emits Interact.
# Validates: Requirements 2.5, 2.6
func test_tap_hold_classification_boundary() -> void:
	# Generate durations across the full plausible range, oversampling values
	# near the 200 ms boundary where the classification flips.
	var duration_gen := func(rng: RandomNumberGenerator) -> float:
		if rng.randi_range(0, 3) == 0:
			return rng.randf_range(195.0, 205.0)
		return rng.randf_range(0.0, 1000.0)

	watch_signals(_input_system)

	for_all(
		[duration_gen],
		func(d):
			var is_tap: bool = d < 200.0
			var expected_kind: int = Types.PressKind.TAP if is_tap else Types.PressKind.HOLD
			if InputSystemScript.classify_press(d) != expected_kind:
				return false

			# Emitting the press action must fire exactly the matching signal.
			var grapple_before: int = get_signal_emit_count(_input_system, "action_grapple")
			var interact_before: int = get_signal_emit_count(_input_system, "action_interact")
			_input_system.emit_press_action(d)
			var grapple_after: int = get_signal_emit_count(_input_system, "action_grapple")
			var interact_after: int = get_signal_emit_count(_input_system, "action_interact")

			if is_tap:
				return grapple_after == grapple_before + 1 and interact_after == interact_before
			return interact_after == interact_before + 1 and grapple_after == grapple_before
	)
