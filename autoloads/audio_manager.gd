# AudioManager (autoload singleton)
# Purpose: Owns the audio bus graph (Master -> Music, SFX) and all playback for
# Cid (Req 10). Builds the bus graph at startup so the Music and SFX buses are
# children of the Master bus (Req 10.1, 10.2). Handles per-room music playback in
# .ogg: on room entry it begins the room's single track within 200 ms, or stops
# music when the room has none (Req 10.3, 10.7). Cross-fades between two distinct
# tracks over a configurable [0.5, 5.0] s duration, ending the outgoing track at
# zero volume and the incoming track at full Music-bus volume (Req 10.4), and
# treats a request for the already-playing track as a no-op continuation that does
# not restart it (Req 10.8). Fades individual layered stems in or out over a
# [0.5, 5.0] s duration without altering any other stem (Req 10.5). Plays exactly
# one 8-bit sound effect on the SFX bus per gameplay event (Req 10.6).
#
# The volume math is implemented as PURE static functions fully decoupled from any
# node, AudioServer, or scene-tree state so the cross-fade endpoint/bounds property
# (Property 25) and the stem-fade isolation property (Property 26) can be exercised
# directly without a running game. `cross_fade_volumes` computes the outgoing and
# incoming linear volumes at a point in a fade; `apply_stem_fade` returns an updated
# stem-volume map in which only the requested stem changes; `clamp_fade_duration`
# enforces the [0.5, 5.0] s bound. Runtime `_process` simply composes these pure
# functions with live AudioStreamPlayer nodes.
#
# Signal-driven decoupling (per project conventions): other systems do not call the
# AudioManager's players directly. They connect gameplay signals to `play_sfx`, and
# the AudioManager re-broadcasts `music_started` / `music_stopped` / `sfx_played`
# so listeners can react without tight coupling.
extends Node

## Canonical fade-duration bounds in seconds, shared by music cross-fades and
## per-stem fades (Req 10.4, 10.5). The pure functions clamp to this range and the
## `@export` tunables default to the same values so the editor stays in sync.
const FADE_DURATION_MIN: float = 0.5
const FADE_DURATION_MAX: float = 5.0

## Full per-player linear volume. Cross-fade and stem volumes are expressed in a
## linear [0.0, FULL_VOLUME] domain and converted to decibels when applied to a
## player; the Master/Music/SFX bus volumes (owned by SettingsSystem) scale on top.
const FULL_VOLUME: float = 1.0

## Effective silence in decibels. `linear_to_db(0.0)` is -inf, which is awkward to
## assign and compare, so a zero linear volume maps to this floor instead.
const SILENCE_DB: float = -80.0

## Bus names for the Master -> Music, SFX graph (Req 10.2).
const MASTER_BUS: String = "Master"
const MUSIC_BUS: String = "Music"
const SFX_BUS: String = "SFX"

## The gameplay events that each map to exactly one SFX one-shot on the SFX bus
## (Req 10.6).
const SFX_LAUNCH: String = "launch"
const SFX_GRAPPLE_HOOK_FIRE: String = "grapple_hook_fire"
const SFX_GRAPPLE_ATTACH: String = "grapple_attach"
const SFX_COLLECTIBLE_PICKUP: String = "collectible_pickup"
const SFX_FOOTSTEP: String = "footstep"
const SFX_DIALOGUE_CHARACTER: String = "dialogue_character"
const SFX_DEATH_RESPAWN: String = "death_respawn"

# --- Editor-tunable bounds (mirror the canonical constants above) ---

## Default cross-fade duration (s) used when a music transition is requested
## without an explicit duration. Clamped to [FADE_DURATION_MIN, FADE_DURATION_MAX].
@export var default_cross_fade_seconds: float = 1.0

## Default per-stem fade duration (s) used when a stem fade is requested without an
## explicit duration. Clamped to [FADE_DURATION_MIN, FADE_DURATION_MAX].
@export var default_stem_fade_seconds: float = 1.0

# --- Signals (re-broadcast so systems react without direct coupling) ---

## Emitted when a music track begins playing (including the start of a cross-fade
## to a new track). [param track] is the stream resource that started.
signal music_started(track: AudioStream)

## Emitted when music is stopped because a room defines no track (Req 10.7).
signal music_stopped()

## Emitted when a one-shot SFX is played, naming the gameplay [param event].
signal sfx_played(event: String)

# --- Music playback nodes/state (runtime only) ---

# Two players let one track fade out while the other fades in for a cross-fade.
var _music_a: AudioStreamPlayer
var _music_b: AudioStreamPlayer
var _current_player: AudioStreamPlayer    # the player holding the active track
var _current_track: AudioStream           # null when no music is playing

# Active cross-fade state.
var _fade_active: bool = false
var _fade_elapsed: float = 0.0
var _fade_duration: float = 0.0
var _fade_out_player: AudioStreamPlayer
var _fade_in_player: AudioStreamPlayer

# --- Stem playback nodes/state (runtime only) ---

# Layered stems for the current track: id -> AudioStreamPlayer.
var _stem_players: Dictionary = {}
# Current linear volume per stem id, kept in sync with the players.
var _stem_volumes: Dictionary = {}
# Active per-stem fades: id -> { elapsed, duration, start, target }.
var _stem_fades: Dictionary = {}

# --- SFX registry (runtime only) ---

# Registered SFX streams: event name -> AudioStream. Populated by rooms/systems.
var _sfx_streams: Dictionary = {}


func _ready() -> void:
	_ensure_bus_graph()

	_music_a = AudioStreamPlayer.new()
	_music_a.name = "MusicA"
	_music_a.bus = MUSIC_BUS
	add_child(_music_a)

	_music_b = AudioStreamPlayer.new()
	_music_b.name = "MusicB"
	_music_b.bus = MUSIC_BUS
	add_child(_music_b)

	_current_player = _music_a


func _process(delta: float) -> void:
	_advance_cross_fade(delta)
	_advance_stem_fades(delta)


# --- Bus graph (Req 10.1, 10.2) ---

## Ensure the Master -> Music, SFX bus graph exists, creating the Music and SFX
## buses (each sending to Master) when they are absent. Idempotent: existing buses
## are left in place so the graph is correct on every launch.
func _ensure_bus_graph() -> void:
	_ensure_child_bus(MUSIC_BUS)
	_ensure_child_bus(SFX_BUS)


func _ensure_child_bus(bus_name: String) -> void:
	var index: int = AudioServer.get_bus_index(bus_name)
	if index == -1:
		index = AudioServer.bus_count
		AudioServer.add_bus(index)
		AudioServer.set_bus_name(index, bus_name)
	# Route the bus to Master so Music and SFX are children of the Master bus.
	AudioServer.set_bus_send(index, MASTER_BUS)


# --- Room music playback (Req 10.3, 10.4, 10.7, 10.8) ---

## Play the music track associated with a room. Passing `null` (a room with no
## track) stops any currently playing music (Req 10.7). Passing a stream that is
## already the current track is a no-op continuation that does not restart it
## (Req 10.8). Otherwise the track is started immediately (well within the 200 ms
## room-entry budget, Req 10.3); when music is already playing, the start is a
## cross-fade so the transition matches Req 10.4.
func play_room_music(track: AudioStream, cross_fade_seconds: float = -1.0) -> void:
	if track == null:
		stop_music()
		return

	if track == _current_track:
		# Already playing the requested track: continue without restarting.
		return

	if _current_track == null:
		_start_track_immediate(track)
	else:
		request_music_transition(track, cross_fade_seconds)


## Begin a cross-fade from the current track to [param track] over a duration
## clamped to [0.5, 5.0] s (Req 10.4). A request for the already-playing track is a
## no-op continuation (Req 10.8); a request while no track plays simply starts the
## track at full volume.
func request_music_transition(track: AudioStream, cross_fade_seconds: float = -1.0) -> void:
	if track == null:
		stop_music()
		return

	if track == _current_track:
		return

	if _current_track == null:
		_start_track_immediate(track)
		return

	var duration: float = clamp_fade_duration(
		default_cross_fade_seconds if cross_fade_seconds < 0.0 else cross_fade_seconds)

	# The currently playing player fades out; the other player fades in.
	_fade_out_player = _current_player
	_fade_in_player = _music_b if _current_player == _music_a else _music_a

	_fade_in_player.stream = track
	_set_player_linear(_fade_in_player, 0.0)
	_fade_in_player.play()

	_fade_elapsed = 0.0
	_fade_duration = duration
	_fade_active = true

	_current_player = _fade_in_player
	_current_track = track
	music_started.emit(track)


## Stop all music immediately and clear cross-fade/stem state (Req 10.7).
func stop_music() -> void:
	_fade_active = false
	if _music_a != null:
		_music_a.stop()
	if _music_b != null:
		_music_b.stop()
	_current_track = null
	_clear_stems()
	music_stopped.emit()


func _start_track_immediate(track: AudioStream) -> void:
	_fade_active = false
	_current_player.stream = track
	_set_player_linear(_current_player, FULL_VOLUME)
	_current_player.play()
	_current_track = track
	music_started.emit(track)


func _advance_cross_fade(delta: float) -> void:
	if not _fade_active:
		return

	_fade_elapsed += delta
	var volumes: Dictionary = cross_fade_volumes(_fade_elapsed, _fade_duration, FULL_VOLUME)
	_set_player_linear(_fade_out_player, volumes["outgoing"])
	_set_player_linear(_fade_in_player, volumes["incoming"])

	if _fade_elapsed >= _fade_duration:
		# Land exactly on the endpoints: outgoing fully silenced and stopped, the
		# incoming track at full volume (Req 10.4).
		_set_player_linear(_fade_in_player, FULL_VOLUME)
		_fade_out_player.stop()
		_set_player_linear(_fade_out_player, FULL_VOLUME)
		_fade_active = false


# --- Layered stems (Req 10.5) ---

## Register a layered stem for the current track. [param stem_id] names the stem,
## [param stream] is its audio, and [param initial_linear] is its starting linear
## volume in [0.0, FULL_VOLUME]. Stems play on the Music bus alongside the main
## track.
func register_stem(stem_id: String, stream: AudioStream, initial_linear: float = FULL_VOLUME) -> void:
	var player: AudioStreamPlayer = _stem_players.get(stem_id)
	if player == null:
		player = AudioStreamPlayer.new()
		player.name = "Stem_%s" % stem_id
		player.bus = MUSIC_BUS
		add_child(player)
		_stem_players[stem_id] = player

	var linear: float = clamp(initial_linear, 0.0, FULL_VOLUME)
	player.stream = stream
	_stem_volumes[stem_id] = linear
	_set_player_linear(player, linear)
	player.play()


## Fade a single layered stem to [param target_linear] over a duration clamped to
## [0.5, 5.0] s (Req 10.5). Only the named stem's volume changes; every other
## stem is left untouched.
func fade_stem(stem_id: String, target_linear: float, fade_seconds: float = -1.0) -> void:
	if not _stem_volumes.has(stem_id):
		push_error("fade_stem: unknown stem id '%s'" % stem_id)
		return

	var duration: float = clamp_fade_duration(
		default_stem_fade_seconds if fade_seconds < 0.0 else fade_seconds)

	_stem_fades[stem_id] = {
		"elapsed": 0.0,
		"duration": duration,
		"start": float(_stem_volumes[stem_id]),
		"target": clamp(target_linear, 0.0, FULL_VOLUME),
	}


func _advance_stem_fades(delta: float) -> void:
	if _stem_fades.is_empty():
		return

	var completed: Array = []
	for stem_id in _stem_fades:
		var fade: Dictionary = _stem_fades[stem_id]
		fade["elapsed"] = float(fade["elapsed"]) + delta

		var volume: float = stem_fade_volume(
			float(fade["elapsed"]), float(fade["duration"]),
			float(fade["start"]), float(fade["target"]))

		# Update only this stem; isolation from other stems is structural here and
		# verified by Property 26 against `apply_stem_fade`.
		_stem_volumes[stem_id] = volume
		_set_player_linear(_stem_players[stem_id], volume)

		if float(fade["elapsed"]) >= float(fade["duration"]):
			_stem_volumes[stem_id] = float(fade["target"])
			_set_player_linear(_stem_players[stem_id], float(fade["target"]))
			completed.append(stem_id)

	for stem_id in completed:
		_stem_fades.erase(stem_id)


func _clear_stems() -> void:
	for stem_id in _stem_players:
		var player: AudioStreamPlayer = _stem_players[stem_id]
		if player != null:
			player.stop()
			player.queue_free()
	_stem_players.clear()
	_stem_volumes.clear()
	_stem_fades.clear()


# --- SFX one-shots (Req 10.6) ---

## Register the [param stream] to play for a gameplay [param event] (one of the
## SFX_* constants). Rooms/systems register their 8-bit clips at load time.
func register_sfx(event: String, stream: AudioStream) -> void:
	_sfx_streams[event] = stream


## Play exactly one SFX one-shot for the named gameplay [param event] on the SFX
## bus (Req 10.6). A fresh AudioStreamPlayer is spawned per call and frees itself
## when finished, so each gameplay event yields precisely one routed playback.
func play_sfx(event: String) -> void:
	var stream: AudioStream = _sfx_streams.get(event)
	if stream == null:
		push_error("play_sfx: no SFX registered for event '%s'" % event)
		return

	var player: AudioStreamPlayer = AudioStreamPlayer.new()
	player.bus = SFX_BUS
	player.stream = stream
	add_child(player)
	player.finished.connect(player.queue_free)
	player.play()
	sfx_played.emit(event)


# --- Internal helpers ---

## Apply a linear volume in [0.0, FULL_VOLUME] to [param player], mapping a zero
## linear volume to an effective-silence floor (since `linear_to_db(0)` is -inf).
func _set_player_linear(player: AudioStreamPlayer, linear: float) -> void:
	if player == null:
		return
	if linear <= 0.0:
		player.volume_db = SILENCE_DB
	else:
		player.volume_db = linear_to_db(clamp(linear, 0.0, FULL_VOLUME))


# --- Pure functions (decoupled from node/AudioServer state for property testing) ---

## Pure: clamp a requested fade [param duration] (s) to the supported cross-fade
## and stem-fade range [0.5, 5.0] s (Req 10.4, 10.5).
static func clamp_fade_duration(duration: float) -> float:
	return clamp(duration, FADE_DURATION_MIN, FADE_DURATION_MAX)


## Pure: compute the outgoing and incoming linear volumes at [param elapsed]
## seconds into a cross-fade of the given [param duration], scaled to
## [param full_volume]. Returns `{ "outgoing": float, "incoming": float }`.
##
## The outgoing volume starts at full and decreases monotonically to zero while the
## incoming volume starts at zero and increases monotonically to full; both remain
## within [0, full_volume] throughout (Property 25, Req 10.4). A non-positive
## duration is treated as an instantaneous completed fade (outgoing 0, incoming
## full); negative elapsed is treated as the start of the fade.
static func cross_fade_volumes(elapsed: float, duration: float,
		full_volume: float = FULL_VOLUME) -> Dictionary:
	var t: float = 1.0
	if duration > 0.0:
		t = clamp(elapsed / duration, 0.0, 1.0)

	return {
		"outgoing": full_volume * (1.0 - t),
		"incoming": full_volume * t,
	}


## Pure: linearly interpolate a single stem's volume from [param start_linear] to
## [param target_linear] at [param elapsed] seconds into a fade of the given
## [param duration] (Req 10.5). Clamped to the fade window so the result equals the
## start before the fade and the target at/after completion. This is the building
## block of `apply_stem_fade` and never references any other stem.
static func stem_fade_volume(elapsed: float, duration: float,
		start_linear: float, target_linear: float) -> float:
	var t: float = 1.0
	if duration > 0.0:
		t = clamp(elapsed / duration, 0.0, 1.0)
	return lerp(start_linear, target_linear, t)


## Pure: return an updated copy of [param stem_volumes] in which only the stem
## named [param stem_id] is faded toward [param target_linear] at [param elapsed]
## into a fade of [param duration]; every other stem's volume is copied through
## unchanged (Property 26, Req 10.5). If [param stem_id] is absent the map is
## returned unchanged (as a copy).
static func apply_stem_fade(stem_volumes: Dictionary, stem_id: String,
		elapsed: float, duration: float, target_linear: float) -> Dictionary:
	var result: Dictionary = stem_volumes.duplicate(true)
	if result.has(stem_id):
		result[stem_id] = stem_fade_volume(
			elapsed, duration, float(stem_volumes[stem_id]), target_linear)
	return result
