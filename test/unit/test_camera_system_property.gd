# Property tests for CameraSystem (Req 4).
# Shared across spec tasks 4.2/4.3/4.4/4.5 — each adds its own `test_*` function.
extends PropertyTest


# Feature: cid-mobile-platformer, Property 8: Screenshake bounds and settling
# Validates: Requirements 4.3, 4.6
#
# For any requested duration/magnitude (including out-of-range values) and seed,
# after clamping to the supported ranges (duration [0.05, 2.0] s, magnitude
# [1, 32] px), the screenshake offset magnitude at any elapsed time within the
# clamped duration never exceeds the clamped magnitude, and the offset is exactly
# Vector2.ZERO at and after the duration completes.
func test_screenshake_bounds_and_settling() -> void:
	var epsilon: float = 0.0001
	for_all(
		[
			Gen.float_range(-1.0, 5.0),   # requested duration (incl. out-of-range)
			Gen.float_range(-5.0, 64.0),  # requested magnitude (incl. out-of-range)
			Gen.int_range(0, 100000),     # deterministic seed
			Gen.float_range(0.0, 1.5),    # elapsed fraction of clamped duration
		],
		func(req_duration: float, req_magnitude: float, seed_value: int, frac: float) -> bool:
			var clamped: Dictionary = CameraSystem.clamp_shake_params(req_duration, req_magnitude)
			var duration: float = clamped["duration"]
			var magnitude: float = clamped["magnitude"]

			var elapsed: float = frac * duration
			var off: Vector2 = CameraSystem.screenshake_offset(elapsed, duration, magnitude, seed_value)

			if elapsed >= duration:
				# At and after completion the offset must settle to exactly zero (Req 4.6).
				return off == Vector2.ZERO
			# While active the offset magnitude never exceeds the clamped magnitude (Req 4.3).
			return off.length() <= magnitude + epsilon
	)


# Feature: cid-mobile-platformer, Property 6: Camera follow lag bound
#
# Validates: Requirements 4.1
#
# For any sequence of Player target positions, stepping the camera frame by frame
# with compute_follow_position keeps the camera within MAX_FOLLOW_LAG_PX (32 px)
# of the target after every step (the per-frame clamp guarantees the bound while
# the Player is moving).
func test_camera_follow_lag_bound() -> void:
	var max_lag: float = CameraSystem.MAX_FOLLOW_LAG_PX
	var smoothing_rate: float = 16.0
	var delta: float = 1.0 / 60.0
	# Allow a tiny epsilon for floating point error in the clamp/normalize math.
	var epsilon: float = 1e-3

	# A starting camera position plus a non-empty sequence of target positions.
	var start_gen := Gen.vector2_range(-2000.0, 2000.0)
	var targets_gen := Gen.array_of(Gen.vector2_range(-2000.0, 2000.0), 1, 30)

	for_all([start_gen, targets_gen], func(start_cam: Vector2, targets: Array) -> bool:
		var camera_pos: Vector2 = start_cam
		for target in targets:
			var target_pos: Vector2 = target
			camera_pos = CameraSystem.compute_follow_position(
				camera_pos, target_pos, delta, smoothing_rate, max_lag)
			if (camera_pos - target_pos).length() > max_lag + epsilon:
				return false
		return true
	)


# Feature: cid-mobile-platformer, Property 7: Camera convergence when stationary
# Validates: Requirements 4.2
# For any initial camera offset from a fixed stationary target, after simulating
# 0.5 s (30 frames at 1/60 s) of follow steps with the target held fixed, the
# camera position is within 1 px of the target.
func test_camera_convergence_when_stationary() -> void:
	var target_gen := Gen.vector2_range(-1000.0, 1000.0)
	var offset_gen := Gen.vector2_range(-500.0, 500.0)
	for_all([target_gen, offset_gen], func(target_pos: Vector2, offset: Vector2) -> bool:
		var camera_pos: Vector2 = target_pos + offset
		var delta: float = 1.0 / 60.0
		var frames: int = int(round(CameraSystem.CONVERGE_TIME_SECONDS / delta))
		for _i in range(frames):
			camera_pos = CameraSystem.compute_follow_position(
				camera_pos, target_pos, delta,
				16.0, CameraSystem.MAX_FOLLOW_LAG_PX)
		return (camera_pos - target_pos).length() <= CameraSystem.CONVERGE_TOLERANCE_PX
	)


# Feature: cid-mobile-platformer, Property 9: Screenshake parameter clamping
# Validates: Requirements 4.4
#
# For any requested duration and magnitude (spanning values below, within, and
# above the supported ranges), clamp_shake_params returns a duration within
# [0.05, 2.0] s and a magnitude within [1, 32] px. When a request falls below the
# range minimum the result equals exactly that minimum, and when it falls above
# the range maximum the result equals exactly that maximum.
func test_screenshake_parameter_clamping() -> void:
	var d_min: float = CameraSystem.SHAKE_DURATION_MIN
	var d_max: float = CameraSystem.SHAKE_DURATION_MAX
	var m_min: float = CameraSystem.SHAKE_MAGNITUDE_MIN
	var m_max: float = CameraSystem.SHAKE_MAGNITUDE_MAX

	for_all(
		[
			Gen.float_range(-5.0, 10.0),   # requested duration (incl. out-of-range)
			Gen.float_range(-10.0, 64.0),  # requested magnitude (incl. out-of-range)
		],
		func(req_duration: float, req_magnitude: float) -> bool:
			var clamped: Dictionary = CameraSystem.clamp_shake_params(req_duration, req_magnitude)
			var duration: float = clamped["duration"]
			var magnitude: float = clamped["magnitude"]

			# Clamped values must lie within the supported ranges.
			if duration < d_min or duration > d_max:
				return false
			if magnitude < m_min or magnitude > m_max:
				return false

			# Out-of-range requests must equal exactly the nearest range bound.
			if req_duration < d_min and duration != d_min:
				return false
			if req_duration > d_max and duration != d_max:
				return false
			if req_magnitude < m_min and magnitude != m_min:
				return false
			if req_magnitude > m_max and magnitude != m_max:
				return false

			return true
	)
