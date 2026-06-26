# Integration smoke test for room-to-room traversal across the vertical slice's
# three Rooms (Req 14.1): the launch tutorial, the grapple+NPC room, and the
# combined launch+grapple+collectible room. Rather than a manual play-through,
# this drives the live SceneManager autoload script (autoloads/scene_manager.gd)
# through its `transition_to_room` coroutine and asserts, end-to-end against the
# scene tree, that:
#
#   * each of the three Room PackedScenes loads and instantiates without error, and
#   * a sequential traversal room1 -> room2 -> room3 completes for every Room,
#     with `room_loaded` / `room_transition_finished` carrying each destination
#     path, the SceneManager's current Room reflecting each destination, and no
#     transition left in progress at the end (Req 14.5-14.8).
#
# A fresh SceneManager instance is used with minimum-band fades so the coroutines
# resolve quickly while staying inside the [0.2, 0.5] s requirement band. A fake
# Player CharacterBody2D in the `player` group is added to the tree so the Rooms'
# entry/position-player paths (and the SceneManager's entry positioning) run
# against a discoverable Player (Req 19.7). The real gameplay autoloads (GameState,
# etc.) are present in the GUT run, and on a plain Room load none of them fire SFX,
# so the traversal stays free of unrelated push_error trips.
extends GutTest

const SceneManagerScript = preload("res://autoloads/scene_manager.gd")

# The three Rooms of the vertical slice, in traversal order (Req 14.1-14.4).
const ROOM_1: String = "res://scenes/room_launch_tutorial.tscn"
const ROOM_2: String = "res://scenes/room_grapple_npc.tscn"
const ROOM_3: String = "res://scenes/room_combined_collectible.tscn"

# Per-Room entry locations the SceneManager positions the Player at (Req 14.6).
const ENTRY_1: Vector2 = Vector2(40.0, 120.0)
const ENTRY_2: Vector2 = Vector2(40.0, 120.0)
const ENTRY_3: Vector2 = Vector2(40.0, 120.0)

var _sm: Node = null
var _player: CharacterBody2D = null

# Destination paths captured from each lifecycle signal, in firing order, so the
# traversal sequence can be asserted deterministically.
var _loaded_paths: Array = []
var _finished_paths: Array = []


func before_each() -> void:
	_sm = SceneManagerScript.new()
	# Minimum-band fades keep each transition coroutine quick while staying inside
	# the [0.2, 0.5] s requirement band (Req 14.5, 14.7).
	_sm.fade_out_seconds = SceneManagerScript.MIN_FADE_SECONDS
	_sm.fade_in_seconds = SceneManagerScript.MIN_FADE_SECONDS
	add_child_autofree(_sm)

	# A discoverable Player so the SceneManager's entry positioning and the Rooms'
	# position-player paths run (located via the `player` group, Req 19.7).
	_player = CharacterBody2D.new()
	_player.add_to_group(SceneManagerScript.PLAYER_GROUP)
	add_child_autofree(_player)

	_loaded_paths = []
	_finished_paths = []
	_sm.room_loaded.connect(func(p: String) -> void: _loaded_paths.append(p))
	_sm.room_transition_finished.connect(func(p: String) -> void: _finished_paths.append(p))

	watch_signals(_sm)


func after_each() -> void:
	# Never leave the shared scene tree paused, and free the Room instance the last
	# transition parented outside the autofreed manager so no orphan lingers.
	if get_tree() != null:
		get_tree().paused = false
	if is_instance_valid(_sm) and is_instance_valid(_sm._current_room):
		_sm._current_room.queue_free()
		_sm._current_room = null


# --- Each Room scene loads and instantiates (Req 14.1) -----------------------

# Validates: Requirements 14.1
# Every Room of the vertical slice loads as a PackedScene and instantiates without
# error, confirming the three Rooms are present and well-formed before traversal.
func test_each_room_scene_loads_and_instantiates() -> void:
	for path in [ROOM_1, ROOM_2, ROOM_3]:
		var packed: PackedScene = load(path) as PackedScene
		assert_not_null(packed, "Room PackedScene loads: %s (Req 14.1)" % path)
		if packed != null:
			var instance: Node = packed.instantiate()
			assert_not_null(instance, "Room instantiates without error: %s (Req 14.1)" % path)
			if instance != null:
				instance.free()


# --- End-to-end traversal room1 -> room2 -> room3 (Req 14.5-14.8) ------------

# Validates: Requirements 14.1
# Traversing the three Rooms in sequence via transition_to_room completes each
# transition end-to-end: every destination loads and the transition finishes with
# the destination path, the SceneManager's current Room reflects each destination,
# and no transition is in progress between or after the hops (Req 14.5-14.8).
func test_room_to_room_traversal_completes_end_to_end() -> void:
	assert_false(_sm.is_transitioning(),
		"no transition is in progress before traversal begins (Req 14.8)")

	await _transition_and_assert(ROOM_1, ENTRY_1)
	await _transition_and_assert(ROOM_2, ENTRY_2)
	await _transition_and_assert(ROOM_3, ENTRY_3)

	# Every Room reported a load and a finished transition, in traversal order.
	assert_eq(_loaded_paths, [ROOM_1, ROOM_2, ROOM_3],
		"each Room loads once, in traversal order (Req 14.6)")
	assert_eq(_finished_paths, [ROOM_1, ROOM_2, ROOM_3],
		"each transition finishes once, in traversal order (Req 14.7)")
	assert_false(_sm.is_transitioning(),
		"no transition is in progress after the traversal completes (Req 14.8)")


# Run a single hop to [param room_path] and assert it lands cleanly: the
# transition resolves, the current Room is the destination, and no transition is
# left in flight before the next hop.
func _transition_and_assert(room_path: String, entry: Vector2) -> void:
	await _sm.transition_to_room(room_path, entry)

	assert_false(_sm.is_transitioning(),
		"transition to %s is complete, none in progress (Req 14.8)" % room_path)
	assert_true(is_instance_valid(_sm._current_room),
		"a current Room is loaded after transitioning to %s (Req 14.6)" % room_path)
	assert_eq(_sm._current_room.scene_file_path, room_path,
		"the current Room reflects the destination %s (Req 14.6)" % room_path)
