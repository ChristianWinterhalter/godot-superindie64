# DialogueLoader
# Purpose: Loads Cid's dialogue content exclusively from external data files
# (JSON authored against the schema below, read from res:// paths) and never from
# hardcoded source strings (Req 12.1, 12.2). It owns the data-side concerns of the
# DialogueSystem: parsing, schema validation, and serialization. The parse,
# validate, and serialize routines are pure static functions decoupled from any
# node or scene tree so they can be exercised directly by property tests
# (round-trip, validation-by-field-bounds, parse-failure isolation). Parse
# failures are isolated per file: a malformed file is reported with its path and
# the failure location and contributes zero entries (Req 12.5), while individual
# entries that are missing a required field or fall outside their defined bounds
# are rejected with a field-and-entry-specific validation error (Req 12.3, 12.6).
#
# ----------------------------------------------------------------------------
# Dialogue JSON schema (Req 12.3, 19.10)
# ----------------------------------------------------------------------------
# A dialogue file is a JSON array of dialogue entry objects. Each entry object
# has the following fields:
#
#   Field      Type     Required  Bounds / notes
#   --------   ------    --------  -----------------------------------------
#   id         string    yes      Unique key for the entry (non-empty).
#   speaker    string    yes      1-64 chars. Displayed speaker name.
#   portrait   string    yes      1-64 chars. Portrait ID (placeholder if unknown).
#   text       string    yes      1-1000 chars. The line text.
#   pause      bool      no        Default false. Suspend gameplay while shown.
#   next       string    no        Default "" (absent = end). id of the next entry.
#   choices    array     no        Default []. 0-10 items; each item is an object:
#                                    label  string  required  non-empty option text
#                                    target string  required  id of the entry to branch to
#
# Complete example file (one entry, no choices):
#
#   [
#     {
#       "id": "intro_01",
#       "speaker": "Cid",
#       "portrait": "cid_neutral",
#       "text": "So this is the old observatory...",
#       "pause": true,
#       "next": "intro_02",
#       "choices": []
#     }
#   ]
#
# Complete example entry with choices:
#
#   {
#     "id": "fork_01",
#     "speaker": "Cid",
#     "portrait": "cid_curious",
#     "text": "Which way should we go?",
#     "pause": false,
#     "next": "",
#     "choices": [
#       { "label": "Left, toward the light", "target": "left_01" },
#       { "label": "Right, into the dark", "target": "right_01" }
#     ]
#   }
# ----------------------------------------------------------------------------
class_name DialogueLoader
extends RefCounted

## Schema field bounds (Req 12.3). These define the dialogue data contract
## itself rather than gameplay-balancing values, so they are fixed schema
## constants referenced by the pure validation routines.
const SPEAKER_MIN_LENGTH := 1
const SPEAKER_MAX_LENGTH := 64
const PORTRAIT_MIN_LENGTH := 1
const PORTRAIT_MAX_LENGTH := 64
const TEXT_MIN_LENGTH := 1
const TEXT_MAX_LENGTH := 1000
const CHOICES_MIN := 0
const CHOICES_MAX := 10


## A single selectable branch presented within a dialogue entry. [member label]
## is the option text shown to the player; [member target] is the id of the entry
## the dialogue branches to when this choice is confirmed (Req 11.8, 11.11).
class DialogueChoice:
	extends RefCounted

	var label: String = ""
	var target: String = ""

	func _init(p_label: String = "", p_target: String = "") -> void:
		label = p_label
		target = p_target


## One dialogue line plus its presentation/flow metadata. The in-memory model
## produced by [method parse_entry] and round-tripped by [method serialize_entry]
## (Req 12.3, 12.4).
class DialogueEntry:
	extends RefCounted

	var id: String = ""
	var speaker: String = ""
	var portrait: String = ""
	var text: String = ""
	var pause: bool = false
	var next: String = ""
	var choices: Array = []  # ordered Array[DialogueChoice]


# ---------------------------------------------------------------------------
# Validation (pure)
# ---------------------------------------------------------------------------

## Validate a single raw dialogue entry dictionary against the schema bounds.
##
## Pure function with no side effects so it can be property-tested without a
## scene tree. [param index] is the entry's position within its source file and
## is woven into the returned error so the message identifies the offending entry
## (Req 12.6). Returns:
## [codeblock]
## {
##     "valid": bool,    # true only if every required field is present and in bounds
##     "field": String,  # name of the first offending field ("" when valid)
##     "error": String,  # field-and-entry-specific message ("" when valid)
## }
## [/codeblock]
static func validate_entry_data(data: Dictionary, index: int = -1) -> Dictionary:
	var entry_label := _entry_label(data, index)

	# Required string fields with their length bounds.
	if not data.has("id") or typeof(data["id"]) != TYPE_STRING or (data["id"] as String).is_empty():
		return _invalid("id", "%s: required field 'id' is missing or not a non-empty string" % entry_label)

	var speaker_check := _check_string_bounds(data, "speaker", SPEAKER_MIN_LENGTH, SPEAKER_MAX_LENGTH, entry_label)
	if not speaker_check.is_empty():
		return _invalid("speaker", speaker_check)

	var portrait_check := _check_string_bounds(data, "portrait", PORTRAIT_MIN_LENGTH, PORTRAIT_MAX_LENGTH, entry_label)
	if not portrait_check.is_empty():
		return _invalid("portrait", portrait_check)

	var text_check := _check_string_bounds(data, "text", TEXT_MIN_LENGTH, TEXT_MAX_LENGTH, entry_label)
	if not text_check.is_empty():
		return _invalid("text", text_check)

	# Optional 'pause' must be a bool when present.
	if data.has("pause") and typeof(data["pause"]) != TYPE_BOOL:
		return _invalid("pause", "%s: optional field 'pause' must be a bool" % entry_label)

	# Optional 'next' must be a string when present.
	if data.has("next") and typeof(data["next"]) != TYPE_STRING:
		return _invalid("next", "%s: optional field 'next' must be a string" % entry_label)

	# Optional 'choices' must be an array of 0-10 well-formed choice objects.
	if data.has("choices"):
		if typeof(data["choices"]) != TYPE_ARRAY:
			return _invalid("choices", "%s: optional field 'choices' must be an array" % entry_label)
		var choices: Array = data["choices"]
		if choices.size() < CHOICES_MIN or choices.size() > CHOICES_MAX:
			return _invalid("choices", "%s: field 'choices' count %d out of bounds [%d, %d]" % [entry_label, choices.size(), CHOICES_MIN, CHOICES_MAX])
		for i in choices.size():
			var choice_check := _check_choice(choices[i], i, entry_label)
			if not choice_check.is_empty():
				return _invalid("choices[%d]" % i, choice_check)

	return {"valid": true, "field": "", "error": ""}


# ---------------------------------------------------------------------------
# Parse / serialize (pure)
# ---------------------------------------------------------------------------

## Convert a validated raw dialogue dictionary into a [DialogueEntry] model.
##
## Pure function. Optional fields default to false/""/[] when absent. Callers
## should run [method validate_entry_data] first; this routine assumes the data
## is well-formed and focuses on the data->model mapping (Req 12.3).
static func parse_entry(data: Dictionary) -> DialogueEntry:
	var entry := DialogueEntry.new()
	entry.id = String(data.get("id", ""))
	entry.speaker = String(data.get("speaker", ""))
	entry.portrait = String(data.get("portrait", ""))
	entry.text = String(data.get("text", ""))
	entry.pause = bool(data.get("pause", false))
	entry.next = String(data.get("next", ""))

	entry.choices = []
	var raw_choices: Array = data.get("choices", [])
	for raw in raw_choices:
		var choice_data: Dictionary = raw
		entry.choices.append(DialogueChoice.new(String(choice_data.get("label", "")), String(choice_data.get("target", ""))))

	return entry


## Convert a [DialogueEntry] model back into its canonical data representation.
##
## Pure function. Produces a complete, field-for-field representation (including
## the ordered set of choices) so that parsing a valid entry and serializing it
## back yields an equivalent dictionary (Req 12.4).
static func serialize_entry(entry: DialogueEntry) -> Dictionary:
	var serialized_choices: Array = []
	for choice in entry.choices:
		var c: DialogueChoice = choice
		serialized_choices.append({"label": c.label, "target": c.target})

	return {
		"id": entry.id,
		"speaker": entry.speaker,
		"portrait": entry.portrait,
		"text": entry.text,
		"pause": entry.pause,
		"next": entry.next,
		"choices": serialized_choices,
	}


## Parse a dialogue file's raw JSON [param text] into validated entries.
##
## Pure function (JSON parsing requires no scene tree) so parse-failure isolation
## can be property-tested directly. [param file_label] is woven into every error
## so messages identify the failing file (Req 12.5). On a JSON parse failure, or
## when the top-level value is not an array, the whole file is rejected: zero
## entries are returned and [code]parse_error[/code] names the file and the
## failure location (Req 12.5). On success each entry is validated independently;
## valid entries are returned and invalid entries are skipped with a
## field-and-entry-specific validation error (Req 12.6). Returns:
## [codeblock]
## {
##     "file": String,                # the file label/path
##     "ok": bool,                    # false when the file failed to parse
##     "parse_error": String,         # "" when ok; names file + location otherwise
##     "entries": Array,              # Array[DialogueEntry], valid entries only
##     "validation_errors": Array,    # Array[String], one per rejected entry
## }
## [/codeblock]
static func parse_json_text(text: String, file_label: String = "<string>") -> Dictionary:
	var json := JSON.new()
	var err := json.parse(text)
	if err != OK:
		var location := "line %d: %s" % [json.get_error_line(), json.get_error_message()]
		var message := "Dialogue parse error in '%s' at %s" % [file_label, location]
		push_error(message)
		return _file_result(file_label, false, message, [], [])

	var root: Variant = json.data
	if typeof(root) != TYPE_ARRAY:
		var message := "Dialogue parse error in '%s' at line 1: expected a top-level JSON array of entries" % file_label
		push_error(message)
		return _file_result(file_label, false, message, [], [])

	var entries: Array = []
	var validation_errors: Array = []
	var raw_entries: Array = root
	for i in raw_entries.size():
		var raw: Variant = raw_entries[i]
		if typeof(raw) != TYPE_DICTIONARY:
			var type_error := "Dialogue entry at index %d in '%s' is not an object" % [i, file_label]
			push_error(type_error)
			validation_errors.append(type_error)
			continue

		var data: Dictionary = raw
		var result := validate_entry_data(data, i)
		if not result["valid"]:
			var scoped := "%s (in '%s')" % [result["error"], file_label]
			push_error(scoped)
			validation_errors.append(scoped)
			continue

		entries.append(parse_entry(data))

	return _file_result(file_label, true, "", entries, validation_errors)


# ---------------------------------------------------------------------------
# File loading (I/O wrapper around the pure parser)
# ---------------------------------------------------------------------------

## Load and parse a single dialogue JSON file from a res:// [param path].
##
## Thin I/O wrapper that reads the file and delegates to [method parse_json_text]
## so all parsing/validation stays pure. Absolute filesystem paths are refused to
## keep the project free of absolute paths (Req 19.8), and a missing or unreadable
## file is reported and contributes zero entries (Req 12.5). Returns the same
## result dictionary shape as [method parse_json_text].
static func load_file(path: String) -> Dictionary:
	if not path.begins_with("res://"):
		var message := "DialogueLoader: refusing to load non-res:// path: '%s'" % path
		push_error(message)
		return _file_result(path, false, message, [], [])

	if not FileAccess.file_exists(path):
		var message := "DialogueLoader: dialogue file not found at path: '%s'" % path
		push_error(message)
		return _file_result(path, false, message, [], [])

	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		var message := "DialogueLoader: failed to open dialogue file '%s' (error %d)" % [path, FileAccess.get_open_error()]
		push_error(message)
		return _file_result(path, false, message, [], [])

	var text := file.get_as_text()
	file.close()
	return parse_json_text(text, path)


## Load and merge multiple dialogue files, keeping per-file failures isolated.
##
## Each path is parsed independently via [method load_file]; a failure in one
## file never prevents the others from loading (Req 12.5). Valid entries are
## merged into an id-keyed dictionary; the per-file results are returned verbatim
## so callers can surface every parse and validation error. Returns:
## [codeblock]
## {
##     "entries_by_id": Dictionary,  # id -> DialogueEntry, merged across all files
##     "files": Array,               # per-file result dictionaries (see load_file)
## }
## [/codeblock]
static func load_files(paths: Array) -> Dictionary:
	var entries_by_id: Dictionary = {}
	var files: Array = []
	for path in paths:
		var result := load_file(String(path))
		files.append(result)
		for entry in result["entries"]:
			var e: DialogueEntry = entry
			entries_by_id[e.id] = e
	return {"entries_by_id": entries_by_id, "files": files}


# ---------------------------------------------------------------------------
# Internal helpers
# ---------------------------------------------------------------------------

# Build the standard per-file result dictionary used by the parser and loader.
static func _file_result(file_label: String, ok: bool, parse_error: String, entries: Array, validation_errors: Array) -> Dictionary:
	return {
		"file": file_label,
		"ok": ok,
		"parse_error": parse_error,
		"entries": entries,
		"validation_errors": validation_errors,
	}


# Build a failed validation result naming the offending field.
static func _invalid(field: String, error: String) -> Dictionary:
	return {"valid": false, "field": field, "error": error}


# Human-readable identifier for an entry used in validation messages, preferring
# the entry id and falling back to its index within the file.
static func _entry_label(data: Dictionary, index: int) -> String:
	if data.has("id") and typeof(data["id"]) == TYPE_STRING and not (data["id"] as String).is_empty():
		return "Entry '%s' (index %d)" % [data["id"], index]
	return "Entry at index %d" % index


# Validate a required string field's presence, type, and length bounds. Returns
# an empty string when valid, otherwise a field-and-entry-specific message.
static func _check_string_bounds(data: Dictionary, field: String, min_len: int, max_len: int, entry_label: String) -> String:
	if not data.has(field):
		return "%s: required field '%s' is missing" % [entry_label, field]
	if typeof(data[field]) != TYPE_STRING:
		return "%s: required field '%s' must be a string" % [entry_label, field]
	var length := (data[field] as String).length()
	if length < min_len or length > max_len:
		return "%s: field '%s' length %d out of bounds [%d, %d]" % [entry_label, field, length, min_len, max_len]
	return ""


# Validate a single choice object's structure. Returns an empty string when
# valid, otherwise a field-and-entry-specific message.
static func _check_choice(raw: Variant, choice_index: int, entry_label: String) -> String:
	if typeof(raw) != TYPE_DICTIONARY:
		return "%s: choice at index %d must be an object" % [entry_label, choice_index]
	var choice: Dictionary = raw
	if not choice.has("label") or typeof(choice["label"]) != TYPE_STRING or (choice["label"] as String).is_empty():
		return "%s: choice at index %d field 'label' is missing or not a non-empty string" % [entry_label, choice_index]
	if not choice.has("target") or typeof(choice["target"]) != TYPE_STRING or (choice["target"] as String).is_empty():
		return "%s: choice at index %d field 'target' is missing or not a non-empty string" % [entry_label, choice_index]
	return ""
