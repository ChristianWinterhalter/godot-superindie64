# Player (CharacterBody2D custom physics)
# Purpose: The controllable Cid character, implemented as a CharacterBody2D with
# fully custom physics rather than Godot's built-in gravity. Each physics frame
# the node integrates its velocity through the pure, node-independent
# `step_velocity` function: outside the Charge_State it accumulates gravity
# (clamping downward speed to terminal velocity) and decays horizontal speed
# toward zero by a configured drag without ever flipping its sign; inside the
# Charge_State it holds velocity at zero so a launch can be aimed from rest.
# The integration math is isolated as a static function so it can be exercised by
# property tests (Properties 22, 23, 24) without a running scene tree. The node
# is registered to the `Player` collision layer and added to the `player` group
# so other systems detect it via node groups rather than direct references
# (Req 9.1-9.6, 19.7).
class_name Player
extends CharacterBody2D

## Downward gravity acceleration in pixels per second squared (Req 9.2).
## Tunable in the inspector; constrained to the requirement's 800-3000 range.
@export_range(800.0, 3000.0, 1.0) var gravity: float = 1400.0

## Maximum downward speed in pixels per second (Req 9.3). Downward velocity is
## clamped to this value; constrained to the requirement's 200-1200 range.
@export_range(200.0, 1200.0, 1.0) var terminal_velocity: float = 600.0

## Horizontal drag deceleration in pixels per second squared (Req 9.4). Each
## frame the horizontal speed is reduced by this amount toward zero;
## constrained to the requirement's 100-4000 range.
@export_range(100.0, 4000.0, 1.0) var horizontal_drag: float = 1200.0

## The 1-based index of the `Player` named collision layer (project.godot
## layer_1 = "Player").
const PLAYER_COLLISION_LAYER := 1

## Node group every Player instance joins so other systems detect the Player via
## groups rather than direct node references (Req 19.7).
const PLAYER_GROUP := "player"

## Whether the Player is currently in the Charge_State (a launch is being aimed).
## While true, velocity is held at zero (Req 9.5). The LaunchSystem toggles this.
var charge_state: bool = false


func _ready() -> void:
	# Membership on the named `Player` collision layer (Req 9.6). The mask is left
	# to the scene/other systems to configure per room; layer membership is what
	# identifies this body as the Player to group-based detection.
	set_collision_layer_value(PLAYER_COLLISION_LAYER, true)
	# Join the `player` group so collision detection elsewhere is group-based
	# rather than coupled to this concrete node (Req 19.7).
	if not is_in_group(PLAYER_GROUP):
		add_to_group(PLAYER_GROUP)


## Pure velocity integration for one physics frame.
##
## Decoupled from the node so it can be property-tested without a scene tree
## (Properties 22, 23, 24). Returns the next-frame velocity given the current
## [param velocity], the [param charge_state] flag, the tunables, and the frame
## [param delta] in seconds. Down is +y in Godot's 2D coordinate space.
##
## - In the Charge_State the velocity is held at zero (Req 9.5).
## - Otherwise gravity is added to the downward (+y) component and the downward
##   speed is clamped to [param terminal_velocity]; upward motion is left
##   unclamped (Req 9.2, 9.3).
## - The horizontal component is reduced in magnitude by
##   [param horizontal_drag] * [param delta] toward zero, clamping at zero so the
##   sign never flips (Req 9.4).
static func step_velocity(
		velocity: Vector2,
		charge_state: bool,
		gravity: float,
		terminal_velocity: float,
		horizontal_drag: float,
		delta: float) -> Vector2:
	# Charge_State: freeze velocity at zero (Req 9.5).
	if charge_state:
		return Vector2.ZERO

	var result := velocity

	# Gravity accumulation with terminal-velocity clamp on downward speed only
	# (Req 9.2, 9.3). Down is +y; terminal velocity caps the positive component.
	result.y += gravity * delta
	if result.y > terminal_velocity:
		result.y = terminal_velocity

	# Horizontal drag decays speed toward zero without flipping sign (Req 9.4).
	var drag_step := horizontal_drag * delta
	if result.x > 0.0:
		result.x = maxf(0.0, result.x - drag_step)
	elif result.x < 0.0:
		result.x = minf(0.0, result.x + drag_step)

	return result


func _physics_process(delta: float) -> void:
	velocity = step_velocity(
		velocity,
		charge_state,
		gravity,
		terminal_velocity,
		horizontal_drag,
		delta)
	move_and_slide()
