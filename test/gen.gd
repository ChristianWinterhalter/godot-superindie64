# Gen (property-test value generators)
# Purpose: A small, QuickCheck-style library of value generators used by the
# property-testing harness (see test/property_test.gd). Each generator is a
# Callable with the signature `func(rng: RandomNumberGenerator) -> Variant`,
# so generators compose and can be driven deterministically from a single
# seeded RNG. This is a lightweight helper layered on top of GUT, NOT a
# full PBT framework rebuilt from scratch (spec task 1.3, Req 20.1, 20.2).
#
# Example:
#   var g := Gen.int_range(0, 100)
#   var value : int = g.call(rng)
class_name Gen
extends RefCounted


# A constant generator that always yields the same value.
static func constant(value: Variant) -> Callable:
	return func(_rng: RandomNumberGenerator) -> Variant:
		return value


# Inclusive integer in [lo, hi].
static func int_range(lo: int, hi: int) -> Callable:
	return func(rng: RandomNumberGenerator) -> int:
		return rng.randi_range(lo, hi)


# Float in [lo, hi].
static func float_range(lo: float, hi: float) -> Callable:
	return func(rng: RandomNumberGenerator) -> float:
		return rng.randf_range(lo, hi)


# Random boolean.
static func boolean() -> Callable:
	return func(rng: RandomNumberGenerator) -> bool:
		return rng.randi_range(0, 1) == 1


# Picks one element from a fixed, non-empty array of choices.
static func one_of(values: Array) -> Callable:
	assert(values.size() > 0, "Gen.one_of requires a non-empty array")
	return func(rng: RandomNumberGenerator) -> Variant:
		return values[rng.randi_range(0, values.size() - 1)]


# Vector2 built from independent component generators.
static func vector2(x_gen: Callable, y_gen: Callable) -> Callable:
	return func(rng: RandomNumberGenerator) -> Vector2:
		return Vector2(float(x_gen.call(rng)), float(y_gen.call(rng)))


# Vector2 whose components are each in [lo, hi].
static func vector2_range(lo: float, hi: float) -> Callable:
	return vector2(float_range(lo, hi), float_range(lo, hi))


# Array of [min_size, max_size] elements, each produced by elem_gen.
static func array_of(elem_gen: Callable, min_size: int = 0, max_size: int = 10) -> Callable:
	return func(rng: RandomNumberGenerator) -> Array:
		var n := rng.randi_range(min_size, max_size)
		var out: Array = []
		for _i in range(n):
			out.append(elem_gen.call(rng))
		return out


# ASCII string of [min_len, max_len] printable characters (codes 32-126).
static func ascii_string(min_len: int = 0, max_len: int = 32) -> Callable:
	return func(rng: RandomNumberGenerator) -> String:
		var n := rng.randi_range(min_len, max_len)
		var s := ""
		for _i in range(n):
			s += String.chr(rng.randi_range(32, 126))
		return s


# Maps the output of a generator through a transform Callable.
static func map(source_gen: Callable, transform: Callable) -> Callable:
	return func(rng: RandomNumberGenerator) -> Variant:
		return transform.call(source_gen.call(rng))
