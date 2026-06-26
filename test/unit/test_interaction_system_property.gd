# Property tests for InteractionSystem (scripts/systems/interaction_system.gd).
# Feature: cid-mobile-platformer
#
# Exercises the pure static selection/toggle functions of InteractionSystem across
# many randomly generated inputs via the QuickCheck-style PropertyTest harness.
extends PropertyTest


# Feature: cid-mobile-platformer, Property 20: Interactable selection
#
# For any Player position and set of Interactables, select_interactable selects
# exactly one nearest valid Interactable within range (exactly one on ties) and
# none (-1) when none is in range; the highlight targets exactly that one.
#
# **Validates: Requirements 8.1, 8.6, 8.7, 8.9**
func test_interactable_selection_selects_exactly_one_nearest_in_range() -> void:
	var player_gen := Gen.vector2_range(-100.0, 100.0)
	var interactables_gen := Gen.array_of(Gen.vector2_range(-150.0, 150.0), 0, 8)
	var range_gen := Gen.float_range(0.0, 200.0)

	var predicate := func(player_pos: Vector2, raw: Array, interaction_range: float) -> bool:
		# Build a typed Array[Vector2] to match the function signature.
		var interactables: Array[Vector2] = []
		for v in raw:
			interactables.append(v)

		var expected := _expected_select(player_pos, interactables, interaction_range)
		var actual := InteractionSystem.select_interactable(player_pos, interactables, interaction_range)

		# 1. The selection matches the independently computed nearest-in-range index.
		if actual != expected:
			return false

		if actual == -1:
			# 2. Returns -1 exactly when no Interactable is within range (Req 8.7, 8.9).
			return not _any_in_range(player_pos, interactables, interaction_range)

		# 3. Otherwise it is a single valid index whose Interactable is in range
		#    (the highlight targets exactly this one) (Req 8.1, 8.6).
		if actual < 0 or actual >= interactables.size():
			return false
		return _in_range(player_pos, interactables[actual], interaction_range)

	for_all([player_gen, interactables_gen, range_gen], predicate)


# Independent reference implementation: collect every in-range candidate, then sort
# by the deterministic tie-break key (distance squared, then y, then x, then index)
# and take the first. A non-positive range selects nothing. This uses a sort rather
# than the implementation's single pass, so it is an independent oracle.
func _expected_select(player_pos: Vector2, interactables: Array[Vector2], interaction_range: float) -> int:
	if interaction_range <= 0.0:
		return -1

	var range_sq := interaction_range * interaction_range
	var candidates: Array = []
	for i in interactables.size():
		var p: Vector2 = interactables[i]
		var d := player_pos.distance_squared_to(p)
		if d <= range_sq:
			candidates.append({"idx": i, "d": d, "y": p.y, "x": p.x})

	if candidates.is_empty():
		return -1

	var cmp := func(a: Dictionary, b: Dictionary) -> bool:
		if a["d"] != b["d"]:
			return a["d"] < b["d"]
		if a["y"] != b["y"]:
			return a["y"] < b["y"]
		if a["x"] != b["x"]:
			return a["x"] < b["x"]
		return a["idx"] < b["idx"]
	candidates.sort_custom(cmp)

	return int(candidates[0]["idx"])


func _in_range(player_pos: Vector2, point: Vector2, interaction_range: float) -> bool:
	if interaction_range <= 0.0:
		return false
	return player_pos.distance_squared_to(point) <= interaction_range * interaction_range


func _any_in_range(player_pos: Vector2, interactables: Array[Vector2], interaction_range: float) -> bool:
	for p in interactables:
		if _in_range(player_pos, p, interaction_range):
			return true
	return false


# Feature: cid-mobile-platformer, Property 21: Lever toggle involution
#
# For any lever state, toggling once flips open<->closed (the result differs from
# the input and equals the other state), and toggling twice returns the original
# state, i.e. toggle_lever is an involution.
#
# **Validates: Requirements 8.2**
func test_lever_toggle_involution() -> void:
	var state_gen: Callable = Gen.one_of([
		InteractionSystem.LeverState.CLOSED,
		InteractionSystem.LeverState.OPEN,
	])
	for_all([state_gen], func(state: int) -> bool:
		var once: int = InteractionSystem.toggle_lever(state)
		var twice: int = InteractionSystem.toggle_lever(once)
		var other: int = InteractionSystem.LeverState.OPEN \
			if state == InteractionSystem.LeverState.CLOSED \
			else InteractionSystem.LeverState.CLOSED
		return once != state and once == other and twice == state
	)
