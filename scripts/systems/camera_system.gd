# CameraSystem (scene-local gameplay node)
# Purpose: Owns the gameplay camera's smooth follow movement and screenshake for
# Cid (Req 4). The camera tracks the Player target position with positional
# smoothing such that, while the Player moves, the camera lags the target by no
# more than 32 px (Req 4.1), and while the Player is stationary the camera
# converges to within 1 px of the target within 0.5 s (Req 4.2). Screenshake is
# applied as a bounded offset on top of the follow position: a requested shake is
# clamped to the supported duration/magnitude ranges (Req 4.4), its offset never
# exceeds the (clamped) magnitude while active (Req 4.3), a new request replaces
# any active shake (Req 4.5), and the offset returns to exactly zero the frame the
# shake completes (Req 4.6).
#
# The screenshake math (`screenshake_offset`) and parameter clamping
# (`clamp_shake_params`) are implemented as PURE static functions fully decoupled
# from any node state so they can be exercised directly by property tests without
# a running scene tree. The follow step (`compute_follow_position`) is likewise a
# pure static helper. Runtime node behavior in `_physics_process` simply composes
# these pure functions with the live target position and accumulated time.
#
# Supported screenshake ranges are duration [0.05, 2.0] s and magnitude [1, 32]
# px; the maximum follow lag is 32 px and the stationary convergence window is
# 0.5 s. The `@export` tunables below expose these bounds in the editor and
# default to the canonical constants the pure functions enforce.
class_name CameraSystem
extends Camera2D

## Canonical screenshake bounds. The pure clamping/offset functions enforce these
## ranges; the `@export` tunables default to the same values so the editor view
## stays in sync with the property-tested behavior.
const SHAKE_DURATION_MIN: float = 0.05
const SHAKE_DURATION_MAX: float = 2.0
const SHAKE_MAGNITUDE_MIN: float = 1.0
const SHAKE_MAGNITUDE_MAX: float = 32.0

## Maximum distance (px) the camera is allowed to lag behind the target while the
## Player is moving (Req 4.1), and the window (s) within which the camera must
## converge to within 1 px while the Player is stationary (Req 4.2).
const MAX_FOLLOW_LAG_PX: float = 32.0
const CONVERGE_TIME_SECONDS: float = 0.5

## Convergence tolerance (px) used by the stationary-convergence guarantee.
const CONVERGE_TOLERANCE_PX: float = 1.0

# --- Editor-tunable bounds (mirror the canonical constants above) ---

## Lower/upper bounds for a requested screenshake duration in seconds.
@export var shake_duration_min: float = SHAKE_DURATION_MIN
@export var shake_duration_max: float = SHAKE_DURATION_MAX

## Lower/upper bounds for a requested screenshake magnitude in pixels.
@export var shake_magnitude_min: float = SHAKE_MAGNITUDE_MIN
@export var shake_magnitude_max: float = SHAKE_MAGNITUDE_MAX

## Maximum follow lag in pixels (Req 4.1).
@export var max_follow_lag_px: float = MAX_FOLLOW_LAG_PX

## Exponential smoothing rate (1/s) for follow. Chosen so that, starting from the
## maximum lag of 32 px, the residual offset decays to well under 1 px within the
## 0.5 s convergence window: 32 * exp(-rate * 0.5) < 1 requires rate > ~6.93, so
## the default of 16 leaves a comfortable margin (Req 4.2).
@export var follow_smoothing_rate: float = 16.0

## Node the camera follows (the Player). When unset, follow is skipped.
@export var target_path: NodePath

# --- Active screenshake state (runtime only) ---

var _shake_elapsed: float = 0.0
var _shake_duration: float = 0.0
var _shake_magnitude: float = 0.0
var _shake_seed: int = 0
var _shake_active: bool = false


func _physics_process(delta: float) -> void:
	var target: Node2D = get_node_or_null(target_path) as Node2D
	if target != null:
		global_position = compute_follow_position(
			global_position, target.global_position, delta,
			follow_smoothing_rate, max_follow_lag_px)

	# Compose the bounded screenshake offset on top of the follow position. The
	# offset returns to exactly zero the frame the shake completes (Req 4.6).
	if _shake_active:
		_shake_elapsed += delta
		offset = screenshake_offset(
			_shake_elapsed, _shake_duration, _shake_magnitude, _shake_seed)
		if _shake_elapsed >= _shake_duration:
			_shake_active = false
			offset = Vector2.ZERO


## Request a screenshake. The requested duration/magnitude are clamped to the
## supported ranges (Req 4.4) and a new request replaces any active shake by
## resetting the elapsed time (Req 4.5).
func request_screenshake(duration: float, magnitude: float, shake_seed: int = 0) -> void:
	var clamped: Dictionary = clamp_shake_params(duration, magnitude)
	_shake_duration = clamped["duration"]
	_shake_magnitude = clamped["magnitude"]
	_shake_seed = shake_seed
	_shake_elapsed = 0.0
	_shake_active = true


# --- Pure functions (decoupled from node state for property testing) ---

## Pure: advance the camera one follow step toward [param target_pos].
##
## Applies exponential smoothing at [param smoothing_rate] (1/s), then hard-clamps
## the residual distance to [param max_lag_px] so the camera never lags the target
## by more than the configured maximum while moving (Req 4.1). Because the clamp
## pulls the camera to within [param max_lag_px] every frame, the subsequent
## exponential decay converges to within 1 px of a stationary target inside the
## 0.5 s window (Req 4.2).
static func compute_follow_position(camera_pos: Vector2, target_pos: Vector2,
		delta: float, smoothing_rate: float, max_lag_px: float) -> Vector2:
	var alpha: float = 1.0
	if delta > 0.0 and smoothing_rate > 0.0:
		alpha = 1.0 - exp(-smoothing_rate * delta)
	alpha = clamp(alpha, 0.0, 1.0)

	var new_pos: Vector2 = camera_pos + (target_pos - camera_pos) * alpha

	var to_target: Vector2 = target_pos - new_pos
	if to_target.length() > max_lag_px:
		new_pos = target_pos - to_target.normalized() * max_lag_px

	return new_pos


## Pure: clamp a requested screenshake [param duration] (s) and [param magnitude]
## (px) to the supported ranges, returning `{ "duration": float, "magnitude":
## float }`. Out-of-range requests are clamped to the nearest range bound
## (Req 4.4).
static func clamp_shake_params(duration: float, magnitude: float) -> Dictionary:
	return {
		"duration": clamp(duration, SHAKE_DURATION_MIN, SHAKE_DURATION_MAX),
		"magnitude": clamp(magnitude, SHAKE_MAGNITUDE_MIN, SHAKE_MAGNITUDE_MAX),
	}


## Pure: compute the screenshake offset at [param elapsed] seconds into a shake of
## the given [param duration] and [param magnitude], seeded deterministically by
## [param seed_value].
##
## The result is deterministic in its inputs and bounded so that its magnitude
## never exceeds [param magnitude] while the shake is active (Req 4.3). A linear
## decay envelope drives the amplitude to zero as the shake ends, and the offset
## is exactly `Vector2.ZERO` at or after completion as well as for non-positive
## durations or negative elapsed times (Req 4.6).
static func screenshake_offset(elapsed: float, duration: float,
		magnitude: float, seed_value: int) -> Vector2:
	if duration <= 0.0 or elapsed < 0.0 or elapsed >= duration:
		return Vector2.ZERO

	# Linear decay envelope in (0, 1]: full amplitude at the start, zero at the end.
	var decay: float = 1.0 - (elapsed / duration)

	# Deterministic pseudo-random direction/amplitude from the seed and elapsed
	# time. Each component lies in [-1, 1]; the raw vector is clamped to unit
	# length so the final offset length is at most magnitude * decay <= magnitude.
	var phase: float = float(seed_value)
	var nx: float = sin(elapsed * 47.0 + phase * 12.9898)
	var ny: float = sin(elapsed * 53.0 + phase * 78.233 + 1.7)

	var raw: Vector2 = Vector2(nx, ny)
	if raw.length() > 1.0:
		raw = raw.normalized()

	return raw * (magnitude * decay)
