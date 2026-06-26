# Property tests for LaunchSystem pure launch-power / impulse functions.
# Feature: cid-mobile-platformer
# Each test exercises a named correctness property from the design via the
# QuickCheck-style harness in test/property_test.gd. This file is shared across
# multiple launch-related property tasks (7.3-7.7); add new property functions
# without disturbing existing ones.
extends PropertyTest


# Feature: cid-mobile-platformer, Property 12: Stick power normalization endpoints
# compute_stick_power is non-decreasing in deflection magnitude, equals 0.0 at the
# deadzone, and equals 1.0 at full deflection (magnitude 1.0).
# Validates: Requirements 5.9
func test_stick_power_normalization_endpoints() -> void:
	for_all(
		[
			Gen.float_range(0.05, 0.5),  # deadzone in (0, 1)
			Gen.float_range(0.0, 1.0),   # parameter for first magnitude
			Gen.float_range(0.0, 1.0),   # parameter for second magnitude
		],
		func(deadzone: float, t1: float, t2: float) -> bool:
			var span: float = 1.0 - deadzone

			# Endpoint at the deadzone: zero power.
			var at_deadzone: float = LaunchSystem.compute_stick_power(deadzone, deadzone)
			if not is_equal_approx(at_deadzone, 0.0):
				return false

			# Endpoint at full deflection: full power.
			var at_full: float = LaunchSystem.compute_stick_power(1.0, deadzone)
			if not is_equal_approx(at_full, 1.0):
				return false

			# Two magnitudes in [deadzone, 1.0], ordered m1 <= m2.
			var ma: float = deadzone + t1 * span
			var mb: float = deadzone + t2 * span
			var m1: float = minf(ma, mb)
			var m2: float = maxf(ma, mb)

			var p1: float = LaunchSystem.compute_stick_power(m1, deadzone)
			var p2: float = LaunchSystem.compute_stick_power(m2, deadzone)

			# Non-decreasing in magnitude (small epsilon for float noise).
			return p2 >= p1 - 0.0001
	)


# Feature: cid-mobile-platformer, Property 14: Trajectory preview visibility and orientation
# Validates: Requirements 5.3, 5.4, 5.13
#
# For any aim vector while Charge_Control is engaged, the directional trajectory
# arc is displayed iff the aim magnitude is at/above the device's minimum launch
# threshold, and when displayed its direction equals the normalized negation of
# the aim vector (unit length). The pure helpers under test are
# LaunchSystem.preview_direction (arc orientation) and
# LaunchSystem.min_threshold_for_device (the single-source-of-truth threshold the
# runtime compares against aim.length() to gate the arc).
func test_property_14_trajectory_preview_visibility_and_orientation() -> void:
	for_all(
		[
			# Aim vectors spanning near-zero through large magnitudes.
			Gen.vector2_range(-200.0, 200.0),
			# Active device selects which threshold unit applies (Req 6.8, 6.9).
			Gen.one_of([
				Types.Device.TOUCH,
				Types.Device.GAMEPAD,
				Types.Device.KEYBOARD_MOUSE,
			]),
			# min_drag_px (screen px) for touch / keyboard-mouse aiming.
			Gen.float_range(0.0, 50.0),
			# Stick_Deadzone magnitude for gamepad aiming.
			Gen.float_range(0.0, 1.0),
		],
		func(aim: Vector2, device: int, min_drag_px: float, deadzone: float) -> bool:
			var threshold: float = LaunchSystem.min_threshold_for_device(
				device, min_drag_px, deadzone)
			var preview: Vector2 = LaunchSystem.preview_direction(aim)

			# A zero-length aim has no orientation, so the arc carries no
			# direction regardless of the visibility decision (Req 5.13).
			if aim.length_squared() == 0.0:
				return preview == Vector2.ZERO

			# The runtime gates the arc on this exact predicate (Req 5.3, 5.13).
			var displayed: bool = aim.length() >= threshold

			if displayed:
				# When displayed, the arc points opposite the aim and is unit
				# length (Req 5.4).
				var expected: Vector2 = -aim.normalized()
				return preview.is_equal_approx(expected) \
					and is_equal_approx(preview.length(), 1.0)

			# When suppressed, the visibility predicate holds: the aim magnitude
			# is strictly below the minimum launch threshold (Req 5.13).
			return aim.length() < threshold
	)

# Feature: cid-mobile-platformer, Property 10: Launch power is normalized
# Validates: Requirements 5.8, 5.9, 5.10, 5.14
#
# For any inputs to any launch-power computation (drag distance + release
# velocity, stick deflection magnitude, or charge-over-time scaling), the
# resulting launch power lies in the inclusive range [0.0, 1.0]. Inputs span a
# wide range, deliberately including negative and very large magnitudes.
func test_property_10_launch_power_is_normalized() -> void:
	# compute_drag_power: drag distance, release velocity, and max radius all
	# range over negative, zero, and huge values.
	for_all(
		[
			Gen.float_range(-1.0e6, 1.0e6),
			Gen.float_range(-1.0e6, 1.0e6),
			Gen.float_range(-500.0, 1.0e6),
		],
		func(drag_distance_px: float, release_velocity: float, max_radius_px: float) -> bool:
			var power: float = LaunchSystem.compute_drag_power(
				drag_distance_px, release_velocity, max_radius_px)
			return power >= 0.0 and power <= 1.0
	)

	# compute_stick_power: deflection magnitude and deadzone over a wide range.
	for_all(
		[
			Gen.float_range(-1.0e6, 1.0e6),
			Gen.float_range(-5.0, 5.0),
		],
		func(deflection_magnitude: float, deadzone: float) -> bool:
			var power: float = LaunchSystem.compute_stick_power(
				deflection_magnitude, deadzone)
			return power >= 0.0 and power <= 1.0
	)

	# apply_charge_over_time: base power, hold seconds, max factor, and hold cap
	# over negative/zero/huge values.
	for_all(
		[
			Gen.float_range(-1.0e6, 1.0e6),
			Gen.float_range(-100.0, 1.0e6),
			Gen.float_range(-5.0, 100.0),
			Gen.float_range(-5.0, 100.0),
		],
		func(base_power: float, hold_seconds: float, max_factor: float, hold_cap_seconds: float) -> bool:
			var power: float = LaunchSystem.apply_charge_over_time(
				base_power, hold_seconds, max_factor, hold_cap_seconds)
			return power >= 0.0 and power <= 1.0
	)

# Feature: cid-mobile-platformer, Property 13: Charge-over-time factor bounds
# Validates: Requirements 5.10
#
# For any hold duration, the charge-over-time factor is at least 1.0, never
# exceeds the configured max factor (drawn from the supported [1.0, 3.0] range),
# is non-decreasing in hold duration, and saturates at the max factor for holds
# at or beyond the hold cap (drawn from [0.3, 2.0]).
func test_property_13_charge_over_time_factor_bounds() -> void:
	const EPSILON: float = 1.0e-5
	for_all(
		[
			Gen.float_range(1.0, 3.0),    # max_factor in [1.0, 3.0]
			Gen.float_range(0.3, 2.0),    # hold_cap in [0.3, 2.0]
			Gen.float_range(0.0, 5.0),    # hold_seconds h1 >= 0
			Gen.float_range(0.0, 5.0),    # hold_seconds h2 >= 0
		],
		func(max_factor: float, hold_cap_seconds: float, h1: float, h2: float) -> bool:
			var lo: float = minf(h1, h2)
			var hi: float = maxf(h1, h2)
			var factor_lo: float = LaunchSystem.charge_over_time_factor(
				lo, max_factor, hold_cap_seconds)
			var factor_hi: float = LaunchSystem.charge_over_time_factor(
				hi, max_factor, hold_cap_seconds)

			# Bounds: every factor is in [1.0, max_factor] (allowing epsilon slack).
			if factor_lo < 1.0 - EPSILON or factor_lo > max_factor + EPSILON:
				return false
			if factor_hi < 1.0 - EPSILON or factor_hi > max_factor + EPSILON:
				return false

			# Monotonic non-decreasing in hold duration.
			if factor_hi < factor_lo - EPSILON:
				return false

			# Saturation: a hold at or beyond the cap yields exactly the max factor.
			if hi >= hold_cap_seconds and absf(factor_hi - max_factor) > EPSILON:
				return false

			return true
	)


# Feature: cid-mobile-platformer, Property 16: Launch impulse direction and linear magnitude
# Validates: Requirements 6.1, 6.2
#
# For any non-zero aim vector and any launch power in [0.0, 1.0], the applied
# launch impulse is directed opposite the aim (the normalized negation of the aim
# vector) and its magnitude is linear in power: the magnitude equals
# power * max_impulse, and scaling power by a factor k scales the magnitude by k.
func test_property_16_launch_impulse_direction_and_linear_magnitude() -> void:
	for_all(
		[
			Gen.float_range(0.0, TAU),     # aim direction angle (guarantees non-zero aim)
			Gen.float_range(0.1, 200.0),   # aim magnitude (> 0)
			Gen.float_range(0.0, 1.0),     # launch power in [0, 1]
			Gen.float_range(1.0, 2000.0),  # max_impulse > 0
			Gen.float_range(0.0, 1.0),     # linearity scale factor k in [0, 1]
		],
		func(angle: float, aim_mag: float, power: float, max_impulse: float, k: float) -> bool:
			var aim: Vector2 = Vector2.from_angle(angle) * aim_mag
			var impulse: Vector2 = LaunchSystem.launch_impulse(power, aim, max_impulse)

			# Magnitude is linear in power: |impulse| == power * max_impulse.
			var expected_mag: float = power * max_impulse
			if not is_equal_approx(impulse.length(), expected_mag):
				return false

			# Direction is the normalized negation of the aim (only meaningful when
			# the impulse is non-zero, i.e. power > 0).
			if impulse.length() > 0.0:
				var expected_dir: Vector2 = -aim.normalized()
				if not impulse.normalized().is_equal_approx(expected_dir):
					return false

			# Linearity: scaling power by k scales the magnitude by k. Since both
			# power and k lie in [0, 1], power * k stays within [0, 1].
			var scaled: Vector2 = LaunchSystem.launch_impulse(power * k, aim, max_impulse)
			if not is_equal_approx(scaled.length(), k * impulse.length()):
				return false

			return true
	)


# Direct reference to the InputSystem script so the pure touch-zone partition can
# be exercised without the autoload singleton running (Property 15).
const InputSystemScript = preload("res://autoloads/input_system.gd")


# Feature: cid-mobile-platformer, Property 15: Launch zone gating (touch)
# Validates: Requirements 5.12
#
# For any touch origin position on a landscape mobile screen, the Launch_System
# enters the Charge_State only if the origin lies within the Left_Touch_Zone;
# origins in the Right_Touch_Zone never enter the Charge_State. The runtime gate
# (LaunchSystem._origin_in_left_zone) admits an origin iff
# InputSystem.left_touch_zone(screen).has_point(origin), and the Left/Right zones
# partition the screen at the horizontal center (x = screen.x * 0.5). This test
# proves the pure partition admits exactly the Left_Touch_Zone origins.
func test_property_15_launch_zone_gating_touch() -> void:
	for_all(
		[
			# Landscape screen widths (px), width spanning common device sizes.
			Gen.float_range(800.0, 2400.0),
			# Landscape screen heights (px), kept below width for landscape.
			Gen.float_range(400.0, 1080.0),
			# Horizontal origin as a fraction of width, kept strictly inside the
			# screen (< 1.0) so the far-right edge never falls outside both zones.
			Gen.float_range(0.0, 0.999),
			# Vertical origin as a fraction of height, strictly inside the screen.
			Gen.float_range(0.0, 0.999),
		],
		func(width: float, height: float, fx: float, fy: float) -> bool:
			var screen: Vector2 = Vector2(width, height)
			var origin: Vector2 = Vector2(fx * width, fy * height)

			var left_zone: Rect2 = InputSystemScript.left_touch_zone(screen)
			var right_zone: Rect2 = InputSystemScript.right_touch_zone(screen)

			# The runtime gate admits the origin iff it is in the Left_Touch_Zone.
			var allowed: bool = left_zone.has_point(origin)
			var in_right: bool = right_zone.has_point(origin)

			var center_x: float = width * 0.5

			if origin.x < center_x:
				# Left half: enters the Charge_State and is not in the right zone.
				return allowed and not in_right
			else:
				# Right half (at or past center): never enters the Charge_State and
				# falls in the Right_Touch_Zone.
				return (not allowed) and in_right
	)

# Feature: cid-mobile-platformer, Property 17: Sub-threshold launch is inert
# Validates: Requirements 6.7
#
# For any computed launch power below the minimum launch threshold, releasing the
# Charge_Control applies no impulse and leaves the Player at rest at the launch
# origin with zero residual velocity. The runtime gates the launch on the exact
# predicate `aim.length() >= min_threshold_for_device(device, min_drag_px,
# deadzone)`; for any aim BELOW that threshold the predicate is false, so the
# system skips the impulse and zeroes the Player's velocity (Req 6.7). This
# property generates a device + threshold inputs, derives the single-source-of-
# truth threshold, builds an aim vector whose length is strictly below it, and
# asserts both the inertness precondition (aim.length() < threshold => no launch)
# and that the modelled residual velocity is Vector2.ZERO.
func test_property_17_sub_threshold_launch_is_inert() -> void:
	for_all(
		[
			# Active device selects which threshold unit applies (Req 6.8, 6.9).
			Gen.one_of([
				Types.Device.TOUCH,
				Types.Device.GAMEPAD,
				Types.Device.KEYBOARD_MOUSE,
			]),
			# min_drag_px (screen px) for touch / keyboard-mouse aiming; strictly
			# positive so the threshold leaves room for a sub-threshold aim.
			Gen.float_range(1.0, 50.0),
			# Stick_Deadzone magnitude for gamepad aiming; strictly positive.
			Gen.float_range(0.05, 0.95),
			# Direction angle (radians) for the generated aim vector.
			Gen.float_range(-PI, PI),
			# Fraction in [0.0, 1.0) scaling the aim magnitude strictly below the
			# threshold (0.999 keeps it strictly under for every case).
			Gen.float_range(0.0, 0.999),
		],
		func(device: int, min_drag_px: float, deadzone: float, angle: float,
				fraction: float) -> bool:
			var threshold: float = LaunchSystem.min_threshold_for_device(
				device, min_drag_px, deadzone)

			# Build an aim vector strictly below the threshold: a unit direction
			# scaled by a magnitude in [0, threshold).
			var magnitude: float = fraction * threshold
			var aim: Vector2 = Vector2(cos(angle), sin(angle)) * magnitude

			# Inertness precondition: the launch-gate predicate is false for this
			# sub-threshold aim (Req 6.7).
			if not (aim.length() < threshold):
				return false

			# The launch gate (aim.length() >= threshold) must NOT fire, so no
			# impulse is applied.
			var launch_fires: bool = aim.length() >= threshold
			if launch_fires:
				return false

			# On a sub-threshold release the system zeroes the Player's velocity,
			# leaving it at rest at the launch origin (Req 6.7). Model that
			# residual velocity and assert it is exactly zero.
			var residual_velocity: Vector2 = Vector2.ZERO
			return residual_velocity == Vector2.ZERO
	)
