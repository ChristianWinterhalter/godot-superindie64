# InputSystem (autoload singleton)
# Purpose: Platform-agnostic input abstraction layer for Cid. Detects the active
# input device per platform (touch on mobile, gamepad or keyboard-and-mouse on
# desktop), owns device hotplug handling, and re-publishes every physical input
# as the fixed set of Game_Actions (Aim, Charge, Launch_Release, Grapple,
# Interact, Advance_Dialogue, Pause, Confirm). Every other system consumes only
# these Game_Action signals/queries and never touches raw touch/gamepad/keyboard
# events, so gameplay code is identical across mobile and desktop.
#
# This script (task 2.1) implements: the Game_Action signal/query surface, device
# detection and selection (TOUCH on mobile; GAMEPAD within 1 s of connect or
# KEYBOARD_MOUSE with no gamepad on desktop), gamepad hotplug signalling, and a
# complete binding table so that no Game_Action is ever left unbound on any
# device (Req 2.1, 2.12, 20.5, 20.6). Deadzone math, tap/hold classification, and
# touch-zone routing are added as pure functions in task 2.2.
extends Node

## The abstract gameplay intents exposed to every other subsystem, decoupled from
## any physical input source (Req 2.1). The set is fixed: every device provides a
## complete binding for each of these actions (Req 2.12).
enum GameAction {
	AIM,
	CHARGE,
	LAUNCH_RELEASE,
	GRAPPLE,
	INTERACT,
	ADVANCE_DIALOGUE,
	PAUSE,
	CONFIRM,
}

# --- Game_Action signals (design interface) ---------------------------------

## Emitted when the Charge_Control is first engaged on the active device.
signal action_charge_started()
## Emitted when the Charge_Control is released, carrying the normalized launch
## power [0.0, 1.0] and the aim vector at the instant of release.
signal action_charge_released(power: float, aim_vector: Vector2)
## Emitted on a Tap of the Grapple_Interact_Control (press < 200 ms).
signal action_grapple()
## Emitted on a Hold of the Grapple_Interact_Control (press >= 200 ms).
signal action_interact()
## Emitted when the Advance_Dialogue control is activated.
signal action_advance_dialogue()
## Emitted when the Confirm control is activated.
signal action_confirm()
## Emitted when the Pause control is activated.
signal action_pause()

# --- Device lifecycle signals -----------------------------------------------

## Emitted whenever the Active_Input_Device changes; carries a Types.Device value.
signal input_device_changed(device: int)
## Emitted when the Gamepad serving as the Active_Input_Device disconnects during
## desktop play, so SceneManager can suspend gameplay and show the prompt (Req 2.9).
signal gamepad_disconnected()
## Emitted when a Gamepad reconnects while the disconnected prompt is shown, so
## SceneManager can resume from the preserved suspended state (Req 2.10).
signal gamepad_reconnected()

# --- Configuration ----------------------------------------------------------

## Maximum delay allowed between a gamepad connecting and it becoming the
## Active_Input_Device (Req 2.7). Selection happens immediately on connect, well
## within this bound; the constant documents the contract for tests.
const GAMEPAD_SELECT_TIMEOUT_SECONDS := 1.0

## Press-duration boundary (ms) separating a Tap from a Hold on the
## Grapple_Interact_Control: shorter is a Tap (Grapple), this value or longer is a
## Hold (Interact) (Req 2.5, 2.6).
const TAP_HOLD_BOUNDARY_MSEC := 200.0

## The Stick_Deadzone: any Gamepad Analog_Stick_Deflection whose magnitude is
## below this value (on a 0.0-1.0 scale) is treated as a centered stick with
## deflection 0.0 (Req 2.11). Exposed as a tunable so designers can adjust feel.
@export var stick_deadzone := 0.20

# --- State ------------------------------------------------------------------

## True on iOS/Android, where gameplay input is touch-only (Req 1.7).
var _is_mobile := false
## The input source currently routing gameplay input (a Types.Device value).
var _active_device: int = Types.Device.KEYBOARD_MOUSE
## The joypad id of the gamepad currently acting as the Active_Input_Device, or
## -1 when none is active.
var _active_pad_id := -1
## True while a gamepad disconnect is pending player resolution (Req 2.9, 2.10).
var _awaiting_gamepad_reconnect := false

## Cached platform-agnostic aim vector for non-gamepad devices, updated by the
## input handling added in later tasks. Gamepad aim is sampled live.
var _aim_vector := Vector2.ZERO
## Whether the Charge_Control is currently engaged on the active device.
var _charge_engaged := false
## Time (ms, from Time.get_ticks_msec) at which the current charge began.
var _charge_start_msec := 0


func _ready() -> void:
	# The input abstraction must keep running while the gameplay tree is paused so
	# Game_Actions still drive the Pause_Menu / controller-disconnected prompt
	# (Req 17.2, 2.9). Pausing only halts gameplay nodes, not input routing.
	process_mode = Node.PROCESS_MODE_ALWAYS
	_is_mobile = _detect_is_mobile()
	# React to gamepad hotplug events for the lifetime of the session (Req 2.7-2.10).
	Input.joy_connection_changed.connect(_on_joy_connection_changed)
	_select_initial_device()


# --- Public queries (design interface) --------------------------------------

## The platform-agnostic aim direction-and-magnitude vector (Req 5.1). On a
## Gamepad this is the live left-stick deflection (raw; the Stick_Deadzone is
## applied by the pure deadzone function in task 2.2). On touch and
## keyboard-and-mouse it is the cached drag vector maintained by input handling.
func get_aim_vector() -> Vector2:
	if _active_device == Types.Device.GAMEPAD and _active_pad_id >= 0:
		return Vector2(
			Input.get_joy_axis(_active_pad_id, JOY_AXIS_LEFT_X),
			Input.get_joy_axis(_active_pad_id, JOY_AXIS_LEFT_Y)
		)
	return _aim_vector


## Whether the Charge_Control is currently engaged on the Active_Input_Device.
func is_charge_engaged() -> bool:
	return _charge_engaged


## Seconds the Charge_Control has been held since charge began, or 0.0 when not
## engaged. Used by gamepad charge-over-time scaling (Req 5.10).
func get_charge_hold_seconds() -> float:
	if not _charge_engaged:
		return 0.0
	return float(Time.get_ticks_msec() - _charge_start_msec) / 1000.0


## The Active_Input_Device as a Types.Device value (TOUCH, GAMEPAD, KEYBOARD_MOUSE).
func get_active_device() -> int:
	return _active_device


## True when running on a Mobile_Platform (iOS/Android), where input is touch-only.
func is_mobile() -> bool:
	return _is_mobile


# --- Binding completeness (Req 2.1, 2.12, 20.5, 20.6) -----------------------

## Returns the binding descriptor for [param action] on [param device], or an
## empty Dictionary when no binding exists. The binding table guarantees a
## non-empty descriptor for every (supported device, Game_Action) pair so that no
## Game_Action is ever left unbound on touch, Gamepad, or Keyboard_Mouse.
func get_binding(device: int, action: int) -> Dictionary:
	var device_table: Dictionary = _BINDINGS.get(device, {})
	return device_table.get(action, {})


## True when [param device] provides a non-empty binding for every Game_Action,
## leaving none unbound (Req 2.12, 20.5, 20.6).
func has_complete_bindings(device: int) -> bool:
	for action in GameAction.values():
		if get_binding(device, action).is_empty():
			return false
	return true


# --- Device detection and selection -----------------------------------------

## True on Mobile_Platform. Isolated so tests can reason about platform branching.
func _detect_is_mobile() -> bool:
	return OS.has_feature("mobile") or OS.get_name() in ["Android", "iOS"]


## Choose the Active_Input_Device at startup: TOUCH on mobile (Req 1.7), otherwise
## GAMEPAD when one is already connected (Req 2.7) or KEYBOARD_MOUSE as the
## desktop fallback (Req 2.8, 1.10).
func _select_initial_device() -> void:
	if _is_mobile:
		_set_active_device(Types.Device.TOUCH)
		return

	var pads := Input.get_connected_joypads()
	if pads.size() > 0:
		_active_pad_id = pads[0]
		_set_active_device(Types.Device.GAMEPAD)
	else:
		_active_pad_id = -1
		_set_active_device(Types.Device.KEYBOARD_MOUSE)


## Set the Active_Input_Device and notify listeners when it actually changes.
func _set_active_device(device: int) -> void:
	if device == _active_device:
		return
	_active_device = device
	input_device_changed.emit(device)


## Switch from a disconnected gamepad to Keyboard_Mouse when the player chooses to
## continue without a controller (Req 2.9). Called by SceneManager from the
## controller-disconnected prompt.
func continue_with_keyboard_mouse() -> void:
	if _is_mobile:
		return
	_awaiting_gamepad_reconnect = false
	_active_pad_id = -1
	_set_active_device(Types.Device.KEYBOARD_MOUSE)


# --- Gamepad hotplug (Req 2.7, 2.8, 2.9, 2.10) ------------------------------

## Handle a gamepad connecting or disconnecting. Mobile ignores gamepads entirely
## (touch-only, Req 1.7). On desktop, a connect selects the gamepad as the active
## device (Req 2.7) and a disconnect of the active gamepad suspends play via the
## gamepad_disconnected signal (Req 2.9); a reconnect resumes (Req 2.10).
func _on_joy_connection_changed(device_id: int, connected: bool) -> void:
	if _is_mobile:
		return

	if connected:
		_handle_gamepad_connected(device_id)
	else:
		_handle_gamepad_disconnected(device_id)


func _handle_gamepad_connected(device_id: int) -> void:
	_active_pad_id = device_id
	var was_awaiting := _awaiting_gamepad_reconnect
	_awaiting_gamepad_reconnect = false
	# Selection is immediate, satisfying the within-1-second bound (Req 2.7).
	_set_active_device(Types.Device.GAMEPAD)
	if was_awaiting:
		# A gamepad came back while the disconnected prompt was showing (Req 2.10).
		gamepad_reconnected.emit()


func _handle_gamepad_disconnected(device_id: int) -> void:
	# Only react to the gamepad that was serving as the Active_Input_Device.
	if _active_device != Types.Device.GAMEPAD or device_id != _active_pad_id:
		return

	_active_pad_id = -1
	# If another gamepad is still connected, fail over to it immediately.
	var remaining := Input.get_connected_joypads()
	if remaining.size() > 0:
		_active_pad_id = remaining[0]
		return

	# No gamepad remains: suspend gameplay until reconnect or KM fallback (Req 2.9).
	_awaiting_gamepad_reconnect = true
	gamepad_disconnected.emit()


# --- Pure input math (task 2.2) ---------------------------------------------
#
# Deadzone, tap/hold classification, and touch-zone partition are implemented as
# pure static functions with no dependency on node or scene-tree state, so the
# property tests for tap/hold (2.4), deadzone (2.5), and touch-zone partition
# (2.6) can exercise them directly without a running game.

## Apply the Stick_Deadzone to a raw Analog_Stick_Deflection (Req 2.11).
##
## Returns the zero vector when [param deflection]'s magnitude is strictly below
## [param deadzone] (a centered stick), and returns the deflection unchanged
## otherwise. The deflection is expected on the 0.0-1.0 magnitude scale produced
## by the analog stick; the comparison uses the vector length so direction is
## irrelevant to the threshold.
static func apply_deadzone(deflection: Vector2, deadzone: float) -> Vector2:
	if deflection.length() < deadzone:
		return Vector2.ZERO
	return deflection


## Classify a Grapple_Interact_Control press by its hold duration (Req 2.5, 2.6).
##
## Returns [code]Types.PressKind.TAP[/code] when [param duration_ms] is strictly
## less than the 200 ms boundary and [code]Types.PressKind.HOLD[/code] when it is
## 200 ms or longer. Pure and side-effect free; signal emission is handled by
## [method emit_press_action].
static func classify_press(duration_ms: float) -> int:
	if duration_ms < TAP_HOLD_BOUNDARY_MSEC:
		return Types.PressKind.TAP
	return Types.PressKind.HOLD


## The Left_Touch_Zone for a landscape mobile screen of [param screen_size]
## (Req 2.2, 20.3): the left 50% of the screen width, spanning the full height,
## anchored at the left edge.
static func left_touch_zone(screen_size: Vector2) -> Rect2:
	return Rect2(0.0, 0.0, screen_size.x * 0.5, screen_size.y)


## The Right_Touch_Zone for a landscape mobile screen of [param screen_size]
## (Req 2.2, 20.4): the right 50% of the screen width, spanning the full height,
## anchored at the horizontal center.
static func right_touch_zone(screen_size: Vector2) -> Rect2:
	var half_width := screen_size.x * 0.5
	return Rect2(half_width, 0.0, screen_size.x - half_width, screen_size.y)


## The screen zone a touch at [param position] falls in for a screen of
## [param screen_size]: "left" for the Left_Touch_Zone (Aim/Charge) and "right"
## for the Right_Touch_Zone (Grapple/Interact/Advance/Confirm). Positions on or
## past the horizontal center route to the right zone (Req 2.2).
static func touch_zone_at(position: Vector2, screen_size: Vector2) -> String:
	if position.x < screen_size.x * 0.5:
		return "left"
	return "right"


## Classify a completed Grapple_Interact_Control press of [param duration_ms] and
## emit the corresponding Game_Action: a Tap emits [signal action_grapple] and a
## Hold emits [signal action_interact] (Req 2.5, 2.6). Returns the PressKind so
## callers can react to the classification too.
func emit_press_action(duration_ms: float) -> int:
	var kind := classify_press(duration_ms)
	if kind == Types.PressKind.TAP:
		action_grapple.emit()
	else:
		action_interact.emit()
	return kind


## The deadzoned aim vector for the active device: the raw aim with the configured
## [member stick_deadzone] applied. Combines the live query with the pure deadzone
## math so consumers get gamepad-correct aim without re-implementing the threshold.
func get_deadzoned_aim_vector() -> Vector2:
	return apply_deadzone(get_aim_vector(), stick_deadzone)


# --- Mobile input gating (Req 1.7) ------------------------------------------

## On Mobile_Platform, gameplay input comes exclusively from touch sources; all
## non-touch input is ignored during gameplay.
func _is_touch_event(event: InputEvent) -> bool:
	return event is InputEventScreenTouch or event is InputEventScreenDrag


# --- Binding table -----------------------------------------------------------
#
# A complete map of Active_Input_Device -> Game_Action -> binding descriptor.
# Every supported device defines a binding for every Game_Action, so no action is
# ever left unbound (Req 2.12, 20.5, 20.6). Each descriptor names the physical
# source and, where relevant, the screen zone or press classification used. The
# table is the single source of truth consumed by per-device input handling in
# later tasks.
const _BINDINGS := {
	# Touch on Mobile_Platform (Req 2.2): Aim/Charge in the Left_Touch_Zone;
	# Grapple/Interact/Advance_Dialogue/Confirm in the Right_Touch_Zone; Pause via
	# an on-screen button so the action is never left unbound.
	Types.Device.TOUCH: {
		GameAction.AIM: {"source": "touch_drag", "zone": "left"},
		GameAction.CHARGE: {"source": "touch_hold", "zone": "left"},
		GameAction.LAUNCH_RELEASE: {"source": "touch_release", "zone": "left"},
		GameAction.GRAPPLE: {"source": "touch_tap", "zone": "right"},
		GameAction.INTERACT: {"source": "touch_hold", "zone": "right"},
		GameAction.ADVANCE_DIALOGUE: {"source": "touch_tap", "zone": "right"},
		GameAction.CONFIRM: {"source": "touch_tap", "zone": "right"},
		GameAction.PAUSE: {"source": "touch_button", "zone": "hud_pause"},
	},
	# XInput Gamepad on Desktop_Platform (Req 2.3).
	Types.Device.GAMEPAD: {
		GameAction.AIM: {"source": "joy_axis", "axis": JOY_AXIS_LEFT_X},
		GameAction.CHARGE: {"source": "joy_button", "button": JOY_BUTTON_LEFT_SHOULDER, "trigger": JOY_AXIS_TRIGGER_LEFT, "press": "hold"},
		GameAction.LAUNCH_RELEASE: {"source": "joy_trigger_release", "trigger": JOY_AXIS_TRIGGER_LEFT},
		GameAction.GRAPPLE: {"source": "joy_button", "button": JOY_BUTTON_RIGHT_SHOULDER, "press": "tap"},
		GameAction.INTERACT: {"source": "joy_button", "button": JOY_BUTTON_RIGHT_SHOULDER, "press": "hold"},
		GameAction.ADVANCE_DIALOGUE: {"source": "joy_button", "button": JOY_BUTTON_A},
		GameAction.CONFIRM: {"source": "joy_button", "button": JOY_BUTTON_A},
		GameAction.PAUSE: {"source": "joy_button", "button": JOY_BUTTON_START},
	},
	# Keyboard_Mouse on Desktop_Platform when no gamepad is connected (Req 2.4, 1.10).
	Types.Device.KEYBOARD_MOUSE: {
		GameAction.AIM: {"source": "mouse_drag", "button": MOUSE_BUTTON_LEFT},
		GameAction.CHARGE: {"source": "mouse_button", "button": MOUSE_BUTTON_LEFT, "press": "hold"},
		GameAction.LAUNCH_RELEASE: {"source": "mouse_release", "button": MOUSE_BUTTON_LEFT},
		GameAction.GRAPPLE: {"source": "mouse_button", "button": MOUSE_BUTTON_RIGHT, "press": "tap"},
		GameAction.INTERACT: {"source": "mouse_button", "button": MOUSE_BUTTON_RIGHT, "press": "hold"},
		GameAction.ADVANCE_DIALOGUE: {"source": "mouse_or_key", "button": MOUSE_BUTTON_LEFT, "keys": [KEY_SPACE, KEY_ENTER]},
		GameAction.CONFIRM: {"source": "mouse_or_key", "button": MOUSE_BUTTON_LEFT, "keys": [KEY_SPACE, KEY_ENTER]},
		GameAction.PAUSE: {"source": "key", "keys": [KEY_ESCAPE]},
	},
}
