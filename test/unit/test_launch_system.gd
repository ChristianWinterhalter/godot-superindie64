# Example (GUT) tests for the LaunchSystem runtime behaviour: aim source per
# device, the visual anchor placement, the Charge_State transitions and physics
# restore, the per-device minimum launch threshold constants, and the launch
# haptic-pulse bound and whoosh SFX (Req 5.1, 5.2, 5.5, 5.6, 6.3, 6.4, 6.5, 6.6,
# 6.8, 6.9).
#
# These complement the property tests for the pure launch-power / impulse
# functions in test_launch_system_property.gd by exercising the live node: a small
# scene tree is built with a LaunchSystem and a real Player (CharacterBody2D,
# class_name Player) in the `player` group so the system's `as Player` resolution
# succeeds. The charge lifecycle is driven directly via `_on_charge_started()` and
# `_on_charge_released(power, aim)` so the transitions are deterministic.
#
# Automatic physics processing is disabled on both nodes so only explicit calls
# advance their state, keeping each assertion about a single intended moment (the
# Player would otherwise integrate gravity/drag on the next physics frame).
#
# The LaunchSystem `_ready()` resolves the InputSystem / AudioManager /
# SettingsSystem autoloads (present during the GUT run). A dummy "launch" SFX is
# registered with the AudioManager in `before_each` so the whoosh path does not
# `push_error` for an unregistered effect and trip the GUT error tracker.
extends GutTest

const LaunchSystemScript = preload("res://scripts/systems/launch_system.gd")
const PlayerScript = preload("res://scripts/player/player.gd")
const InputSystemScript = preload("res://autoloads/input_system.gd")

var _launch: LaunchSystem
var _player: Player
var _audio: Node
var _input: Node


func before_each() -> void:
	# Resolve the autoloads the LaunchSystem collaborates with.
	_audio = get_node("/root/AudioManager")
	_input = get_node("/root/InputSystem")
	# Register a stub stream for the launch whoosh so play_sfx does not push_error
	# for an unregistered effect (which the GUT error tracker would flag).
	_audio.register_sfx(_audio.SFX_LAUNCH, AudioStreamGenerator.new())

	# A real Player so the LaunchSystem's `as Player` resolution succeeds; it joins
	# the `player` group itself in _ready. Added before the system so the system's
	# _ready() resolves it via the group.
	_player = PlayerScript.new()
	add_child_autofree(_player)
	# Drive physics explicitly: stop the Player integrating gravity/drag so the
	# velocity asserted right after a release is exactly the applied impulse.
	_player.set_physics_process(false)

	_launch = LaunchSystemScript.new()
	add_child_autofree(_launch)
	_launch.set_physics_process(false)


# --- Threshold constants (Req 6.8, 6.9) --------------------------------------

# Validates: Requirements 6.8, 6.9
# The minimum launch threshold is the 8 screen-pixel drag distance for touch and
# Keyboard_Mouse aiming, and the Stick_Deadzone magnitude for a Gamepad.
func test_min_threshold_per_device() -> void:
	var deadzone: float = 0.2

	assert_eq(
		LaunchSystem.min_threshold_for_device(Types.Device.TOUCH, 8.0, deadzone),
		8.0, "touch threshold should be the 8 px drag distance (Req 6.8)")
	assert_eq(
		LaunchSystem.min_threshold_for_device(Types.Device.KEYBOARD_MOUSE, 8.0, deadzone),
		8.0, "keyboard-mouse threshold should be the 8 px drag distance (Req 6.8)")
	assert_eq(
		LaunchSystem.min_threshold_for_device(Types.Device.GAMEPAD, 8.0, deadzone),
		deadzone, "gamepad threshold should equal the Stick_Deadzone (Req 6.9)")

	# The canonical default drag threshold is 8 px (Req 6.8).
	assert_eq(LaunchSystem.DEFAULT_MIN_DRAG_PX, 8.0,
		"the default minimum drag threshold should be 8 screen pixels")


# --- Charge_State entry: freeze the Player (Req 5.5, 5.6) --------------------

# Validates: Requirements 5.5, 5.6
# Engaging the Charge_Control places the Player in the Charge_State and suspends
# its movement (velocity held at zero), and shows the anchor.
func test_charge_started_enters_charge_state_and_freezes_player() -> void:
	# Give the Player some motion so the freeze is observable.
	_player.velocity = Vector2(150.0, -90.0)

	_launch._on_charge_started()

	assert_true(_player.charge_state,
		"engaging the Charge_Control should place the Player in the Charge_State (Req 5.5)")
	assert_true(_player.velocity == Vector2.ZERO,
		"the Charge_State should suspend Player movement at zero velocity (Req 5.6)")
	assert_true(_launch._show_anchor,
		"the visual anchor should be shown while charging (Req 5.2)")


# --- Above-threshold release: restore physics + apply impulse (Req 6.3, 6.4) -

# Validates: Requirements 6.3, 6.4
# Releasing the Charge_Control with an above-threshold aim exits the Charge_State
# (restoring physics) and applies the launch impulse opposite the aim, scaled by
# the computed power, as the Player's velocity.
func test_above_threshold_release_restores_physics_and_applies_impulse() -> void:
	_launch._on_charge_started()

	# Aim well above the 8 px Keyboard_Mouse threshold (the active device in a
	# headless desktop run with no gamepad connected).
	var aim: Vector2 = Vector2(60.0, 0.0)
	_launch._on_charge_released(0.0, aim)

	assert_false(_player.charge_state,
		"applying a launch impulse should exit the Charge_State so physics is restored (Req 6.3, 6.4)")

	# The applied velocity equals the pure launch impulse for the recomputed power
	# (drag power with zero release velocity, since no physics frame elapsed).
	var expected_power: float = LaunchSystem.compute_drag_power(
		aim.length(), 0.0, _launch.max_launch_radius_px)
	var expected_impulse: Vector2 = LaunchSystem.launch_impulse(
		expected_power, aim, _launch.max_impulse)

	assert_ne(expected_impulse, Vector2.ZERO,
		"an above-threshold launch should produce a non-zero impulse")
	assert_true(_player.velocity.is_equal_approx(expected_impulse),
		"the Player velocity should equal the launch impulse opposite the aim (Req 6.3, 6.4)")


# --- Below-threshold release: no impulse, Player at rest (Req 6.7 boundary) ---

# Validates: Requirements 6.3, 6.4
# Releasing below the minimum launch threshold still exits the Charge_State but
# applies no impulse, leaving the Player at rest with zero residual velocity.
func test_below_threshold_release_leaves_player_at_rest() -> void:
	_launch._on_charge_started()

	# Aim magnitude (3 px) below the 8 px Keyboard_Mouse threshold.
	_launch._on_charge_released(0.0, Vector2(3.0, 0.0))

	assert_false(_player.charge_state,
		"a sub-threshold release should still exit the Charge_State (Req 6.3)")
	assert_true(_player.velocity == Vector2.ZERO,
		"a sub-threshold release should leave the Player at rest with zero residual velocity")


# --- Anchor placement on Gamepad (Req 5.2) -----------------------------------

# Validates: Requirements 5.2
# When the Active_Input_Device is a Gamepad, the visual anchor is centered on the
# Player position.
func test_anchor_resolves_to_player_position_on_gamepad() -> void:
	_player.global_position = Vector2(123.0, 45.0)

	var anchor: Vector2 = _launch._resolve_anchor_position(Types.Device.GAMEPAD)

	assert_true(anchor.is_equal_approx(_player.global_position),
		"the gamepad anchor should be centered on the Player position (Req 5.2)")


# --- Aim source per device (Req 5.1) -----------------------------------------

# Validates: Requirements 5.1
# The launch Aim_Vector is derived from the Active_Input_Device. The InputSystem
# binding table is the single source of truth for which physical source provides
# the Aim Game_Action per device, and the LaunchSystem samples aim through that
# device-routed query.
func test_aim_source_per_device() -> void:
	var aim_action: int = InputSystemScript.GameAction.AIM

	assert_eq(
		_input.get_binding(Types.Device.TOUCH, aim_action).get("source"),
		"touch_drag",
		"touch aim should derive from the Left_Touch_Zone drag (Req 5.1)")
	assert_eq(
		_input.get_binding(Types.Device.GAMEPAD, aim_action).get("source"),
		"joy_axis",
		"gamepad aim should derive from the left analog stick (Req 5.1)")
	assert_eq(
		_input.get_binding(Types.Device.KEYBOARD_MOUSE, aim_action).get("source"),
		"mouse_drag",
		"keyboard-mouse aim should derive from the mouse drag (Req 5.1)")

	# The LaunchSystem samples aim through the active device's InputSystem query
	# rather than reading any raw source directly.
	assert_eq(_launch._sample_aim(), _input.get_aim_vector(),
		"the LaunchSystem should derive aim from the Active_Input_Device query (Req 5.1)")


# --- Launch haptic pulse bound (Req 6.5) -------------------------------------

# Validates: Requirements 6.5
# The launch Haptic_Feedback pulse is a single pulse of no more than 50 ms.
func test_launch_haptic_pulse_is_bounded_to_50ms() -> void:
	assert_lte(LaunchSystem.HAPTIC_PULSE_MSEC, 50,
		"the launch haptic pulse should be no more than 50 ms (Req 6.5)")
	assert_almost_eq(LaunchSystem.HAPTIC_PULSE_SECONDS, 0.05, 0.0001,
		"the haptic pulse seconds should mirror the 50 ms bound (Req 6.5)")
	# A non-haptic device (Keyboard_Mouse) fires no pulse and degrades gracefully.
	_launch._fire_haptics(Types.Device.KEYBOARD_MOUSE)
	pass_test("Keyboard_Mouse launch fires no haptic pulse without error (Req 6.5)")


# --- Launch whoosh SFX (Req 6.6) ---------------------------------------------

# Validates: Requirements 6.6
# Applying a launch impulse plays the launch whoosh sound effect on the SFX bus
# (the AudioManager re-broadcasts the played event).
func test_above_threshold_release_plays_launch_whoosh() -> void:
	watch_signals(_audio)

	_launch._on_charge_started()
	_launch._on_charge_released(0.0, Vector2(60.0, 0.0))

	assert_signal_emitted(_audio, "sfx_played",
		"an above-threshold launch should play a SFX one-shot (Req 6.6)")
	var params: Array = get_signal_parameters(_audio, "sfx_played", 0)
	assert_eq(params[0], _audio.SFX_LAUNCH,
		"the launch should play the launch whoosh SFX (Req 6.6)")


# --- Sub-threshold release plays no whoosh (Req 6.6 boundary) ----------------

# Validates: Requirements 6.6
# A sub-threshold release applies no impulse and therefore plays no launch whoosh.
func test_below_threshold_release_plays_no_whoosh() -> void:
	watch_signals(_audio)

	_launch._on_charge_started()
	_launch._on_charge_released(0.0, Vector2(2.0, 0.0))

	assert_signal_not_emitted(_audio, "sfx_played",
		"a sub-threshold release should not play the launch whoosh (Req 6.6)")
