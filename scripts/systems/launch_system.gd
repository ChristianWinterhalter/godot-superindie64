# LaunchSystem (scene-local gameplay node)
# Purpose: Owns Cid's slingshot launch feature (Req 5, 6): aiming, the frozen
# Charge_State, the trajectory-arc preview, launch-power computation, the power
# indicator color, and the launch impulse applied to the Player. This file
# (task 7.1) establishes the system scaffold plus the PURE launch-power and
# impulse math; the runtime charge-state / aiming / preview / execution behavior
# (task 7.2) composes these pure functions with live node state.
#
# The launch-power math is split into small, side-effect-free static functions so
# the correctness properties can be exercised directly by property tests without
# a running scene tree:
#   - compute_drag_power      touch/mouse power from drag distance + release
#                             velocity, with the drag-distance contribution
#                             clamped at the maximum launch radius (Req 5.8,
#                             5.11, 5.14; Property 10, 11).
#   - compute_stick_power     gamepad power normalized to 0.0 at the deadzone and
#                             1.0 at full deflection (Req 5.9, 5.14; Property 10,
#                             12).
#   - charge_over_time_factor / apply_charge_over_time
#                             optional gamepad charge-over-time scaling whose
#                             factor is bounded to [1.0, max_factor] and saturates
#                             at the hold cap (Req 5.10; Property 10, 13).
#   - power_color             power indicator hue transitioning continuously and
#                             monotonically from a cool hue at 0.0 power to a warm
#                             hue at 1.0 power (Req 5.7).
#   - launch_impulse          the applied impulse, directed opposite the aim
#                             vector and linear in launch power (Req 6.1, 6.2;
#                             Property 16).
#
# Every computed launch-power value is constrained to the inclusive range
# [0.0, 1.0] (Req 5.14; Property 10). All tunables are exposed as @export values
# (Req 19.4) that default to the canonical constants the pure functions enforce.
class_name LaunchSystem
extends Node2D

## Maximum launch radius in Internal_Resolution pixels. Drag distance beyond this
## contributes no additional launch power (Req 5.11).
const DEFAULT_MAX_LAUNCH_RADIUS_PX: float = 120.0

## Minimum launch threshold for touch/mouse aiming, in screen pixels (Req 6.8).
const DEFAULT_MIN_DRAG_PX: float = 8.0

## Charge-over-time bounds for gamepad aiming (Req 5.10): the scaling factor rises
## from 1.0 at zero hold to DEFAULT_CHARGE_MAX_FACTOR reached at
## DEFAULT_CHARGE_HOLD_CAP_SECONDS. The max factor lives in [1.0, 3.0] and the
## hold cap in [0.3, 2.0] s.
const DEFAULT_CHARGE_MAX_FACTOR: float = 2.0
const DEFAULT_CHARGE_HOLD_CAP_SECONDS: float = 1.0

## Maximum impulse magnitude (px/s) applied at full (1.0) launch power (Req 6.2).
const DEFAULT_MAX_IMPULSE: float = 800.0

## Relative weights of the drag-distance and release-velocity contributions to
## touch/mouse launch power (Req 5.8). They sum to 1.0 so the combined power stays
## within [0.0, 1.0].
const DRAG_DISTANCE_WEIGHT: float = 0.7
const DRAG_VELOCITY_WEIGHT: float = 0.3

## Reference release speed (px/s) at or above which the release-velocity
## contribution saturates. Used to normalize the velocity term into [0.0, 1.0].
const REFERENCE_RELEASE_VELOCITY_PX: float = 600.0

## Power-indicator hues (HSV, 0..1). Power 0.0 maps to the cool hue and power 1.0
## to the warm hue; the hue moves monotonically between them (Req 5.7).
const COOL_HUE: float = 0.6
const WARM_HUE: float = 0.0
const POWER_COLOR_SATURATION: float = 0.9
const POWER_COLOR_VALUE: float = 1.0

# --- Editor-tunable values (mirror the canonical constants above; Req 19.4) ---

## Maximum launch radius in Internal_Resolution pixels (Req 5.11).
@export var max_launch_radius_px: float = DEFAULT_MAX_LAUNCH_RADIUS_PX

## Minimum drag distance (screen px) that counts as a launch (Req 6.8).
@export var min_drag_px: float = DEFAULT_MIN_DRAG_PX

## Maximum charge-over-time factor, constrained to [1.0, 3.0] (Req 5.10).
@export var charge_max_factor: float = DEFAULT_CHARGE_MAX_FACTOR

## Hold duration (s) at which the charge-over-time factor saturates, constrained
## to [0.3, 2.0] (Req 5.10).
@export var charge_hold_cap_seconds: float = DEFAULT_CHARGE_HOLD_CAP_SECONDS

## Impulse magnitude (px/s) applied at full launch power (Req 6.2).
@export var max_impulse: float = DEFAULT_MAX_IMPULSE


# --- Pure functions (decoupled from node state for property testing) ---

## Pure: compute the touch/mouse launch power from [param drag_distance_px] and
## [param release_velocity], normalized to [0.0, 1.0] (Req 5.8, 5.14).
##
## The drag-distance contribution is normalized against [param max_radius_px] and
## clamped at 1.0, so any drag distance beyond the maximum launch radius yields
## exactly the same power as a drag at the maximum launch radius (Req 5.11). For a
## fixed release velocity the result is therefore non-decreasing in drag distance
## (Property 11). The release-velocity contribution is normalized against the
## reference release speed and clamped, then combined with fixed weights that sum
## to 1.0 so the combined power never leaves [0.0, 1.0] (Property 10).
static func compute_drag_power(drag_distance_px: float, release_velocity: float,
		max_radius_px: float) -> float:
	var distance_norm: float
	if max_radius_px > 0.0:
		distance_norm = clampf(drag_distance_px / max_radius_px, 0.0, 1.0)
	else:
		# Degenerate radius: any positive drag is treated as full distance.
		distance_norm = 1.0 if drag_distance_px > 0.0 else 0.0

	var velocity_norm: float = clampf(
		absf(release_velocity) / REFERENCE_RELEASE_VELOCITY_PX, 0.0, 1.0)

	var power: float = DRAG_DISTANCE_WEIGHT * distance_norm \
		+ DRAG_VELOCITY_WEIGHT * velocity_norm
	return clampf(power, 0.0, 1.0)


## Pure: compute the gamepad launch power from a left-stick
## [param deflection_magnitude] (0..1) given the [param deadzone] (Req 5.9, 5.14).
##
## Power is 0.0 at or below the deadzone and rises linearly to 1.0 at full
## deflection (magnitude 1.0), so it is non-decreasing in magnitude with the
## documented endpoints (Property 10, 12). A deadzone of 1.0 or greater (degenerate)
## yields 0.0 power for every deflection.
static func compute_stick_power(deflection_magnitude: float, deadzone: float) -> float:
	var span: float = 1.0 - deadzone
	if span <= 0.0:
		return 0.0
	if deflection_magnitude <= deadzone:
		return 0.0
	return clampf((deflection_magnitude - deadzone) / span, 0.0, 1.0)


## Pure: the charge-over-time scaling factor for a gamepad hold of
## [param hold_seconds] (Req 5.10).
##
## The factor is 1.0 at zero hold, rises linearly with hold duration, and
## saturates at [param max_factor] once the hold reaches [param hold_cap_seconds].
## It is always at least 1.0, never exceeds the (canonicalized) max factor, and is
## non-decreasing in hold duration (Property 13). [param max_factor] is clamped to
## the supported [1.0, 3.0] range and a non-positive hold cap collapses to the max
## factor for any positive hold.
static func charge_over_time_factor(hold_seconds: float, max_factor: float,
		hold_cap_seconds: float) -> float:
	var capped_max: float = clampf(max_factor, 1.0, 3.0)
	if hold_cap_seconds <= 0.0:
		# Degenerate cap: saturate immediately for any non-negative hold.
		return capped_max
	var t: float = clampf(hold_seconds / hold_cap_seconds, 0.0, 1.0)
	return lerpf(1.0, capped_max, t)


## Pure: scale a [param base_power] by the charge-over-time factor for a hold of
## [param hold_seconds] (Req 5.10), keeping the result within [0.0, 1.0]
## (Req 5.14; Property 10). See [method charge_over_time_factor] for the factor's
## bounds and monotonicity.
static func apply_charge_over_time(base_power: float, hold_seconds: float,
		max_factor: float, hold_cap_seconds: float) -> float:
	var factor: float = charge_over_time_factor(
		hold_seconds, max_factor, hold_cap_seconds)
	return clampf(base_power * factor, 0.0, 1.0)


## Pure: the power-indicator color for a launch [param power] in [0.0, 1.0]
## (Req 5.7).
##
## The hue interpolates linearly from [constant COOL_HUE] at 0.0 power to
## [constant WARM_HUE] at 1.0 power, so the color transitions continuously and
## monotonically from cool to warm as power increases. Power is clamped to
## [0.0, 1.0] before mapping.
static func power_color(power: float) -> Color:
	var p: float = clampf(power, 0.0, 1.0)
	var hue: float = lerpf(COOL_HUE, WARM_HUE, p)
	return Color.from_hsv(hue, POWER_COLOR_SATURATION, POWER_COLOR_VALUE)


## Pure: the launch impulse applied to the Player for a launch [param power] and
## [param aim_vector], scaled by [param max_impulse] (Req 6.1, 6.2).
##
## The impulse is directed opposite the aim vector (the normalized negation of
## [param aim_vector]) and its magnitude is linear in launch power: scaling power
## by a factor k scales the magnitude by k (Property 16). A zero-length aim vector
## produces a zero impulse. Power is clamped to [0.0, 1.0] so the magnitude stays
## within [0, max_impulse].
static func launch_impulse(power: float, aim_vector: Vector2,
		max_impulse: float) -> Vector2:
	if aim_vector.length_squared() == 0.0:
		return Vector2.ZERO
	var direction: Vector2 = -aim_vector.normalized()
	var magnitude: float = clampf(power, 0.0, 1.0) * max_impulse
	return direction * magnitude


## Pure: the minimum launch threshold, expressed in the active device's native aim
## magnitude unit, for [param device] (Req 6.8, 6.9).
##
## For touch on Mobile_Platform and for Keyboard_Mouse the threshold is the drag
## distance [param min_drag_px] in screen pixels (Req 6.8). For a Gamepad the
## threshold is the left-stick Stick_Deadzone magnitude [param deadzone], since
## gamepad aim magnitude is a 0..1 deflection (Req 6.9). The returned value is
## compared against the aim-vector length both to gate the Charge_State launch
## (Req 6.1, 6.7) and to gate the trajectory-arc preview (Req 5.3, 5.13), so the
## "minimum launch threshold" is a single source of truth.
static func min_threshold_for_device(device: int, min_drag_px: float,
		deadzone: float) -> float:
	if device == Types.Device.GAMEPAD:
		return deadzone
	return min_drag_px


## Pure: the trajectory-arc preview direction for an [param aim_vector] (Req 5.3,
## 5.4). The arc is oriented opposite the aim, i.e. the normalized negation of the
## aim vector. A zero-length aim yields the zero vector (no orientation), which the
## caller pairs with arc suppression below the minimum threshold (Req 5.13).
static func preview_direction(aim_vector: Vector2) -> Vector2:
	if aim_vector.length_squared() == 0.0:
		return Vector2.ZERO
	return -aim_vector.normalized()


# --- Runtime charge-state / aiming / preview / execution (task 7.2) ----------
#
# This section composes the pure functions above with live node state: it
# consumes the InputSystem Game_Action signals (action_charge_started /
# action_charge_released) and queries (get_aim_vector, get_active_device,
# get_charge_hold_seconds), drives the Player in and out of the Charge_State,
# renders the anchor / trajectory-arc / power indicator, and applies the launch
# impulse, haptic pulse, and whoosh SFX on release. Autoload references are
# resolved defensively (get_node_or_null) and the Player is found by group, so the
# node degrades gracefully when wired into a partial scene or exercised by tests.

## Radius (px) of the rendered charge anchor marker (Req 5.2).
const ANCHOR_RADIUS_PX: float = 4.0

## Number of sampled points used to draw the ballistic trajectory-arc preview.
const ARC_SAMPLE_COUNT: int = 16

## Seconds between sampled trajectory points used purely for the preview curve.
const ARC_SAMPLE_STEP_SECONDS: float = 0.04

## Haptic pulse duration on launch, kept at or under 50 ms (Req 6.5).
const HAPTIC_PULSE_MSEC: int = 50
const HAPTIC_PULSE_SECONDS: float = 0.05

## Fallback gravity (px/s^2) for the preview arc when no Player gravity is known.
const PREVIEW_FALLBACK_GRAVITY: float = 1400.0

## Fallback Stick_Deadzone used when the InputSystem is unavailable (mirrors the
## InputSystem default, Req 2.11).
const FALLBACK_STICK_DEADZONE: float = 0.20

## Whether gamepad charge-over-time power scaling is active (Req 5.10). Off by
## default; when on, the held-trigger duration multiplies the stick power.
@export var charge_over_time_enabled: bool = false

# --- Resolved collaborators (untyped so dynamic autoload members resolve) ----
var _input = null
var _audio = null
var _settings = null
var _player: Player = null

# --- Live charge state -------------------------------------------------------
var _charging: bool = false
var _current_device: int = Types.Device.KEYBOARD_MOUSE
var _aim_vector: Vector2 = Vector2.ZERO
var _last_aim: Vector2 = Vector2.ZERO
var _drag_speed: float = 0.0
var _anchor_position: Vector2 = Vector2.ZERO
var _show_anchor: bool = false
var _show_arc: bool = false
var _arc_direction: Vector2 = Vector2.ZERO
var _current_power: float = 0.0


func _ready() -> void:
	_input = get_node_or_null("/root/InputSystem")
	_audio = get_node_or_null("/root/AudioManager")
	_settings = get_node_or_null("/root/SettingsSystem")
	_player = _resolve_player()
	# Consume the Charge_Control Game_Action signals from the InputSystem so the
	# launch feature is driven platform-agnostically (Req 5, 6).
	if _input != null:
		if not _input.action_charge_started.is_connected(_on_charge_started):
			_input.action_charge_started.connect(_on_charge_started)
		if not _input.action_charge_released.is_connected(_on_charge_released):
			_input.action_charge_released.connect(_on_charge_released)


## Find the Player via the `player` node group rather than a hard reference, so the
## LaunchSystem stays decoupled from the concrete scene layout (Req 19.7).
func _resolve_player() -> Player:
	return get_tree().get_first_node_in_group("player") as Player


# --- Charge lifecycle --------------------------------------------------------

## Charge_Control engaged: resolve the device and anchor, gate out touch input
## that begins outside the Left_Touch_Zone (Req 5.12), then place the Player in the
## Charge_State, freeze its movement, and show the anchor within one frame
## (Req 5.2, 5.5, 5.6).
func _on_charge_started() -> void:
	_current_device = _active_device()
	_anchor_position = _resolve_anchor_position(_current_device)

	# Touch aiming beginning outside the Left_Touch_Zone is ignored and never
	# enters the Charge_State (Req 5.12).
	if _current_device == Types.Device.TOUCH and not _origin_in_left_zone(_anchor_position):
		return

	_charging = true
	_aim_vector = _sample_aim()
	_last_aim = _aim_vector
	_drag_speed = 0.0
	_current_power = 0.0
	_arc_direction = Vector2.ZERO
	_show_arc = false
	# Freeze the Player at rest so the launch is aimed from a standstill (Req 5.5,
	# 5.6); Player.step_velocity holds velocity at zero while charge_state is true.
	if _player != null:
		_player.charge_state = true
		_player.velocity = Vector2.ZERO
	# Show the anchor within one rendered frame (Req 5.2).
	_show_anchor = true
	queue_redraw()


## Charge_Control released: if the aim magnitude meets the minimum launch threshold
## apply the impulse opposite the aim scaled by power, fire a haptic pulse, and
## play the whoosh (Req 6.1-6.6); otherwise exit with no impulse and the Player at
## rest with zero residual velocity (Req 6.7). Either way the Charge_State exits
## and physics is restored (Req 6.3, 6.4). [param aim_vector] is the aim at release
## supplied by the InputSystem; power is (re)derived here from the owning pure
## functions.
func _on_charge_released(_power: float, aim_vector: Vector2) -> void:
	if not _charging:
		return

	var device: int = _current_device
	var aim: Vector2 = aim_vector
	if aim.length_squared() == 0.0:
		# Fall back to the last sampled aim when the signal carries no direction.
		aim = _aim_vector

	var threshold: float = min_threshold_for_device(device, min_drag_px, _deadzone())

	if aim.length() >= threshold:
		var power: float = _compute_power(device, aim)
		var impulse: Vector2 = launch_impulse(power, aim, max_impulse)
		# Exit the Charge_State and hand the impulse to the Player; clearing
		# charge_state restores custom physics integration (Req 6.3, 6.4).
		if _player != null:
			_player.charge_state = false
			_player.velocity = impulse
		_fire_haptics(device)
		_play_launch_whoosh()
	else:
		# Sub-threshold release: no impulse, Player at rest with zero residual
		# velocity at the launch origin (Req 6.7).
		if _player != null:
			_player.charge_state = false
			_player.velocity = Vector2.ZERO

	_end_charge()


## Clear all charge/preview state and refresh the drawing (hides anchor and arc).
func _end_charge() -> void:
	_charging = false
	_show_anchor = false
	_show_arc = false
	_current_power = 0.0
	queue_redraw()


# --- Per-frame aiming and preview (Req 5.3, 5.4, 5.13) -----------------------

func _physics_process(delta: float) -> void:
	if not _charging:
		return
	if _player == null:
		_player = _resolve_player()

	_current_device = _active_device()
	var aim: Vector2 = _sample_aim()

	# Estimate the drag release velocity from the per-frame change in aim so the
	# touch/mouse power blend (compute_drag_power) has a velocity term to use.
	if delta > 0.0:
		_drag_speed = (aim - _last_aim).length() / delta
	_last_aim = aim
	_aim_vector = aim

	# Keep the Player frozen for the duration of the charge (Req 5.6).
	if _player != null:
		_player.charge_state = true
		_player.velocity = Vector2.ZERO

	# Update the trajectory-arc preview every physics frame: shown only at or above
	# the minimum threshold and oriented opposite the aim (Req 5.3, 5.4, 5.13).
	var threshold: float = min_threshold_for_device(_current_device, min_drag_px, _deadzone())
	_show_arc = aim.length() >= threshold
	_arc_direction = preview_direction(aim)
	_current_power = _compute_power(_current_device, aim)
	queue_redraw()


# --- Power composition -------------------------------------------------------

## Compose the device-appropriate pure power function with live state, yielding a
## normalized [0.0, 1.0] launch power (Req 5.8, 5.9, 5.10, 5.14).
func _compute_power(device: int, aim: Vector2) -> float:
	if device == Types.Device.GAMEPAD:
		var base: float = compute_stick_power(aim.length(), _deadzone())
		if charge_over_time_enabled:
			return apply_charge_over_time(
				base, _charge_hold_seconds(), charge_max_factor, charge_hold_cap_seconds)
		return base
	return compute_drag_power(aim.length(), _drag_speed, max_launch_radius_px)


# --- Input/query adapters ----------------------------------------------------

func _active_device() -> int:
	if _input != null:
		return _input.get_active_device()
	return _current_device


func _sample_aim() -> Vector2:
	if _input != null:
		return _input.get_aim_vector()
	return Vector2.ZERO


func _deadzone() -> float:
	if _input != null:
		return _input.stick_deadzone
	return FALLBACK_STICK_DEADZONE


func _charge_hold_seconds() -> float:
	if _input != null:
		return _input.get_charge_hold_seconds()
	return 0.0


## Resolve the anchor world position by device (Req 5.2): the touch origin on
## Mobile_Platform, the mouse press position on Keyboard_Mouse, and the Player
## position on a Gamepad. Touch origin and mouse press share the viewport pointer
## position.
func _resolve_anchor_position(device: int) -> Vector2:
	if device == Types.Device.GAMEPAD:
		return _player.global_position if _player != null else global_position
	var viewport: Viewport = get_viewport()
	if viewport != null:
		return viewport.get_mouse_position()
	return global_position


## True when a touch/mouse origin lies in the Left_Touch_Zone (Req 5.12), using the
## InputSystem's pure zone partition. When the InputSystem is unavailable the
## origin is treated as in-zone so the launch is not silently dropped.
func _origin_in_left_zone(origin: Vector2) -> bool:
	if _input == null:
		return true
	var viewport: Viewport = get_viewport()
	if viewport == null:
		return true
	var screen: Vector2 = viewport.get_visible_rect().size
	return _input.left_touch_zone(screen).has_point(origin)


# --- One-shot launch side effects (Req 6.5, 6.6) -----------------------------

## Fire a single haptic pulse of at most 50 ms on launch, gated by the player's
## haptics setting and device support (Req 6.5): device vibration on
## Mobile_Platform, gamepad rumble on Desktop_Platform.
func _fire_haptics(device: int) -> void:
	var device_supports_haptics: bool = (
		device == Types.Device.TOUCH or device == Types.Device.GAMEPAD)
	if _settings == null:
		return
	if not _settings.should_fire_haptics(device_supports_haptics):
		return

	if device == Types.Device.GAMEPAD:
		var pads: Array = Input.get_connected_joypads()
		if pads.size() > 0:
			Input.start_joy_vibration(pads[0], 0.5, 0.7, HAPTIC_PULSE_SECONDS)
	elif device == Types.Device.TOUCH:
		Input.vibrate_handheld(HAPTIC_PULSE_MSEC)


## Play the launch whoosh through the AudioManager within the release window
## (Req 6.6).
func _play_launch_whoosh() -> void:
	if _audio != null and _audio.has_method("play_sfx"):
		_audio.play_sfx(_audio.SFX_LAUNCH)


# --- Preview rendering (Req 5.2, 5.3, 5.7) -----------------------------------

func _draw() -> void:
	if not _show_anchor:
		return
	var origin: Vector2 = to_local(_anchor_position)
	# Power indicator: cool->warm hue by power, monotonic (Req 5.7).
	var indicator: Color = power_color(_current_power)
	draw_circle(origin, ANCHOR_RADIUS_PX, indicator)

	# Directional trajectory arc opposite the aim, shown only at/above threshold
	# (Req 5.3, 5.4, 5.13).
	if _show_arc and _arc_direction.length_squared() > 0.0:
		var gravity: float = _player.gravity if _player != null else PREVIEW_FALLBACK_GRAVITY
		var launch_speed: float = clampf(_current_power, 0.0, 1.0) * max_impulse
		var velocity: Vector2 = _arc_direction * launch_speed
		var prev: Vector2 = origin
		for i in range(1, ARC_SAMPLE_COUNT + 1):
			var t: float = ARC_SAMPLE_STEP_SECONDS * float(i)
			var point: Vector2 = origin + velocity * t + Vector2(0.0, 0.5 * gravity * t * t)
			draw_line(prev, point, indicator, 1.0)
			prev = point
