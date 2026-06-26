# Cid Test Suite

The project uses [GUT](https://gut.readthedocs.io) (Godot Unit Test, vendored at
`addons/gut/`, v9.6.0) for unit, integration, and property-based tests, plus a
small QuickCheck-style property harness (`test/property_test.gd` + `test/gen.gd`).

## Layout

- `test/unit/` — fast unit tests for pure functions and small components.
- `test/integration/` — scene-tree / cross-system tests.
- `test/property_test.gd` — `PropertyTest` base class with the `for_all` runner.
- `test/gen.gd` — `Gen` value generators for property tests.

Property and unit tests may also live next to the code they validate (under
`scripts/` or `autoloads/`); any file named `test_*.gd` in the configured
discovery dirs is collected (see `.gutconfig.json`).

## Writing a property test

Property tests extend `PropertyTest` and call `for_all(generators, predicate)`.
Each predicate returns a `bool` and is exercised across at least 100 generated
cases (the minimum is enforced by the harness — `PropertyTest.MIN_CASES`).
Tag each property test with the correctness-property it validates:

```gdscript
extends PropertyTest

# Feature: cid-mobile-platformer, Property 3: Stick deadzone
# Validates: Requirements 2.11
func test_stick_deadzone():
    for_all([Gen.vector2_range(-1.0, 1.0)], func(v):
        var out = InputSystem.apply_deadzone(v, 0.20)
        return out == (Vector2.ZERO if v.length() < 0.20 else v)
    )
```

A fixed seed reproduces a run; the first failing case is reported with its seed
and counterexample so failures are deterministic to debug:

```gdscript
for_all([Gen.int_range(0, 100)], my_predicate, {"seed": 42, "cases": 500})
```

## Running the tests

From the project root with a Godot 4 binary on PATH:

```sh
# Headless run using .gutconfig.json
godot --headless -s addons/gut/gut_cmdln.gd -gconfig=.gutconfig.json

# Run a single directory or script
godot --headless -s addons/gut/gut_cmdln.gd -gdir=res://test/unit -ginclude_subdirs
```

In the editor, open the GUT bottom panel (enabled via Project Settings → Plugins)
and run from there.
