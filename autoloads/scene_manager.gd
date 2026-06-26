# SceneManager (autoload singleton)
# Purpose: Owns room loading and fade-to-black Room_Transitions for Cid, plus the
# one-time desktop window bootstrap. A transition fades the screen to black over a
# configurable [0.2, 0.5] s duration, loads the destination Room and positions the
# Player at the destination entry location once the screen is fully black, then
# fades back in over a configurable [0.2, 0.5] s duration, suspending gameplay
# input for the whole transition until the screen has fully faded back in
# (Req 14.5-14.8). High-level menu flow (main menu <-> settings <-> pause) is added
# in task 16.2.
#
# Signal-driven decoupling (project conventions): SceneManager never reaches into
# gameplay systems directly. It emits `gameplay_input_suspended` /
# `gameplay_input_restored` so the InputSystem (and any listener) can gate gameplay
# input around a transition, and `room_transition_started` / `room_loaded` /
# `room_transition_finished` for observers. The Player is located via the `player`
# node group rather than a direct reference (Req 19.7).
#
# Testability: the fade curve is implemented as PURE static functions decoupled
# from any node — `clamp_fade_duration` (clamp a requested duration into the
# [0.2, 0.5] s band) and `fade_alpha` (normalized fade progress in [0, 1]) — so the
# transition timing can be exercised without a running scene tree. The animated
# fade composes `fade_alpha` with the live overlay each frame.
extends Node

## Default windowed size on Desktop_Platform (Req 1.6).
@export var desktop_default_window_size: Vector2i = Vector2i(1280, 720)
## Minimum resizable window size on Desktop_Platform (Req 1.6).
@export var desktop_minimum_window_size: Vector2i = Vector2i(640, 360)

## Lower bound (s) on a fade half (fade-out or fade-in) duration (Req 14.5, 14.7).
const MIN_FADE_SECONDS: float = 0.2
## Upper bound (s) on a fade half (fade-out or fade-in) duration (Req 14.5, 14.7).
const MAX_FADE_SECONDS: float = 0.5

## Node group the Player joins; used to position the Player on room entry without a
## direct node reference (Req 19.7).
const PLAYER_GROUP: String = "player"

## CanvasLayer ordering for the fade overlay. Kept high so the black fade covers all
## gameplay and UI during a transition.
const FADE_LAYER: int = 128

## Duration (s) of the fade-to-black half of a Room_Transition, clamped into
## [0.2, 0.5] s (Req 14.5).
@export_range(MIN_FADE_SECONDS, MAX_FADE_SECONDS, 0.01) var fade_out_seconds: float = 0.3
## Duration (s) of the fade-back-in half of a Room_Transition, clamped into
## [0.2, 0.5] s (Req 14.7).
@export_range(MIN_FADE_SECONDS, MAX_FADE_SECONDS, 0.01) var fade_in_seconds: float = 0.3

# --- Menu-flow configuration (Req 13, 17) ------------------------------------

## The Main_Menu scene shown on boot and when quitting from the Pause_Menu
## (Req 13.1, 17.6).
@export_file("*.tscn") var main_menu_scene_path: String = "res://scenes/main_menu.tscn"
## The Pause_Menu overlay scene shown on a Pause Game_Action (Req 17.1).
@export_file("*.tscn") var pause_menu_scene_path: String = "res://scenes/pause_menu.tscn"
## The Settings interface overlay opened from the main menu / pause menu
## (Req 13.6, 17.5).
@export_file("*.tscn") var settings_menu_scene_path: String = "res://scenes/settings_menu.tscn"
## The controller-disconnected prompt overlay shown on gamepad disconnect during
## gameplay (Req 2.9).
@export_file("*.tscn") var controller_disconnected_prompt_scene_path: String = "res://scenes/controller_disconnected_prompt.tscn"

## The first Room loaded when the player starts the game from the Main_Menu
## (Req 13.4). Built in task 17.1; referenced here by path only.
@export_file("*.tscn") var first_room_scene_path: String = "res://scenes/room_launch_tutorial.tscn"
## The Player entry location within the first Room (Req 13.4).
@export var first_room_entry: Vector2 = Vector2.ZERO

## CanvasLayer ordering for menus and overlays. Below the fade overlay so a
## Room_Transition fade covers menus too.
const MENU_LAYER: int = 64

## Settings-return contexts: which menu the Settings interface was opened from, so
## closing it returns to the correct menu (Req 13.7, 17.5).
const SETTINGS_FROM_MAIN: String = "main"
const SETTINGS_FROM_PAUSE: String = "pause"

# --- Transition signals ------------------------------------------------------

## Emitted when a Room_Transition begins (the fade-to-black starts), carrying the
## destination [param scene_path] (Req 14.5).
signal room_transition_started(scene_path: String)

## Emitted once the screen is fully black and the destination Room has been loaded
## and the Player positioned at the entry location (Req 14.6).
signal room_loaded(scene_path: String)

## Emitted when the Room_Transition completes (the screen has fully faded back in),
## carrying the destination [param scene_path] (Req 14.7).
signal room_transition_finished(scene_path: String)

# --- Input suspension signals ------------------------------------------------

## Emitted at the start of a Room_Transition so listeners suspend gameplay input
## for its full duration (Req 14.8).
signal gameplay_input_suspended()

## Emitted when the screen has fully faded back in, restoring gameplay input
## (Req 14.8).
signal gameplay_input_restored()

# --- Menu-flow signals (Req 13, 17, 2.9, 2.10) -------------------------------

## Emitted when the Main_Menu is shown (boot or quit-to-menu) (Req 13.1, 17.6).
signal main_menu_shown()
## Emitted when the player starts the game from the Main_Menu, carrying the first
## Room [param scene_path] (Req 13.4).
signal game_started(scene_path: String)
## Emitted when the Settings interface is opened (Req 13.6, 17.5).
signal settings_opened()
## Emitted when the Settings interface is closed and the prior menu is restored
## (Req 13.7, 17.5).
signal settings_closed()
## Emitted when gameplay is suspended by the Pause_Menu or the controller prompt
## (Req 17.1, 2.9).
signal gameplay_suspended()
## Emitted when gameplay resumes from a Pause_Menu / controller prompt suspension
## (Req 17.3, 2.10).
signal gameplay_resumed()

# --- Runtime state -----------------------------------------------------------

## The CanvasLayer hosting the black fade overlay; created lazily in `_ready`.
var _fade_layer: CanvasLayer = null

## The full-rect black ColorRect whose alpha is animated to fade the screen.
var _fade_rect: ColorRect = null

## The currently loaded Room instance, freed when the next Room is loaded.
var _current_room: Node = null

## True while a Room_Transition is in progress; gameplay input is suspended for the
## whole window (Req 14.8). Also guards against overlapping transitions.
var _transitioning: bool = false

# --- Menu-flow runtime state -------------------------------------------------

## CanvasLayer hosting menus and overlays (main menu, pause, settings, controller
## prompt), below the fade overlay.
var _menu_layer: CanvasLayer = null

## The live menu/overlay instances, or null when not shown.
var _main_menu: Control = null
var _pause_menu: Control = null
var _settings_menu: Control = null
var _disconnect_prompt: Control = null

## True while a Room is loaded and gameplay is active (vs. sitting in the
## Main_Menu). Gates pause and gamepad-disconnect suspension to gameplay only.
var _in_gameplay: bool = false

## The active Room path/entry, used to reload the Room on restart (Req 17.4).
var _active_room_path: String = ""
var _active_room_entry: Vector2 = Vector2.ZERO

## Which menu the Settings interface was opened from (Req 13.7, 17.5).
var _settings_return: String = SETTINGS_FROM_MAIN

## True while gameplay is suspended specifically by a gamepad disconnect (Req 2.9),
## so a reconnect (Req 2.10) resumes the preserved state.
var _suspended_for_disconnect: bool = false


func _ready() -> void:
	# Enforce the minimum resizable window size on desktop. No-op on mobile, where
	# orientation/size is fixed by the handheld orientation lock.
	if not OS.has_feature("mobile"):
		var window := get_window()
		if window != null:
			window.min_size = desktop_minimum_window_size

	# Keep coordinating menu flow while the gameplay tree is paused (Req 17.2).
	process_mode = Node.PROCESS_MODE_ALWAYS

	_ensure_fade_overlay()
	_ensure_menu_layer()
	_wire_input_signals()


# --- Public API --------------------------------------------------------------

## Whether a Room_Transition is currently in progress (Req 14.8). Listeners that
## poll (rather than react to the suspend/restore signals) can gate gameplay input
## on this.
func is_transitioning() -> bool:
	return _transitioning


## Perform a Room_Transition to the Room packed scene at [param scene_path],
## positioning the Player at [param entry_location] once the screen is black.
##
## Sequence (Req 14.5-14.8): suspend gameplay input and fade to black over
## `fade_out_seconds` (clamped to [0.2, 0.5] s); once fully black, free the current
## Room, load and instance the destination via the res://-only safe loader, add it
## to the tree, and move the Player to the entry location; fade back in over
## `fade_in_seconds` (clamped to [0.2, 0.5] s); restore gameplay input only after
## the screen has fully faded back in.
##
## This is a coroutine: `await` it to run after the transition completes. A request
## made while another transition is in progress is ignored.
func transition_to_room(scene_path: String, entry_location: Vector2) -> void:
	if _transitioning:
		push_warning("transition_to_room: ignoring request while a transition is in progress")
		return

	_transitioning = true
	gameplay_input_suspended.emit()
	room_transition_started.emit(scene_path)

	# Fade to black (Req 14.5).
	await _fade(0.0, 1.0, fade_out_seconds)

	# Screen fully black: swap the Room and place the Player (Req 14.6).
	var loaded: bool = _load_room(scene_path, entry_location)
	room_loaded.emit(scene_path)

	# Fade back in (Req 14.7).
	await _fade(1.0, 0.0, fade_in_seconds)

	# Screen fully faded back in: restore gameplay input (Req 14.8).
	_transitioning = false
	gameplay_input_restored.emit()
	room_transition_finished.emit(scene_path)

	if not loaded:
		push_error("transition_to_room: destination Room failed to load: '%s'" % scene_path)


# --- Internal: room loading --------------------------------------------------

## Load the Room packed scene at [param scene_path] via the res://-only safe loader,
## free any previously loaded Room, add the new instance to the tree, and position
## the Player at [param entry_location] (Req 14.6, 19.8). Returns true on success.
func _load_room(scene_path: String, entry_location: Vector2) -> bool:
	var packed: Resource = Types.safe_load(scene_path)
	if packed == null or not (packed is PackedScene):
		# safe_load already logged a descriptive error naming the path.
		return false

	var instance: Node = (packed as PackedScene).instantiate()
	if instance == null:
		push_error("_load_room: failed to instantiate Room: '%s'" % scene_path)
		return false

	if is_instance_valid(_current_room):
		_current_room.queue_free()
	_current_room = instance
	_room_host().add_child(instance)

	_position_player(entry_location)
	return true


## The node new Rooms are parented under. Prefers the active scene so Rooms render
## within the running game; falls back to the tree root.
func _room_host() -> Node:
	var tree: SceneTree = get_tree()
	if tree == null:
		return self
	if tree.current_scene != null:
		return tree.current_scene
	return tree.root


## Move the Player (located via the `player` node group) to [param entry_location]
## (Req 14.6, 19.7). No-op when no Player is present (e.g. headless tests).
func _position_player(entry_location: Vector2) -> void:
	var player: Node = _get_player()
	if player is Node2D:
		(player as Node2D).global_position = entry_location


## Locate the Player via the `player` node group, or null when absent (Req 19.7).
func _get_player() -> Node:
	var tree: SceneTree = get_tree()
	if tree == null:
		return null
	return tree.get_first_node_in_group(PLAYER_GROUP)


# --- Internal: fade animation ------------------------------------------------

## Create the fade overlay (a high-ordered CanvasLayer holding a transparent black
## full-rect ColorRect) once, if it does not already exist.
func _ensure_fade_overlay() -> void:
	if _fade_rect != null:
		return

	_fade_layer = CanvasLayer.new()
	_fade_layer.layer = FADE_LAYER
	add_child(_fade_layer)

	_fade_rect = ColorRect.new()
	_fade_rect.color = Color(0.0, 0.0, 0.0, 0.0)
	_fade_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	# The overlay must never swallow input; gameplay-input gating is signal-driven.
	_fade_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fade_layer.add_child(_fade_rect)


## Animate the overlay alpha from [param from_alpha] to [param to_alpha] over a
## duration clamped into [0.2, 0.5] s, driving the alpha each frame from the pure
## `fade_alpha` progress curve. Coroutine: `await` it to run once the fade ends.
func _fade(from_alpha: float, to_alpha: float, duration: float) -> void:
	_ensure_fade_overlay()
	var d: float = clamp_fade_duration(duration)

	var tree: SceneTree = get_tree()
	if tree == null:
		# No scene tree (e.g. unit tests): apply the final alpha immediately.
		_set_fade_alpha(to_alpha)
		return

	var elapsed: float = 0.0
	while elapsed < d:
		var progress: float = fade_alpha(elapsed, d)
		_set_fade_alpha(lerpf(from_alpha, to_alpha, progress))
		await tree.process_frame
		elapsed += get_process_delta_time()

	_set_fade_alpha(to_alpha)


## Apply [param alpha] (clamped to [0, 1]) to the black fade overlay.
func _set_fade_alpha(alpha: float) -> void:
	if _fade_rect != null:
		_fade_rect.color.a = clampf(alpha, 0.0, 1.0)


# --- Pure functions (decoupled from node state for testability) --------------

## Pure: clamp a requested fade [param duration] into the allowed [0.2, 0.5] s band
## for both the fade-out and fade-in halves of a Room_Transition (Req 14.5, 14.7).
static func clamp_fade_duration(duration: float) -> float:
	return clampf(duration, MIN_FADE_SECONDS, MAX_FADE_SECONDS)


## Pure: normalized fade progress in [0, 1] for [param elapsed] seconds into a fade
## of [param duration] seconds. Returns 1.0 (fully complete) for a non-positive
## duration so a degenerate fade resolves immediately, and clamps the ratio so the
## result never leaves [0, 1] (Req 14.5, 14.7).
static func fade_alpha(elapsed: float, duration: float) -> float:
	if duration <= 0.0:
		return 1.0
	return clampf(elapsed / duration, 0.0, 1.0)


# =============================================================================
# Menu flow (Req 13 Main_Menu, 17 Pause_Menu, 2.9/2.10 controller disconnect)
# =============================================================================
#
# SceneManager owns the high-level screen flow: it shows the Main_Menu, starts the
# game into the first Room, opens/closes the Settings interface, and drives the
# Pause_Menu and the gamepad-disconnected suspend/resume. Menus are scene-composed
# Control overlays added to `_menu_layer`; their controllers emit intent signals
# (start/settings/resume/restart/quit/closed) that SceneManager connects to the
# methods below, keeping flow logic in this single coordinator (project
# conventions: signals over direct calls). Pausing uses the scene-tree pause to
# halt Player physics and make all non-menu gameplay actions inert (Req 17.2);
# overlays run with PROCESS_MODE_ALWAYS so they stay live while paused.

## Connect to the InputSystem Game_Action / hotplug signals that drive menu flow:
## Pause toggles the Pause_Menu (Req 17.1, 17.3); gamepad disconnect/reconnect
## suspends/resumes gameplay (Req 2.9, 2.10).
func _wire_input_signals() -> void:
	var input := get_node_or_null("/root/InputSystem")
	if input == null:
		return
	if input.has_signal("action_pause") and not input.action_pause.is_connected(_on_pause_action):
		input.action_pause.connect(_on_pause_action)
	if input.has_signal("gamepad_disconnected") and not input.gamepad_disconnected.is_connected(_on_gamepad_disconnected):
		input.gamepad_disconnected.connect(_on_gamepad_disconnected)
	if input.has_signal("gamepad_reconnected") and not input.gamepad_reconnected.is_connected(_on_gamepad_reconnected):
		input.gamepad_reconnected.connect(_on_gamepad_reconnected)


# --- Main_Menu (Req 13) ------------------------------------------------------

## Show the Main_Menu (Req 13.1). Frees any active Room and overlays, resumes the
## scene tree, and instances the menu into the overlay layer, wiring its start and
## settings intents. Called on boot by the game-root scene and when quitting from
## the Pause_Menu (Req 17.6).
func show_main_menu() -> void:
	_clear_overlays()
	_free_current_room()
	_in_gameplay = false
	_suspended_for_disconnect = false
	get_tree().paused = false

	_main_menu = _instantiate_overlay(main_menu_scene_path)
	if _main_menu != null:
		if _main_menu.has_signal("start_requested"):
			_main_menu.start_requested.connect(start_game)
		if _main_menu.has_signal("settings_requested"):
			_main_menu.settings_requested.connect(_open_settings_from_main)
	main_menu_shown.emit()


## Start the game from the Main_Menu (Req 13.4): fade into the first Room with the
## Player positioned at the first Room entry location. Frees the menu, records the
## active Room for restart, notifies GameState of room entry, and runs the
## fade-out/load/fade-in Room_Transition.
func start_game() -> void:
	_free_overlay("_main_menu")
	_active_room_path = first_room_scene_path
	_active_room_entry = first_room_entry
	_notify_room_entry(first_room_entry)
	game_started.emit(first_room_scene_path)
	await transition_to_room(first_room_scene_path, first_room_entry)
	_in_gameplay = true


# --- Settings interface (Req 13.6, 13.7, 17.5) -------------------------------

## Open the Settings interface, remembering the [param return_context] menu to
## return to on close (Req 13.6, 17.5). The opener menu stays in the tree beneath
## the settings overlay and reappears when settings closes.
func open_settings(return_context: String) -> void:
	if is_instance_valid(_settings_menu):
		return
	_settings_return = return_context
	_settings_menu = _instantiate_overlay(settings_menu_scene_path)
	if _settings_menu != null and _settings_menu.has_signal("closed"):
		_settings_menu.closed.connect(_on_settings_closed)
	settings_opened.emit()


func _open_settings_from_main() -> void:
	open_settings(SETTINGS_FROM_MAIN)


## Close the Settings interface and return to the menu it was opened from: the
## Main_Menu (Req 13.7) or the Pause_Menu (Req 17.5). Both remain in the tree
## beneath the overlay, so closing simply frees the settings overlay.
func _on_settings_closed() -> void:
	_free_overlay("_settings_menu")
	settings_closed.emit()


# --- Pause_Menu (Req 17) -----------------------------------------------------

## Handle a Pause Game_Action: open the Pause_Menu during active gameplay, or close
## it (resume) when it is already shown (Req 17.1, 17.3). Ignored while the Settings
## interface or the controller-disconnected prompt is up, and during a
## Room_Transition.
func _on_pause_action() -> void:
	if is_instance_valid(_settings_menu) or is_instance_valid(_disconnect_prompt):
		return
	if is_instance_valid(_pause_menu):
		resume_game()
	elif _in_gameplay and not _transitioning:
		pause_game()


## Suspend gameplay and show the Pause_Menu (Req 17.1, 17.2). The scene-tree pause
## halts all Player physics and makes every non-menu gameplay action inert; the
## suspended state is preserved for resume (Req 17.3).
func pause_game() -> void:
	if is_instance_valid(_pause_menu) or not _in_gameplay:
		return
	get_tree().paused = true
	_pause_menu = _instantiate_overlay(pause_menu_scene_path)
	if _pause_menu != null:
		if _pause_menu.has_signal("resume_requested"):
			_pause_menu.resume_requested.connect(resume_game)
		if _pause_menu.has_signal("restart_requested"):
			_pause_menu.restart_requested.connect(restart_current_room)
		if _pause_menu.has_signal("settings_requested"):
			_pause_menu.settings_requested.connect(_open_settings_from_pause)
		if _pause_menu.has_signal("quit_requested"):
			_pause_menu.quit_requested.connect(return_to_main_menu)
	gameplay_suspended.emit()


## Resume from the Pause_Menu, restoring Player physics and gameplay input from the
## state preserved at suspension (Req 17.3). Closes the settings overlay too if it
## was open over the pause menu.
func resume_game() -> void:
	_free_overlay("_settings_menu")
	_free_overlay("_pause_menu")
	get_tree().paused = false
	gameplay_resumed.emit()


func _open_settings_from_pause() -> void:
	open_settings(SETTINGS_FROM_PAUSE)


## Restart the current Room (Req 17.4): reload it and position the Player at the
## Room entry location, then resume gameplay. Clears the per-room checkpoint via
## GameState so the respawn point is the Room entry again.
func restart_current_room() -> void:
	_free_overlay("_settings_menu")
	_free_overlay("_pause_menu")
	get_tree().paused = false
	if _active_room_path.is_empty():
		push_warning("restart_current_room: no active Room to restart")
		return
	_notify_room_entry(_active_room_entry)
	gameplay_resumed.emit()
	await transition_to_room(_active_room_path, _active_room_entry)
	_in_gameplay = true


## Quit to the Main_Menu from the Pause_Menu (Req 17.6).
func return_to_main_menu() -> void:
	show_main_menu()


# --- Gamepad disconnect / reconnect (Req 2.9, 2.10) --------------------------

## Suspend gameplay and show the controller-disconnected prompt when the active
## Gamepad disconnects during gameplay (Req 2.9). The scene-tree pause preserves
## the suspended gameplay state until a Gamepad reconnects (Req 2.10) or the player
## continues with Keyboard_Mouse. Ignored when not actively in gameplay or when a
## menu/prompt is already up.
func _on_gamepad_disconnected() -> void:
	if not _in_gameplay or _transitioning:
		return
	if is_instance_valid(_pause_menu) or is_instance_valid(_disconnect_prompt):
		return
	_suspended_for_disconnect = true
	get_tree().paused = true
	_disconnect_prompt = _instantiate_overlay(controller_disconnected_prompt_scene_path)
	if _disconnect_prompt != null and _disconnect_prompt.has_signal("continue_with_keyboard_mouse"):
		_disconnect_prompt.continue_with_keyboard_mouse.connect(_on_continue_with_keyboard_mouse)
	gameplay_suspended.emit()


## Resume gameplay from the preserved suspended state when a Gamepad reconnects
## while the controller-disconnected prompt is shown (Req 2.10).
func _on_gamepad_reconnected() -> void:
	if not _suspended_for_disconnect:
		return
	_resume_from_disconnect()


## Continue with Keyboard_Mouse instead of waiting for a reconnect (Req 2.9): tell
## the InputSystem to switch device, then resume from the preserved state.
func _on_continue_with_keyboard_mouse() -> void:
	var input := get_node_or_null("/root/InputSystem")
	if input != null and input.has_method("continue_with_keyboard_mouse"):
		input.continue_with_keyboard_mouse()
	_resume_from_disconnect()


func _resume_from_disconnect() -> void:
	_free_overlay("_disconnect_prompt")
	get_tree().paused = false
	_suspended_for_disconnect = false
	gameplay_resumed.emit()


# --- Overlay / room helpers --------------------------------------------------

## Create the menu/overlay CanvasLayer once, ordered below the fade overlay so a
## Room_Transition fade covers menus.
func _ensure_menu_layer() -> void:
	if _menu_layer != null:
		return
	_menu_layer = CanvasLayer.new()
	_menu_layer.layer = MENU_LAYER
	add_child(_menu_layer)


## Instance the overlay scene at [param scene_path] via the res://-only safe loader
## and add it to the overlay layer. Returns the instance, or null on failure
## (degrading gracefully without crashing).
func _instantiate_overlay(scene_path: String) -> Control:
	_ensure_menu_layer()
	var packed: Resource = Types.safe_load(scene_path)
	if packed == null or not (packed is PackedScene):
		return null
	var instance: Node = (packed as PackedScene).instantiate()
	if not (instance is Control):
		push_error("_instantiate_overlay: overlay root is not a Control: '%s'" % scene_path)
		if instance != null:
			instance.queue_free()
		return null
	_menu_layer.add_child(instance)
	return instance as Control


## Free the overlay tracked by the member named [param member], if present, and
## clear the reference. Centralizes overlay teardown so flow methods stay terse.
func _free_overlay(member: String) -> void:
	var node: Node = get(member)
	if is_instance_valid(node):
		node.queue_free()
	set(member, null)


## Free every menu/overlay instance (used when switching top-level screens).
func _clear_overlays() -> void:
	_free_overlay("_settings_menu")
	_free_overlay("_pause_menu")
	_free_overlay("_disconnect_prompt")
	_free_overlay("_main_menu")


## Free the currently loaded Room, if any (used when returning to the Main_Menu).
func _free_current_room() -> void:
	if is_instance_valid(_current_room):
		_current_room.queue_free()
	_current_room = null


## Notify GameState of (re)entry into a Room at [param entry_location] so the
## respawn point resets to the Room entry (Req 15.5, 17.4). No-op when GameState is
## absent (e.g. isolated tests).
func _notify_room_entry(entry_location: Vector2) -> void:
	var game_state := get_node_or_null("/root/GameState")
	if game_state != null and game_state.has_method("enter_room"):
		game_state.enter_room(entry_location)
