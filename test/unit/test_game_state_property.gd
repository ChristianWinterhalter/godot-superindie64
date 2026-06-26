# Property tests for GameState pure decision functions (Req 15, 16).
# Each test exercises a single named correctness property via the PropertyTest
# harness (test/property_test.gd) across >=100 generated cases.
extends PropertyTest

const GameStateScript = preload("res://autoloads/game_state.gd")


# Feature: cid-mobile-platformer, Property 33: Respawn resets velocity
# Validates: Requirements 15.7
func test_respawn_resets_velocity_and_restores_input() -> void:
	for_all([Gen.vector2_range(-10000.0, 10000.0)], func(loc: Vector2) -> bool:
		var state: Dictionary = GameStateScript.compute_respawn_state(loc)
		return (state["velocity"] == Vector2.ZERO
			and state["position"] == loc
			and state["input_enabled"] == true)
	)


# Feature: cid-mobile-platformer, Property 34: Single death per processing window
# Validates: Requirements 15.8
func test_single_death_per_processing_window() -> void:
	for_all(
		[Gen.int_range(1, 50)],
		func(contact_count: int) -> bool:
			# Simulate a window of `contact_count` hazard contacts. The death flag
			# starts false; the first contact that begins a death sets it true, and
			# every later contact must be ignored so exactly one death is triggered.
			var death_processing: bool = false
			var deaths: int = 0
			for _i in range(contact_count):
				if GameStateScript.begin_death(death_processing):
					deaths += 1
					death_processing = true
			# Exactly one death across the whole window, plus the direct guard
			# invariants: a contact while processing is ignored, otherwise allowed.
			return deaths == 1 \
				and GameStateScript.begin_death(true) == false \
				and GameStateScript.begin_death(false) == true
	)


# Feature: cid-mobile-platformer, Property 35: Collectible idempotence
# Validates: Requirements 16.1, 16.3, 16.4
func test_collectible_idempotence() -> void:
	for_all(
		[
			Gen.ascii_string(1, 16),
			Gen.int_range(1, 10),
			Gen.array_of(Gen.ascii_string(1, 16), 0, 5),
		],
		func(collectible_id: String, repeat_count: int, other_ids: Array) -> bool:
			# Build a pre-populated set of other (distinct) collected ids, excluding
			# the id under test so the first overlap is genuinely a fresh collection.
			var initial: Dictionary = {}
			for other_id in other_ids:
				if other_id != collectible_id:
					initial[other_id] = true
			var baseline_keys: Array = initial.keys()
			baseline_keys.sort()

			# First overlap: must mark the id collected and add it to the set.
			var first: Dictionary = GameStateScript.mark_collected(initial, collectible_id)
			var after_first: Dictionary = first["collected"]
			if first["newly_collected"] != true:
				return false
			if not after_first.has(collectible_id):
				return false
			# The original set must be untouched (pure function returns a copy).
			if initial.has(collectible_id):
				return false

			var expected_keys: Array = after_first.keys()
			expected_keys.sort()

			# Subsequent overlaps: all no-ops that leave the set unchanged.
			var current: Dictionary = after_first
			for _i in range(repeat_count):
				var outcome: Dictionary = GameStateScript.mark_collected(current, collectible_id)
				if outcome["newly_collected"] != false:
					return false
				current = outcome["collected"]
				var current_keys: Array = current.keys()
				current_keys.sort()
				if current_keys != expected_keys:
					return false

			return true
	)


# Feature: cid-mobile-platformer, Property 36: Collectible persistence across session events
# Validates: Requirements 16.5
func test_collectible_persists_across_session_events() -> void:
	# Generate a set of to-be-collected ids (range 0-50) and a disjoint set of
	# never-collected ids (range 51-100), a number of room re-entries, and a room
	# entry location. The collected set is owned by the GameState instance and must
	# survive room re-entry and respawn for the whole session (only reset_session
	# clears it).
	for_all(
		[
			Gen.array_of(Gen.int_range(0, 50), 0, 8),
			Gen.array_of(Gen.int_range(51, 100), 0, 8),
			Gen.int_range(1, 4),
			Gen.vector2_range(-1000.0, 1000.0),
		],
		func(collected_nums: Array, uncollected_nums: Array, reentries: int, loc: Vector2) -> bool:
			# Instantiate WITHOUT adding to the scene tree: _ready (which would wire
			# collectible_collected -> AudioManager.play_sfx) never runs, so emitting
			# the collection signal stays a no-op and produces no push_error. The
			# instance methods used here all tolerate a null tree.
			var gs: Node = autofree(GameStateScript.new())

			# Collect the chosen ids via the public collection API.
			var collected_ids: Array = []
			for n in collected_nums:
				var id: String = "c_%d" % n
				if not collected_ids.has(id):
					collected_ids.append(id)
				gs.try_collect(id)

			var uncollected_ids: Array = []
			for n in uncollected_nums:
				var id: String = "u_%d" % n
				if not uncollected_ids.has(id):
					uncollected_ids.append(id)

			# Simulate session events that must NOT clear the collected set:
			# repeated room re-entry plus a respawn-style flow (checkpoint set +
			# respawn-location resolution). enter_room clears only the per-room
			# checkpoint, never the collected set (Req 16.5).
			for _i in range(reentries):
				gs.enter_room(loc)
				gs.set_checkpoint(loc)
				# Respawn resolution touches no collectible state.
				gs.get_respawn_location()
				gs.enter_room(loc)

			# Every previously collected id is still collected; the disjoint set
			# remains uncollected.
			for id in collected_ids:
				if not gs.is_collected(id):
					return false
			for id in uncollected_ids:
				if gs.is_collected(id):
					return false

			# Sanity sub-check: a brand-new session clears the collected set.
			gs.reset_session()
			for id in collected_ids:
				if gs.is_collected(id):
					return false

			return true
	)


# Feature: cid-mobile-platformer, Property 32: Respawn location is last checkpoint
# Validates: Requirements 15.3, 15.4, 15.5
func test_respawn_location_resolution() -> void:
	for_all(
		[
			Gen.boolean(),
			Gen.vector2_range(-10000.0, 10000.0),
			Gen.vector2_range(-10000.0, 10000.0),
		],
		func(has_checkpoint: bool, checkpoint_location: Vector2, room_entry_location: Vector2) -> bool:
			var resolved: Vector2 = GameStateScript.resolve_respawn_location(
				has_checkpoint, checkpoint_location, room_entry_location)
			var expected: Vector2 = checkpoint_location if has_checkpoint else room_entry_location
			return resolved == expected
	)
