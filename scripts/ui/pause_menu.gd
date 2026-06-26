# PauseMenu (Pause_Menu overlay controller)
# Purpose: Drives the in-gameplay pause overlay (Req 17). When shown it presents
# the resume, restart-room, settings, and quit options as a navigable list and
# translates Confirm Game_Actions into high-level intents that SceneManager acts
# on (`resume_requested`, `restart_requested`, `settings_requested`,
# `quit_requested`). The actual suspend/resume (halting Player physics via the
# scene-tree pause) and room reload are owned by SceneManager so the pause flow
# lives in one coordinator (project conventions: signals over direct calls).
#
# This overlay runs with PROCESS_MODE_ALWAYS so it keeps navigating and confirming
# while the rest of the tree is paused (Req 17.2 halts gameplay physics; the menu
# must stay live). Because gameplay nodes are paused, all gameplay Game_Actions
# other than the menu navigation/confirm/pause controls are inert (Req 17.2).
#
# Selection logic is delegated to the pure MenuModel so the menu-flow example tests
# (task 16.3) can exercise focus/confirm resolution without a scene tree. The scene
# file is composition-only.
extends Control

const OPTION_RESUME: String = "resume"
const OPTION_RESTART: String = "restart"
const OPTION_SETTINGS: String = "settings"
const OPTION_QUIT: String = "quit"

## Colors indicating the focused option versus the unfocused options.
@export var focused_color: Color = Color(1.0, 0.9, 0.4)
@export var unfocused_color: Color = Color(1.0, 1.0, 1.0)

## Resume: close and resume from the preserved suspended state (Req 17.3).
signal resume_requested()
## Restart room: reload the current Room at its entry and resume (Req 17.4).
signal restart_requested()
## Settings: open the Settings_System interface over the pause menu (Req 17.5).
signal settings_requested()
## Quit: return to the Main_Menu (Req 17.6).
signal quit_requested()

@onready var _resume: Label = $CenterContainer/VBox/Resume
@onready var _restart: Label = $CenterContainer/VBox/Restart
@onready var _settings: Label = $CenterContainer/VBox/Settings
@onready var _quit: Label = $CenterContainer/VBox/Quit

## Option ids in display order (Req 17.1), kept in lockstep with `_option_nodes`.
var _option_ids: PackedStringArray = PackedStringArray([
	OPTION_RESUME, OPTION_RESTART, OPTION_SETTINGS, OPTION_QUIT,
])
var _option_nodes: Array[Control] = []
var _focus: int = 0


func _ready() -> void:
	# Stay live while the gameplay tree is paused (Req 17.2).
	process_mode = Node.PROCESS_MODE_ALWAYS
	_option_nodes = [_resume, _restart, _settings, _quit]

	var input := get_node_or_null("/root/InputSystem")
	if input != null and input.has_signal("action_confirm"):
		# Confirm activates the focused option (Req 17.3-17.6). The Pause toggle
		# itself is owned by SceneManager so a second Pause resumes (Req 17.3).
		input.action_confirm.connect(confirm_focused_option)

	_update_highlight()


## Move focus by [param delta], wrapping, and refresh the highlight.
func navigate(delta: int) -> void:
	_focus = MenuModel.move_focus(_focus, delta, _option_ids.size())
	_update_highlight()


## Set the focused option index directly (wrapped) and refresh.
func set_focus(index: int) -> void:
	_focus = MenuModel.wrap_focus(index, _option_ids.size())
	_update_highlight()


## The id of the currently focused option ("" when none).
func get_focused_option() -> String:
	return MenuModel.resolve_confirm(_option_ids, _focus)


## Resolve and act on a Confirm against the focused option (Req 17.3-17.6). Emits
## the matching intent and returns the resolved option id.
func confirm_focused_option() -> String:
	var option: String = MenuModel.resolve_confirm(_option_ids, _focus)
	match option:
		OPTION_RESUME:
			resume_requested.emit()
		OPTION_RESTART:
			restart_requested.emit()
		OPTION_SETTINGS:
			settings_requested.emit()
		OPTION_QUIT:
			quit_requested.emit()
		_:
			pass
	return option


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_up"):
		navigate(-1)
		accept_event()
	elif event.is_action_pressed("ui_down"):
		navigate(1)
		accept_event()
	elif event.is_action_pressed("ui_accept"):
		confirm_focused_option()
		accept_event()
	elif event.is_action_pressed("ui_cancel"):
		# Cancel/back resumes from the preserved state (Req 17.3).
		resume_requested.emit()
		accept_event()


func _update_highlight() -> void:
	for i in _option_nodes.size():
		var node: Control = _option_nodes[i]
		if node == null:
			continue
		node.modulate = focused_color if i == _focus else unfocused_color
