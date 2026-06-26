# GameState (autoload singleton)
# Purpose: Owns cross-room gameplay state for Cid that must survive room reloads
# and respawns: the current respawn checkpoint location and the per-session set of
# collected collectibles. Coordinates death/respawn handling and collectible
# persistence for the duration of a game session (Req 15, 16).
#
# Death/respawn (Req 15): a hazard contact triggers death within 100 ms (the
# trigger is synchronous on the contact call), plays the death-respawn SFX,
# suspends Player input and movement, then respawns the Player at the most recently
# set Checkpoint (or the Room entry location when none has been set in the current
# Room) within 500 ms, zeroing velocity and restoring control on respawn. While a
# death is being processed, additional hazard contacts are ignored so exactly one
# death occurs per processing window (Req 15.8).
#
# Collectibles (Req 16): the first overlap of an uncollected Collectible marks it
# collected, plays the collect jingle exactly once, and removes it from display
# (the owning node frees itself on the `collectible_collected` signal). Overlaps of
# an already-collected Collectible are no-ops. Collected state is retained for the
# remainder of the session, including across death/respawn and Room re-entry
# (Req 16.5), because room entry clears only the per-room checkpoint, never the
# collected set.
#
# The decision logic is implemented as PURE static functions decoupled from any
# node or scene-tree state — `resolve_respawn_location` (last checkpoint vs. room
# entry), `begin_death` (single-death-per-window guard), `mark_collected`
# (idempotent collection), and `compute_respawn_state` (zeroed velocity + restored
# control) — so Properties 32-36 can be exercised without a running game. The
# autoload methods compose these pure functions with live nodes and signals.
#
# Signal-driven decoupling (per project conventions): GameState never calls other
# systems directly during gameplay. It emits `player_died` / `collectible_collected`
# (wired to AudioManager SFX at startup), `player_respawned`, `checkpoint_set`, and
# `gameplay_input_suspended` / `gameplay_input_restored`, and detects the Player via
# the `player` node group rather than a direct reference.
extends Node

## Node group the Player joins; used to locate the Player for suspend/respawn
## without a direct node reference (Req 19.7).
const PLAYER_GROUP: String = "player"

## AudioManager SFX event names this system drives via signals (mirror the
## AudioManager constants so wiring does not depend on load order).
const SFX_DEATH_RESPAWN: String = "death_respawn"
const SFX_COLLECTIBLE_PICKUP: String = "collectible_pickup"

## Delay (s) between a death trigger and the respawn completing. Kept at or below
## the 500 ms respawn budget (Req 15.3).
@export_range(0.0, 0.5, 0.01) var respawn_delay_seconds: float = 0.3

# --- Death / respawn signals -------------------------------------------------

## Emitted the instant a death is triggered (Req 15.1). Wired to the death-respawn
## SFX (Req 15.2) and consumed by camera/effects.
signal player_died()

## Emitted when respawn completes, carrying the resolved respawn [param location]
## (Req 15.3, 15.7).
signal player_respawned(location: Vector2)

## Emitted when the respawn location is (re)set by passing a Checkpoint (Req 15.4).
signal checkpoint_set(location: Vector2)

# --- Input suspension signals ------------------------------------------------

## Emitted when Player input/movement should be suspended (during death
## processing, Req 15.6). Listeners (InputSystem/SceneManager) gate gameplay input.
signal gameplay_input_suspended()

## Emitted when Player input control is restored on respawn (Req 15.7).
signal gameplay_input_restored()

# --- Collectible signals -----------------------------------------------------

## Emitted exactly once when a Collectible is first collected, carrying its
## [param collectible_id]. Wired to the collect-jingle SFX (Req 16.2); the owning
## Collectible node frees itself on this signal (Req 16.3).
signal collectible_collected(collectible_id: String)

# --- Session/room state (runtime only) ---------------------------------------

## The current Room's entry location, used when no checkpoint is set (Req 15.5).
var _room_entry_location: Vector2 = Vector2.ZERO

## The most recently set Checkpoint location in the current Room (Req 15.4).
var _checkpoint_location: Vector2 = Vector2.ZERO

## Whether a Checkpoint has been set in the current Room. Cleared on room entry so
## checkpoints are per-room (Req 15.5).
var _has_checkpoint: bool = false

## True while a death is being processed; gates out additional hazard contacts so
## exactly one death occurs per window (Req 15.8).
var _death_processing: bool = false

## The per-session set of collected collectibles: id -> true. Survives death,
## respawn, and room re-entry for the whole session (Req 16.5).
var _collected: Dictionary = {}


func _ready() -> void:
	# Wire collection/death to AudioManager SFX via signals so gameplay code never
	# calls the audio players directly (project conventions). Guarded so GameState
	# still functions in isolation (e.g. under tests) without the autoload present.
	var audio: Node = get_node_or_null("/root/AudioManager")
	if audio != null and audio.has_method("play_sfx"):
		player_died.connect(func() -> void: audio.play_sfx(SFX_DEATH_RESPAWN))
		collectible_collected.connect(
			func(_id: String) -> void: audio.play_sfx(SFX_COLLECTIBLE_PICKUP))


# --- Room lifecycle ----------------------------------------------------------

## Record the entry into a Room. Sets the room entry location used as the default
## respawn point and clears the per-room checkpoint so a fresh Room respawns at its
## entry until a Checkpoint is passed (Req 15.5). The collected set is deliberately
## left untouched so collectibles stay collected across re-entry (Req 16.5).
func enter_room(entry_location: Vector2) -> void:
	_room_entry_location = entry_location
	_has_checkpoint = false
	# A pending death does not carry across an explicit room (re)entry.
	_death_processing = false


## Begin a brand-new game session: clear the collected set and all room/respawn
## state. (Room re-entry uses `enter_room`, which preserves collectibles.)
func reset_session() -> void:
	_collected.clear()
	_room_entry_location = Vector2.ZERO
	_checkpoint_location = Vector2.ZERO
	_has_checkpoint = false
	_death_processing = false


# --- Checkpoints (Req 15.4) --------------------------------------------------

## Set the Player respawn location to [param location], replacing any previously
## set respawn location in the current Room (Req 15.4).
func set_checkpoint(location: Vector2) -> void:
	_checkpoint_location = location
	_has_checkpoint = true
	checkpoint_set.emit(location)


## The location the Player will respawn at right now: the most recent checkpoint,
## or the room entry location when none has been set (Req 15.3, 15.5).
func get_respawn_location() -> Vector2:
	return resolve_respawn_location(_has_checkpoint, _checkpoint_location, _room_entry_location)


func has_checkpoint() -> bool:
	return _has_checkpoint


func is_death_processing() -> bool:
	return _death_processing


# --- Death / respawn (Req 15.1, 15.2, 15.3, 15.6, 15.7, 15.8) ----------------

## Notify GameState of a Player/Hazard contact. Triggers a death unless one is
## already being processed, in which case the contact is ignored so no second death
## occurs (Req 15.1, 15.8). Returns true when this contact triggered a death.
func notify_hazard_contact() -> bool:
	if not begin_death(_death_processing):
		# A death is already in flight: ignore the extra contact (Req 15.8).
		return false

	_death_processing = true
	_trigger_death()
	return true


## Trigger the death: announce it (drives the death SFX, Req 15.2), suspend the
## Player's input and movement (Req 15.6), and schedule the respawn within the
## 500 ms budget (Req 15.3).
func _trigger_death() -> void:
	player_died.emit()
	gameplay_input_suspended.emit()
	_suspend_player()

	var tree: SceneTree = get_tree()
	if tree == null:
		# No scene tree (e.g. under unit tests): complete immediately.
		_complete_respawn()
		return

	var timer: SceneTreeTimer = tree.create_timer(respawn_delay_seconds)
	timer.timeout.connect(_complete_respawn)


## Suspend the Player's movement immediately while death is processed (Req 15.6).
## Zeroes velocity and halts the physics step; both are restored on respawn.
func _suspend_player() -> void:
	var player: Node = _get_player()
	if player == null:
		return
	if player is CharacterBody2D:
		(player as CharacterBody2D).velocity = Vector2.ZERO
	if player.has_method("set_physics_process"):
		player.set_physics_process(false)


## Complete the respawn: move the Player to the resolved respawn location, zero its
## velocity, restore physics/movement and input control, and clear the death window
## so future hazard contacts can trigger a new death (Req 15.3, 15.7, 15.8).
func _complete_respawn() -> void:
	var location: Vector2 = get_respawn_location()
	var state: Dictionary = compute_respawn_state(location)

	var player: Node = _get_player()
	if player is Node2D:
		(player as Node2D).global_position = state["position"]
	if player is CharacterBody2D:
		(player as CharacterBody2D).velocity = state["velocity"]
	if player != null and player.has_method("set_physics_process"):
		player.set_physics_process(true)

	_death_processing = false
	if state["input_enabled"]:
		gameplay_input_restored.emit()
	player_respawned.emit(location)


# --- Collectibles (Req 16) ---------------------------------------------------

## Handle a Player overlap of the Collectible identified by [param collectible_id].
## On the first overlap the collectible is marked collected, the collect jingle is
## played, and the owning node is told to remove itself (via the
## `collectible_collected` signal); subsequent overlaps are no-ops that change no
## state and play no sound (Req 16.1, 16.2, 16.3, 16.4). Returns true only when this
## call performed the collection.
func try_collect(collectible_id: String) -> bool:
	var outcome: Dictionary = mark_collected(_collected, collectible_id)
	_collected = outcome["collected"]
	var newly_collected: bool = outcome["newly_collected"]
	if newly_collected:
		collectible_collected.emit(collectible_id)
	return newly_collected


## Whether the Collectible identified by [param collectible_id] has been collected
## this session (Req 16.5). Rooms query this on load to hide already-collected
## items after death/respawn or re-entry.
func is_collected(collectible_id: String) -> bool:
	return _collected.has(collectible_id)


# --- Internal helpers --------------------------------------------------------

## Locate the Player via the `player` node group (Req 19.7), or null when absent.
func _get_player() -> Node:
	var tree: SceneTree = get_tree()
	if tree == null:
		return null
	return tree.get_first_node_in_group(PLAYER_GROUP)


# --- Pure functions (decoupled from node state for property testing) ---------

## Pure: resolve the respawn location. Returns [param checkpoint_location] when a
## checkpoint has been set in the current Room, otherwise the
## [param room_entry_location] (Req 15.3, 15.5; Property 32).
static func resolve_respawn_location(has_checkpoint_set: bool,
		checkpoint_location: Vector2, room_entry_location: Vector2) -> Vector2:
	return checkpoint_location if has_checkpoint_set else room_entry_location


## Pure: the single-death-per-window guard. Returns true when a new death should be
## triggered, i.e. only when a death is not already being processed; any contact
## arriving while [param death_processing] is true returns false and is ignored
## (Req 15.8; Property 34).
static func begin_death(death_processing: bool) -> bool:
	return not death_processing


## Pure: the Player kinematic/control state immediately after respawn — positioned
## at [param respawn_location], velocity zeroed, and input control restored
## (Req 15.7; Property 33). Returns
## `{ "position": Vector2, "velocity": Vector2, "input_enabled": bool }`.
static func compute_respawn_state(respawn_location: Vector2) -> Dictionary:
	return {
		"position": respawn_location,
		"velocity": Vector2.ZERO,
		"input_enabled": true,
	}


## Pure: idempotent collection. Returns an updated copy of the [param collected]
## set together with whether this overlap actually collected the item. The first
## overlap of [param collectible_id] adds it and reports `newly_collected = true`;
## any subsequent overlap leaves the set unchanged and reports false (Req 16.1,
## 16.3, 16.4; Property 35). Returns
## `{ "collected": Dictionary, "newly_collected": bool }`.
static func mark_collected(collected: Dictionary, collectible_id: String) -> Dictionary:
	var result: Dictionary = collected.duplicate(true)
	var newly_collected: bool = not result.has(collectible_id)
	if newly_collected:
		result[collectible_id] = true
	return {
		"collected": result,
		"newly_collected": newly_collected,
	}
