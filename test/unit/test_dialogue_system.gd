# Example (GUT) tests for the DialogueSystem node behaviour: box rendering,
# typewriter reveal + per-character boop, speaker/portrait display, reveal-all
# on advance, advancing to the next entry, closing when none remains, and the
# pause-flag gameplay suspend/allow (Req 11.1, 11.2, 11.3, 11.4, 11.5, 11.6,
# 11.7, 11.9, 11.10, 11.12).
#
# These complement the property tests for the pure decision functions in
# test_dialogue_property.gd by exercising the live node: a DialogueSystem is
# instanced and added to the tree (its _ready resolves UI nodes and, since the
# InputSystem/AudioManager autoloads are reached via get_node_or_null, missing
# autoloads are simply skipped). Behaviour is driven deterministically by
# calling the handler methods (_on_advance_dialogue, _process) directly with
# explicit deltas rather than via real input, and automatic _process is disabled
# so only the explicit calls advance the typewriter.
extends GutTest

const DialogueSystemScript = preload("res://scripts/systems/dialogue_system.gd")
const DialogueLoaderScript = preload("res://scripts/systems/dialogue_loader.gd")

var _dialogue: DialogueSystem


func before_each() -> void:
	_dialogue = DialogueSystemScript.new()
	add_child_autofree(_dialogue)
	# Drive the typewriter explicitly so reveal timing is deterministic.
	_dialogue.set_process(false)
	# Use a constant rate within the supported [15, 60] cps range.
	_dialogue.typewriter_cps = 30.0
	# Isolate the unit from the live AudioManager autoload: _ready wires the boop
	# signal to AudioManager.play_sfx, which logs an error if no dialogue_character
	# SFX is registered. The character_revealed signal (the boop trigger) is still
	# asserted directly; AudioManager playback is covered by the audio test suite.
	if _dialogue.character_revealed.is_connected(_dialogue._on_character_revealed):
		_dialogue.character_revealed.disconnect(_dialogue._on_character_revealed)
	watch_signals(_dialogue)


# Build a DialogueEntry model directly (bypassing the loader's file I/O).
func _make_entry(id: String, text: String, speaker: String = "Cid",
		portrait: String = "hero", next: String = "", pause: bool = false,
		choices: Array = []) -> DialogueLoader.DialogueEntry:
	var entry := DialogueLoaderScript.DialogueEntry.new()
	entry.id = id
	entry.text = text
	entry.speaker = speaker
	entry.portrait = portrait
	entry.next = next
	entry.pause = pause
	entry.choices = choices
	return entry


# --- Box rendering + session start (Req 11.1) --------------------------------

# Validates: Requirements 11.1
# start_dialogue shows the dialogue box overlaying gameplay (the box is active
# and its panel is visible) and emits dialogue_started exactly once.
func test_start_dialogue_shows_box_and_emits_started() -> void:
	var entries := {"a": _make_entry("a", "Hi")}

	assert_false(_dialogue.is_active(), "box should be closed before start")

	_dialogue.start_dialogue(entries, "a")

	assert_true(_dialogue.is_active(),
		"start_dialogue should activate the dialogue box")
	assert_true(_dialogue._panel.visible,
		"start_dialogue should make the dialogue box panel visible (Req 11.1)")
	assert_signal_emit_count(_dialogue, "dialogue_started", 1,
		"start_dialogue should emit dialogue_started exactly once")


# --- Typewriter reveal + per-character boop (Req 11.2, 11.3) ------------------

# Validates: Requirements 11.2, 11.3
# After enough _process time the full line is revealed, and character_revealed
# (the boop) is emitted exactly once per revealed character.
func test_typewriter_reveals_full_line_and_boops_once_per_char() -> void:
	var line := "Hello"
	var entries := {"a": _make_entry("a", line)}
	_dialogue.start_dialogue(entries, "a")

	# 0.2s at 30 cps reveals floor(0.2 * 30) = 6, clamped to the 5-char line.
	_dialogue._process(0.2)

	assert_eq(_dialogue._revealed_chars, line.length(),
		"the full line should be revealed after sufficient time (Req 11.2)")
	assert_eq(_dialogue._text_label.text, line,
		"the text label should show the fully revealed line (Req 11.2)")
	assert_signal_emit_count(_dialogue, "character_revealed", line.length(),
		"the boop should fire exactly once per revealed character (Req 11.3)")


# Validates: Requirements 11.2
# The typewriter reveals characters progressively: a short delta reveals only a
# prefix of the line, not the whole thing.
func test_typewriter_reveals_progressively() -> void:
	var line := "Hello world"  # 11 chars
	var entries := {"a": _make_entry("a", line)}
	_dialogue.start_dialogue(entries, "a")

	# 0.1s at 30 cps reveals floor(0.1 * 30) = 3 characters.
	_dialogue._process(0.1)

	assert_eq(_dialogue._revealed_chars, 3,
		"a partial delta should reveal only a prefix of the line (Req 11.2)")
	assert_eq(_dialogue._text_label.text, line.substr(0, 3),
		"the text label should show only the revealed prefix")


# --- Speaker name + portrait display (Req 11.4, 11.5) ------------------------

# Validates: Requirements 11.4, 11.5
# Displaying a line sets the speaker label to the line's speaker and the portrait
# rect to the texture identified by the line's portrait ID.
func test_displays_speaker_name_and_portrait() -> void:
	var hero_portrait := PlaceholderTexture2D.new()
	_dialogue.set_portrait_table({"hero": hero_portrait})

	var entries := {"a": _make_entry("a", "Hi", "Cid", "hero")}
	_dialogue.start_dialogue(entries, "a")

	assert_eq(_dialogue._speaker_label.text, "Cid",
		"the speaker name should be displayed for the line (Req 11.5)")
	assert_eq(_dialogue._portrait_rect.texture, hero_portrait,
		"the portrait identified by the line portrait ID should be shown (Req 11.4)")


# --- Reveal-all while typing (Req 11.6) --------------------------------------

# Validates: Requirements 11.6
# An Advance_Dialogue while text is still revealing fills in the full line
# immediately without advancing to a next entry.
func test_advance_while_typing_reveals_full_line() -> void:
	var line := "A longer line of dialogue"
	var entries := {
		"a": _make_entry("a", line, "Cid", "hero", "b"),
		"b": _make_entry("b", "Next"),
	}
	_dialogue.start_dialogue(entries, "a")

	# Still typing (no _process has advanced the reveal yet).
	assert_true(_dialogue._is_typing, "the line should be mid-reveal before advance")

	_dialogue._on_advance_dialogue()

	assert_false(_dialogue._is_typing,
		"advancing while typing should finish the reveal (Req 11.6)")
	assert_eq(_dialogue._revealed_chars, line.length(),
		"advancing while typing should reveal the full line (Req 11.6)")
	assert_eq(_dialogue._text_label.text, line,
		"the text label should show the full line after reveal-all")
	assert_eq(_dialogue._current_entry, entries["a"],
		"reveal-all should not advance past the current entry (Req 11.6)")


# --- Advance to the next entry (Req 11.7) ------------------------------------

# Validates: Requirements 11.7
# An Advance_Dialogue on a fully revealed line that has a subsequent entry
# advances to that next entry.
func test_advance_when_fully_revealed_advances_to_next() -> void:
	var entries := {
		"a": _make_entry("a", "First", "Cid", "hero", "b"),
		"b": _make_entry("b", "Second"),
	}
	_dialogue.start_dialogue(entries, "a")

	# First advance reveals the full line; second advance moves to the next entry.
	_dialogue._on_advance_dialogue()
	_dialogue._on_advance_dialogue()

	assert_eq(_dialogue._current_entry, entries["b"],
		"advancing a fully revealed line should move to the next entry (Req 11.7)")
	assert_true(_dialogue.is_active(),
		"advancing to a next entry should keep the box active")


# --- Close when no next entry (Req 11.12) ------------------------------------

# Validates: Requirements 11.12
# An Advance_Dialogue on a fully revealed line with no subsequent entry closes
# the box, returns control to gameplay, and emits dialogue_closed.
func test_advance_when_no_next_closes_box() -> void:
	var entries := {"a": _make_entry("a", "Only line")}
	_dialogue.start_dialogue(entries, "a")

	# First advance reveals the full line; second advance closes the box.
	_dialogue._on_advance_dialogue()
	_dialogue._on_advance_dialogue()

	assert_false(_dialogue.is_active(),
		"advancing with no next entry should close the dialogue (Req 11.12)")
	assert_false(_dialogue._panel.visible,
		"closing should hide the dialogue box panel (Req 11.12)")
	assert_signal_emit_count(_dialogue, "dialogue_closed", 1,
		"closing should emit dialogue_closed exactly once (Req 11.12)")


# --- Pause-flag gameplay suspend/allow (Req 11.9, 11.10) ---------------------

# Validates: Requirements 11.9, 11.10
# A paused entry suspends gameplay (is_gameplay_paused true, gameplay_pause_changed
# carries true); advancing to a non-paused entry allows gameplay (false).
func test_pause_flag_suspends_then_allows_gameplay() -> void:
	var entries := {
		"a": _make_entry("a", "Paused", "Cid", "hero", "b", true),
		"b": _make_entry("b", "Free", "Cid", "hero", "", false),
	}
	_dialogue.start_dialogue(entries, "a")

	# Entry a sets the pause flag -> gameplay suspended (Req 11.9).
	assert_true(_dialogue.is_gameplay_paused(),
		"a paused entry should suspend gameplay (Req 11.9)")
	var first_params: Array = get_signal_parameters(_dialogue, "gameplay_pause_changed", 0)
	assert_eq(first_params[0], true,
		"showing a paused entry should publish gameplay_pause_changed(true) (Req 11.9)")

	# Advance to entry b, which clears the pause flag -> gameplay allowed (Req 11.10).
	_dialogue._on_advance_dialogue()  # reveal-all on a
	_dialogue._on_advance_dialogue()  # advance to b

	assert_false(_dialogue.is_gameplay_paused(),
		"a cleared pause flag should allow gameplay to continue (Req 11.10)")
	var second_params: Array = get_signal_parameters(_dialogue, "gameplay_pause_changed", 1)
	assert_eq(second_params[0], false,
		"showing a non-paused entry should publish gameplay_pause_changed(false) (Req 11.10)")
