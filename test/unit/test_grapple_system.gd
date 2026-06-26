# Example (GUT) tests for GrappleSystem rope release, attached-point
# invalidation, and the attach SFX ordering (Req 7.3, 7.5, 7.8).
#
# These complement the property tests for the pure selection/pendulum functions
# in test_grapple_system_property.gd by exercising the live node behaviour: a
# small scene tree is built with a GrappleSystem, a fake Player in the `player`
# group, and Grapple_Point Node2Ds in the `grappleable` group. The grapple
# action is driven directly via `_on_grapple_action()` and physics frames via
# `_physics_process()` so the transitions are deterministic.
#
# Automatic physics processing is disabled on the system under test
# (`set_physics_process(false)`) so only explicit `_physics_process()` calls
# advance its state, keeping each assertion about a single, intended frame.
#
# `hook_fire_duration_seconds` is set to 0 so the attach SFX sequence emits both
# the hook-fire and the attach-clunk synchronously (no awaited timer), letting
# the ordering be asserted without timing flakiness.
extends GutTest

const GrappleSystemScript = preload("res://scripts/systems/grapple_system.gd")

var _grapple: GrappleSystem
var _player: Node2D


func before_each() -> void:
	_grapple = GrappleSystemScript.new()
	# Emit both attach SFX synchronously (no awaited hook-fire timer).
	_grapple.hook_fire_duration_seconds = 0.0
	add_child_autofree(_grapple)
	# Drive physics frames explicitly for deterministic transitions.
	_grapple.set_physics_process(false)

	_player = Node2D.new()
	_player.add_to_group("player")
	_player.global_position = Vector2.ZERO
	add_child_autofree(_player)

	watch_signals(_grapple)


# Create a Grapple_Point Node2D in the `grappleable` group at [param pos].
func _make_grapple_point(pos: Vector2) -> Node2D:
	var point := Node2D.new()
	point.add_to_group("grappleable")
	add_child_autofree(point)
	point.global_position = pos
	return point


# --- Rope release on a second Grapple action (Req 7.3) -----------------------

# Validates: Requirements 7.3
# A first Grapple action attaches a rope; the second Grapple action releases it
# and restores unconstrained physics, emitting rope_released.
func test_second_grapple_action_releases_rope() -> void:
	_make_grapple_point(Vector2(50.0, -10.0))

	# First action attaches.
	_grapple._on_grapple_action()
	assert_true(_grapple.attached, "first Grapple action should attach a rope")
	assert_signal_emit_count(_grapple, "rope_attached", 1,
		"attaching should emit rope_attached exactly once")

	# Second action releases.
	_grapple._on_grapple_action()
	assert_false(_grapple.attached,
		"second Grapple action should release the rope")
	assert_signal_emit_count(_grapple, "rope_released", 1,
		"releasing should emit rope_released exactly once")
	assert_null(_grapple._attached_node,
		"the attached node reference should be cleared on release")


# --- Release on attached-point invalidation within one frame (Req 7.8) -------

# Validates: Requirements 7.8
# When the attached Grapple_Point leaves the grappleable group while a rope is
# attached, the next physics frame releases the rope.
func test_invalidation_by_group_removal_releases_within_one_frame() -> void:
	var point := _make_grapple_point(Vector2(40.0, 0.0))

	_grapple._on_grapple_action()
	assert_true(_grapple.attached, "rope should be attached before invalidation")

	# Invalidate the attached point: it is no longer a Grapple_Point.
	point.remove_from_group("grappleable")

	# A single physics frame must detect the invalid point and release.
	_grapple._physics_process(1.0 / 60.0)

	assert_false(_grapple.attached,
		"an invalidated attached point should release within one physics frame")
	assert_signal_emit_count(_grapple, "rope_released", 1,
		"invalidation release should emit rope_released exactly once")


# Validates: Requirements 7.8
# Freeing the attached Grapple_Point node also releases the rope on the next
# physics frame.
func test_invalidation_by_freeing_node_releases_within_one_frame() -> void:
	var point := _make_grapple_point(Vector2(0.0, -60.0))

	_grapple._on_grapple_action()
	assert_true(_grapple.attached, "rope should be attached before invalidation")

	# Free the attached point so the node reference is no longer valid.
	point.free()

	_grapple._physics_process(1.0 / 60.0)

	assert_false(_grapple.attached,
		"a freed attached point should release within one physics frame")
	assert_signal_emit_count(_grapple, "rope_released", 1,
		"freeing the attached point should emit rope_released exactly once")


# --- Attach SFX ordering: hook-fire before attach-clunk (Req 7.5) ------------

# Validates: Requirements 7.5
# Attaching a rope requests the hook-fire SFX first and the attach-clunk SFX
# second, in that order.
func test_attach_emits_hook_fire_before_attach_clunk() -> void:
	_make_grapple_point(Vector2(30.0, 20.0))

	_grapple._on_grapple_action()

	assert_signal_emit_count(_grapple, "play_sfx_requested", 2,
		"attaching should request exactly two SFX (hook-fire then attach-clunk)")

	var first: Array = get_signal_parameters(_grapple, "play_sfx_requested", 0)
	var second: Array = get_signal_parameters(_grapple, "play_sfx_requested", 1)
	assert_eq(first[0], GrappleSystemScript.SFX_HOOK_FIRE,
		"the first SFX request should be the grapple hook-fire")
	assert_eq(second[0], GrappleSystemScript.SFX_ATTACH,
		"the second SFX request should be the grapple attach-clunk")
