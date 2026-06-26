# Npc (room glue script)
# Purpose: A talkable NPC Interactable for the grapple+NPC Room. It joins both the
# `interactable` node group (so the InteractionSystem detects it as a valid target,
# Req 8.1) and the `npc` node group (so the InteractionSystem classifies it as an
# NPC and starts its dialogue rather than toggling/opening it, Req 8.5). The
# concrete dialogue it triggers is data-driven: this node only exposes the start
# entry id via `get_dialogue_id()`, which the InteractionSystem reads and republishes
# through its `npc_dialogue_requested` signal so the DialogueSystem can begin the
# session loaded from external data (Req 8.5, 12.1). Collision-layer membership
# (the `Interactable` layer) and the Player detection mask are configured on the
# node in the scene; this script holds only group membership and the dialogue-id
# accessor, with no other gameplay logic of its own (Req 19.5, 19.6, 19.7).
class_name Npc
extends Area2D

## Node group every Interactable joins so the InteractionSystem detects targets via
## groups rather than direct references (Req 19.7). Mirrors the `Interactable`
## named collision layer and `InteractionSystem.INTERACTABLE_GROUP`.
const INTERACTABLE_GROUP := "interactable"

## Node group every NPC joins so the InteractionSystem classifies this node as an
## NPC and starts its dialogue (Req 8.5). Mirrors `InteractionSystem.NPC_GROUP`.
const NPC_GROUP := "npc"

## The id of the dialogue entry this NPC's conversation starts at. Authored against
## the DialogueLoader schema and present in the Room's external dialogue file; the
## InteractionSystem reads this via `get_dialogue_id()` and the DialogueSystem
## begins the session from it (Req 8.5, 12.1). Tunable per NPC in the inspector.
@export var dialogue_id: String = "npc_intro_01"


func _ready() -> void:
	# Join the detection groups so interaction stays group-based (Req 19.7). Guarded
	# so re-entering the tree never double-adds.
	if not is_in_group(INTERACTABLE_GROUP):
		add_to_group(INTERACTABLE_GROUP)
	if not is_in_group(NPC_GROUP):
		add_to_group(NPC_GROUP)


## The start entry id of this NPC's dialogue. The InteractionSystem reads this when
## an Interact action targets the NPC and republishes it so the DialogueSystem can
## start the externally-loaded conversation (Req 8.5).
func get_dialogue_id() -> String:
	return dialogue_id
