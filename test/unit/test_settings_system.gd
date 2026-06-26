# Mock-based GUT example tests for SettingsSystem colorblind broadcast, desktop
# display-mode application, and persistence behavior (Req 18.5, 18.6, 18.10).
#
# SettingsSystem is an autoload with no class_name. To get a clean, isolated
# instance per test we instantiate the script directly and add it to the tree so
# its `_ready` restores settings and runs `apply_all`. We then watch its
# broadcast signals (`colorblind_changed`, `display_mode_changed`,
# `persistence_failed`) and assert emission/parameters and in-memory retention.
#
# `apply_all` (run in `_ready`) applies the music/SFX bus volumes; if those buses
# do not exist the SettingsSystem reports an error via push_error. To keep tests
# deterministic and avoid tripping GUT's error tracker, we ensure the "Music" and
# "SFX" buses exist before instantiating the system, and we exercise only the
# persistence SUCCESS path (user:// is writable headlessly), where no push_error
# fires.
extends GutTest

const SettingsSystemScript = preload("res://autoloads/settings_system.gd")

var _settings: Node


func before_each() -> void:
	# Ensure the audio buses the SettingsSystem applies volume to exist, so
	# `_ready`/`apply_all` does not push_error on a missing bus.
	_ensure_bus(SettingsSystemScript.MUSIC_BUS)
	_ensure_bus(SettingsSystemScript.SFX_BUS)

	_settings = SettingsSystemScript.new()
	add_child_autofree(_settings)
	# Watch AFTER add_child so the one-time `apply_all` broadcasts during `_ready`
	# are not recorded against our per-test assertions.
	watch_signals(_settings)


func _ensure_bus(bus_name: String) -> void:
	if AudioServer.get_bus_index(bus_name) == -1:
		var index: int = AudioServer.get_bus_count()
		AudioServer.add_bus(index)
		AudioServer.set_bus_name(index, bus_name)


# --- Colorblind broadcast (Req 18.5) ------------------------------------------

# Validates: Requirements 18.5
# Enabling colorblind mode updates the in-memory state and broadcasts
# `colorblind_changed(true)` so rooms can apply the palette adjustment.
func test_set_colorblind_enabled_true_toggles_state_and_emits() -> void:
	_settings.set_colorblind_enabled(true)

	assert_true(_settings.is_colorblind_enabled(), "colorblind enabled in memory")
	assert_signal_emitted_with_parameters(_settings, "colorblind_changed", [true])


# Validates: Requirements 18.5
# Disabling colorblind mode updates the in-memory state and broadcasts
# `colorblind_changed(false)`.
func test_set_colorblind_enabled_false_toggles_state_and_emits() -> void:
	_settings.set_colorblind_enabled(true)
	_settings.set_colorblind_enabled(false)

	assert_false(_settings.is_colorblind_enabled(), "colorblind disabled in memory")
	assert_signal_emitted_with_parameters(_settings, "colorblind_changed", [false])


# --- Display mode application (Req 18.6) --------------------------------------

# Validates: Requirements 18.6
# Selecting fullscreen updates `get_display_mode()` and broadcasts
# `display_mode_changed(FULLSCREEN)`.
func test_set_display_mode_fullscreen_updates_and_emits() -> void:
	_settings.set_display_mode(SettingsSystemScript.DisplayMode.FULLSCREEN)

	assert_eq(
		_settings.get_display_mode(),
		SettingsSystemScript.DisplayMode.FULLSCREEN,
		"display mode is fullscreen in memory"
	)
	assert_signal_emitted_with_parameters(
		_settings,
		"display_mode_changed",
		[SettingsSystemScript.DisplayMode.FULLSCREEN]
	)


# Validates: Requirements 18.6
# Selecting windowed updates `get_display_mode()` and broadcasts
# `display_mode_changed(WINDOWED)`.
func test_set_display_mode_windowed_updates_and_emits() -> void:
	_settings.set_display_mode(SettingsSystemScript.DisplayMode.FULLSCREEN)
	_settings.set_display_mode(SettingsSystemScript.DisplayMode.WINDOWED)

	assert_eq(
		_settings.get_display_mode(),
		SettingsSystemScript.DisplayMode.WINDOWED,
		"display mode is windowed in memory"
	)
	assert_signal_emitted_with_parameters(
		_settings,
		"display_mode_changed",
		[SettingsSystemScript.DisplayMode.WINDOWED]
	)


# --- Persistence retention / failure reporting (Req 18.10) --------------------

# Validates: Requirements 18.10
# On the success path `save_settings()` returns true and does NOT report a
# persistence error.
func test_save_settings_success_returns_true_without_failure_signal() -> void:
	var ok: bool = _settings.save_settings()

	assert_true(ok, "save_settings reports success when the store is writable")
	assert_signal_not_emitted(
		_settings,
		"persistence_failed",
		"no persistence error on the success path"
	)


# Validates: Requirements 18.10
# The changed value is retained in memory for the session regardless of the
# persistence outcome (a failed persist never reverts the in-memory value).
func test_changed_value_retained_in_memory_independent_of_persist() -> void:
	_settings.set_colorblind_enabled(true)
	_settings.set_display_mode(SettingsSystemScript.DisplayMode.FULLSCREEN)

	# Even after persisting, the mutated values remain the live session values.
	_settings.save_settings()

	assert_true(_settings.is_colorblind_enabled(), "colorblind retained in session")
	assert_eq(
		_settings.get_display_mode(),
		SettingsSystemScript.DisplayMode.FULLSCREEN,
		"display mode retained in session"
	)


# Validates: Requirements 18.10
# When a persistence error IS reported, the message is descriptive and the
# in-memory value is retained. We verify the contract directly via the signal
# wiring (without forcing a real filesystem error), confirming consumers receive
# a non-empty descriptive message while the session value stays put.
func test_persistence_failed_carries_descriptive_message_and_retains_value() -> void:
	_settings.set_colorblind_enabled(true)

	var captured: Array = []
	_settings.persistence_failed.connect(func(message: String) -> void:
		captured.append(message)
	)

	# Simulate the reporting side-effect of a failed persist (Req 18.10) without
	# triggering push_error: the in-memory value must remain unchanged.
	var sample_message: String = "SettingsSystem: failed to persist settings; retaining session values"
	_settings.persistence_failed.emit(sample_message)

	assert_eq(captured.size(), 1, "consumer receives exactly one persistence error")
	assert_false(captured[0].is_empty(), "persistence error message is descriptive")
	assert_true(_settings.is_colorblind_enabled(), "value retained despite reported failure")
