# Example (GUT) tests for InteractionSystem per-type interactions: chest
# open/collect (Req 8.3), door unlock and locked "cannot open" feedback paths
# (Req 8.4, 8.8), and NPC dialogue start (Req 8.5).
#
# These complement the property tests for the pure selection/toggle functions in
# test_interaction_system_property.gd by exercising the live node behaviour: a
# small scene tree is built with an InteractionSystem, a fake Player in the
# `player` group, and per-type fake Interactable Node2Ds in the `interactable`
# group plus their per-type group. The Interact action is driven via
# `_on_interact_action()` so the nearest-in-range selection (Req 8.1) routes to
# the intended interaction, and signals are watched to assert the emitted events.
#
# Automatic physics processing is disabled on the system under test
# (`set_physics_process(false)`) so the highlight pass never runs implicitly,
# keeping each assertion about a single, intended interaction. The fake
# Interactables are placed within `interaction_range_px` of the Player so they are
# always valid in-range targets.
extends GutTest

const InteractionSystemScript = preload("res://scripts/systems/interaction_system.gd")

var _system: InteractionSystem
var _player: Node2D


func before_each() -> void:
	_system = InteractionSystemScript.new()
	add_child_autofree(_system)
	# Drive behaviour explicitly; no implicit highlight/physics passes.
	_system.set_physics_process(false)

	_player = Node2D.new()
	_player.add_to_group("player")
	_player.global_position = Vector2.ZERO
	add_child_autofree(_player)

	watch_signals(_system)


# --- Fake per-type Interactables --------------------------------------------

# A chest that records open()/collect via an `opened` flag (Req 8.3).
class FakeChest:
	extends Node2D
	var opened := false
	func open() -> void:
		opened = true


# A door that exposes its unlock condition and a `locked` flag toggled by
# unlock() (Req 8.4, 8.8).
class FakeDoor:
	extends Node2D
	var locked := true
	var condition_met := false
	func is_unlock_condition_met() -> bool:
		return condition_met
	func unlock() -> void:
		locked = false


# An NPC that publishes its dialogue id (Req 8.5).
class FakeNpc:
	extends Node2D
	var dialogue_id := ""
	func get_dialogue_id() -> String:
		return dialogue_id


# Register [param node] as an in-range Interactable of the given per-type group.
func _add_interactable(node: Node2D, type_group: String) -> void:
	node.add_to_group("interactable")
	node.add_to_group(type_group)
	add_child_autofree(node)
	# Well within interaction_range_px (24) of the Player at the origin.
	node.global_position = Vector2(10.0, 0.0)


# --- Chest: open and collect (Req 8.3) --------------------------------------

# Validates: Requirements 8.3
# Interacting with an in-range chest opens it (its open() runs) and emits
# chest_opened exactly once carrying the chest node.
func test_interact_chest_opens_and_emits_chest_opened() -> void:
	var chest := FakeChest.new()
	_add_interactable(chest, "chest")

	_system._on_interact_action()

	assert_true(chest.opened, "interacting with a chest should open/collect it")
	assert_signal_emit_count(_system, "chest_opened", 1,
		"opening a chest should emit chest_opened exactly once")
	var params: Array = get_signal_parameters(_system, "chest_opened", 0)
	assert_eq(params[0], chest,
		"chest_opened should carry the chest node that was opened")


# --- Door: unlock when condition holds (Req 8.4) ----------------------------

# Validates: Requirements 8.4
# Interacting with an in-range door whose unlock condition holds unlocks it (its
# unlock() runs, leaving it unlocked) and emits door_unlocked, with no locked
# feedback.
func test_interact_unlockable_door_unlocks_and_emits_door_unlocked() -> void:
	var door := FakeDoor.new()
	door.condition_met = true
	_add_interactable(door, "door")

	_system._on_interact_action()

	assert_false(door.locked, "a door with its condition met should become unlocked")
	assert_signal_emit_count(_system, "door_unlocked", 1,
		"unlocking a door should emit door_unlocked exactly once")
	assert_signal_emit_count(_system, "door_locked_feedback", 0,
		"an unlocked door should not present locked feedback")
	var params: Array = get_signal_parameters(_system, "door_unlocked", 0)
	assert_eq(params[0], door, "door_unlocked should carry the door node")


# --- Door: locked feedback when condition fails (Req 8.4, 8.8) --------------

# Validates: Requirements 8.4, 8.8
# Interacting with an in-range door whose unlock condition does not hold leaves it
# locked and emits door_locked_feedback (the "cannot open" indication), without
# emitting door_unlocked.
func test_interact_locked_door_stays_locked_and_emits_feedback() -> void:
	var door := FakeDoor.new()
	door.condition_met = false
	_add_interactable(door, "door")

	_system._on_interact_action()

	assert_true(door.locked, "a door whose condition is unmet should stay locked")
	assert_signal_emit_count(_system, "door_locked_feedback", 1,
		"a locked door should present 'cannot open' feedback exactly once")
	assert_signal_emit_count(_system, "door_unlocked", 0,
		"a locked door should not emit door_unlocked")
	var params: Array = get_signal_parameters(_system, "door_locked_feedback", 0)
	assert_eq(params[0], door, "door_locked_feedback should carry the door node")


# --- NPC: start associated dialogue (Req 8.5) -------------------------------

# Validates: Requirements 8.5
# Interacting with an in-range NPC requests its associated dialogue, emitting
# npc_dialogue_requested with the NPC's dialogue id.
func test_interact_npc_requests_associated_dialogue() -> void:
	var npc := FakeNpc.new()
	npc.dialogue_id = "elder_intro"
	_add_interactable(npc, "npc")

	_system._on_interact_action()

	assert_signal_emit_count(_system, "npc_dialogue_requested", 1,
		"interacting with an NPC should request dialogue exactly once")
	var params: Array = get_signal_parameters(_system, "npc_dialogue_requested", 0)
	assert_eq(params[0], "elder_intro",
		"npc_dialogue_requested should carry the NPC's dialogue id")
