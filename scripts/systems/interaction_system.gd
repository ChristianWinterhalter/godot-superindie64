# InteractionSystem (scene-local gameplay node)
# Purpose: Owns the object-interaction mechanic for Cid (Req 8): selecting the
# Interactable an Interact action targets, performing the per-type interaction,
# and driving the interaction highlight. When an Interact Game_Action occurs while
# the Player is within interaction range of one or more Interactables, exactly one
# interaction is triggered — the nearest valid Interactable in range, with ties
# broken deterministically so precisely one is chosen (Req 8.1); when no valid
# Interactable is in range nothing is triggered (Req 8.7). Per type: a lever
# toggles between its open and closed states (Req 8.2); a treasure chest opens and
# collects its contents (Req 8.3); a door unlocks when its unlock condition holds
# and otherwise stays locked while presenting a "cannot open" feedback indication
# (Req 8.4, 8.8); an NPC starts its associated dialogue (Req 8.5). While the Player
# is within range of one or more Interactables a highlight is shown on exactly the
# single nearest valid Interactable and on no other (Req 8.6), and no highlight is
# shown while none is in range (Req 8.9).
#
# The selection algorithm (`select_interactable`) and the lever toggle
# (`toggle_lever`) are implemented as PURE static functions fully decoupled from
# any node state so they can be exercised directly by property tests (Properties
# 20, 21) without a running scene tree. `toggle_lever` is a true involution:
# applying it twice returns the original state (Property 21). Runtime node behavior
# composes these pure functions with live nodes detected via node groups (Req 19.7)
# and routes audio/dialogue/visual reactions through signals rather than direct
# calls, per project conventions.
class_name InteractionSystem
extends Node2D

## Maximum interaction range in Internal_Resolution pixels (Req 8.1). An
## Interactable farther than this from the Player is not a valid target. Tunable in
## the inspector.
@export var interaction_range_px: float = 24.0

## Path to the Player node. When unset the system resolves the Player from the
## `player` node group so detection stays group-based rather than coupled to a
## concrete node (Req 19.7).
@export var player_path: NodePath

## Path to the highlight node (a Node2D) repositioned over the nearest valid
## in-range Interactable while one is in range (Req 8.6) and hidden otherwise
## (Req 8.9).
@export var highlight_path: NodePath

## The kinds of Interactable the system knows how to operate (Req 8.2-8.5). A node
## advertises its kind via `get_interactable_type()` or, failing that, via its
## membership in one of the per-type node groups below.
enum InteractableType { LEVER, CHEST, DOOR, NPC }

## A lever's two discrete states. `toggle_lever` flips between them (Req 8.2).
enum LeverState { CLOSED, OPEN }

## Node group the Player joins (mirrors `Player.PLAYER_GROUP`); used to resolve the
## Player without a direct node reference (Req 19.7).
const PLAYER_GROUP := "player"

## Node group every Interactable joins so the system detects targets via groups
## rather than direct references (Req 19.7). Mirrors the `Interactable` named
## collision layer.
const INTERACTABLE_GROUP := "interactable"

## Per-type node groups used as a fallback when a node does not implement
## `get_interactable_type()`, keeping type detection group-based (Req 19.7).
const LEVER_GROUP := "lever"
const CHEST_GROUP := "chest"
const DOOR_GROUP := "door"
const NPC_GROUP := "npc"

# --- Signals (decouple gameplay from audio/visual/dialogue reactions) ---

## Emitted when a lever is toggled, carrying the lever [param node] and its new
## [param state] (one of LeverState) (Req 8.2).
signal lever_toggled(node: Node2D, state: int)

## Emitted when a chest is opened, carrying the chest [param node] (Req 8.3).
signal chest_opened(node: Node2D)

## Emitted when a door is unlocked because its condition held (Req 8.4).
signal door_unlocked(node: Node2D)

## Emitted when a locked door is interacted with but its condition does not hold,
## so the room can present a "cannot open" feedback indication (Req 8.8).
signal door_locked_feedback(node: Node2D)

## Emitted when an NPC interaction starts dialogue, carrying the NPC's dialogue id
## so the DialogueSystem can begin the session via signal (Req 8.5).
signal npc_dialogue_requested(dialogue_id: String)

## Emitted when the highlighted target changes. [param index] is the index into the
## most recently collected Interactable set, or -1 when none is highlighted
## (Req 8.6, 8.9).
signal highlight_target_changed(index: int)

# --- Runtime state -----------------------------------------------------------

## The Interactable nodes collected on the most recent pass, parallel to the
## positions passed to `select_interactable`, so an index maps back to a node.
var _last_nodes: Array[Node2D] = []

## The highlight's currently shown index (-1 when hidden), used to avoid
## re-emitting `highlight_target_changed` every frame.
var _highlight_index: int = -1


func _ready() -> void:
	# Interact is driven by the platform-agnostic Game_Action from the InputSystem
	# autoload, connected by signal rather than polled (project conventions).
	if InputSystem != null and not InputSystem.action_interact.is_connected(_on_interact_action):
		InputSystem.action_interact.connect(_on_interact_action)


func _physics_process(_delta: float) -> void:
	_update_highlight()


# --- Interact action handling ------------------------------------------------

## Handle an Interact Game_Action: select the nearest valid in-range Interactable
## and trigger exactly that one (Req 8.1); trigger nothing when none is in range
## (Req 8.7).
func _on_interact_action() -> void:
	var player := _get_player()
	if player == null:
		return

	var nodes := _collect_interactables()
	var positions: Array[Vector2] = []
	for node in nodes:
		positions.append(node.global_position)
	_last_nodes = nodes

	var index := select_interactable(player.global_position, positions, interaction_range_px)
	if index == -1:
		# Not within range of any Interactable: trigger no interaction (Req 8.7).
		return

	_trigger_interaction(nodes[index])


## Dispatch the per-type interaction for [param node] (Req 8.2-8.5, 8.8).
func _trigger_interaction(node: Node2D) -> void:
	match _type_of(node):
		InteractableType.LEVER:
			_interact_lever(node)
		InteractableType.CHEST:
			_interact_chest(node)
		InteractableType.DOOR:
			_interact_door(node)
		InteractableType.NPC:
			_interact_npc(node)


func _interact_lever(node: Node2D) -> void:
	# Toggle the lever between open and closed (Req 8.2) using the pure involution.
	var current: int = LeverState.CLOSED
	if node.has_method("get_lever_state"):
		current = int(node.call("get_lever_state"))
	elif "lever_state" in node:
		current = int(node.get("lever_state"))

	var next_state := toggle_lever(current)

	if node.has_method("set_lever_state"):
		node.call("set_lever_state", next_state)
	elif "lever_state" in node:
		node.set("lever_state", next_state)

	lever_toggled.emit(node, next_state)


func _interact_chest(node: Node2D) -> void:
	# Open the chest and collect its contents (Req 8.3). The chest node owns the
	# concrete open/collect behavior; we drive it and broadcast the event.
	if node.has_method("open"):
		node.call("open")
	elif "opened" in node:
		node.set("opened", true)
	chest_opened.emit(node)


func _interact_door(node: Node2D) -> void:
	# Unlock when the unlock condition holds (Req 8.4); otherwise leave it locked
	# and present a "cannot open" feedback indication (Req 8.8).
	if _door_unlock_condition_met(node):
		if node.has_method("unlock"):
			node.call("unlock")
		elif "locked" in node:
			node.set("locked", false)
		door_unlocked.emit(node)
	else:
		door_locked_feedback.emit(node)


func _interact_npc(node: Node2D) -> void:
	# Start the NPC's associated dialogue (Req 8.5). The dialogue id is supplied by
	# the node; the DialogueSystem begins the session via the emitted signal.
	var dialogue_id := ""
	if node.has_method("get_dialogue_id"):
		dialogue_id = str(node.call("get_dialogue_id"))
	elif "dialogue_id" in node:
		dialogue_id = str(node.get("dialogue_id"))
	npc_dialogue_requested.emit(dialogue_id)


func _door_unlock_condition_met(node: Node2D) -> bool:
	# A door publishes its unlock condition via a method or a boolean property; a
	# door with neither is treated as unlockable.
	if node.has_method("is_unlock_condition_met"):
		return bool(node.call("is_unlock_condition_met"))
	if "unlock_condition_met" in node:
		return bool(node.get("unlock_condition_met"))
	return true


# --- Highlight (Req 8.6, 8.9) ------------------------------------------------

func _update_highlight() -> void:
	var player := _get_player()
	if player == null:
		_set_highlight_index(-1)
		return

	var nodes := _collect_interactables()
	var positions: Array[Vector2] = []
	for node in nodes:
		positions.append(node.global_position)
	_last_nodes = nodes

	var index := select_interactable(player.global_position, positions, interaction_range_px)
	if index == -1:
		_set_highlight_index(-1)
	else:
		_set_highlight_index(index, nodes[index].global_position)


func _set_highlight_index(index: int, point: Vector2 = Vector2.ZERO) -> void:
	var highlight: Node2D = get_node_or_null(highlight_path) as Node2D
	if highlight != null:
		highlight.visible = index != -1
		if index != -1:
			highlight.global_position = point

	if index != _highlight_index:
		_highlight_index = index
		highlight_target_changed.emit(index)


# --- Node-group detection helpers (Req 19.7) ---------------------------------

func _get_player() -> Node2D:
	var player: Node2D = get_node_or_null(player_path) as Node2D
	if player != null:
		return player
	return get_tree().get_first_node_in_group(PLAYER_GROUP) as Node2D


func _collect_interactables() -> Array[Node2D]:
	var result: Array[Node2D] = []
	for node in get_tree().get_nodes_in_group(INTERACTABLE_GROUP):
		if node is Node2D and _is_valid_interactable(node as Node2D):
			result.append(node as Node2D)
	return result


func _is_valid_interactable(node: Node2D) -> bool:
	# A node may publish an explicit validity flag/method which overrides plain
	# group membership (e.g. an already-opened chest may go invalid).
	if node.has_method("is_valid_interactable"):
		return bool(node.call("is_valid_interactable"))
	return node.is_in_group(INTERACTABLE_GROUP)


func _type_of(node: Node2D) -> int:
	# Prefer an explicit type accessor; fall back to per-type group membership so
	# type detection stays group-based (Req 19.7). Defaults to LEVER.
	if node.has_method("get_interactable_type"):
		return int(node.call("get_interactable_type"))
	if node.is_in_group(NPC_GROUP):
		return InteractableType.NPC
	if node.is_in_group(DOOR_GROUP):
		return InteractableType.DOOR
	if node.is_in_group(CHEST_GROUP):
		return InteractableType.CHEST
	return InteractableType.LEVER


# --- Pure functions (decoupled from node state for property testing) ---

## Pure: select the index of the Interactable an Interact action should trigger.
##
## Returns the index into [param interactables] of the nearest valid Interactable
## within [param interaction_range] of [param player_pos]. When two or more
## Interactables are equidistant, exactly one is chosen deterministically — the
## lexicographic minimum over (distance, y, x, index) — so precisely one
## interaction is triggered (Req 8.1). Returns -1 when no Interactable lies within
## range (Req 8.7). A non-positive [param interaction_range] selects nothing.
static func select_interactable(player_pos: Vector2, interactables: Array[Vector2],
		interaction_range: float) -> int:
	if interaction_range <= 0.0:
		return -1

	var range_sq := interaction_range * interaction_range
	var best_index := -1
	var best_dist_sq := INF
	var best_pos := Vector2.INF

	for i in interactables.size():
		var p: Vector2 = interactables[i]
		var dist_sq := player_pos.distance_squared_to(p)
		if dist_sq > range_sq:
			# Out of range: not a valid target (Req 8.7).
			continue
		# Tie-break deterministically so exactly one is chosen when several are
		# equidistant (Req 8.1): nearest distance, then smallest y, then smallest x.
		if dist_sq < best_dist_sq \
				or (dist_sq == best_dist_sq and p.y < best_pos.y) \
				or (dist_sq == best_dist_sq and p.y == best_pos.y and p.x < best_pos.x):
			best_index = i
			best_dist_sq = dist_sq
			best_pos = p

	return best_index


## Pure involution: flip a lever between its closed and open states (Req 8.2).
##
## Triggering once flips the state; triggering twice returns the original state,
## i.e. `toggle_lever(toggle_lever(s)) == s` for every LeverState (Property 21).
static func toggle_lever(state: int) -> int:
	return LeverState.OPEN if state == LeverState.CLOSED else LeverState.CLOSED
