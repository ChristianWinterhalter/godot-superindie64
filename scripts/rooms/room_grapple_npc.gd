# RoomGrappleNpc (room glue script)
# Purpose: Root coordinator for the grapple+NPC Room, the second Room of the
# vertical slice that introduces the Grapple_System and an NPC conversation
# (Req 14.1, 14.3). The Room is composition-only at the scene level; this script
# announces Room entry to the GameState autoload so the respawn point defaults to
# the Room entry location (Req 15.5), places the Player at the entry Marker2D when
# the Room is run standalone, loads the Room's NPC dialogue from external data via
# the DialogueLoader (never hardcoded, Req 12.1), and wires the InteractionSystem's
# NPC-dialogue request to the DialogueSystem through signals so an NPC interaction
# starts the externally-loaded conversation (Req 8.5, 19.6). No gameplay business
# logic lives here: the Player, CameraSystem, GrappleSystem, InteractionSystem,
# DialogueSystem and RenderSystem are wired through their own nodes and the
# autoloads via signals (Req 19.5, 19.6).
class_name RoomGrappleNpc
extends Node2D

## Node group the Player joins; the Player is located via the group rather than a
## direct node reference (Req 19.7).
const PLAYER_GROUP: String = "player"

## Marker2D giving the Player entry/spawn location for this Room and the
## SceneManager entry location (Req 14.6).
@export var entry_marker_path: NodePath = ^"Entry"

## External dialogue data file (res:// JSON) authored against the DialogueLoader
## schema and loaded at Room entry; the NPC's `get_dialogue_id()` names a start
## entry within this file (Req 12.1, 12.2).
@export var dialogue_file_path: String = "res://assets/dialogue/npc_intro.json"

## Path to the scene-local InteractionSystem whose `npc_dialogue_requested` signal
## starts a conversation (Req 8.5).
@export var interaction_system_path: NodePath = ^"InteractionSystem"

## Path to the scene-local DialogueSystem that presents the conversation (Req 11).
@export var dialogue_system_path: NodePath = ^"DialogueSystem"

## The loaded dialogue entries keyed by id, supplied to the DialogueSystem when an
## NPC conversation starts (Req 11, 12.1).
var _entries_by_id: Dictionary = {}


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

	_load_dialogue()
	_wire_npc_dialogue()


# Load the Room's NPC dialogue from external data only (Req 12.1). A failed or
# empty load leaves `_entries_by_id` empty so the Room degrades gracefully.
func _load_dialogue() -> void:
	var result: Dictionary = DialogueLoader.load_file(dialogue_file_path)
	if result.get("ok", false):
		# load_file returns entries as an Array; build the id-keyed map the
		# DialogueSystem expects, mirroring DialogueLoader.load_files' merge.
		var by_id: Dictionary = {}
		for entry in result.get("entries", []):
			by_id[entry.id] = entry
		_entries_by_id = by_id


# Connect the InteractionSystem's NPC-dialogue request to the DialogueSystem so an
# NPC interaction starts the externally-loaded conversation via signals (Req 8.5,
# 19.6). Guarded so the Room still parses/loads when a system node is absent.
func _wire_npc_dialogue() -> void:
	var interaction: Node = get_node_or_null(interaction_system_path)
	if interaction != null and interaction.has_signal("npc_dialogue_requested"):
		if not interaction.is_connected("npc_dialogue_requested", _on_npc_dialogue_requested):
			interaction.connect("npc_dialogue_requested", _on_npc_dialogue_requested)


# Begin the DialogueSystem session at the NPC's start entry id (Req 8.5, 11.1).
func _on_npc_dialogue_requested(dialogue_id: String) -> void:
	var dialogue: Node = get_node_or_null(dialogue_system_path)
	if dialogue == null or not dialogue.has_method("start_dialogue"):
		return
	if _entries_by_id.is_empty() or not _entries_by_id.has(dialogue_id):
		return
	dialogue.start_dialogue(_entries_by_id, dialogue_id)
