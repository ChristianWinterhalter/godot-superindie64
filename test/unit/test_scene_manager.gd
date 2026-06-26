# Example GUT tests for SceneManager's fade-timing helpers and the Room_Transition
# sequencing (Req 14.5-14.8).
#
# Two layers are covered:
#   * The PURE, node-decoupled fade helpers `clamp_fade_duration` (clamp a requested
#     fade half into the [0.2, 0.5] s band, Req 14.5/14.7) and `fade_alpha`
#     (normalized [0, 1] fade progress that completes at/after the duration and
#     resolves immediately for a non-positive duration). These need no scene tree.
#   * The full transition_to_room coroutine driven against a fresh SceneManager
#     instance in the tree, asserting the emitted signal ORDER
#     (gameplay_input_suspended + room_transition_started -> room_loaded ->
#     gameplay_input_restored + room_transition_finished) and that is_transitioning()
#     is true mid-transition and false once the fade-back-in completes (Req 14.8).
#
# A bare scriptless Node2D (res://test/room_stub.tscn) is the transition destination
# so the res://-only safe loader succeeds (no missing-path push_error) and the run
# stays free of unrelated gameplay/autoload side effects.
extends GutTest

const SceneManagerScript = preload("res://autoloads/scene_manager.gd")

## A valid, existing res:// destination Room for transition tests.
const ROOM_STUB_PATH: String = "res://test/room_stub.tscn"

var _sm: Node = null

# Records the order in which the transition lifecycle signals fire.
var _order: Array = []
# is_transitioning() sampled at the moment room_loaded fires (mid-transition).
var _transitioning_at_room_loaded: bool = false


func before_each() -> void:
	_sm = SceneManagerScript.new()
	# Minimum-band fades keep the coroutine quick while staying in [0.2, 0.5] s.
	_sm.fade_out_seconds = SceneManagerScript.MIN_FADE_SECONDS
	_sm.fade_in_seconds = SceneManagerScript.MIN_FADE_SECONDS
	add_child_autofree(_sm)
	watch_signals(_sm)

	_order = []
	_transitioning_at_room_loaded = false


func after_each() -> void:
	# Defensive: never leave the shared scene tree paused for the next test, and
	# free any Room instance the transition parented outside the autofreed manager.
	if get_tree() != null:
		get_tree().paused = false
	if is_instance_valid(_sm) and is_instance_valid(_sm._current_room):
		_sm._current_room.queue_free()
		_sm._current_room = null


# --- Pure: clamp_fade_duration (Req 14.5, 14.7) ------------------------------

# Validates: Requirements 14.5, 14.7
# A requested fade duration below the band clamps up to the 0.2 s minimum.
func test_clamp_fade_duration_clamps_below_to_minimum() -> void:
	assert_eq(SceneManagerScript.clamp_fade_duration(0.0),
		SceneManagerScript.MIN_FADE_SECONDS,
		"below-band durations clamp to the 0.2 s minimum")
	assert_eq(SceneManagerScript.clamp_fade_duration(-5.0),
		SceneManagerScript.MIN_FADE_SECONDS,
		"negative durations clamp to the 0.2 s minimum")


# Validates: Requirements 14.5, 14.7
# A requested fade duration above the band clamps down to the 0.5 s maximum.
func test_clamp_fade_duration_clamps_above_to_maximum() -> void:
	assert_eq(SceneManagerScript.clamp_fade_duration(10.0),
		SceneManagerScript.MAX_FADE_SECONDS,
		"above-band durations clamp to the 0.5 s maximum")


# Validates: Requirements 14.5, 14.7
# A duration already inside [0.2, 0.5] s is returned unchanged.
func test_clamp_fade_duration_passes_in_band_value() -> void:
	assert_almost_eq(SceneManagerScript.clamp_fade_duration(0.3), 0.3, 0.0001,
		"in-band durations are returned unchanged")
	assert_eq(SceneManagerScript.clamp_fade_duration(SceneManagerScript.MIN_FADE_SECONDS),
		SceneManagerScript.MIN_FADE_SECONDS, "the 0.2 s lower bound is in band")
	assert_eq(SceneManagerScript.clamp_fade_duration(SceneManagerScript.MAX_FADE_SECONDS),
		SceneManagerScript.MAX_FADE_SECONDS, "the 0.5 s upper bound is in band")


# --- Pure: fade_alpha (Req 14.5, 14.7) ---------------------------------------

# Validates: Requirements 14.5, 14.7
# Progress is 0 at the start, mid-way at half the duration, and stays within [0, 1].
func test_fade_alpha_is_normalized_within_unit_range() -> void:
	assert_eq(SceneManagerScript.fade_alpha(0.0, 0.3), 0.0,
		"no elapsed time means zero progress")
	assert_almost_eq(SceneManagerScript.fade_alpha(0.15, 0.3), 0.5, 0.0001,
		"half the duration is half-way through the fade")
	# Sample across the fade: every value stays in [0, 1].
	for i in range(0, 11):
		var elapsed: float = (float(i) / 10.0) * 0.3
		var a: float = SceneManagerScript.fade_alpha(elapsed, 0.3)
		assert_between(a, 0.0, 1.0, "fade progress must stay within [0, 1]")


# Validates: Requirements 14.5, 14.7
# Progress saturates at 1.0 at the duration and for any elapsed time past it.
func test_fade_alpha_completes_at_and_after_duration() -> void:
	assert_eq(SceneManagerScript.fade_alpha(0.3, 0.3), 1.0,
		"the fade is complete exactly at the duration")
	assert_eq(SceneManagerScript.fade_alpha(1.0, 0.3), 1.0,
		"progress stays clamped at 1.0 past the duration")


# Validates: Requirements 14.5, 14.7
# A non-positive duration resolves immediately to fully complete (1.0).
func test_fade_alpha_resolves_immediately_for_nonpositive_duration() -> void:
	assert_eq(SceneManagerScript.fade_alpha(0.0, 0.0), 1.0,
		"a zero-length fade is already complete")
	assert_eq(SceneManagerScript.fade_alpha(0.1, -1.0), 1.0,
		"a negative duration resolves immediately")


# --- Room_Transition sequencing (Req 14.5-14.8) ------------------------------

# Connect the transition lifecycle signals to record their firing order and to
# sample is_transitioning() at the mid-transition room_loaded point.
func _record_transition_order() -> void:
	_sm.gameplay_input_suspended.connect(func() -> void: _order.append("suspended"))
	_sm.room_transition_started.connect(func(_p: String) -> void: _order.append("started"))
	_sm.room_loaded.connect(func(_p: String) -> void:
		_order.append("loaded")
		_transitioning_at_room_loaded = _sm.is_transitioning())
	_sm.gameplay_input_restored.connect(func() -> void: _order.append("restored"))
	_sm.room_transition_finished.connect(func(_p: String) -> void: _order.append("finished"))


# Validates: Requirements 14.5, 14.6, 14.7, 14.8
# transition_to_room emits the full lifecycle in order: gameplay_input_suspended +
# room_transition_started, then room_loaded once black, then gameplay_input_restored
# + room_transition_finished once faded back in.
func test_transition_emits_lifecycle_signals_in_order() -> void:
	_record_transition_order()

	await _sm.transition_to_room(ROOM_STUB_PATH, Vector2(10.0, 20.0))

	assert_signal_emitted(_sm, "gameplay_input_suspended",
		"input is suspended at the start of the transition (Req 14.8)")
	assert_signal_emitted(_sm, "room_transition_started",
		"the transition start is announced (Req 14.5)")
	assert_signal_emitted(_sm, "room_loaded",
		"the destination Room loads once the screen is black (Req 14.6)")
	assert_signal_emitted(_sm, "gameplay_input_restored",
		"input is restored once faded back in (Req 14.8)")
	assert_signal_emitted(_sm, "room_transition_finished",
		"the transition completion is announced (Req 14.7)")

	# The exact emit order (suspend/start -> load -> restore/finish).
	assert_eq(_order, ["suspended", "started", "loaded", "restored", "finished"],
		"transition signals fire in the Req 14.5-14.8 lifecycle order")


# Validates: Requirements 14.5, 14.6
# room_transition_started and room_loaded carry the destination Room path.
func test_transition_signals_carry_destination_path() -> void:
	await _sm.transition_to_room(ROOM_STUB_PATH, Vector2.ZERO)

	assert_signal_emitted_with_parameters(_sm, "room_transition_started", [ROOM_STUB_PATH])
	assert_signal_emitted_with_parameters(_sm, "room_loaded", [ROOM_STUB_PATH])
	assert_signal_emitted_with_parameters(_sm, "room_transition_finished", [ROOM_STUB_PATH])


# Validates: Requirements 14.8
# is_transitioning() is false before, true while the transition is in flight
# (sampled at room_loaded), and false again once the fade-back-in completes.
func test_is_transitioning_tracks_the_transition_window() -> void:
	_record_transition_order()

	assert_false(_sm.is_transitioning(),
		"no transition is in progress before transition_to_room (Req 14.8)")

	await _sm.transition_to_room(ROOM_STUB_PATH, Vector2.ZERO)

	assert_true(_transitioning_at_room_loaded,
		"is_transitioning() is true mid-transition, at room_loaded (Req 14.8)")
	assert_false(_sm.is_transitioning(),
		"is_transitioning() is false once the fade-back-in completes (Req 14.8)")


# Validates: Requirements 14.8
# A transition requested while one is already in progress is ignored, so the
# lifecycle is not re-emitted concurrently (single-transition guard).
func test_overlapping_transition_request_is_ignored() -> void:
	# Kick off the first transition but do not await it yet.
	var first: Signal = _sm.room_transition_finished
	_sm.transition_to_room(ROOM_STUB_PATH, Vector2.ZERO)
	assert_true(_sm.is_transitioning(), "the first transition is in progress")

	# A second request while transitioning is a no-op (it returns immediately).
	_sm.transition_to_room(ROOM_STUB_PATH, Vector2(99.0, 99.0))

	# Let the first transition finish so the tree is left clean.
	await wait_for_signal(first, 2.0)
	assert_signal_emit_count(_sm, "room_transition_started", 1,
		"only the first transition runs; the overlapping request is ignored")
