# Checkpoint (room glue script)
# Purpose: A crystal/gem Area2D that sets the Player respawn location when the
# Player passes through it. When a body in the `player` group enters, it notifies
# the GameState autoload through `set_checkpoint`, passing this node's world
# position so a later death respawns the Player here (Req 15.4). Collision
# detection (the Player mask) is configured on the node in the scene; this script
# holds only the signal-driven pass-through glue and no other gameplay logic
# (Req 19.5, 19.6, 19.7).
class_name Checkpoint
extends Area2D

## Node group the Player joins; the pass-through is gated on group membership
## rather than a concrete node type or path (Req 19.7).
const PLAYER_GROUP: String = "player"

## Emitted when the Player passes through this Checkpoint, carrying the respawn
## [param location], so room/effects observers can react without direct coupling.
signal checkpoint_reached(location: Vector2)


func _ready() -> void:
	if not body_entered.is_connected(_on_body_entered):
		body_entered.connect(_on_body_entered)


## On a `player`-group body entering, set the respawn location to this Checkpoint's
## world position (Req 15.4) and announce it. Guarded so the Checkpoint degrades
## gracefully when GameState is absent (e.g. isolated tests).
func _on_body_entered(body: Node) -> void:
	if not body.is_in_group(PLAYER_GROUP):
		return
	var game_state: Node = get_node_or_null("/root/GameState")
	if game_state != null and game_state.has_method("set_checkpoint"):
		game_state.set_checkpoint(global_position)
	checkpoint_reached.emit(global_position)
