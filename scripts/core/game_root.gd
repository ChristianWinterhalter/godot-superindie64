# GameRoot (boot / persistent room-host scene)
# Purpose: The project's main scene and the persistent container that hosts the
# active Room. On ready it asks the SceneManager autoload to show the Main_Menu
# (Req 13); thereafter SceneManager swaps Rooms in and out as children of this
# node during Room_Transitions (Req 14) and overlays the pause/settings/controller
# prompts on its own CanvasLayer (Req 17, 2.9). Keeping a single persistent root
# means `SceneManager` never has to replace the running scene to change Rooms,
# which is what its transition logic (task 16.1) expects.
extends Node2D


func _ready() -> void:
	var scene_manager := get_node_or_null("/root/SceneManager")
	if scene_manager != null and scene_manager.has_method("show_main_menu"):
		scene_manager.show_main_menu()
