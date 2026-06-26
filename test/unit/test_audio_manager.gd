# Mock-based GUT example tests for AudioManager SFX one-shots and music
# transitions (Req 10.3, 10.6, 10.7, 10.8).
#
# AudioManager is an autoload with no class_name. To get a clean, isolated
# instance per test (fresh players, signals, and registries) we instantiate the
# script directly and add it to the tree so its `_ready` builds the bus graph and
# music players. We then watch its re-broadcast signals (`sfx_played`,
# `music_started`, `music_stopped`) and assert emission counts/parameters.
#
# Dummy AudioStream resources stand in for real .ogg tracks and 8-bit clips: their
# identity is all the AudioManager compares, so AudioStreamGenerator instances are
# sufficient stubs for verifying playback bookkeeping headlessly.
extends GutTest

const AudioManagerScript = preload("res://autoloads/audio_manager.gd")

var _audio: Node


func before_each() -> void:
	_audio = AudioManagerScript.new()
	add_child_autofree(_audio)
	watch_signals(_audio)


# A throwaway AudioStream that serves as a stub SFX clip or music track. Each call
# returns a distinct resource so identity comparisons (Req 10.8) are meaningful.
func _make_stream() -> AudioStream:
	return AudioStreamGenerator.new()


# --- SFX one-shots (Req 10.6) ---

# Validates: Requirements 10.6
# A single gameplay event yields exactly one SFX one-shot (one `sfx_played`).
func test_play_sfx_emits_exactly_one_sfx_per_event() -> void:
	_audio.register_sfx(AudioManagerScript.SFX_LAUNCH, _make_stream())

	_audio.play_sfx(AudioManagerScript.SFX_LAUNCH)

	assert_signal_emit_count(_audio, "sfx_played", 1,
		"one launch event should play exactly one SFX")
	assert_signal_emitted_with_parameters(_audio, "sfx_played",
		[AudioManagerScript.SFX_LAUNCH])


# Validates: Requirements 10.6
# Each of the seven gameplay events maps to exactly one corresponding SFX one-shot.
func test_each_gameplay_event_plays_exactly_one_sfx() -> void:
	var events := [
		AudioManagerScript.SFX_LAUNCH,
		AudioManagerScript.SFX_GRAPPLE_HOOK_FIRE,
		AudioManagerScript.SFX_GRAPPLE_ATTACH,
		AudioManagerScript.SFX_COLLECTIBLE_PICKUP,
		AudioManagerScript.SFX_FOOTSTEP,
		AudioManagerScript.SFX_DIALOGUE_CHARACTER,
		AudioManagerScript.SFX_DEATH_RESPAWN,
	]

	for event in events:
		_audio.register_sfx(event, _make_stream())
		_audio.play_sfx(event)

	# Exactly one SFX per event: total emissions equal the number of events.
	assert_signal_emit_count(_audio, "sfx_played", events.size(),
		"each gameplay event should play exactly one SFX")
	# The most recent emission names the last event fired.
	assert_signal_emitted_with_parameters(_audio, "sfx_played",
		[AudioManagerScript.SFX_DEATH_RESPAWN])


# Validates: Requirements 10.6
# Repeated occurrences of the same event each produce exactly one one-shot.
func test_repeated_event_plays_one_sfx_each_time() -> void:
	_audio.register_sfx(AudioManagerScript.SFX_FOOTSTEP, _make_stream())

	_audio.play_sfx(AudioManagerScript.SFX_FOOTSTEP)
	_audio.play_sfx(AudioManagerScript.SFX_FOOTSTEP)
	_audio.play_sfx(AudioManagerScript.SFX_FOOTSTEP)

	assert_signal_emit_count(_audio, "sfx_played", 3,
		"three footstep events should play three SFX one-shots")


# --- Room-entry music start (Req 10.3) ---

# Validates: Requirements 10.3
# Entering a room with an associated track begins that single track (one
# `music_started` naming the track).
func test_room_entry_begins_associated_track() -> void:
	var track := _make_stream()

	_audio.play_room_music(track)

	assert_signal_emit_count(_audio, "music_started", 1,
		"entering a room should begin its single track")
	assert_signal_emitted_with_parameters(_audio, "music_started", [track])


# --- Stop on room with no track (Req 10.7) ---

# Validates: Requirements 10.7
# Entering a room with no associated track stops any currently playing music.
func test_room_with_no_track_stops_music() -> void:
	var track := _make_stream()
	_audio.play_room_music(track)

	_audio.play_room_music(null)

	assert_signal_emit_count(_audio, "music_stopped", 1,
		"a room with no track should stop the current music")
	assert_null(_audio._current_track,
		"no music should be playing after entering a track-less room")


# Validates: Requirements 10.7
# Direct stop_music with nothing playing still reports a stopped state.
func test_stop_music_emits_music_stopped() -> void:
	_audio.stop_music()

	assert_signal_emit_count(_audio, "music_stopped", 1,
		"stop_music should emit music_stopped")
	assert_null(_audio._current_track)


# --- Already-playing no-op continuation (Req 10.8) ---

# Validates: Requirements 10.8
# Requesting the track already playing via play_room_music is a no-op: it does not
# emit a new music_started (the track is not restarted).
func test_play_room_music_same_track_is_noop() -> void:
	var track := _make_stream()
	_audio.play_room_music(track)
	assert_signal_emit_count(_audio, "music_started", 1)

	_audio.play_room_music(track)

	assert_signal_emit_count(_audio, "music_started", 1,
		"requesting the already-playing track must not restart it")


# Validates: Requirements 10.8
# request_music_transition to the current track is likewise a no-op continuation.
func test_request_transition_to_current_track_is_noop() -> void:
	var track := _make_stream()
	_audio.play_room_music(track)
	assert_signal_emit_count(_audio, "music_started", 1)

	_audio.request_music_transition(track)

	assert_signal_emit_count(_audio, "music_started", 1,
		"transitioning to the already-playing track must not restart it")


# Validates: Requirements 10.8
# A transition between two distinct tracks does start the new track (one additional
# music_started), distinguishing real transitions from the no-op case.
func test_transition_to_distinct_track_starts_new_track() -> void:
	var first := _make_stream()
	var second := _make_stream()
	_audio.play_room_music(first)

	_audio.request_music_transition(second, 1.0)

	assert_signal_emit_count(_audio, "music_started", 2,
		"a transition to a distinct track should start the new track")
	# The latest start names the requested second track.
	assert_signal_emitted_with_parameters(_audio, "music_started", [second], 1)
