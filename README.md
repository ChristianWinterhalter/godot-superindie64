# Cid

Cid is a cross-platform 2D pixel-art platformer built in **Godot 4 with GDScript only**. It targets **iOS, Android, and Windows** from a single project. The current build is a vertical slice of three connected rooms that teach and combine two original mechanics: a physics-based slingshot launch and a pendulum grapple-swing.

This README is the entry point for developers working on the project. It covers the engine setup, project layout, how to run and write tests, and how to build for each platform.

## Prerequisites

- **Godot 4.3** (standard build, *not* the .NET/Mono build — the project is GDScript-only). The project declares `config/features=PackedStringArray("4.3", "GL Compatibility")`.
- A `godot` binary available on your `PATH` for the command-line workflows below. On Windows the executable is usually named something like `Godot_v4.3-stable_win64.exe`; either rename/symlink it to `godot` or substitute the full name in the commands.
- **Export templates** for 4.3 installed in the editor (Editor → Manage Export Templates) before building any platform.
- Platform SDKs for the platforms you intend to export:
  - **Android**: a JDK plus the Android SDK, configured under Editor → Editor Settings → Export → Android.
  - **iOS**: macOS with Xcode and a valid signing identity (iOS packages can only be finalized on macOS).
  - **Windows**: no extra SDK required; optionally `rcedit` for icon/metadata embedding.

## Getting started

1. Clone the repo and open the folder in Godot (open `project.godot`). The first launch imports assets into `.godot/` (git-ignored).
2. Press **F5** / Play to run the main scene (`res://scenes/main.tscn`).
3. The GUT test panel is enabled as an editor plugin; open it from the bottom dock to run tests inside the editor.

To run the game headlessly from the command line:

```sh
godot --path . res://scenes/main.tscn
```

## Project layout

```
project.godot          # Engine config: autoloads, display, collision layers, rendering
export_presets.cfg     # Windows / Android / iOS export presets
.gutconfig.json        # GUT test-runner configuration (discovery dirs, prefixes)
addons/gut/            # Vendored GUT (Godot Unit Test) v9.6.0 — the test runner
autoloads/             # Always-loaded singletons (see below)
scenes/                # .tscn composition only — no business logic lives here
scripts/               # All GDScript logic, grouped by system
  core/                #   types, game root
  player/              #   Player CharacterBody2D + custom physics
  systems/             #   launch, grapple, interaction, camera, render, dialogue
  rooms/               #   room controllers, checkpoint, collectible, hazard, npc
  ui/                  #   menus and HUD models
assets/                # sprites, audio (.ogg), dialogue data (JSON), fonts, icon
test/                  # Test suite (see Testing section)
builds/                # Export output (git-ignored, created on export)
```

### Autoload singletons

Registered in `project.godot` under `[autoload]`; available globally by name:

- **InputSystem** — detects the active input device per platform and republishes all physical input as platform-agnostic `Game_Action` signals/queries. Every gameplay system consumes only `Game_Action`s, never raw touch/gamepad/keyboard events.
- **AudioManager** — owns the bus graph (Master → Music, SFX), music playback/cross-fade/stems, and one-shot SFX.
- **SettingsSystem** — owns persisted settings (`user://settings.cfg`) and applies them to buses, window, palette, and haptics.
- **GameState** — owns the respawn checkpoint and the per-session collectible-collected set; survives room reloads and respawns.
- **SceneManager** — owns room loading, fade-to-black transitions, and menu flow.

### Key project conventions

- **GDScript only**, zero C#.
- Scenes (`.tscn`) are composition only; logic goes in `scripts/`.
- Systems communicate via **signals** rather than direct cross-system calls.
- Resources are loaded via `res://` paths only; no absolute filesystem paths.
- Every script starts with a purpose docstring; tunables are `@export` vars.
- Fixed internal resolution **320x180**, nearest-neighbor filtering, ≤32 colors per room.
- Named collision layers: `Player`, `Ground_Walls`, `Grappleable`, `Interactable`, `Hazard`, `Collectible`; collision detection uses node groups.

These conventions are enforced by a static lint pass — see `test/unit/test_conventions.gd`, which runs as part of the normal test suite.

## Testing

The project uses [**GUT**](https://gut.readthedocs.io) (Godot Unit Test, vendored at `addons/gut/`, v9.6.0) for unit, integration, and property-based tests, plus a small QuickCheck-style property harness (`test/property_test.gd` + `test/gen.gd`).

### Test layout

- `test/unit/` — fast unit tests for pure functions and small components.
- `test/integration/` — scene-tree / cross-system tests.
- `test/property_test.gd` — the `PropertyTest` base class with the `for_all` runner.
- `test/gen.gd` — the `Gen` value generators for property tests.

Tests are discovered from the dirs listed in `.gutconfig.json` (`test/unit`, `test/integration`, `scripts`, `autoloads`, searched recursively). Any file named `test_*.gd` is collected, so unit and property tests may also live next to the code they validate.

### Running the tests

From the project root, with a Godot 4 binary on `PATH`:

```sh
# Headless run of the whole suite using .gutconfig.json
godot --headless -s addons/gut/gut_cmdln.gd -gconfig=.gutconfig.json

# Run a single directory
godot --headless -s addons/gut/gut_cmdln.gd -gdir=res://test/unit -ginclude_subdirs

# Run a single test script
godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_launch_system.gd

# Run a single test method (by name)
godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_launch_system.gd -gunit_test_name=test_launch_impulse
```

`.gutconfig.json` sets `should_exit` / `should_exit_on_success`, so the process exits with a status code suitable for CI. JUnit-style XML output (e.g. `gut_p35.xml`) can be produced for CI reporting by adding `-gjunit_xml_file=results.xml`.

In the editor, open the **GUT** bottom panel and run from there for an interactive view.

### Writing a property-based test

Property tests extend `PropertyTest` and call `for_all(generators, predicate)`. The predicate returns a `bool` and is exercised across at least 100 generated cases (the floor is enforced by `PropertyTest.MIN_CASES`). Tag each property test with the correctness property it validates so it stays traceable to the spec:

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

`Gen` provides composable generators: `int_range`, `float_range`, `boolean`, `one_of`, `vector2`, `vector2_range`, `array_of`, `ascii_string`, `constant`, and `map`. Each is a `func(rng: RandomNumberGenerator) -> Variant`.

Runs are reproducible — pass a fixed seed (and an optional case count, still clamped up to the 100-case minimum) to replay a failure:

```gdscript
for_all([Gen.int_range(0, 100)], my_predicate, {"seed": 42, "cases": 500})
```

On the first failing case, the harness fails the GUT test and reports the seed plus the counterexample so the failure is deterministic to debug.

### Writing a regular unit test

Plain GUT tests extend `GutTest` and use standard assertions (`assert_eq`, `assert_true`, etc.). Name the file `test_*.gd` and the methods `test_*` so GUT discovers them.

## Building for each platform

Export presets are defined in `export_presets.cfg`. Output goes to `builds/` (git-ignored). Make sure the matching export templates are installed first.

Command-line exports from the project root:

```sh
# Windows desktop (executable + embedded PCK) -> builds/windows/cid.exe
godot --headless --export-release "Windows Desktop" builds/windows/cid.exe

# Android (.apk) -> builds/android/cid.apk
godot --headless --export-release "Android" builds/android/cid.apk

# iOS (.ipa) -> builds/ios/cid.ipa   (run on macOS with Xcode)
godot --headless --export-release "iOS" builds/ios/cid.ipa
```

Use `--export-debug` instead of `--export-release` to produce a debug build (e.g. for on-device debugging). The preset names (`"Windows Desktop"`, `"Android"`, `"iOS"`) must match `export_presets.cfg` exactly.

Platform notes:

- **Windows** — preset `Windows Desktop`, x86_64, PCK embedded in the executable; a console wrapper is included for debug output. Suitable for desktop distribution, including Steam.
- **Android** — preset `Android`, bundle id `com.superindie.cid`, builds armeabi-v7a + arm64-v8a, locked to landscape/immersive. Signing keys are configured in the editor's Android export settings.
- **iOS** — preset `iOS`, bundle id `com.superindie.cid`, minimum iOS 12.0, landscape-left/right only. Final packaging and signing require macOS + Xcode.

You can also export interactively from the editor via **Project → Export**, selecting a preset and clicking **Export Project**.

## Recommended workflow

1. Make changes under `scripts/` (logic) and `scenes/` (composition).
2. Run the relevant unit/property tests headlessly, or via the GUT panel.
3. Run the full suite (including `test_conventions.gd`) before committing to catch convention regressions.
4. Export a platform build only after the suite is green.

## License

See [LICENSE](LICENSE).
