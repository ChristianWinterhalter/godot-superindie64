# Property tests for Player custom physics (Req 9).
# Shared across spec tasks 5.2/5.3/5.4 — each adds its own `test_*` function.
extends PropertyTest


# Feature: cid-mobile-platformer, Property 24: Charge_State freezes velocity
# Validates: Requirements 9.5
#
# For any sequence of physics frames while the Player is IN the Charge_State,
# the Player velocity remains exactly Vector2.ZERO on every frame. Starting from
# an arbitrary initial velocity, repeatedly stepping the pure velocity
# integrator with charge_state = true (feeding each frame's result back in)
# must yield Vector2.ZERO on every single frame regardless of gravity,
# terminal velocity, drag, or delta.
func test_charge_state_freezes_velocity() -> void:
	for_all(
		[
			Gen.vector2_range(-2000.0, 2000.0),  # arbitrary initial velocity
			Gen.float_range(800.0, 3000.0),      # gravity (Req 9.2 range)
			Gen.float_range(200.0, 1200.0),      # terminal velocity (Req 9.3 range)
			Gen.float_range(100.0, 4000.0),      # horizontal drag (Req 9.4 range)
			Gen.float_range(1.0 / 240.0, 1.0 / 30.0),  # frame delta (valid range)
			Gen.int_range(1, 30),                # number of physics frames
		],
		func(initial_velocity: Vector2, gravity: float, terminal_velocity: float,
				horizontal_drag: float, delta: float, frames: int) -> bool:
			var velocity: Vector2 = initial_velocity
			for _i in range(frames):
				velocity = Player.step_velocity(
					velocity, true, gravity, terminal_velocity, horizontal_drag, delta)
				# Every frame in the Charge_State must hold velocity at exactly zero.
				if velocity != Vector2.ZERO:
					return false
			return true
	)


# Feature: cid-mobile-platformer, Property 23: Horizontal drag decays to zero without sign flip
# Validates: Requirements 9.4
#
# For any horizontal velocity while NOT in Charge_State, a physics frame reduces
# horizontal speed by the drag deceleration toward zero and never reverses its
# direction (clamping at zero rather than overshooting).
func test_horizontal_drag_decays_to_zero_without_sign_flip() -> void:
	var generators := [
		Gen.float_range(-2000.0, 2000.0),  # initial horizontal velocity vx (px/s)
		Gen.float_range(-2000.0, 2000.0),  # initial vertical velocity vy (px/s)
		Gen.float_range(800.0, 3000.0),    # gravity (px/s^2), Req 9.2 range
		Gen.float_range(200.0, 1200.0),    # terminal_velocity (px/s), Req 9.3 range
		Gen.float_range(100.0, 4000.0),    # horizontal_drag (px/s^2), Req 9.4 range
		Gen.float_range(1.0 / 240.0, 1.0 / 30.0),  # delta (s)
	]

	for_all(generators, func(
			vx: float,
			vy: float,
			gravity: float,
			terminal_velocity: float,
			horizontal_drag: float,
			delta: float) -> bool:
		var velocity := Vector2(vx, vy)
		var result := Player.step_velocity(
			velocity, false, gravity, terminal_velocity, horizontal_drag, delta)
		var old_x := velocity.x
		var new_x := result.x

		# Magnitude never increases: drag only decays horizontal speed (Req 9.4).
		if absf(new_x) > absf(old_x):
			return false

		# Direction never reverses: the new value is zero or shares the old sign.
		if new_x != 0.0 and signf(new_x) != signf(old_x):
			return false

		# When the drag step can fully cancel the speed, the result clamps exactly
		# to zero rather than overshooting past it (Req 9.4).
		var drag_step := horizontal_drag * delta
		if absf(old_x) <= drag_step:
			return new_x == 0.0

		return true
	)


# Feature: cid-mobile-platformer, Property 22: Gravity accumulation and terminal-velocity clamp
# Validates: Requirements 9.2, 9.3
#
# For any sequence of physics frames while NOT in Charge_State, downward (+y)
# velocity increases by gravity each frame and is clamped so downward speed never
# exceeds terminal velocity.
func test_gravity_accumulation_and_terminal_velocity_clamp() -> void:
	var generators := [
		Gen.float_range(800.0, 3000.0),    # gravity (px/s^2), Req 9.2 range
		Gen.float_range(200.0, 1200.0),    # terminal_velocity (px/s), Req 9.3 range
		Gen.float_range(100.0, 4000.0),    # horizontal_drag (px/s^2), Req 9.4 range
		Gen.float_range(1.0 / 120.0, 1.0 / 30.0),  # delta (s)
		Gen.vector2_range(-800.0, 800.0),  # initial velocity (px/s)
		Gen.int_range(1, 30),              # number of physics frames to simulate
	]

	for_all(generators, func(
			gravity: float,
			terminal_velocity: float,
			horizontal_drag: float,
			delta: float,
			initial_velocity: Vector2,
			frame_count: int) -> bool:
		var epsilon := 1e-3
		var velocity := initial_velocity
		for _frame in range(frame_count):
			var prev_y := velocity.y
			velocity = Player.step_velocity(
				velocity, false, gravity, terminal_velocity, horizontal_drag, delta)

			# Clamp invariant: downward speed never exceeds terminal velocity (Req 9.3).
			if velocity.y > terminal_velocity + epsilon:
				return false

			# Accumulation invariant: each frame the downward velocity is the
			# previous value plus gravity*delta, clamped at terminal velocity
			# (Req 9.2). This equals min(prev + g*dt, terminal) in all cases.
			var expected_y: float = min(prev_y + gravity * delta, terminal_velocity)
			if absf(velocity.y - expected_y) > epsilon:
				return false

		return true
	)
