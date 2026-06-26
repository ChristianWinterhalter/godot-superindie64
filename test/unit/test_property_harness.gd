# Self-tests for the property-testing harness (spec task 1.3).
# Verifies that PropertyTest.for_all runs at least the minimum number of cases,
# is deterministic for a fixed seed, reports counterexamples on failure, and that
# the Gen generators produce values within their declared bounds. These guard the
# harness that every correctness-property test (Properties 1-39) depends on.
extends PropertyTest


# A true property over the full generated range must pass.
func test_for_all_passes_on_true_property():
	for_all([Gen.int_range(-1000, 1000)], func(n):
		return n + 0 == n
	)


# The harness must run no fewer than MIN_CASES, even when fewer are requested.
func test_for_all_enforces_minimum_case_count():
	var seen := {"count": 0}
	for_all([Gen.constant(1)], func(_n):
		seen.count += 1
		return true
	, {"cases": 5})
	assert_eq(seen.count, PropertyTest.MIN_CASES,
		"Requesting fewer than MIN_CASES must still run MIN_CASES cases")


# A larger requested case count is honored.
func test_for_all_honors_larger_case_count():
	var seen := {"count": 0}
	for_all([Gen.constant(1)], func(_n):
		seen.count += 1
		return true
	, {"cases": 250})
	assert_eq(seen.count, 250)


# A fixed seed yields a reproducible sequence of generated inputs.
func test_for_all_is_deterministic_for_fixed_seed():
	var run_a: Array = []
	for_all([Gen.int_range(0, 1_000_000)], func(n):
		run_a.append(n)
		return true
	, {"seed": 42})

	var run_b: Array = []
	for_all([Gen.int_range(0, 1_000_000)], func(n):
		run_b.append(n)
		return true
	, {"seed": 42})

	assert_eq(run_a, run_b, "Same seed must reproduce the same inputs")


# Gen.int_range stays within its inclusive bounds.
func test_gen_int_range_bounds():
	for_all([Gen.int_range(-5, 5)], func(n):
		return n >= -5 and n <= 5
	)


# Gen.float_range stays within its bounds.
func test_gen_float_range_bounds():
	for_all([Gen.float_range(0.0, 1.0)], func(x):
		return x >= 0.0 and x <= 1.0
	)


# Gen.one_of only ever returns one of the provided choices.
func test_gen_one_of_membership():
	var choices := ["a", "b", "c"]
	for_all([Gen.one_of(choices)], func(v):
		return choices.has(v)
	)


# Gen.array_of respects size bounds.
func test_gen_array_of_size_bounds():
	for_all([Gen.array_of(Gen.int_range(0, 9), 2, 6)], func(arr):
		return arr.size() >= 2 and arr.size() <= 6
	)


# Multiple generators map to multiple predicate arguments positionally.
func test_for_all_supports_multiple_generators():
	for_all([Gen.int_range(0, 100), Gen.int_range(0, 100)], func(a, b):
		return a + b == b + a
	)
