# Property tests for AudioManager pure volume math (Req 10).
# AudioManager is an autoload with no class_name, so the pure static functions are
# reached by preloading the script and calling them directly.
extends PropertyTest

const AudioManagerScript = preload("res://autoloads/audio_manager.gd")


# Feature: cid-mobile-platformer, Property 25: Music cross-fade endpoints and bounds
# Validates: Requirements 10.4
#
# For any cross-fade duration within [0.5, 5.0] s, the outgoing track volume starts
# at full and decreases monotonically to zero while the incoming track volume starts
# at zero and increases monotonically to full; both stay within [0, full] throughout.
func test_cross_fade_endpoints_and_bounds() -> void:
	# Generators: a clamped-range duration, the per-fade full volume, and a set of
	# fractional sample points used to probe the fade at increasing elapsed times.
	var gens := [
		Gen.float_range(0.5, 5.0),
		Gen.float_range(0.1, 1.0),
		Gen.array_of(Gen.float_range(0.0, 1.0), 1, 8),
	]

	for_all(gens, func(duration: float, full: float, fractions: Array) -> bool:
		var eps := 0.0001

		# Endpoint at elapsed = 0: outgoing at full, incoming at zero.
		var start := AudioManagerScript.cross_fade_volumes(0.0, duration, full)
		if not is_equal_approx(start["outgoing"], full):
			return false
		if not is_equal_approx(start["incoming"], 0.0):
			return false

		# Endpoint at elapsed >= duration: outgoing silenced, incoming at full.
		for end_elapsed in [duration, duration * 1.5]:
			var fin = AudioManagerScript.cross_fade_volumes(end_elapsed, duration, full)
			if not is_equal_approx(fin["outgoing"], 0.0):
				return false
			if not is_equal_approx(fin["incoming"], full):
				return false

		# Build an increasing sequence of elapsed samples within [0, duration],
		# always including both endpoints.
		var elapsed_samples: Array = [0.0, duration]
		for f in fractions:
			elapsed_samples.append(float(f) * duration)
		elapsed_samples.sort()

		var prev_outgoing := full + eps
		var prev_incoming := -eps
		for e in elapsed_samples:
			var v = AudioManagerScript.cross_fade_volumes(e, duration, full)
			var outgoing: float = v["outgoing"]
			var incoming: float = v["incoming"]

			# Bounds: both volumes remain within [0, full] throughout.
			if outgoing < -eps or outgoing > full + eps:
				return false
			if incoming < -eps or incoming > full + eps:
				return false

			# Monotonic across increasing elapsed: outgoing non-increasing,
			# incoming non-decreasing.
			if outgoing > prev_outgoing + eps:
				return false
			if incoming < prev_incoming - eps:
				return false

			prev_outgoing = outgoing
			prev_incoming = incoming

		return true
	)


# Feature: cid-mobile-platformer, Property 26: Stem fade isolation
# Validates: Requirements 10.5
#
# For any layered-stem track and any single stem fade request, the volume of every
# OTHER stem is unchanged after the fade; only the requested stem moves toward its
# target.
func test_stem_fade_isolation() -> void:
	# Generators:
	#  - a non-empty array of starting linear volumes (one per stem),
	#  - a fraction used to pick which stem id is faded,
	#  - the fade target volume, the fade duration, and a fractional elapsed point.
	var gens := [
		Gen.array_of(Gen.float_range(0.0, 1.0), 1, 8),
		Gen.float_range(0.0, 1.0),
		Gen.float_range(0.0, 1.0),
		Gen.float_range(0.5, 5.0),
		Gen.float_range(0.0, 1.5),
	]

	for_all(gens, func(volumes: Array, pick: float, target: float,
			duration: float, elapsed_fraction: float) -> bool:
		# Build the stem-volume map: "stem_0".."stem_n" -> starting volume.
		var stem_volumes: Dictionary = {}
		for i in range(volumes.size()):
			stem_volumes["stem_%d" % i] = float(volumes[i])

		# Choose exactly one stem id to fade.
		var index: int = clampi(int(pick * volumes.size()), 0, volumes.size() - 1)
		var faded_id := "stem_%d" % index
		var start_volume: float = stem_volumes[faded_id]

		var elapsed: float = elapsed_fraction * duration
		var result: Dictionary = AudioManagerScript.apply_stem_fade(
			stem_volumes, faded_id, elapsed, duration, target)

		var eps := 0.0001

		# The result must contain exactly the same set of stem ids.
		if result.size() != stem_volumes.size():
			return false

		# Every OTHER stem keeps exactly its original volume.
		for id in stem_volumes:
			if id == faded_id:
				continue
			if not result.has(id):
				return false
			if not is_equal_approx(result[id], stem_volumes[id]):
				return false

		# The faded stem moved toward (and never past) the target.
		var faded_volume: float = result[faded_id]
		# Result stays within the [start, target] interval (inclusive, with eps).
		var lo: float = min(start_volume, target) - eps
		var hi: float = max(start_volume, target) + eps
		if faded_volume < lo or faded_volume > hi:
			return false

		# Direction toward target: not moving away from it relative to the start.
		if abs(faded_volume - target) > abs(start_volume - target) + eps:
			return false

		return true
	)
