# RoomCombinedCollectible (room glue script)
# Purpose: Root coordinator for the third Room of the vertical slice, the Room that
# combines the Launch_System and the Grapple_System and contains a Collectible
# (Req 14.1, 14.4). Like the other Rooms it is composition-only at the scene level;
# this script just announces Room entry to the GameState autoload so the respawn
# point defaults to the Room entry location until a Checkpoint is passed (Req 15.5)
# and places the Player at the entry Marker2D when the Room is run on its own
# (rather than via a SceneManager transition that already positioned the Player).
# The entry Marker2D doubles as the SceneManager entry location for the Room
# (Req 14.6). No gameplay business logic lives here: the Player, CameraSystem,
# LaunchSystem, GrappleSystem, RenderSystem, Checkpoint and Collectible are wired
# through their own nodes and the autoloads via signals and node groups
# (Req 19.5, 19.6, 19.7).
class_name RoomCombinedCollectible
extends Node2D

## Node group the Player joins; the Player is located via the group rather than a
## direct node reference (Req 19.7).
const PLAYER_GROUP: String = "player"

## Marker2D giving the Player entry/spawn location for this Room and the
## SceneManager entry location (Req 14.6).
@export var entry_marker_path: NodePath = ^"Entry"


func _ready() -> void:
	var entry: Marker2D = get_node_or_null(entry_marker_path) as Marker2D
	var entry_location: Vector2 = entry.global_position if entry != null else global_position

	# Announce Room entry so the respawn point resets to the Room entry until a
	# Checkpoint is passed (Req 15.5). Guarded for isolated/headless runs.
	var game_state: Node = get_node_or_null("/root/GameState")
	if game_state != null and game_state.has_method("enter_room"):
		game_state.enter_room(entry_location)

	# When the Room is loaded standalone (not through a SceneManager transition that
	# already positioned the Player), place the local Player at the entry marker.
	if entry != null:
		var player: Node2D = get_tree().get_first_node_in_group(PLAYER_GROUP) as Node2D
		if player != null:
			player.global_position = entry.global_position
