# Example (GUT) tests for the InputSystem (autoload).
#
# Feature: cid-mobile-platformer (task 2.7)
# These are concrete, example-based tests (NOT property tests) covering:
#   - Per-device binding descriptors for representative Game_Actions on TOUCH,
#     GAMEPAD, and KEYBOARD_MOUSE (Req 2.2, 2.3, 2.4).
#   - Desktop device selection on gamepad connect / keyboard-mouse fallback
#     (Req 2.7, 2.8).
#   - The disconnect -> suspend -> reconnect -> resume hotplug cycle, plus the
#     continue-with-keyboard-mouse fallback (Req 2.9, 2.10).
#
# InputSystem is an autoload with no class_name, so we instantiate the script
# directly for a clean, isolated instance per test. On a Desktop_Platform test
# machine `_is_mobile` is false; we force it false in before_each so the
# gamepad/keyboard-mouse desktop paths are exercisable regardless of the host and
# so no path early-returns on the mobile guard. The hotplug handler methods are
# driven directly (rather than through real OS device events) and signals are
# watched to assert the suspend/resume broadcasts.
extends GutTest

const InputSystemScript = preload("res://autoloads/input_system.gd")

var _input


func before_each() -> void:
	_input = InputSystemScript.new()
	add_child_autofree(_input)
	# Force the desktop branch so gamepad / keyboard-mouse paths run on any host.
	_input._is_mobile = false


# --- Per-device action mappings (Req 2.2, 2.3, 2.4) -------------------------

# Validates: Requirements 2.2
# On TOUCH, Aim and Charge bind to the Left_Touch_Zone drag/hold while
# Grapple binds to the Right_Touch_Zone and Pause to an on-screen button.
func test_touch_bindings_route_to_expected_zones() -> void:
	var aim: Dictionary = _input.get_binding(Types.Device.TOUCH, InputSystemScript.GameAction.AIM)
	assert_eq(aim.get("source"), "touch_drag", "TOUCH Aim should be a touch drag")
	assert_eq(aim.get("zone"), "left", "TOUCH Aim lives in the Left_Touch_Zone")

	var charge: Dictionary = _input.get_binding(Types.Device.TOUCH, InputSystemScript.GameAction.CHARGE)
	assert_eq(charge.get("zone"), "left", "TOUCH Charge lives in the Left_Touch_Zone")

	var grapple: Dictionary = _input.get_binding(Types.Device.TOUCH, InputSystemScript.GameAction.GRAPPLE)
	assert_eq(grapple.get("zone"), "right", "TOUCH Grapple lives in the Right_Touch_Zone")

	var pause: Dictionary = _input.get_binding(Types.Device.TOUCH, InputSystemScript.GameAction.PAUSE)
	assert_eq(pause.get("source"), "touch_button", "TOUCH Pause is an on-screen button")


# Validates: Requirements 2.3
# On a GAMEPAD, Charge binds to the left trigger/shoulder held, Aim to the left
# analog stick, and Pause to Start.
func test_gamepad_bindings_use_expected_controls() -> void:
	var charge: Dictionary = _input.get_binding(Types.Device.GAMEPAD, InputSystemScript.GameAction.CHARGE)
	assert_eq(charge.get("trigger"), JOY_AXIS_TRIGGER_LEFT,
		"GAMEPAD Charge uses the left trigger")
	assert_eq(charge.get("button"), JOY_BUTTON_LEFT_SHOULDER,
		"GAMEPAD Charge uses the left shoulder")
	assert_eq(charge.get("press"), "hold", "GAMEPAD Charge is engaged by holding")

	var aim: Dictionary = _input.get_binding(Types.Device.GAMEPAD, InputSystemScript.GameAction.AIM)
	assert_eq(aim.get("source"), "joy_axis", "GAMEPAD Aim reads an analog axis")
	assert_eq(aim.get("axis"), JOY_AXIS_LEFT_X, "GAMEPAD Aim reads the left stick")

	var pause: Dictionary = _input.get_binding(Types.Device.GAMEPAD, InputSystemScript.GameAction.PAUSE)
	assert_eq(pause.get("button"), JOY_BUTTON_START, "GAMEPAD Pause maps to Start")


# Validates: Requirements 2.4
# On KEYBOARD_MOUSE, Pause maps to Escape and Aim to a left-button mouse drag.
func test_keyboard_mouse_bindings_use_expected_controls() -> void:
	var pause: Dictionary = _input.get_binding(Types.Device.KEYBOARD_MOUSE, InputSystemScript.GameAction.PAUSE)
	assert_eq(pause.get("source"), "key", "KEYBOARD_MOUSE Pause is a key binding")
	assert_true(pause.get("keys", []).has(KEY_ESCAPE),
		"KEYBOARD_MOUSE Pause is bound to Escape")

	var aim: Dictionary = _input.get_binding(Types.Device.KEYBOARD_MOUSE, InputSystemScript.GameAction.AIM)
	assert_eq(aim.get("source"), "mouse_drag", "KEYBOARD_MOUSE Aim is a mouse drag")
	assert_eq(aim.get("button"), MOUSE_BUTTON_LEFT,
		"KEYBOARD_MOUSE Aim drags with the left mouse button")


# Validates: Requirements 2.2, 2.3, 2.4
# Every supported device provides a complete, non-empty binding set so that no
# Game_Action is ever left unbound.
func test_every_device_has_complete_bindings() -> void:
	assert_true(_input.has_complete_bindings(Types.Device.TOUCH),
		"TOUCH must bind every Game_Action")
	assert_true(_input.has_complete_bindings(Types.Device.GAMEPAD),
		"GAMEPAD must bind every Game_Action")
	assert_true(_input.has_complete_bindings(Types.Device.KEYBOARD_MOUSE),
		"KEYBOARD_MOUSE must bind every Game_Action")


# --- Desktop device selection (Req 2.7, 2.8) --------------------------------

# Validates: Requirements 2.7
# Connecting a gamepad on the desktop selects it as the Active_Input_Device.
func test_gamepad_connect_selects_gamepad() -> void:
	_input.continue_with_keyboard_mouse()
	assert_eq(_input.get_active_device(), Types.Device.KEYBOARD_MOUSE,
		"precondition: start on keyboard-mouse")

	_input._handle_gamepad_connected(0)

	assert_eq(_input.get_active_device(), Types.Device.GAMEPAD,
		"connecting a gamepad makes it the Active_Input_Device")
	assert_eq(_input._active_pad_id, 0, "the connected pad id is tracked as active")


# Validates: Requirements 2.8
# continue_with_keyboard_mouse falls the desktop back to Keyboard_Mouse.
func test_continue_with_keyboard_mouse_selects_keyboard_mouse() -> void:
	_input._handle_gamepad_connected(0)
	assert_eq(_input.get_active_device(), Types.Device.GAMEPAD, "precondition: on gamepad")

	_input.continue_with_keyboard_mouse()

	assert_eq(_input.get_active_device(), Types.Device.KEYBOARD_MOUSE,
		"continuing without a controller selects Keyboard_Mouse")
	assert_eq(_input._active_pad_id, -1, "no gamepad remains active after fallback")


# --- Disconnect / reconnect suspend-resume cycle (Req 2.9, 2.10) ------------

# Validates: Requirements 2.9
# Disconnecting the active gamepad with none remaining emits gamepad_disconnected
# (suspend) and leaves the system awaiting reconnect.
func test_active_gamepad_disconnect_suspends() -> void:
	_input._handle_gamepad_connected(0)
	watch_signals(_input)

	_input._handle_gamepad_disconnected(0)

	assert_signal_emit_count(_input, "gamepad_disconnected", 1,
		"losing the active gamepad suspends gameplay")
	assert_true(_input._awaiting_gamepad_reconnect,
		"system awaits a reconnect after the disconnect")
	assert_eq(_input._active_pad_id, -1, "no gamepad is active while suspended")


# Validates: Requirements 2.10
# Reconnecting a gamepad while suspended emits gamepad_reconnected (resume) and
# reselects the gamepad as the Active_Input_Device.
func test_gamepad_reconnect_resumes() -> void:
	_input._handle_gamepad_connected(0)
	_input._handle_gamepad_disconnected(0)
	assert_true(_input._awaiting_gamepad_reconnect, "precondition: suspended")
	watch_signals(_input)

	_input._handle_gamepad_connected(1)

	assert_signal_emit_count(_input, "gamepad_reconnected", 1,
		"a reconnect while suspended resumes gameplay")
	assert_eq(_input.get_active_device(), Types.Device.GAMEPAD,
		"the reconnected gamepad becomes the Active_Input_Device")
	assert_eq(_input._active_pad_id, 1, "the reconnected pad id is now active")
	assert_false(_input._awaiting_gamepad_reconnect,
		"no longer awaiting a reconnect after resume")


# Validates: Requirements 2.9, 2.10
# The full cycle: connect -> disconnect (suspend) -> continue with keyboard-mouse
# resolves the prompt without a reconnect, and a later gamepad connect does NOT
# fire a spurious reconnect resume.
func test_disconnect_then_continue_with_keyboard_mouse() -> void:
	_input._handle_gamepad_connected(0)
	_input._handle_gamepad_disconnected(0)
	watch_signals(_input)

	_input.continue_with_keyboard_mouse()

	assert_eq(_input.get_active_device(), Types.Device.KEYBOARD_MOUSE,
		"the player chose to continue on keyboard-mouse")
	assert_false(_input._awaiting_gamepad_reconnect,
		"choosing keyboard-mouse clears the awaiting-reconnect state")

	# A gamepad connecting afterwards is a fresh selection, not a resume.
	_input._handle_gamepad_connected(2)
	assert_signal_emit_count(_input, "gamepad_reconnected", 0,
		"a later connect after KM fallback is not a suspended-state resume")
	assert_eq(_input.get_active_device(), Types.Device.GAMEPAD,
		"the new gamepad still becomes the Active_Input_Device")
