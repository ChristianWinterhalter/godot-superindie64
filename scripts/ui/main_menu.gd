# MainMenu (Main_Menu controller)
# Purpose: Drives the Cid title screen (Req 13). Composes the scene's logo, a
# platform-specific start prompt, and a settings entry into a navigable menu, and
# translates Confirm Game_Actions into high-level intents that SceneManager acts
# on. The controller owns no flow logic itself: it emits `start_requested` and
# `settings_requested` and lets SceneManager perform the fade-into-first-room and
# open/return-from-settings transitions, keeping menu flow in one coordinator
# (project conventions: signals over direct calls).
#
# Selection logic is delegated to the pure MenuModel so the menu-flow example tests
# (task 16.3) can exercise focus/confirm resolution without a scene tree. The
# scene file is composition-only; all behavior lives here.
#
# Input (Req 13.3, 13.4, 13.6, 13.8): the controller consumes the InputSystem
# `action_confirm` Game_Action and also accepts the built-in UI navigation/accept
# actions so the start prompt and settings entry are reachable on every device.
# A Confirm that targets neither option leaves the menu displayed and starts no
# transition (Req 13.8).
extends Control

## The option ids in display order. Index 0 is the start prompt, index 1 the
## settings entry; resolved via MenuModel on Confirm (Req 13.4, 13.6).
const OPTION_START: String = "start"
const OPTION_SETTINGS: String = "settings"

## Start-prompt label text per platform (Req 13.2, 13.3).
const PROMPT_MOBILE: String = "Tap to Start"
const PROMPT_DESKTOP: String = "Press Start"

## Colors used to indicate the focused option versus the unfocused options.
@export var focused_color: Color = Color(1.0, 0.9, 0.4)
@export var unfocused_color: Color = Color(1.0, 1.0, 1.0)

## Emitted when the player activates the start prompt with a Confirm (Req 13.4).
signal start_requested()
## Emitted when the player activates the settings entry with a Confirm (Req 13.6).
signal settings_requested()

@onready var _logo: Control = $CenterContainer/VBox/Logo
@onready var _start_prompt: Label = $CenterContainer/VBox/StartPrompt
@onready var _settings_entry: Label = $CenterContainer/VBox/SettingsEntry

## The ordered option ids, kept in lockstep with `_option_nodes`.
var _option_ids: PackedStringArray = PackedStringArray([OPTION_START, OPTION_SETTINGS])
## The option label nodes in the same order as `_option_ids`, for highlighting.
var _option_nodes: Array[Control] = []
## The currently focused option index (Req 13). Starts on the start prompt.
var _focus: int = 0


func _ready() -> void:
	# Keep responding while the tree is paused (e.g. settings opened over the menu).
	process_mode = Node.PROCESS_MODE_ALWAYS
	_option_nodes = [_start_prompt, _settings_entry]

	# Platform-specific start prompt (Req 13.2, 13.3).
	_start_prompt.text = PROMPT_MOBILE if _is_mobile() else PROMPT_DESKTOP
	_settings_entry.text = "Settings"

	# Consume the InputSystem Confirm Game_Action (Req 13.4, 13.6).
	var input := get_node_or_null("/root/InputSystem")
	if input != null and input.has_signal("action_confirm"):
		input.action_confirm.connect(confirm_focused_option)

	_update_highlight()


## Move the focus by [param delta] options, wrapping at both ends, and refresh the
## highlight. Used by both UI navigation input and external callers/tests.
func navigate(delta: int) -> void:
	_focus = MenuModel.move_focus(_focus, delta, _option_ids.size())
	_update_highlight()


## Set the focused option index directly (clamped/wrapped) and refresh.
func set_focus(index: int) -> void:
	_focus = MenuModel.wrap_focus(index, _option_ids.size())
	_update_highlight()


## The id of the currently focused option ("" when none is focused).
func get_focused_option() -> String:
	return MenuModel.resolve_confirm(_option_ids, _focus)


## Resolve and act on a Confirm against the currently focused option (Req 13.4,
## 13.6, 13.8). Emits the matching intent; a Confirm that targets neither option
## does nothing. Returns the resolved option id ("" when nothing happened).
func confirm_focused_option() -> String:
	var option: String = MenuModel.resolve_confirm(_option_ids, _focus)
	match option:
		OPTION_START:
			start_requested.emit()
		OPTION_SETTINGS:
			settings_requested.emit()
		_:
			# Confirm targeting neither option: remain displayed, no transition.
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


## Highlight the focused option and dim the rest (Req 13.1 visual feedback).
func _update_highlight() -> void:
	for i in _option_nodes.size():
		var node: Control = _option_nodes[i]
		if node == null:
			continue
		node.modulate = focused_color if i == _focus else unfocused_color


func _is_mobile() -> bool:
	var input := get_node_or_null("/root/InputSystem")
	if input != null and input.has_method("is_mobile"):
		return input.is_mobile()
	return OS.has_feature("mobile")
