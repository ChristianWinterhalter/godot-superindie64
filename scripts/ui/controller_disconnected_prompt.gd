# ControllerDisconnectedPrompt (gamepad-disconnected overlay controller)
# Purpose: The prompt shown when the Gamepad serving as the Active_Input_Device
# disconnects during desktop gameplay (Req 2.9). SceneManager suspends gameplay
# (halting Player physics via the scene-tree pause, preserving the suspended state)
# and shows this overlay; it remains until either a Gamepad reconnects (Req 2.10,
# handled by SceneManager from the InputSystem `gamepad_reconnected` signal) or the
# player chooses to continue with Keyboard_Mouse here.
#
# Choosing "continue with Keyboard & Mouse" emits `continue_with_keyboard_mouse`;
# SceneManager switches the InputSystem device and resumes. The overlay runs with
# PROCESS_MODE_ALWAYS so it stays live while the gameplay tree is paused. The scene
# file is composition-only (project conventions: signals over direct calls).
extends Control

## Emitted when the player elects to continue with Keyboard_Mouse instead of
## waiting for a Gamepad reconnect (Req 2.9).
signal continue_with_keyboard_mouse()

@onready var _message: Label = $CenterContainer/VBox/Message
@onready var _continue: Label = $CenterContainer/VBox/ContinueOption


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_message.text = "Controller disconnected.\nReconnect your controller to resume."
	_continue.text = "Continue with Keyboard & Mouse"

	var input := get_node_or_null("/root/InputSystem")
	if input != null and input.has_signal("action_confirm"):
		input.action_confirm.connect(_on_confirm)


## Activate the single "continue with Keyboard & Mouse" option (Req 2.9).
func confirm() -> void:
	continue_with_keyboard_mouse.emit()


func _on_confirm() -> void:
	confirm()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_accept"):
		confirm()
		accept_event()
