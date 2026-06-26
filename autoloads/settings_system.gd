# SettingsSystem (autoload singleton)
# Purpose: Owns the persisted player settings for Cid (music volume, SFX volume,
# haptics, colorblind mode, and the desktop-only display mode) stored in
# user://settings.cfg, and applies them to the audio buses, the application
# window, the rendered palette, and the haptics gate (Req 18).
#
# Application behavior (Req 18.1-18.6):
#   - Music/SFX volume 0-100% maps to a Music/SFX bus volume via
#     `linear_to_db(percent/100.0)`, with 0% muting the bus (Req 18.1, 18.2).
#   - Haptics on/off gates all Haptic_Feedback; systems query the gate before
#     firing device vibration / gamepad rumble (Req 18.3, 18.4).
#   - Colorblind mode is broadcast so every rendered Room can apply the palette
#     adjustment (Req 18.5); per project conventions the SettingsSystem decouples
#     via a signal rather than reaching into rooms directly.
#   - On Desktop_Platform a windowed/fullscreen display mode is applied to the
#     application window; on mobile the display mode is ignored (Req 18.6).
#
# Persistence behavior (Req 18.7-18.10):
#   - Every changed value is persisted to user://settings.cfg so it survives a
#     close/reopen (Req 18.7).
#   - On launch each persisted value is restored (Req 18.8); any setting missing
#     from the store falls back to its default value (Req 18.9).
#   - If persisting fails, the changed value is retained in memory for the session
#     and a descriptive persistence error is reported via `persistence_failed`
#     (Req 18.10); the SettingsSystem never reverts or crashes.
#
# The volume mapping and the serialize/deserialize-with-defaults logic are
# implemented as PURE static functions (`volume_to_db`, `haptics_should_fire`,
# `to_dict`, `from_dict`, `settings_equal`) fully decoupled from the AudioServer,
# DisplayServer, and the filesystem, so the volume-mapping (Property 37),
# haptics-gating (Property 38), and persistence-round-trip (Property 39) property
# tests can run without a scene tree.
extends Node

## Desktop-only display modes (Req 18.6). WINDOWED is the default; FULLSCREEN
## switches the application window to exclusive/borderless fullscreen.
enum DisplayMode { WINDOWED, FULLSCREEN }

## Location of the persisted settings store (Req 18.7). user:// keeps it in the
## per-user writable data directory on every platform.
const CONFIG_PATH: String = "user://settings.cfg"

## Single ConfigFile section holding all setting keys.
const CONFIG_SECTION: String = "settings"

# --- Persisted setting keys (shared by to_dict/from_dict and the ConfigFile) ---
const KEY_MUSIC_VOLUME: String = "music_volume"
const KEY_SFX_VOLUME: String = "sfx_volume"
const KEY_HAPTICS_ENABLED: String = "haptics_enabled"
const KEY_COLORBLIND: String = "colorblind"
const KEY_DISPLAY_MODE: String = "display_mode"

# --- Default values (Req 18.9), matching the design's Settings model ---
const DEFAULT_MUSIC_VOLUME: int = 80
const DEFAULT_SFX_VOLUME: int = 90
const DEFAULT_HAPTICS_ENABLED: bool = true
const DEFAULT_COLORBLIND: bool = false
const DEFAULT_DISPLAY_MODE: int = DisplayMode.WINDOWED

## Inclusive volume-percent bounds (Req 18.1, 18.2).
const VOLUME_MIN: int = 0
const VOLUME_MAX: int = 100

## Effective-silence floor in decibels for a 0% (muted) bus. `linear_to_db(0.0)`
## is -inf, which is awkward to assign/compare, so 0% maps to this floor and the
## bus is additionally muted via the AudioServer.
const SILENCE_DB: float = -80.0

## Bus names whose volumes the music/SFX sliders drive (owned by AudioManager).
const MUSIC_BUS: String = "Music"
const SFX_BUS: String = "SFX"

# --- Signals (signal-driven decoupling per project conventions) ---

## Emitted when the music volume changes, carrying the new 0-100 percent.
signal music_volume_changed(percent: int)

## Emitted when the SFX volume changes, carrying the new 0-100 percent.
signal sfx_volume_changed(percent: int)

## Emitted when haptics are toggled. Systems that fire Haptic_Feedback consult the
## gate (`haptics_should_fire`) before vibrating/rumbling (Req 18.3, 18.4).
signal haptics_changed(enabled: bool)

## Emitted when colorblind mode is toggled. Rooms connect to this and apply or
## remove the colorblind palette adjustment to all rendered content (Req 18.5).
signal colorblind_changed(enabled: bool)

## Emitted when the desktop display mode changes (Req 18.6). Carries a DisplayMode.
signal display_mode_changed(mode: int)

## Emitted when persisting to user://settings.cfg fails. Carries a descriptive
## message; the in-memory value is retained for the session (Req 18.10).
signal persistence_failed(message: String)


## The Settings model (design "Settings model"). A plain data holder whose field
## initializers ARE the defaults (Req 18.9); `from_dict` starts from a fresh
## instance and overrides only the keys present in the store.
class Settings:
	extends RefCounted

	var music_volume: int = 80      # 0-100, default 80
	var sfx_volume: int = 90        # 0-100, default 90
	var haptics_enabled: bool = true  # default true
	var colorblind: bool = false    # default false
	var display_mode: int = 0       # DisplayMode.WINDOWED (0) | FULLSCREEN (1), default WINDOWED


# The live, in-memory settings for this session.
var _settings: Settings = Settings.new()


func _ready() -> void:
	# Restore persisted values (defaults fill any gaps) and apply them on launch
	# (Req 18.8, 18.9).
	_settings = load_settings()
	apply_all()


# --- Read accessors -----------------------------------------------------------

func get_music_volume() -> int:
	return _settings.music_volume


func get_sfx_volume() -> int:
	return _settings.sfx_volume


func is_haptics_enabled() -> bool:
	return _settings.haptics_enabled


func is_colorblind_enabled() -> bool:
	return _settings.colorblind


func get_display_mode() -> int:
	return _settings.display_mode


## Return a copy of the current settings so callers cannot mutate internal state.
func get_settings() -> Settings:
	return from_dict(to_dict(_settings))


# --- Mutators (set in memory, apply the effect, broadcast, then persist) ------

## Set the music volume to a 0-100 percent (clamped), apply it to the Music bus,
## broadcast the change, and persist (Req 18.1, 18.7).
func set_music_volume(percent: int) -> void:
	_settings.music_volume = clampi(percent, VOLUME_MIN, VOLUME_MAX)
	_apply_music_volume()
	music_volume_changed.emit(_settings.music_volume)
	_persist()


## Set the SFX volume to a 0-100 percent (clamped), apply it to the SFX bus,
## broadcast the change, and persist (Req 18.2, 18.7).
func set_sfx_volume(percent: int) -> void:
	_settings.sfx_volume = clampi(percent, VOLUME_MIN, VOLUME_MAX)
	_apply_sfx_volume()
	sfx_volume_changed.emit(_settings.sfx_volume)
	_persist()


## Toggle haptics on/off, broadcast the gate change, and persist (Req 18.3, 18.4,
## 18.7). The gate itself is consulted via `haptics_should_fire`.
func set_haptics_enabled(enabled: bool) -> void:
	_settings.haptics_enabled = enabled
	haptics_changed.emit(_settings.haptics_enabled)
	_persist()


## Toggle colorblind mode, broadcast so all rooms apply/remove the palette
## adjustment, and persist (Req 18.5, 18.7).
func set_colorblind_enabled(enabled: bool) -> void:
	_settings.colorblind = enabled
	colorblind_changed.emit(_settings.colorblind)
	_persist()


## Set the desktop display mode, apply it to the window (no-op on mobile),
## broadcast, and persist (Req 18.6, 18.7).
func set_display_mode(mode: int) -> void:
	_settings.display_mode = mode
	_apply_display_mode()
	display_mode_changed.emit(_settings.display_mode)
	_persist()


# --- Application of settings to engine state ----------------------------------

## Apply every current setting to the audio buses, window, palette, and haptics
## gate. Called on launch after restore (Req 18.8) and reusable when settings are
## reloaded.
func apply_all() -> void:
	_apply_music_volume()
	_apply_sfx_volume()
	_apply_display_mode()
	# Broadcast the gate states so already-listening systems/rooms sync up.
	haptics_changed.emit(_settings.haptics_enabled)
	colorblind_changed.emit(_settings.colorblind)


func _apply_music_volume() -> void:
	_apply_bus_volume(MUSIC_BUS, _settings.music_volume)


func _apply_sfx_volume() -> void:
	_apply_bus_volume(SFX_BUS, _settings.sfx_volume)


## Map a 0-100 percent to a bus dB and apply it, muting the bus at 0% (Req 18.1,
## 18.2). Safe when the bus does not yet exist (degrades gracefully).
func _apply_bus_volume(bus_name: String, percent: int) -> void:
	var index: int = AudioServer.get_bus_index(bus_name)
	if index == -1:
		push_error("SettingsSystem: audio bus '%s' not found; volume not applied" % bus_name)
		return
	AudioServer.set_bus_volume_db(index, volume_to_db(percent))
	AudioServer.set_bus_mute(index, percent <= VOLUME_MIN)


## Apply the windowed/fullscreen display mode on Desktop_Platform only (Req 18.6).
## On mobile the display mode is retained in the model but not applied.
func _apply_display_mode() -> void:
	if not _is_desktop():
		return
	var window_mode: int = DisplayServer.WINDOW_MODE_WINDOWED
	if _settings.display_mode == DisplayMode.FULLSCREEN:
		window_mode = DisplayServer.WINDOW_MODE_FULLSCREEN
	DisplayServer.window_set_mode(window_mode)


func _is_desktop() -> bool:
	return not OS.has_feature("mobile")


## Whether a Haptic_Feedback pulse should fire right now, given the current toggle
## and active-device support. The pure gate is `haptics_should_fire` (Req 18.3,
## 18.4); systems call this before vibrating/rumbling.
func should_fire_haptics(device_supports_haptics: bool = true) -> bool:
	return haptics_should_fire(_settings.haptics_enabled, device_supports_haptics)


# --- Persistence (Req 18.7-18.10) ---------------------------------------------

## Persist the current settings to user://settings.cfg. Returns true on success.
## On failure the in-memory value is retained for the session and a descriptive
## error is reported via `persistence_failed` (Req 18.10).
func save_settings() -> bool:
	var cfg: ConfigFile = ConfigFile.new()
	var data: Dictionary = to_dict(_settings)
	for key in data:
		cfg.set_value(CONFIG_SECTION, key, data[key])

	var err: int = cfg.save(CONFIG_PATH)
	if err != OK:
		var message: String = "SettingsSystem: failed to persist settings to '%s' (error %d: %s); retaining session values" % [
			CONFIG_PATH, err, error_string(err)]
		push_error(message)
		persistence_failed.emit(message)
		return false
	return true


## Load settings from user://settings.cfg, restoring each persisted value and
## filling defaults for any missing or unreadable values (Req 18.8, 18.9). A
## missing or corrupt store yields an all-defaults Settings.
func load_settings() -> Settings:
	var cfg: ConfigFile = ConfigFile.new()
	var err: int = cfg.load(CONFIG_PATH)
	var data: Dictionary = {}
	if err == OK and cfg.has_section(CONFIG_SECTION):
		for key in cfg.get_section_keys(CONFIG_SECTION):
			data[key] = cfg.get_value(CONFIG_SECTION, key)
	elif err != OK and err != ERR_FILE_NOT_FOUND:
		# Corrupt/unreadable store: report, then fall back to defaults below.
		push_error("SettingsSystem: failed to read settings from '%s' (error %d: %s); using defaults" % [
			CONFIG_PATH, err, error_string(err)])
	return from_dict(data)


## Internal: persist after a mutation. Failures are non-fatal (Req 18.10).
func _persist() -> void:
	save_settings()


# --- Pure functions (decoupled from engine/filesystem state for property tests) ---

## Pure: map a volume [param percent] in [0, 100] to a bus volume in decibels
## (Property 37, Req 18.1, 18.2). The percent is clamped to range; 0% maps to the
## SILENCE_DB floor (a muted bus) and 100% maps to 0 dB (full level). Because
## `linear_to_db` is strictly increasing and SILENCE_DB lies below every non-zero
## result, the mapping is non-decreasing across the whole range.
static func volume_to_db(percent: int) -> float:
	var p: int = clampi(percent, VOLUME_MIN, VOLUME_MAX)
	if p <= VOLUME_MIN:
		return SILENCE_DB
	return linear_to_db(float(p) / float(VOLUME_MAX))


## Pure: the haptics gate (Property 38, Req 18.3, 18.4). Feedback should fire if
## and only if haptics are enabled AND the Active_Input_Device supports haptics.
static func haptics_should_fire(haptics_enabled: bool, device_supports_haptics: bool = true) -> bool:
	return haptics_enabled and device_supports_haptics


## Pure: serialize a [param settings] to a Dictionary keyed by the persisted keys
## (Property 39, Req 18.7). The inverse of `from_dict`.
static func to_dict(settings: Settings) -> Dictionary:
	return {
		KEY_MUSIC_VOLUME: settings.music_volume,
		KEY_SFX_VOLUME: settings.sfx_volume,
		KEY_HAPTICS_ENABLED: settings.haptics_enabled,
		KEY_COLORBLIND: settings.colorblind,
		KEY_DISPLAY_MODE: settings.display_mode,
	}


## Pure: deserialize a [param data] Dictionary into a Settings (Property 39,
## Req 18.8, 18.9). Starts from an all-defaults Settings and overrides only the
## keys present in [param data], so any missing key keeps its default value.
static func from_dict(data: Dictionary) -> Settings:
	var settings: Settings = Settings.new()
	if data.has(KEY_MUSIC_VOLUME):
		settings.music_volume = clampi(int(data[KEY_MUSIC_VOLUME]), VOLUME_MIN, VOLUME_MAX)
	if data.has(KEY_SFX_VOLUME):
		settings.sfx_volume = clampi(int(data[KEY_SFX_VOLUME]), VOLUME_MIN, VOLUME_MAX)
	if data.has(KEY_HAPTICS_ENABLED):
		settings.haptics_enabled = bool(data[KEY_HAPTICS_ENABLED])
	if data.has(KEY_COLORBLIND):
		settings.colorblind = bool(data[KEY_COLORBLIND])
	if data.has(KEY_DISPLAY_MODE):
		settings.display_mode = int(data[KEY_DISPLAY_MODE])
	return settings


## Pure: field-for-field equality of two Settings, convenient for round-trip
## assertions (Property 39).
static func settings_equal(a: Settings, b: Settings) -> bool:
	return to_dict(a) == to_dict(b)
