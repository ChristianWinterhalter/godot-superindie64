# Property tests for SettingsSystem pure functions (Req 18).
# Each property exercises a pure static helper on autoloads/settings_system.gd
# across many generated inputs via the PropertyTest harness (test/property_test.gd).
extends PropertyTest

const SettingsSystemScript = preload("res://autoloads/settings_system.gd")


# Feature: cid-mobile-platformer, Property 38: Haptics gating
# Haptic feedback fires if and only if haptics are enabled AND the active device
# supports haptics.
# Validates: Requirements 18.3, 18.4
func test_haptics_should_fire_gating():
	for_all([Gen.boolean(), Gen.boolean()], func(enabled, supports):
		return SettingsSystemScript.haptics_should_fire(enabled, supports) == (enabled and supports)
	)


# Feature: cid-mobile-platformer, Property 39: Settings persistence round-trip
# Serializing a Settings to its data representation and deserializing back yields
# a field-for-field equivalent Settings; missing keys take their default values.
# Validates: Requirements 18.7, 18.8, 18.9
func test_settings_persistence_round_trip():
	for_all(
		[
			Gen.int_range(0, 100),   # music_volume
			Gen.int_range(0, 100),   # sfx_volume
			Gen.boolean(),           # haptics_enabled
			Gen.boolean(),           # colorblind
			Gen.one_of([0, 1]),      # display_mode (WINDOWED | FULLSCREEN)
		],
		func(music, sfx, haptics, colorblind, display):
			var original = SettingsSystemScript.Settings.new()
			original.music_volume = music
			original.sfx_volume = sfx
			original.haptics_enabled = haptics
			original.colorblind = colorblind
			original.display_mode = display
			var roundtripped = SettingsSystemScript.from_dict(SettingsSystemScript.to_dict(original))
			return SettingsSystemScript.settings_equal(original, roundtripped)
	)


# Feature: cid-mobile-platformer, Property 39: Settings persistence round-trip
# from_dict({}) yields the all-defaults Settings (music 80, sfx 90, haptics true,
# colorblind false, display WINDOWED).
# Validates: Requirements 18.8, 18.9
func test_from_dict_empty_yields_defaults():
	var settings = SettingsSystemScript.from_dict({})
	assert_eq(settings.music_volume, 80, "default music volume")
	assert_eq(settings.sfx_volume, 90, "default sfx volume")
	assert_eq(settings.haptics_enabled, true, "default haptics enabled")
	assert_eq(settings.colorblind, false, "default colorblind")
	assert_eq(settings.display_mode, SettingsSystemScript.DisplayMode.WINDOWED, "default display mode windowed")


# Feature: cid-mobile-platformer, Property 39: Settings persistence round-trip
# A partial dict fills any missing keys with their default values while keeping
# the provided keys.
# Validates: Requirements 18.8, 18.9
func test_from_dict_partial_fills_defaults():
	var settings = SettingsSystemScript.from_dict({
		SettingsSystemScript.KEY_MUSIC_VOLUME: 25,
	})
	assert_eq(settings.music_volume, 25, "provided music volume retained")
	assert_eq(settings.sfx_volume, 90, "missing sfx volume defaulted")
	assert_eq(settings.haptics_enabled, true, "missing haptics defaulted")
	assert_eq(settings.colorblind, false, "missing colorblind defaulted")
	assert_eq(settings.display_mode, SettingsSystemScript.DisplayMode.WINDOWED, "missing display mode defaulted")


# Feature: cid-mobile-platformer, Property 37: Volume control mapping
# volume_to_db maps a 0-100 volume percent to a bus dB that is non-decreasing in
# percent (more volume is never quieter), with 0% mapping to the SILENCE_DB floor
# (a muted bus) and 100% mapping to ~0 dB (full level). Inputs outside [0,100] are
# clamped, so the mapping stays monotonic across the whole integer range.
# Validates: Requirements 18.1, 18.2
func test_property_37_volume_to_db_mapping():
	# Non-decreasing in percent, including out-of-range inputs which must clamp
	# to [0,100] rather than break ordering.
	for_all([Gen.int_range(-20, 120), Gen.int_range(-20, 120)], func(a, b):
		var lo = min(a, b)
		var hi = max(a, b)
		return SettingsSystemScript.volume_to_db(lo) <= SettingsSystemScript.volume_to_db(hi)
	)

	# 0% (and anything clamping to 0% or below) maps to the muted SILENCE_DB floor.
	for_all([Gen.int_range(-20, 0)], func(p):
		return is_equal_approx(SettingsSystemScript.volume_to_db(p), SettingsSystemScript.SILENCE_DB)
	)

	# 100% (and anything clamping to 100% or above) maps to ~0 dB (full level).
	for_all([Gen.int_range(100, 120)], func(p):
		return is_equal_approx(SettingsSystemScript.volume_to_db(p), 0.0)
	)
