# DialogueSystem (scene-local gameplay node)
# Purpose: Owns dialogue presentation for Cid (Req 11). Renders a dialogue box at
# the bottom of the screen overlaying gameplay (Req 11.1) and reveals each line's
# text one character at a time at a constant, configurable [15, 60] cps rate
# (Req 11.2), playing the dialogue boop SFX once per revealed character (Req 11.3).
# Each line shows the speaker name (Req 11.5) and the portrait identified by the
# line's portrait ID, falling back to a default placeholder when the ID is unknown
# (Req 11.4, 11.13). Advancing the dialogue reveals the full line while still
# typing (Req 11.6), moves to the next entry once fully revealed when one exists
# (Req 11.7), and closes the box returning control to gameplay when none does
# (Req 11.12). Entries that define choices present every choice as a selectable
# option (Req 11.8); a Confirm on the selected choice branches to the entry named
# by that choice's target (Req 11.11). An entry's pause flag suspends gameplay
# while it is shown (Req 11.9); a cleared pause flag allows gameplay to continue
# (Req 11.10).
#
# The decision logic that the property tests target -- choice-branch target
# resolution (Property 27) and portrait fallback resolution (Property 28) -- is
# implemented as PURE static functions fully decoupled from any node or scene tree
# so it can be exercised directly without a running game. The typewriter reveal
# count and the cps clamp are likewise pure helpers. Runtime node behavior simply
# composes these pure functions with the live UI nodes and InputSystem signals.
#
# Signal-driven decoupling (per project conventions): the DialogueSystem consumes
# only the InputSystem's `action_advance_dialogue` / `action_confirm` Game_Action
# signals (never raw input) and re-broadcasts its own events. The per-character
# boop is emitted as the `character_revealed` signal, wired to the AudioManager's
# `play_sfx` at ready, and gameplay suspension is published via
# `gameplay_pause_changed` so the SceneManager/GameState react without tight
# coupling. Dialogue content is supplied by the DialogueLoader (external data
# only); nothing here is hardcoded (Req 12.1, 12.2).
class_name DialogueSystem
extends CanvasLayer

## Canonical typewriter reveal-rate bounds in characters per second (Req 11.2).
## The pure `clamp_cps` helper enforces this range and the `@export` tunable
## defaults inside it so the editor view matches the property-tested behavior.
const CPS_MIN: float = 15.0
const CPS_MAX: float = 60.0

## Gameplay event name for the per-character dialogue boop SFX (Req 11.3). Matches
## AudioManager.SFX_DIALOGUE_CHARACTER; kept as a local literal so the system has
## no hard load-order dependency on the autoload.
const BOOP_SFX_EVENT: String = "dialogue_character"

# --- Editor-tunable presentation values -------------------------------------

## Constant typewriter reveal rate in characters per second. Clamped to
## [CPS_MIN, CPS_MAX] = [15, 60] cps by `clamp_cps` at start (Req 11.2).
@export var typewriter_cps: float = 30.0

## Default placeholder portrait shown when a line's portrait ID matches no known
## portrait (Req 11.13).
@export var placeholder_portrait: Texture2D

# --- Optional UI node overrides (scene composition) -------------------------
#
# When these point at nodes the system drives them; when left empty the system
# builds an equivalent minimal UI in code so it works standalone and parses.

## Bottom panel that frames the dialogue box (Req 11.1).
@export var panel_path: NodePath
## Label showing the speaker name (Req 11.5).
@export var speaker_label_path: NodePath
## Label/RichTextLabel showing the progressively revealed line text (Req 11.2).
@export var text_label_path: NodePath
## TextureRect showing the speaker portrait in a corner of the box (Req 11.4).
@export var portrait_rect_path: NodePath
## Container that holds the selectable choice options (Req 11.8).
@export var choices_container_path: NodePath

# --- Signals (re-broadcast so other systems react without direct coupling) ---

## Emitted when a dialogue session begins (the first entry is shown).
signal dialogue_started()
## Emitted when the dialogue box closes and control returns to gameplay (Req 11.12).
signal dialogue_closed()
## Emitted once per revealed character; wired to AudioManager.play_sfx for the
## boop (Req 11.3).
signal character_revealed()
## Emitted when an entry is shown, carrying its pause flag so gameplay is
## suspended while paused (Req 11.9) and allowed to continue when cleared
## (Req 11.10).
signal gameplay_pause_changed(paused: bool)
## Emitted when a choice is confirmed, carrying the selected choice's target id
## (Req 11.11).
signal choice_selected(target_id: String)

# --- Runtime state ----------------------------------------------------------

## id -> DialogueEntry for the active session (supplied by the DialogueLoader).
var _entries_by_id: Dictionary = {}
## id -> Texture2D portrait table consulted by `resolve_portrait` (Req 11.4).
var _portrait_table: Dictionary = {}

## The entry currently displayed, or null when the box is closed.
var _current_entry: DialogueLoader.DialogueEntry = null
## True while a dialogue session is active (box visible).
var _active: bool = false
## True while the current line is still being revealed character-by-character.
var _is_typing: bool = false
## Number of characters of the current line revealed so far.
var _revealed_chars: int = 0
## Accumulated seconds since the current line began revealing.
var _reveal_elapsed: float = 0.0
## True once a fully revealed entry's choices are presented (Req 11.8).
var _showing_choices: bool = false
## Index of the currently highlighted choice (Req 11.8, 11.11).
var _selected_choice_index: int = 0

# --- Resolved UI nodes (built lazily when no override is provided) ---

var _panel: Control
var _speaker_label: Label
var _text_label: RichTextLabel
var _portrait_rect: TextureRect
var _choices_container: VBoxContainer


func _ready() -> void:
	typewriter_cps = clamp_cps(typewriter_cps)
	_resolve_ui_nodes()
	_set_box_visible(false)

	# Consume only Game_Action signals from the InputSystem (Req 11.6, 11.7, 11.11).
	# The autoloads have no class_name, so connect/call dynamically by name.
	var input := _input_system()
	if input != null:
		input.connect("action_advance_dialogue", _on_advance_dialogue)
		input.connect("action_confirm", _on_confirm)

	# Wire the per-character boop to the AudioManager via signals (Req 11.3).
	if _audio_manager() != null:
		character_revealed.connect(_on_character_revealed)


func _process(delta: float) -> void:
	if not _active or _current_entry == null or not _is_typing:
		return

	_reveal_elapsed += delta
	var target_count: int = compute_revealed_count(
		_reveal_elapsed, typewriter_cps, _current_entry.text.length())

	if target_count > _revealed_chars:
		# Emit exactly one boop per newly revealed character (Req 11.3).
		var newly_revealed: int = target_count - _revealed_chars
		for _i in newly_revealed:
			character_revealed.emit()
		_revealed_chars = target_count
		_update_text_display()

		if _revealed_chars >= _current_entry.text.length():
			_is_typing = false
			_on_fully_revealed()


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

## Register the portrait lookup table (id -> Texture2D) consulted when a line is
## displayed. Unknown IDs fall back to `placeholder_portrait` (Req 11.4, 11.13).
func set_portrait_table(portrait_table: Dictionary) -> void:
	_portrait_table = portrait_table.duplicate()


## Begin a dialogue session over [param entries_by_id] (an id -> DialogueEntry map
## as produced by DialogueLoader.load_files), starting at [param start_id]. Shows
## the dialogue box over gameplay (Req 11.1). Does nothing when the start id is
## unknown.
func start_dialogue(entries_by_id: Dictionary, start_id: String) -> void:
	if not entries_by_id.has(start_id):
		push_error("DialogueSystem: unknown start entry id '%s'" % start_id)
		return
	_entries_by_id = entries_by_id
	_active = true
	_set_box_visible(true)
	dialogue_started.emit()
	_show_entry(entries_by_id[start_id])


## Highlight a presented choice by index, clamped to the available choices. Used by
## menu navigation; the confirmed choice is resolved on Confirm (Req 11.8, 11.11).
func select_choice(index: int) -> void:
	if not _showing_choices or _current_entry == null:
		return
	var count: int = _current_entry.choices.size()
	if count == 0:
		return
	_selected_choice_index = clampi(index, 0, count - 1)
	_update_choice_highlight()


## The index of the currently highlighted choice.
func get_selected_choice_index() -> int:
	return _selected_choice_index


## True while a dialogue session is active (box visible).
func is_active() -> bool:
	return _active


## True while gameplay is suspended by the current entry's pause flag (Req 11.9).
func is_gameplay_paused() -> bool:
	return _active and _current_entry != null and _current_entry.pause


# ---------------------------------------------------------------------------
# Game_Action handlers (Req 11.6, 11.7, 11.11, 11.12)
# ---------------------------------------------------------------------------

# Advance_Dialogue: reveal-all while typing (Req 11.6); otherwise advance to the
# next entry when one exists (Req 11.7) or close when none does (Req 11.12).
# Ignored while choices are presented -- those resolve via Confirm (Req 11.11).
func _on_advance_dialogue() -> void:
	if not _active or _current_entry == null:
		return

	if _is_typing:
		_reveal_full_line()
		return

	if _showing_choices:
		return

	var next_entry: DialogueLoader.DialogueEntry = resolve_next_entry(_entries_by_id, _current_entry)
	if next_entry != null:
		_show_entry(next_entry)
	else:
		_close()


# Confirm: when choices are presented, branch to the entry named by the selected
# choice's target (Req 11.11); when the target is unknown the dialogue closes.
func _on_confirm() -> void:
	if not _active or _current_entry == null or not _showing_choices:
		return

	var target_id: String = resolve_choice_target(
		_current_entry.choices, _selected_choice_index)
	choice_selected.emit(target_id)

	var branch_entry: DialogueLoader.DialogueEntry = resolve_branch_entry(
		_entries_by_id, _current_entry.choices, _selected_choice_index)
	if branch_entry != null:
		_show_entry(branch_entry)
	else:
		_close()


# ---------------------------------------------------------------------------
# Pure functions (decoupled from node/scene state for property testing)
# ---------------------------------------------------------------------------

## Pure: clamp a requested reveal rate to the supported [15, 60] cps range
## (Req 11.2).
static func clamp_cps(cps: float) -> float:
	return clampf(cps, CPS_MIN, CPS_MAX)


## Pure: the number of characters that should be revealed at [param elapsed]
## seconds into a line of [param text_length] characters revealed at a constant
## [param cps] rate (Req 11.2). The count grows by one each 1/cps seconds and is
## clamped to [0, text_length]. A non-positive cps reveals the whole line at once.
static func compute_revealed_count(elapsed: float, cps: float, text_length: int) -> int:
	if text_length <= 0:
		return 0
	if cps <= 0.0:
		return text_length
	var revealed: int = int(floor(maxf(elapsed, 0.0) * cps))
	return clampi(revealed, 0, text_length)


## Pure: the target entry id of the choice at [param selected_index] within
## [param choices] (Property 27, Req 11.11). Returns "" when the index is out of
## range or the choice has no target.
static func resolve_choice_target(choices: Array, selected_index: int) -> String:
	if selected_index < 0 or selected_index >= choices.size():
		return ""
	var choice: DialogueLoader.DialogueChoice = choices[selected_index]
	if choice == null:
		return ""
	return choice.target


## Pure: the DialogueEntry the dialogue branches to when the choice at
## [param selected_index] is confirmed -- the entry in [param entries_by_id] whose
## id equals that choice's target (Property 27, Req 11.8, 11.11). Returns null when
## the index is out of range or no entry matches the target id.
static func resolve_branch_entry(entries_by_id: Dictionary, choices: Array,
		selected_index: int) -> DialogueLoader.DialogueEntry:
	var target_id: String = resolve_choice_target(choices, selected_index)
	if target_id.is_empty() or not entries_by_id.has(target_id):
		return null
	return entries_by_id[target_id]


## Pure: the entry that follows [param entry] in [param entries_by_id] via its
## `next` id, or null when `next` is empty or names no known entry (Req 11.7,
## 11.12).
static func resolve_next_entry(entries_by_id: Dictionary, entry: DialogueLoader.DialogueEntry) -> DialogueLoader.DialogueEntry:
	if entry == null or entry.next.is_empty() or not entries_by_id.has(entry.next):
		return null
	return entries_by_id[entry.next]


## Pure: resolve the portrait for [param portrait_id] (Property 28, Req 11.4,
## 11.13). Returns the matching portrait from [param portrait_table] when the id
## exists, otherwise the [param placeholder].
static func resolve_portrait(portrait_id: String, portrait_table: Dictionary,
		placeholder: Variant) -> Variant:
	if portrait_table.has(portrait_id):
		return portrait_table[portrait_id]
	return placeholder


# ---------------------------------------------------------------------------
# Presentation (node side effects)
# ---------------------------------------------------------------------------

# Display [param entry]: reset the typewriter, set speaker/portrait, publish the
# pause flag, and begin revealing the line (Req 11.1-11.5, 11.9, 11.10).
func _show_entry(entry: DialogueLoader.DialogueEntry) -> void:
	_current_entry = entry
	_revealed_chars = 0
	_reveal_elapsed = 0.0
	_is_typing = true
	_showing_choices = false
	_selected_choice_index = 0

	_clear_choices()
	_update_speaker_display()
	_update_portrait_display()
	_update_text_display()

	# Suspend gameplay while a paused entry is shown; allow it otherwise
	# (Req 11.9, 11.10).
	gameplay_pause_changed.emit(entry.pause)

	# An empty line is immediately fully revealed.
	if _current_entry.text.length() == 0:
		_is_typing = false
		_on_fully_revealed()


# Reveal the remainder of the current line at once (Req 11.6).
func _reveal_full_line() -> void:
	_revealed_chars = _current_entry.text.length()
	_is_typing = false
	_update_text_display()
	_on_fully_revealed()


# Once a line is fully revealed, present its choices when it defines any
# (Req 11.8); otherwise wait for the next Advance_Dialogue (Req 11.7, 11.12).
func _on_fully_revealed() -> void:
	if _current_entry.choices.size() > 0:
		_showing_choices = true
		_selected_choice_index = 0
		_build_choices()


# Close the dialogue box and return control to gameplay (Req 11.12), clearing the
# pause suspension so gameplay continues (Req 11.10).
func _close() -> void:
	_active = false
	_current_entry = null
	_is_typing = false
	_showing_choices = false
	_clear_choices()
	_set_box_visible(false)
	gameplay_pause_changed.emit(false)
	dialogue_closed.emit()


# ---------------------------------------------------------------------------
# UI helpers
# ---------------------------------------------------------------------------

func _update_text_display() -> void:
	if _text_label == null or _current_entry == null:
		return
	_text_label.text = _current_entry.text.substr(0, _revealed_chars)


func _update_speaker_display() -> void:
	if _speaker_label == null or _current_entry == null:
		return
	_speaker_label.text = _current_entry.speaker


func _update_portrait_display() -> void:
	if _portrait_rect == null or _current_entry == null:
		return
	var portrait: Variant = resolve_portrait(
		_current_entry.portrait, _portrait_table, placeholder_portrait)
	_portrait_rect.texture = portrait as Texture2D


func _build_choices() -> void:
	if _choices_container == null or _current_entry == null:
		return
	_clear_choices()
	for i in _current_entry.choices.size():
		var choice: DialogueLoader.DialogueChoice = _current_entry.choices[i]
		var label := Label.new()
		label.text = choice.label
		_choices_container.add_child(label)
	_choices_container.visible = true
	_update_choice_highlight()


func _clear_choices() -> void:
	if _choices_container == null:
		return
	for child in _choices_container.get_children():
		child.queue_free()
	_choices_container.visible = false


func _update_choice_highlight() -> void:
	if _choices_container == null:
		return
	var children := _choices_container.get_children()
	for i in children.size():
		var label := children[i] as Label
		if label == null:
			continue
		# Highlight the selected option; styling is intentionally minimal here.
		label.modulate = Color.YELLOW if i == _selected_choice_index else Color.WHITE


func _set_box_visible(value: bool) -> void:
	if _panel != null:
		_panel.visible = value


# Forward the per-character boop signal to the AudioManager (Req 11.3).
func _on_character_revealed() -> void:
	var audio := _audio_manager()
	if audio != null:
		audio.call("play_sfx", BOOP_SFX_EVENT)


# ---------------------------------------------------------------------------
# Node resolution / autoload access
# ---------------------------------------------------------------------------

# Resolve UI nodes from the exported paths, building a minimal equivalent box
# anchored to the bottom of the screen when an override is absent (Req 11.1).
func _resolve_ui_nodes() -> void:
	_panel = get_node_or_null(panel_path) as Control
	_speaker_label = get_node_or_null(speaker_label_path) as Label
	_text_label = get_node_or_null(text_label_path) as RichTextLabel
	_portrait_rect = get_node_or_null(portrait_rect_path) as TextureRect
	_choices_container = get_node_or_null(choices_container_path) as VBoxContainer

	if _panel == null:
		_build_default_ui()


# Construct a minimal bottom-anchored dialogue box so the system is usable without
# a hand-authored scene. Real rooms supply a styled .tscn via the exported paths.
func _build_default_ui() -> void:
	_panel = Panel.new()
	_panel.name = "DialogueBox"
	# Anchor to the bottom strip of the screen, overlaying gameplay (Req 11.1).
	_panel.anchor_left = 0.0
	_panel.anchor_right = 1.0
	_panel.anchor_top = 0.7
	_panel.anchor_bottom = 1.0
	add_child(_panel)

	var hbox := HBoxContainer.new()
	hbox.anchor_right = 1.0
	hbox.anchor_bottom = 1.0
	_panel.add_child(hbox)

	_portrait_rect = TextureRect.new()
	_portrait_rect.name = "Portrait"
	_portrait_rect.custom_minimum_size = Vector2(48, 48)
	hbox.add_child(_portrait_rect)

	var vbox := VBoxContainer.new()
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hbox.add_child(vbox)

	_speaker_label = Label.new()
	_speaker_label.name = "Speaker"
	vbox.add_child(_speaker_label)

	_text_label = RichTextLabel.new()
	_text_label.name = "Text"
	_text_label.fit_content = true
	_text_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_child(_text_label)

	_choices_container = VBoxContainer.new()
	_choices_container.name = "Choices"
	_choices_container.visible = false
	vbox.add_child(_choices_container)


# Fetch the InputSystem autoload node, or null when it is not registered.
func _input_system() -> Node:
	if get_tree() == null:
		return null
	return get_tree().root.get_node_or_null("InputSystem")


# Fetch the AudioManager autoload node, or null when it is not registered.
func _audio_manager() -> Node:
	if get_tree() == null:
		return null
	return get_tree().root.get_node_or_null("AudioManager")
