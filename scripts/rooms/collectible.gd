# Collectible (room glue script)
# Purpose: A pickup Area2D that the Player can collect by overlapping it. When a
# body in the `player` group overlaps, it asks the GameState autoload to collect
# this item by its stable `unique_id` (Req 16.1). GameState owns the per-session
# collected set and decides whether the overlap is the first one; it plays the
# collect jingle and announces the collection through `collectible_collected`
# (Req 16.2). This node listens for that signal and removes itself from the Room
# display when its own id is collected, after which it can no longer trigger
# collection (Req 16.3). Repeated overlaps of an already-collected item are no-ops
# because GameState's `try_collect` is idempotent (Req 16.4). On load the node
# queries GameState so an item collected earlier this session stays hidden after
# death/respawn or Room re-entry (Req 16.5).
#
# Collision detection (the Player mask and the Collectible layer) is configured on
# the node in the scene; this script holds only the stable id, the signal-driven
# overlap glue, and the self-removal on collection, with no other gameplay logic
# (Req 19.5, 19.6, 19.7).
class_name Collectible
extends Area2D

## Node group the Player joins; the overlap is gated on group membership rather
## than a concrete node type or path (Req 19.7).
const PLAYER_GROUP: String = "player"

## Stable, per-session identifier for this Collectible, used as the key in
## GameState's collected set so its collected state persists across death/respawn
## and Room re-entry (Req 16.5). Set per-instance in the scene.
@export var unique_id: String = "collectible"


func _ready() -> void:
	var game_state: Node = get_node_or_null("/root/GameState")

	# Stay hidden when this item was already collected earlier this session
	# (Req 16.5), so it does not reappear after death/respawn or Room re-entry.
	if game_state != null and game_state.has_method("is_collected") \
			and game_state.is_collected(unique_id):
		_remove_from_display()
		return

	# React to a body entering this region via the node's own signal (Req 19.6).
	if not body_entered.is_connected(_on_body_entered):
		body_entered.connect(_on_body_entered)

	# Remove this item from display when GameState reports it collected (Req 16.3).
	if game_state != null and game_state.has_signal("collectible_collected") \
			and not game_state.collectible_collected.is_connected(_on_collectible_collected):
		game_state.collectible_collected.connect(_on_collectible_collected)


## On a `player`-group body entering, ask GameState to collect this item by id
## (Req 16.1). GameState handles first-overlap collection, the jingle, and the
## idempotent no-op on repeat overlaps (Req 16.2, 16.4). Guarded so the Collectible
## degrades gracefully when the autoload is absent (e.g. isolated tests).
func _on_body_entered(body: Node) -> void:
	if not body.is_in_group(PLAYER_GROUP):
		return
	var game_state: Node = get_node_or_null("/root/GameState")
	if game_state != null and game_state.has_method("try_collect"):
		game_state.try_collect(unique_id)


## When GameState announces a collection, remove this node from display if the
## collected id is ours (Req 16.3). Other collectibles ignore the signal.
func _on_collectible_collected(collectible_id: String) -> void:
	if collectible_id == unique_id:
		_remove_from_display()


## Remove this Collectible from the Room display and free it so it can no longer
## trigger collection on subsequent Player overlap (Req 16.3).
func _remove_from_display() -> void:
	queue_free()
