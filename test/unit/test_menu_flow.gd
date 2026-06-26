# Example GUT tests for the menu selection model and SceneManager's high-level
# menu flow (Req 13 Main_Menu, 17 Pause_Menu).
#
# Two layers are covered:
#   * The PURE MenuModel focus/confirm helpers, node-decoupled so they run without a
#     scene tree: cyclic move_focus navigation (wrapping at both ends, NO_FOCUS
#     treated as just-before-first) and resolve_confirm, which returns the focused
#     option id for an in-range index and "" for NO_FOCUS / out-of-range so a Confirm
#     that targets no valid option does nothing (Req 13.4, 13.6, 13.8).
#   * The SceneManager flow methods driven against a fresh instance in the tree:
#     show_main_menu, open/close Settings, pause_game/resume_game, restart, and
#     return_to_main_menu, asserting the flow signals and the get_tree().paused
#     state for pause (Req 13.4, 13.6, 13.7, 17.3, 17.4, 17.6).
#
# The menu overlays are the real composition-only scenes; they load via the
# res://-only safe loader and parent under the manager's overlay layer, so they are
# freed with the autofreed manager and leave no orphans.
extends GutTest

const SceneManagerScript = preload("res://autoloads/scene_manager.gd")

## A valid, existing res:// destination Room for the restart-room flow.
const ROOM_STUB_PATH: String = "res://test/room_stub.tscn"

var _sm: Node = null


func before_each() -> void:
	_sm = SceneManagerScript.new()
	_sm.fade_out_seconds = SceneManagerScript.MIN_FADE_SECONDS
	_sm.fade_in_seconds = SceneManagerScript.MIN_FADE_SECONDS
	add_child_autofree(_sm)
	watch_signals(_sm)


func after_each() -> void:
	# Never leave the shared scene tree paused, and free any Room parented outside
	# the autofreed manager during a restart-room transition.
	if get_tree() != null:
		get_tree().paused = false
	if is_instance_valid(_sm) and is_instance_valid(_sm._current_room):
		_sm._current_room.queue_free()
		_sm._current_room = null


# =============================================================================
# MenuModel pure helpers (Req 13.4, 13.6, 13.8)
# =============================================================================

# Validates: Requirements 13.4, 13.6
# wrap_focus maps any integer into [0, count), wrapping past either end.
func test_wrap_focus_wraps_into_range() -> void:
	assert_eq(MenuModel.wrap_focus(0, 3), 0, "in-range index is unchanged")
	assert_eq(MenuModel.wrap_focus(2, 3), 2, "the last index is unchanged")
	assert_eq(MenuModel.wrap_focus(3, 3), 0, "one past the end wraps to the front")
	assert_eq(MenuModel.wrap_focus(-1, 3), 2, "one before the start wraps to the back")
	assert_eq(MenuModel.wrap_focus(5, 3), 2, "indices wrap cyclically (5 -> 2)")


# Validates: Requirements 13.4, 13.6
# An empty menu has no focusable option: wrap_focus yields NO_FOCUS.
func test_wrap_focus_empty_menu_is_no_focus() -> void:
	assert_eq(MenuModel.wrap_focus(0, 0), MenuModel.NO_FOCUS,
		"a menu with no options has no focus")


# Validates: Requirements 13.4, 13.6
# move_focus navigates cyclically, wrapping forward off the end to the front and
# backward off the front to the back.
func test_move_focus_wraps_cyclically() -> void:
	assert_eq(MenuModel.move_focus(0, 1, 3), 1, "down moves to the next option")
	assert_eq(MenuModel.move_focus(2, 1, 3), 0, "down off the last option wraps to the first")
	assert_eq(MenuModel.move_focus(0, -1, 3), 2, "up off the first option wraps to the last")
	assert_eq(MenuModel.move_focus(1, -1, 3), 0, "up moves to the previous option")


# Validates: Requirements 13.4, 13.6
# A NO_FOCUS start is treated as just before the first option: a downward move
# lands on the first option and an upward move on the last.
func test_move_focus_from_no_focus() -> void:
	assert_eq(MenuModel.move_focus(MenuModel.NO_FOCUS, 1, 3), 0,
		"a downward move from no-focus lands on the first option")
	assert_eq(MenuModel.move_focus(MenuModel.NO_FOCUS, -1, 3), 2,
		"an upward move from no-focus lands on the last option")
	assert_eq(MenuModel.move_focus(1, 0, 0), MenuModel.NO_FOCUS,
		"navigating an empty menu yields no focus")


# Validates: Requirements 13.4, 13.6
# A full cycle of downward moves returns to the starting option.
func test_move_focus_full_cycle_returns_to_start() -> void:
	var count: int = 4
	var index: int = 0
	for _i in range(count):
		index = MenuModel.move_focus(index, 1, count)
	assert_eq(index, 0, "moving down 'count' times returns to the start")


# Validates: Requirements 13.4, 13.6
# resolve_confirm returns the focused option id for an in-range index.
func test_resolve_confirm_returns_focused_option() -> void:
	var ids := PackedStringArray(["start", "settings"])
	assert_eq(MenuModel.resolve_confirm(ids, 0), "start",
		"index 0 resolves to the start option (Req 13.4)")
	assert_eq(MenuModel.resolve_confirm(ids, 1), "settings",
		"index 1 resolves to the settings option (Req 13.6)")


# Validates: Requirements 13.8
# A Confirm against NO_FOCUS or any out-of-range index resolves to "" (do nothing).
func test_resolve_confirm_no_focus_or_out_of_range_does_nothing() -> void:
	var ids := PackedStringArray(["start", "settings"])
	assert_eq(MenuModel.resolve_confirm(ids, MenuModel.NO_FOCUS), "",
		"a Confirm with no focused option does nothing (Req 13.8)")
	assert_eq(MenuModel.resolve_confirm(ids, 2), "",
		"a Confirm on an out-of-range index does nothing (Req 13.8)")
	assert_eq(MenuModel.resolve_confirm(ids, -5), "",
		"a Confirm on a negative index does nothing (Req 13.8)")
	assert_eq(MenuModel.resolve_confirm(PackedStringArray(), 0), "",
		"a Confirm on an empty menu does nothing (Req 13.8)")


# Validates: Requirements 13.8
# has_focus reports whether an index targets a focusable option.
func test_has_focus_reports_focusable_indices() -> void:
	assert_true(MenuModel.has_focus(0, 3), "index 0 is focusable in a 3-option menu")
	assert_true(MenuModel.has_focus(2, 3), "the last index is focusable")
	assert_false(MenuModel.has_focus(MenuModel.NO_FOCUS, 3), "NO_FOCUS is not focusable")
	assert_false(MenuModel.has_focus(3, 3), "an out-of-range index is not focusable")


# =============================================================================
# Main_Menu flow (Req 13)
# =============================================================================

# Validates: Requirements 13.7
# show_main_menu displays the Main_Menu (signal + live overlay) and leaves the
# scene tree unpaused.
func test_show_main_menu_displays_menu_unpaused() -> void:
	_sm.show_main_menu()

	assert_signal_emitted(_sm, "main_menu_shown", "the Main_Menu is shown")
	assert_false(get_tree().paused, "the Main_Menu runs with the tree unpaused")
	assert_true(is_instance_valid(_sm._main_menu), "the Main_Menu overlay is instanced")


# Validates: Requirements 13.6, 13.7
# Opening Settings from the Main_Menu emits settings_opened; closing it (via the
# overlay's `closed` signal) emits settings_closed and frees the overlay, returning
# to the Main_Menu beneath it.
func test_settings_open_and_close_from_main_menu() -> void:
	_sm.show_main_menu()

	_sm.open_settings(SceneManagerScript.SETTINGS_FROM_MAIN)
	assert_signal_emitted(_sm, "settings_opened", "Settings opens from the Main_Menu (Req 13.6)")
	assert_true(is_instance_valid(_sm._settings_menu), "the Settings overlay is instanced")

	# Drive the real close path through the overlay's `closed` signal wiring.
	_sm._settings_menu.closed.emit()

	assert_signal_emitted(_sm, "settings_closed", "closing Settings returns to the Main_Menu (Req 13.7)")
	assert_false(is_instance_valid(_sm._settings_menu), "the Settings overlay is freed on close")
	assert_true(is_instance_valid(_sm._main_menu), "the Main_Menu remains beneath Settings (Req 13.7)")


# =============================================================================
# Pause_Menu flow (Req 17)
# =============================================================================

# Validates: Requirements 17.3
# During active gameplay, pause_game suspends gameplay (pauses the tree, emits
# gameplay_suspended, shows the Pause_Menu); resume_game restores it.
func test_pause_then_resume_toggles_suspension() -> void:
	# Put the manager into the in-gameplay state so pause is permitted.
	_sm._in_gameplay = true

	_sm.pause_game()
	assert_signal_emitted(_sm, "gameplay_suspended", "pausing suspends gameplay (Req 17.1)")
	assert_true(get_tree().paused, "the scene tree is paused, halting Player physics (Req 17.2)")
	assert_true(is_instance_valid(_sm._pause_menu), "the Pause_Menu overlay is shown (Req 17.1)")

	_sm.resume_game()
	assert_signal_emitted(_sm, "gameplay_resumed", "resume restores gameplay (Req 17.3)")
	assert_false(get_tree().paused, "the scene tree is unpaused on resume (Req 17.3)")
	assert_false(is_instance_valid(_sm._pause_menu), "the Pause_Menu overlay is freed on resume (Req 17.3)")


# Validates: Requirements 17.6
# Quitting from the Pause_Menu returns to the Main_Menu: it shows the Main_Menu,
# unpauses the tree, and leaves gameplay inactive.
func test_quit_from_pause_returns_to_main_menu() -> void:
	_sm._in_gameplay = true
	_sm.pause_game()
	assert_true(get_tree().paused, "precondition: paused while in the Pause_Menu")

	_sm.return_to_main_menu()

	assert_signal_emitted(_sm, "main_menu_shown", "quitting returns to the Main_Menu (Req 17.6)")
	assert_false(get_tree().paused, "the tree is unpaused back on the Main_Menu (Req 17.6)")
	assert_false(_sm._in_gameplay, "gameplay is no longer active on the Main_Menu")
	assert_false(is_instance_valid(_sm._pause_menu), "the Pause_Menu overlay is cleared (Req 17.6)")


# Validates: Requirements 17.4
# Restarting the current Room unpauses, runs a Room_Transition reload, resumes
# gameplay, and leaves gameplay active with no transition in progress.
func test_restart_current_room_reloads_and_resumes() -> void:
	# Establish an active Room to restart, then pause.
	_sm._active_room_path = ROOM_STUB_PATH
	_sm._active_room_entry = Vector2(32.0, 16.0)
	_sm._in_gameplay = true
	_sm.pause_game()
	assert_true(get_tree().paused, "precondition: paused before restart")

	await _sm.restart_current_room()

	assert_signal_emitted(_sm, "gameplay_resumed", "restart resumes gameplay (Req 17.4)")
	assert_signal_emitted(_sm, "room_transition_finished",
		"restart runs a full Room_Transition reload (Req 17.4)")
	assert_signal_emitted_with_parameters(_sm, "room_loaded", [ROOM_STUB_PATH])
	assert_false(get_tree().paused, "the tree is unpaused after restart (Req 17.4)")
	assert_false(_sm.is_transitioning(), "no transition is in progress once restart completes")
	assert_true(_sm._in_gameplay, "gameplay is active again after the restart reload")


# Validates: Requirements 17.3
# A Pause Game_Action while already paused resumes (the toggle path), so the
# in-gameplay pause/resume is a single toggle (Req 17.1, 17.3).
func test_pause_action_toggles_pause_and_resume() -> void:
	_sm._in_gameplay = true

	# First toggle: pause.
	_sm._on_pause_action()
	assert_true(is_instance_valid(_sm._pause_menu), "the first Pause shows the Pause_Menu (Req 17.1)")
	assert_true(get_tree().paused, "the tree is paused after the first Pause")

	# Second toggle: resume.
	_sm._on_pause_action()
	assert_false(is_instance_valid(_sm._pause_menu), "a second Pause resumes (Req 17.3)")
	assert_false(get_tree().paused, "the tree is unpaused after the second Pause (Req 17.3)")
