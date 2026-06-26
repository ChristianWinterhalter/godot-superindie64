# GrappleSystem (scene-local gameplay node)
# Purpose: Owns the grapple mechanic for Cid (Req 7): selecting a target
# Grapple_Point, attaching a rope, constraining the Player to a pendulum swing,
# releasing the rope, and driving the highlight reticle. A `Grapple` action with
# no rope attached attaches to the nearest valid Grapple_Point within the
# configured maximum range, breaking ties by the smallest vertical (y) coordinate
# (Req 7.1); when no valid point is in range the Player is left ungrappled and no
# rope is created (Req 7.4). While a rope is attached the Player is constrained to
# a pendulum arc whose radius is the Player-to-point distance measured at the
# instant of attachment (Req 7.2). A second `Grapple` action releases the rope and
# restores unconstrained physics within one physics frame (Req 7.3), as does the
# attached point becoming invalid (Req 7.8). On attach the hook-fire sound plays
# and then the attach-clunk plays after it completes (Req 7.5). While ungrappled,
# the nearest valid in-range point shows a highlight reticle and otherwise no
# reticle is shown (Req 7.6, 7.7).
#
# The selection algorithm (`select_grapple_point`) and the pendulum radius
# (`pendulum_radius`) are implemented as PURE static functions fully decoupled from
# any node state so they can be exercised directly by property tests (Properties
# 18, 19) without a running scene tree. The pendulum constraint helpers
# (`constrain_position`, `project_tangential`) are likewise pure. Runtime node
# behavior composes these pure functions with live nodes detected via node groups
# (Req 19.7) and routes audio through signals rather than direct calls, per project
# conventions.
class_name GrappleSystem
extends Node2D

## Maximum grapple range in Internal_Resolution pixels (Req 7.1). A Grapple_Point
## farther than this from the Player is not a valid attachment target. Tunable in
## the inspector; defaults to the requirement's 120 px.
@export var max_grapple_range_px: float = 120.0

## Path to the Player node. When unset the system resolves the Player from the
## `player` node group so detection stays group-based rather than coupled to a
## concrete node (Req 19.7).
@export var player_path: NodePath

## Path to the reticle node (a Node2D) repositioned over the nearest valid in-range
## Grapple_Point while ungrappled (Req 7.6) and hidden otherwise (Req 7.7).
@export var reticle_path: NodePath

## Duration in seconds to wait after emitting the hook-fire SFX before emitting the
## attach-clunk SFX, so the clunk plays after the hook-fire completes (Req 7.5).
@export var hook_fire_duration_seconds: float = 0.15

## Node group the Player joins (mirrors `Player.PLAYER_GROUP`); used to resolve the
## Player without a direct node reference (Req 19.7).
const PLAYER_GROUP := "player"

## Node group every Grapple_Point joins so the system detects attachment targets via
## groups rather than direct references (Req 19.7). Mirrors the `Grappleable`
## named collision layer.
const GRAPPLE_POINT_GROUP := "grappleable"

## SFX event names routed to the AudioManager through `play_sfx_requested`. They
## match `AudioManager.SFX_GRAPPLE_HOOK_FIRE` / `AudioManager.SFX_GRAPPLE_ATTACH`.
const SFX_HOOK_FIRE := "grapple_hook_fire"
const SFX_ATTACH := "grapple_attach"

# --- Signals (decouple gameplay from audio/visual reactions) ---

## Emitted when a rope attaches, carrying the world-space attachment [param point].
signal rope_attached(point: Vector2)

## Emitted when the rope is released (second Grapple action or point invalidation).
signal rope_released()

## Emitted when the highlighted reticle target changes. [param point_index] is the
## index into the most recently collected Grapple_Point set, or -1 when none is
## highlighted (Req 7.6, 7.7).
signal reticle_target_changed(point_index: int)

## Emitted to request a one-shot SFX by event name. Connected to
## `AudioManager.play_sfx` by the room/wiring so audio stays signal-driven.
signal play_sfx_requested(event: String)

# --- Attachment state (runtime only) ---

## Whether a rope is currently attached.
var attached: bool = false

## World-space pivot the rope is attached to while `attached`.
var attach_point: Vector2 = Vector2.ZERO

## Pendulum arc radius captured at the instant of attachment (Req 7.2).
var radius: float = 0.0

## The concrete Grapple_Point node the rope is attached to, tracked so the system
## can detect when it becomes invalid (Req 7.8).
var _attached_node: Node2D = null

## The Grapple_Point nodes collected on the most recent selection pass, parallel to
## the positions passed to `select_grapple_point`, so the reticle index maps back
## to a node.
var _last_points_nodes: Array[Node2D] = []

## The reticle's currently highlighted index (-1 when hidden), used to avoid
## re-emitting `reticle_target_changed` every frame.
var _reticle_index: int = -1


func _ready() -> void:
	# Grapple is driven by the platform-agnostic Game_Action from the InputSystem
	# autoload, connected by signal rather than polled (project conventions).
	if InputSystem != null and not InputSystem.action_grapple.is_connected(_on_grapple_action):
		InputSystem.action_grapple.connect(_on_grapple_action)


func _physics_process(_delta: float) -> void:
	if attached:
		# Release within one physics frame if the attached point has become invalid
		# (Req 7.8) before applying the constraint for this frame.
		if not _is_attached_point_valid():
			_release_rope()
			return
		_apply_pendulum_constraint()
	else:
		_update_reticle()


# --- Grapple action handling -------------------------------------------------

## Handle a `Grapple` Game_Action: release when a rope is attached (Req 7.3),
## otherwise attempt to attach to the nearest valid in-range point (Req 7.1, 7.4).
func _on_grapple_action() -> void:
	if attached:
		_release_rope()
	else:
		_try_attach()


func _try_attach() -> void:
	var player: Node2D = _get_player()
	if player == null:
		return

	var points := _collect_grapple_points()
	var positions: Array[Vector2] = []
	for node in points:
		positions.append(node.global_position)
	_last_points_nodes = points

	var index := select_grapple_point(player.global_position, positions, max_grapple_range_px)
	if index == -1:
		# No valid point in range: leave the Player ungrappled, create no rope
		# (Req 7.4).
		return

	_attach_to(points[index], player.global_position)


func _attach_to(point_node: Node2D, player_pos: Vector2) -> void:
	_attached_node = point_node
	attach_point = point_node.global_position
	radius = pendulum_radius(player_pos, attach_point)
	attached = true

	# Hide the reticle while attached (Req 7.6 only applies while ungrappled).
	_set_reticle_index(-1)

	rope_attached.emit(attach_point)
	_emit_attach_sfx_sequence()


func _release_rope() -> void:
	attached = false
	_attached_node = null
	radius = 0.0
	rope_released.emit()


# --- Pendulum constraint (Req 7.2) -------------------------------------------

func _apply_pendulum_constraint() -> void:
	var player := _get_player()
	if player == null:
		return

	player.global_position = constrain_position(player.global_position, attach_point, radius)

	# Keep only the velocity component tangent to the arc so the Player swings
	# rather than stretching or compressing the rope.
	if player is CharacterBody2D:
		var body := player as CharacterBody2D
		body.velocity = project_tangential(body.velocity, player.global_position, attach_point)


func _is_attached_point_valid() -> bool:
	# A point is valid while its node still exists and remains a Grapple_Point. A
	# node may publish an explicit validity flag/method which overrides membership.
	if not is_instance_valid(_attached_node):
		return false
	if _attached_node.has_method("is_valid_grapple_point"):
		return bool(_attached_node.call("is_valid_grapple_point"))
	return _attached_node.is_in_group(GRAPPLE_POINT_GROUP)


# --- Reticle (Req 7.6, 7.7) --------------------------------------------------

func _update_reticle() -> void:
	var player := _get_player()
	if player == null:
		_set_reticle_index(-1)
		return

	var points := _collect_grapple_points()
	var positions: Array[Vector2] = []
	for node in points:
		positions.append(node.global_position)
	_last_points_nodes = points

	var index := select_grapple_point(player.global_position, positions, max_grapple_range_px)
	if index == -1:
		_set_reticle_index(-1)
	else:
		_set_reticle_index(index, points[index].global_position)


func _set_reticle_index(index: int, point: Vector2 = Vector2.ZERO) -> void:
	var reticle: Node2D = get_node_or_null(reticle_path) as Node2D
	if reticle != null:
		reticle.visible = index != -1
		if index != -1:
			reticle.global_position = point

	if index != _reticle_index:
		_reticle_index = index
		reticle_target_changed.emit(index)


# --- Audio (Req 7.5) ---------------------------------------------------------

## Emit the hook-fire SFX request, then the attach-clunk SFX request after the
## hook-fire sound completes (Req 7.5). The ordering is signal-driven so the
## AudioManager plays each one-shot without the GrappleSystem touching it directly.
func _emit_attach_sfx_sequence() -> void:
	play_sfx_requested.emit(SFX_HOOK_FIRE)
	if hook_fire_duration_seconds > 0.0 and is_inside_tree():
		await get_tree().create_timer(hook_fire_duration_seconds).timeout
	play_sfx_requested.emit(SFX_ATTACH)


# --- Node-group detection helpers (Req 19.7) ---------------------------------

func _get_player() -> Node2D:
	var player: Node2D = get_node_or_null(player_path) as Node2D
	if player != null:
		return player
	return get_tree().get_first_node_in_group(PLAYER_GROUP) as Node2D


func _collect_grapple_points() -> Array[Node2D]:
	var result: Array[Node2D] = []
	for node in get_tree().get_nodes_in_group(GRAPPLE_POINT_GROUP):
		if node is Node2D:
			result.append(node as Node2D)
	return result


# --- Pure functions (decoupled from node state for property testing) ---

## Pure: select the index of the Grapple_Point the rope should attach to.
##
## Returns the index into [param points] of the nearest valid point within
## [param max_range] of [param player_pos]; when two or more valid points are
## equidistant the one with the smallest vertical (y) coordinate is chosen, i.e.
## the lexicographic minimum over (distance, y) (Req 7.1). Returns -1 when no point
## lies within range (Req 7.4). A non-positive [param max_range] selects nothing.
static func select_grapple_point(player_pos: Vector2, points: Array[Vector2],
		max_range: float) -> int:
	if max_range <= 0.0:
		return -1

	var range_sq := max_range * max_range
	var best_index := -1
	var best_dist_sq := INF
	var best_y := INF

	for i in points.size():
		var p: Vector2 = points[i]
		var dist_sq := player_pos.distance_squared_to(p)
		if dist_sq > range_sq:
			# Out of range: not a valid target (Req 7.4).
			continue
		if dist_sq < best_dist_sq or (dist_sq == best_dist_sq and p.y < best_y):
			best_index = i
			best_dist_sq = dist_sq
			best_y = p.y

	return best_index


## Pure: the pendulum swing radius for a rope attached from [param player_pos] to
## [param point], equal to the Player-to-point distance at the instant of
## attachment (Req 7.2).
static func pendulum_radius(player_pos: Vector2, point: Vector2) -> float:
	return player_pos.distance_to(point)


## Pure: project [param player_pos] onto the circle of the given [param radius]
## centered on [param pivot], holding the Player on the pendulum arc (Req 7.2). A
## Player exactly on the pivot (zero direction) is returned unchanged.
static func constrain_position(player_pos: Vector2, pivot: Vector2,
		radius: float) -> Vector2:
	var to_player := player_pos - pivot
	if to_player.length() == 0.0:
		return player_pos
	return pivot + to_player.normalized() * radius


## Pure: remove the radial component of [param velocity] relative to [param pivot]
## at [param player_pos], leaving only the tangential component so motion follows
## the arc. A Player exactly on the pivot keeps its velocity unchanged.
static func project_tangential(velocity: Vector2, player_pos: Vector2,
		pivot: Vector2) -> Vector2:
	var to_player := player_pos - pivot
	if to_player.length() == 0.0:
		return velocity
	var radial := to_player.normalized()
	return velocity - radial * velocity.dot(radial)
