# PropertyTest (QuickCheck-style property-testing harness)
# Purpose: Base class for property-based tests in Cid. It layers a lightweight,
# QuickCheck-style `for_all` runner on top of GUT (GutTest) so each correctness
# property can be exercised across many randomly generated inputs. This is a thin
# helper built on GUT and the Gen generator library (test/gen.gd); it is NOT a
# PBT framework rebuilt from scratch (spec task 1.3, Req 20.1, 20.2).
#
# Test scripts extend PropertyTest instead of GutTest to gain `for_all` plus all
# normal GUT assertions:
#
#   extends PropertyTest
#
#   # Feature: cid-mobile-platformer, Property 3: Stick deadzone
#   func test_stick_deadzone():
#       for_all([Gen.vector2_range(-1.0, 1.0)], func(v):
#           var out = InputSystem.apply_deadzone(v, 0.20)
#           return out == (Vector2.ZERO if v.length() < 0.20 else v)
#       )
#
# Contract: the predicate Callable receives the generated values as positional
# arguments and returns a bool (true = property holds for this case). The first
# failing case fails the GUT test and reports the seed plus the counterexample
# so the failure can be reproduced deterministically.
class_name PropertyTest
extends GutTest

# Minimum number of generated cases run per property. The harness will never run
# fewer than this, even if a smaller count is requested (Req 20.1, 20.2).
const MIN_CASES: int = 100


# Runs `predicate` against generated inputs for at least MIN_CASES iterations.
#
# generators : a single Gen Callable, or an Array of Gen Callables (one per
#              predicate argument). Each is `func(rng) -> Variant`.
# predicate  : `func(...generated values) -> bool`. Return true when the property
#              holds for the case.
# opts       : optional Dictionary:
#                "cases" : int   - requested case count (clamped up to MIN_CASES)
#                "seed"  : int   - RNG seed for reproducibility (default: random)
#
# On the first failing case, fails the test with the seed and counterexample.
# When every case holds, passes the test once with a summary.
func for_all(generators: Variant, predicate: Callable, opts: Dictionary = {}) -> void:
	var gen_list: Array = generators if generators is Array else [generators]

	var requested: int = int(opts.get("cases", MIN_CASES))
	# Enforce the minimum-100-cases-per-property guarantee.
	var num_cases: int = max(requested, MIN_CASES)

	var seed_val: int = int(opts.get("seed", randi()))
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val

	for i in range(num_cases):
		var inputs: Array = []
		for g in gen_list:
			inputs.append(g.call(rng))

		var result: Variant = predicate.callv(inputs)

		if typeof(result) != TYPE_BOOL:
			fail_test(
				"Property predicate must return a bool; got %s. seed=%d" % [
					type_string(typeof(result)), seed_val
				]
			)
			return

		if not result:
			fail_test(
				"Property failed on case %d of %d. seed=%d counterexample=%s" % [
					i + 1, num_cases, seed_val, _format_inputs(inputs)
				]
			)
			return

	pass_test("Property held for %d cases (seed=%d)." % [num_cases, seed_val])


# Convenience wrapper to run a property with an explicit case count while still
# honoring the MIN_CASES floor.
func for_all_n(generators: Variant, predicate: Callable, cases: int, seed_val: int = -1) -> void:
	var opts := {"cases": cases}
	if seed_val >= 0:
		opts["seed"] = seed_val
	for_all(generators, predicate, opts)


func _format_inputs(inputs: Array) -> String:
	var parts: Array = []
	for v in inputs:
		parts.append(str(v))
	return "[" + ", ".join(parts) + "]"
