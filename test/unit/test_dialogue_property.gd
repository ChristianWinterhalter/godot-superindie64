# Property tests for DialogueLoader pure functions (Req 12).
# Each property exercises a pure static helper on scripts/systems/dialogue_loader.gd
# across many generated inputs via the PropertyTest harness (test/property_test.gd).
extends PropertyTest

const DialogueLoaderScript = preload("res://scripts/systems/dialogue_loader.gd")


# Feature: cid-mobile-platformer, Property 30: Dialogue round-trip
# For any valid dialogue entry, parsing it to the in-memory model and serializing
# back yields a field-for-field equivalent representation, including ordered choices.
# Validates: Requirements 12.4
func test_dialogue_round_trip():
	# Generates a canonical, fully-populated valid entry dict. Every optional
	# field (pause, next, choices) is present so the round-trip is exact: the
	# serialized output is compared field-for-field against this same dict.
	var entry_gen := func(rng: RandomNumberGenerator) -> Variant:
		var choice_count := rng.randi_range(0, 10)
		var choices: Array = []
		for _i in range(choice_count):
			choices.append({
				"label": _ascii_nonempty(rng, 1, 32),
				"target": _ascii_nonempty(rng, 1, 32),
			})
		return {
			"id": _ascii_nonempty(rng, 1, 32),
			"speaker": _ascii_nonempty(rng, 1, 64),
			"portrait": _ascii_nonempty(rng, 1, 64),
			"text": _ascii_nonempty(rng, 1, 1000),
			"pause": rng.randi_range(0, 1) == 1,
			"next": _ascii_string(rng, 0, 32),
			"choices": choices,
		}

	for_all([entry_gen], func(data):
		var roundtripped: Dictionary = DialogueLoaderScript.serialize_entry(
			DialogueLoaderScript.parse_entry(data)
		)
		return roundtripped == data
	)


func _ascii_string(rng: RandomNumberGenerator, min_len: int, max_len: int) -> String:
	var n := rng.randi_range(min_len, max_len)
	var s := ""
	for _i in range(n):
		s += String.chr(rng.randi_range(32, 126))
	return s


func _ascii_nonempty(rng: RandomNumberGenerator, min_len: int, max_len: int) -> String:
	return _ascii_string(rng, max(min_len, 1), max_len)


# Feature: cid-mobile-platformer, Property 29: Dialogue validation by field bounds
#
# A candidate dialogue entry is accepted iff every required field is present and
# every field is within bounds (speaker 1-64, portrait 1-64, text 1-1000, 0-10
# choices). When rejected, the error names the offending field and the entry.
#
# The generator builds entry dicts where each field is independently chosen to be
# in-bounds or out-of-bounds (or omitted). The expected validity is computed
# independently of DialogueLoader and asserted to match validate_entry_data; for
# rejected entries the returned field/error are checked to be non-empty and to
# name both the offending field and the entry.
#
# **Validates: Requirements 12.3, 12.6**
func test_dialogue_validation_by_field_bounds() -> void:
	var entry_gen := func(rng: RandomNumberGenerator) -> Variant:
		var data: Dictionary = {}

		# id: present non-empty (valid), present empty (invalid), or omitted (invalid).
		var id_mode: int = rng.randi_range(0, 2)
		if id_mode == 0:
			data["id"] = "id_%d" % rng.randi_range(0, 9999)
		elif id_mode == 1:
			data["id"] = ""
		# id_mode == 2 -> omit id entirely.

		# speaker: usually present as a string of length 0..70 (straddling 1..64);
		# occasionally omitted to exercise the missing-required-field path.
		if rng.randi_range(0, 5) != 0:
			data["speaker"] = "a".repeat(rng.randi_range(0, 70))

		# portrait: same pattern, bounds 1..64.
		if rng.randi_range(0, 5) != 0:
			data["portrait"] = "b".repeat(rng.randi_range(0, 70))

		# text: length 0..1100, straddling the 1..1000 bound. Built efficiently.
		if rng.randi_range(0, 5) != 0:
			data["text"] = "c".repeat(rng.randi_range(0, 1100))

		# choices: sometimes present with a count of 0..12 (straddling 0..10).
		# Every generated choice is well-formed so the only choices-related
		# invalidity is the count being out of bounds.
		if rng.randi_range(0, 1) == 0:
			var count: int = rng.randi_range(0, 12)
			var choices: Array = []
			for i in range(count):
				choices.append({"label": "opt %d" % i, "target": "t_%d" % i})
			data["choices"] = choices

		return data

	# Required string field present, of type String, with length in [lo, hi].
	var str_in_bounds := func(d: Dictionary, f: String, lo: int, hi: int) -> bool:
		if not d.has(f):
			return false
		if not (d[f] is String):
			return false
		var length: int = (d[f] as String).length()
		return length >= lo and length <= hi

	var predicate := func(data: Dictionary) -> bool:
		# Compute the expected validity independently of DialogueLoader.
		var id_ok: bool = data.has("id") and (data["id"] is String) and not (data["id"] as String).is_empty()
		var speaker_ok: bool = str_in_bounds.call(data, "speaker", 1, 64)
		var portrait_ok: bool = str_in_bounds.call(data, "portrait", 1, 64)
		var text_ok: bool = str_in_bounds.call(data, "text", 1, 1000)
		var choices_ok: bool = true
		if data.has("choices"):
			var c: Array = data["choices"]
			choices_ok = c.size() >= 0 and c.size() <= 10
		var expected_valid: bool = id_ok and speaker_ok and portrait_ok and text_ok and choices_ok

		var result: Dictionary = DialogueLoaderScript.validate_entry_data(data, 0)
		if bool(result["valid"]) != expected_valid:
			return false

		if not expected_valid:
			var field: String = result["field"]
			var error: String = result["error"]
			# The error must name the offending field and the entry.
			if field.is_empty() or error.is_empty():
				return false
			if not error.contains("Entry"):
				return false
			if not error.contains(field):
				return false

		return true

	for_all([entry_gen], predicate)


# Feature: cid-mobile-platformer, Property 28: Portrait fallback
# For any portrait ID, the resolved portrait is the matching portrait when the ID
# exists in the table, otherwise the default placeholder.
# Validates: Requirements 11.13
func test_portrait_fallback_property() -> void:
	# Sentinel String portraits keyed by id, plus a distinct placeholder sentinel.
	var table: Dictionary = {
		"cid": "PORTRAIT_CID",
		"npc": "PORTRAIT_NPC",
		"boss": "PORTRAIT_BOSS",
	}
	var placeholder: String = "PLACEHOLDER_DEFAULT"
	var known_ids: Array = table.keys()

	# Generators: a known/unknown selector, an index into the known ids, and an
	# arbitrary ascii id used for the unknown case. Membership is always checked
	# against the table itself, so a random collision with a known id is handled.
	for_all(
		[Gen.boolean(), Gen.int_range(0, 1000), Gen.ascii_string(0, 12)],
		func(use_known: bool, idx: int, unknown_id: String) -> bool:
			var portrait_id: String
			if use_known:
				portrait_id = known_ids[idx % known_ids.size()]
			else:
				portrait_id = unknown_id

			var result: Variant = DialogueSystem.resolve_portrait(
				portrait_id, table, placeholder)
			var expected: Variant = table[portrait_id] if table.has(portrait_id) else placeholder
			return result == expected
	)


# Feature: cid-mobile-platformer, Property 31: Dialogue parse-failure isolation
#
# For any malformed dialogue file, DialogueLoader.parse_json_text reports a
# loading error identifying the failing file and the parse-failure location and
# loads zero entries from that file: the returned result has ok == false, a
# non-empty parse_error that contains the file_label, and an empty entries array.
#
# parse_json_text intentionally calls push_error on every failure. GUT's error
# tracker treats push_error as a test failure by default, so after running the
# property we mark the tracked errors as handled (the documented GUT API on the
# GutTrackedError objects returned by get_errors()) so the expected, asserted-on
# errors do not fail an otherwise-passing property.
#
# **Validates: Requirements 12.5**
func test_dialogue_parse_failure_isolation() -> void:
	# Generates strings that are guaranteed to be malformed dialogue files: each
	# is either invalid JSON or valid JSON whose top-level value is not an array.
	# None of the branches can produce a top-level JSON array, so every case must
	# be rejected by the loader.
	var malformed_gen := func(rng: RandomNumberGenerator) -> Variant:
		var kind: int = rng.randi_range(0, 4)
		match kind:
			0:
				# Truncated / unterminated JSON array -> JSON parse failure.
				return "[{\"id\": \"%d\"" % rng.randi_range(0, 999)
			1:
				# Valid JSON object (not an array) -> non-array root rejected.
				return "{\"id\": \"x%d\"}" % rng.randi_range(0, 999)
			2:
				# Valid JSON scalar number (not an array) -> non-array root rejected.
				return str(rng.randi_range(0, 100000))
			3:
				# Random letters with stray braces -> guaranteed JSON parse failure.
				var s: String = ""
				var n: int = rng.randi_range(1, 12)
				for _i in range(n):
					s += String.chr(rng.randi_range(97, 122))
				return s + "}{"
			_:
				# Whitespace-only document -> JSON parse failure (no value).
				return "   "

	# A non-empty file label so "identifies the failing file" is meaningful.
	var label_gen := Gen.ascii_string(1, 24)

	var predicate := func(text: String, file_label: String) -> bool:
		var result: Dictionary = DialogueLoaderScript.parse_json_text(text, file_label)
		var parse_error: String = result["parse_error"]
		var entries: Array = result["entries"]
		return (
			result["ok"] == false
			and not parse_error.is_empty()
			and parse_error.contains(file_label)
			and entries.is_empty()
		)

	for_all([malformed_gen, label_gen], predicate)

	# The asserted-on parse failures intentionally emit push_error; mark them
	# handled so GUT's error tracker does not fail this passing property.
	for tracked_error in get_errors():
		tracked_error.handled = true
