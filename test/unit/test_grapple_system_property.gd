# Property tests for GrappleSystem pure selection/pendulum functions.
# Feature: cid-mobile-platformer
# Each test exercises a named correctness property from the design via the
# QuickCheck-style harness in test/property_test.gd. This file is shared across
# multiple grapple-related property tasks; add new property functions without
# disturbing existing ones.
extends PropertyTest

# Default maximum grapple range in Internal_Resolution pixels (Req 7.1).
const MAX_RANGE: float = 120.0


# Feature: cid-mobile-platformer, Property 18: Grapple point selection
# For any Player position and set of Grapple_Points, select_grapple_point returns
# the nearest valid point within max range, breaking ties by smallest y, and -1
# when none is in range.
# Validates: Requirements 7.1, 7.4, 7.6, 7.7
func test_grapple_point_selection_property() -> void:
	# In-range/general case: the chosen index matches an independently computed
	# lexicographic minimum over (distance, y) among in-range points.
	for_all(
		[Gen.vector2_range(-300.0, 300.0), Gen.array_of(Gen.vector2_range(-300.0, 300.0), 0, 12)],
		func(player_pos: Variant, raw_points: Variant) -> bool:
			var player: Vector2 = player_pos
			var points: Array[Vector2] = []
			for p in (raw_points as Array):
				points.append(p)

			var range_sq: float = MAX_RANGE * MAX_RANGE
			var expected: int = -1
			var best_dist_sq: float = INF
			var best_y: float = INF
			for i in points.size():
				var d: float = player.distance_squared_to(points[i])
				if d > range_sq:
					continue
				if d < best_dist_sq or (d == best_dist_sq and points[i].y < best_y):
					expected = i
					best_dist_sq = d
					best_y = points[i].y

			var actual: int = GrappleSystem.select_grapple_point(player, points, MAX_RANGE)
			return actual == expected
	)

	# Out-of-range case: when every candidate lies beyond max range, no point is
	# selected (-1).
	var far_case := func(rng: RandomNumberGenerator) -> Variant:
		var player: Vector2 = Vector2(rng.randf_range(-100.0, 100.0), rng.randf_range(-100.0, 100.0))
		var n: int = rng.randi_range(0, 12)
		var points: Array[Vector2] = []
		for _i in range(n):
			var angle: float = rng.randf_range(0.0, TAU)
			var dist: float = rng.randf_range(MAX_RANGE + 1.0, MAX_RANGE + 300.0)
			points.append(player + Vector2(cos(angle), sin(angle)) * dist)
		return [player, points]

	for_all(
		[far_case],
		func(case: Variant) -> bool:
			var arr: Array = case
			var player: Vector2 = arr[0]
			var points: Array[Vector2] = arr[1]
			return GrappleSystem.select_grapple_point(player, points, MAX_RANGE) == -1
	)


# Feature: cid-mobile-platformer, Property 19: Pendulum radius equals attachment distance
# For any Player and Grapple_Point positions, the pendulum swing radius returned by
# pendulum_radius equals the Player-to-point distance at the instant of attachment.
# Validates: Requirements 7.2
func test_pendulum_radius_equals_attachment_distance() -> void:
	for_all(
		[
			Gen.vector2_range(-2000.0, 2000.0),  # player position
			Gen.vector2_range(-2000.0, 2000.0),  # grapple point position
		],
		func(player_pos: Vector2, point: Vector2) -> bool:
			var r: float = GrappleSystem.pendulum_radius(player_pos, point)
			return is_equal_approx(r, player_pos.distance_to(point))
	)
