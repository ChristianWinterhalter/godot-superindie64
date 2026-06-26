# Hazard (room glue script)
# Purpose: A small Area2D region that triggers Player death on contact. It joins
# the `hazard` node group and, when a body in the `player` group enters, notifies
# the GameState autoload through its `notify_hazard_contact` API so the shared
# death/respawn flow runs (Req 14.2, 15.1). The `Hazard` collision-layer
# membership and the Player detection mask are configured on the node in the
# scene; this script holds only the group membership and the signal-driven
# contact glue, with no gameplay business logic of its own (Req 19.5, 19.6, 19.7).
class_name Hazard
extends Area2D

## Node group the Player joins; contact is gated on group membership rather than a
## concrete node type or path (Req 19.7).
const PLAYER_GROUP: String = "player"

## Node group every Hazard joins so detection elsewhere stays group-based.
const HAZARD_GROUP: String = "hazard"


func _ready() -> void:
	if not is_in_group(HAZARD_GROUP):
		add_to_group(HAZARD_GROUP)
	# React to a body entering this region via the node's own signal (Req 19.6).
	if not body_entered.is_connected(_on_body_entered):
		body_entered.connect(_on_body_entered)


## On a `player`-group body entering, notify GameState so it triggers the death /
## respawn flow (Req 15.1). Guarded so the Hazard degrades gracefully when the
## autoload is absent (e.g. isolated tests).
func _on_body_entered(body: Node) -> void:
	if not body.is_in_group(PLAYER_GROUP):
		return
	var game_state: Node = get_node_or_null("/root/GameState")
	if game_state != null and game_state.has_method("notify_hazard_contact"):
		game_state.notify_hazard_contact()
