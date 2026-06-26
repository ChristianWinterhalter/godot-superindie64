# Implementation Plan: Cid Mobile Platformer

## Overview

This plan implements the Cid vertical slice in Godot 4 / GDScript only, following the design's autoload-plus-scene architecture and input-abstraction layer. Work proceeds bottom-up: project scaffolding and conventions first, then the InputSystem abstraction every gameplay system depends on, then pure-function-backed systems (render, camera, player physics, launch, grapple, interaction, audio, dialogue, game state, settings), then scene/menu flow and room content, and finally export presets and validation wiring.

Pure, testable functions (power math, deadzone, tap/hold, viewport layout, screenshake, selection algorithms, physics step, fade curves, dialogue parse/validate, respawn/collectible state, settings mapping) are implemented as static functions decoupled from nodes so the 39 correctness properties can be exercised without a running scene tree. Each correctness property becomes exactly one property-based test (GUT + a QuickCheck-style GDScript addon, minimum 100 generated cases per property), placed close to the implementation it validates and tagged `# Feature: cid-mobile-platformer, Property {number}: {property_text}`.

## Tasks

- [x] 1. Establish project scaffolding and conventions
  - [x] 1.1 Create Godot 4 project structure and autoload registration
    - Create `project.godot` plus the `scenes/`, `scripts/`, `assets/`, and `autoloads/` directories at the project root
    - Register `InputSystem`, `AudioManager`, `SettingsSystem`, `GameState`, and `SceneManager` as autoload singletons (stub scripts, each beginning with a purpose docstring)
    - Define the named collision layers `Player`, `Ground_Walls`, `Grappleable`, `Interactable`, `Hazard`, `Collectible` in project settings
    - Set Internal_Resolution to 320x180, nearest-neighbor default texture filter, and configure landscape orientation lock (mobile) plus 1280x720 default / 640x360 minimum resizable window (desktop)
    - _Requirements: 1.4, 1.5, 1.6, 3.1, 3.3, 3.4, 9.6, 10.1, 19.1, 19.2, 19.9_

  - [x] 1.2 Implement shared enums and the safe resource loader
    - Create `scripts/core/types.gd` defining `Device { TOUCH, GAMEPAD, KEYBOARD_MOUSE }` and `PressKind { TAP, HOLD }`
    - Implement `safe_load(path)` helper that loads via `res://` paths, logs an error naming the failed path on failure, and returns null so callers degrade gracefully
    - _Requirements: 19.8, 19.11_

  - [x] 1.3 Set up the GUT test suite and property-based testing harness
    - Add GUT (Godot Unit Test) and a QuickCheck-style GDScript property-testing addon (do not build a PBT framework from scratch)
    - Configure a property-test helper that runs a minimum of 100 generated cases per property
    - _Requirements: 20.1, 20.2_

- [x] 2. Implement the InputSystem abstraction layer
  - [x] 2.1 Implement device detection, hotplug, and Game_Action signal surface
    - Create `autoloads/input_system.gd` exposing the `Game_Action` signals and queries (`get_aim_vector`, `is_charge_engaged`, `get_charge_hold_seconds`, `get_active_device`) from the design interface
    - On mobile, force device to TOUCH and ignore non-touch input; on desktop, select GAMEPAD within 1s of connect and KEYBOARD_MOUSE when no gamepad is present
    - Emit `gamepad_disconnected` / `gamepad_reconnected` for hotplug handling
    - Provide a complete binding for every Game_Action on touch, gamepad, and keyboard-mouse so none is left unbound
    - _Requirements: 1.7, 1.8, 1.9, 1.10, 2.1, 2.2, 2.3, 2.4, 2.7, 2.8, 2.9, 2.10, 2.12, 20.5, 20.6_

  - [x] 2.2 Implement deadzone, tap/hold classification, and touch-zone routing as pure functions
    - Implement `apply_deadzone(deflection, deadzone)` returning the zero vector below the `@export` Stick_Deadzone (0.20) and the deflection unchanged otherwise
    - Implement `classify_press(duration_ms)` returning TAP when `< 200` and HOLD when `>= 200`, emitting Grapple on tap and Interact on hold
    - Implement Left/Right touch-zone partition (each 50% of screen width, full height) and route Aim/Charge from left, Grapple/Interact/Advance/Confirm from right
    - _Requirements: 2.2, 2.5, 2.6, 2.11, 20.3, 20.4_

  - [x] 2.3 Write property test for input binding completeness
    - **Property 1: Input binding completeness**
    - **Validates: Requirements 2.1, 2.12, 20.5, 20.6**

  - [x] 2.4 Write property test for tap/hold classification boundary
    - **Property 2: Tap/Hold classification boundary**
    - **Validates: Requirements 2.5, 2.6**

  - [x] 2.5 Write property test for stick deadzone
    - **Property 3: Stick deadzone**
    - **Validates: Requirements 2.11**

  - [x] 2.6 Write property test for touch-zone partition
    - **Property 5: Touch-zone partition**
    - **Validates: Requirements 20.3, 20.4**

  - [x] 2.7 Write example tests for per-device mappings and device selection
    - Test per-device action mappings (Req 2.2–2.4), device selection (Req 2.7, 2.8), and the disconnect/reconnect suspend-resume cycle (Req 2.9, 2.10)
    - _Requirements: 2.2, 2.3, 2.4, 2.7, 2.8, 2.9, 2.10_

- [x] 3. Implement the RenderSystem
  - [x] 3.1 Implement viewport layout and pixel-art filtering
    - Create `scripts/systems/render_system.gd` with `compute_viewport_layout(internal, output)` returning equal H/V scale, a content rect preserving the internal aspect ratio fitting within output, and exact letterbox/pillarbox bars (no bars on matching aspect)
    - Hold Internal_Resolution constant for the session, apply nearest-neighbor filtering only, and recompute layout on desktop window resize
    - _Requirements: 3.1, 3.2, 3.3, 3.4, 3.5, 3.6, 3.7_

  - [x] 3.2 Write property test for viewport layout integrity
    - **Property 4: Viewport layout integrity**
    - **Validates: Requirements 3.2, 3.5, 3.6, 3.7**

- [x] 4. Implement the CameraSystem
  - [x] 4.1 Implement smooth follow and screenshake
    - Create `scripts/systems/camera_system.gd` following the Player with smoothing (lag ≤ 32px while moving, converge to within 1px in ≤0.5s while stationary)
    - Implement `screenshake_offset(elapsed, duration, magnitude, seed)` bounded by magnitude, returning to zero within one frame on completion, replacing an active shake on a new request
    - Implement `clamp_shake_params(duration, magnitude)` clamping to duration [0.05, 2.0]s and magnitude [1, 32]px via `@export` bounds
    - _Requirements: 4.1, 4.2, 4.3, 4.4, 4.5, 4.6_

  - [x] 4.2 Write property test for camera follow lag bound
    - **Property 6: Camera follow lag bound**
    - **Validates: Requirements 4.1**

  - [x] 4.3 Write property test for camera convergence when stationary
    - **Property 7: Camera convergence when stationary**
    - **Validates: Requirements 4.2**

  - [x] 4.4 Write property test for screenshake bounds and settling
    - **Property 8: Screenshake bounds and settling**
    - **Validates: Requirements 4.3, 4.6**

  - [x] 4.5 Write property test for screenshake parameter clamping
    - **Property 9: Screenshake parameter clamping**
    - **Validates: Requirements 4.4**

- [x] 5. Implement Player physics
  - [x] 5.1 Implement the CharacterBody2D custom physics step
    - Create `scripts/player/player.gd` as a `CharacterBody2D` with `@export` tunables `gravity` (800–3000), `terminal_velocity` (200–1200), `horizontal_drag` (100–4000)
    - Outside Charge_State: apply gravity per frame, clamp downward speed to terminal velocity, decay horizontal speed toward zero by drag without sign flip
    - In Charge_State: hold velocity at zero
    - Assign Player to the `Player` collision layer and detect collisions using node groups
    - _Requirements: 9.1, 9.2, 9.3, 9.4, 9.5, 9.6, 19.7_

  - [x] 5.2 Write property test for gravity accumulation and terminal-velocity clamp
    - **Property 22: Gravity accumulation and terminal-velocity clamp**
    - **Validates: Requirements 9.2, 9.3**

  - [x] 5.3 Write property test for horizontal drag decay
    - **Property 23: Horizontal drag decays to zero without sign flip**
    - **Validates: Requirements 9.4**

  - [x] 5.4 Write property test for Charge_State velocity freeze
    - **Property 24: Charge_State freezes velocity**
    - **Validates: Requirements 9.5**

- [x] 6. Checkpoint - Ensure all tests pass
  - Ensure all tests pass, ask the user if questions arise.

- [x] 7. Implement the LaunchSystem
  - [x] 7.1 Implement pure launch-power and impulse computation
    - Create `scripts/systems/launch_system.gd` with `compute_drag_power`, `compute_stick_power`, `apply_charge_over_time`, `power_color`, and `launch_impulse` as pure static functions
    - Constrain all power outputs to [0.0, 1.0]; clamp drag distance at the `@export` max launch radius (120px); normalize stick power to 0.0 at deadzone and 1.0 at full deflection; bound the charge-over-time factor to [1.0, max_factor]
    - `power_color` transitions continuously and monotonically from cool to warm; `launch_impulse` is opposite the aim vector and linear in power
    - _Requirements: 5.7, 5.8, 5.9, 5.10, 5.11, 5.14, 6.1, 6.2_

  - [x] 7.2 Implement charge state, aiming, trajectory preview, and launch execution
    - On Charge_Control engaged: enter Charge_State, freeze movement, show anchor within one frame (touch origin / mouse press / Player position by device), update trajectory arc each physics frame opposite the aim vector, suppress the arc below the minimum threshold
    - Ignore touch aiming that begins outside the Left_Touch_Zone (no Charge_State)
    - On release ≥ threshold: apply impulse within 100ms opposite aim scaled by power, exit Charge_State, restore physics within 100ms, fire a haptic pulse (≤50ms), play the launch whoosh; on release < threshold: exit with no impulse, Player at rest with zero residual velocity
    - Set minimum threshold to 8 screen px (touch/mouse) and the deadzone magnitude (gamepad); derive Aim_Vector from the active device
    - _Requirements: 5.1, 5.2, 5.3, 5.4, 5.5, 5.6, 5.12, 5.13, 6.1, 6.3, 6.4, 6.5, 6.6, 6.7, 6.8, 6.9_

  - [x] 7.3 Write property test for launch power normalization
    - **Property 10: Launch power is normalized**
    - **Validates: Requirements 5.8, 5.9, 5.10, 5.14**

  - [x] 7.4 Write property test for drag power monotonicity and radius clamp
    - **Property 11: Drag power monotonicity and radius clamp**
    - **Validates: Requirements 5.8, 5.11**

  - [x] 7.5 Write property test for stick power normalization endpoints
    - **Property 12: Stick power normalization endpoints**
    - **Validates: Requirements 5.9**

  - [x] 7.6 Write property test for charge-over-time factor bounds
    - **Property 13: Charge-over-time factor bounds**
    - **Validates: Requirements 5.10**

  - [x] 7.7 Write property test for trajectory preview visibility and orientation
    - **Property 14: Trajectory preview visibility and orientation**
    - **Validates: Requirements 5.3, 5.4, 5.13**

  - [x] 7.8 Write property test for launch zone gating
    - **Property 15: Launch zone gating (touch)**
    - **Validates: Requirements 5.12**

  - [x] 7.9 Write property test for launch impulse direction and linear magnitude
    - **Property 16: Launch impulse direction and linear magnitude**
    - **Validates: Requirements 6.1, 6.2**

  - [x] 7.10 Write property test for sub-threshold launch inertness
    - **Property 17: Sub-threshold launch is inert**
    - **Validates: Requirements 6.7**

  - [x] 7.11 Write example tests for aim source, anchor, charge transitions, and thresholds
    - Test aim source per device (Req 5.1), anchor placement (Req 5.2), charge-state transitions and physics restore (Req 5.5, 5.6, 6.3, 6.4), threshold constants (Req 6.8, 6.9), and the launch haptic pulse and whoosh SFX (Req 6.5, 6.6)
    - _Requirements: 5.1, 5.2, 5.5, 5.6, 6.3, 6.4, 6.5, 6.6, 6.8, 6.9_

- [x] 8. Implement the GrappleSystem
  - [x] 8.1 Implement grapple-point selection, attachment, pendulum constraint, and reticle
    - Create `scripts/systems/grapple_system.gd` with `select_grapple_point` (nearest valid within `@export` max range 120px, ties by smallest y, -1 if none) and `pendulum_radius` as pure functions
    - Attach a rope on Grapple with no rope attached; constrain the Player to a pendulum arc of the attachment-instant radius; release within 1 physics frame on a second Grapple action or when the attached point becomes invalid
    - Highlight the nearest valid point's reticle when in range, none otherwise; play hook-fire then attach-clunk in sequence on attach
    - _Requirements: 7.1, 7.2, 7.3, 7.4, 7.5, 7.6, 7.7, 7.8_

  - [x] 8.2 Write property test for grapple point selection
    - **Property 18: Grapple point selection**
    - **Validates: Requirements 7.1, 7.4, 7.6, 7.7**

  - [x] 8.3 Write property test for pendulum radius
    - **Property 19: Pendulum radius equals attachment distance**
    - **Validates: Requirements 7.2**

  - [x] 8.4 Write example tests for grapple release and point invalidation
    - Test rope release on second Grapple and on attached-point invalidation transitions, and the hook-fire/attach-clunk SFX ordering
    - _Requirements: 7.3, 7.5, 7.8_

- [x] 9. Implement the InteractionSystem
  - [x] 9.1 Implement interactable selection and per-type interactions
    - Create `scripts/systems/interaction_system.gd` with `select_interactable` (nearest valid in range, exactly one on ties, -1 if none) as a pure function
    - Trigger exactly one interaction per Interact action; lever toggles open/closed; chest opens and collects contents; door unlocks if its condition holds else stays locked with feedback; NPC starts dialogue
    - Highlight exactly the single nearest valid interactable, none otherwise
    - _Requirements: 8.1, 8.2, 8.3, 8.4, 8.5, 8.6, 8.7, 8.8, 8.9_

  - [x] 9.2 Write property test for interactable selection
    - **Property 20: Interactable selection**
    - **Validates: Requirements 8.1, 8.6, 8.7, 8.9**

  - [x] 9.3 Write property test for lever toggle involution
    - **Property 21: Lever toggle involution**
    - **Validates: Requirements 8.2**

  - [x] 9.4 Write example tests for chest, door, and NPC interactions
    - Test chest open/collect (Req 8.3), door unlock and locked-feedback paths (Req 8.4, 8.8), and NPC dialogue start (Req 8.5)
    - _Requirements: 8.3, 8.4, 8.5, 8.8_

- [x] 10. Checkpoint - Ensure all tests pass
  - Ensure all tests pass, ask the user if questions arise.

- [x] 11. Implement the AudioManager
  - [x] 11.1 Implement the bus graph, music playback, cross-fade, stems, and SFX
    - Build the Master → Music, SFX bus graph in `autoloads/audio_manager.gd`
    - On room entry play the room's single `.ogg` track within 200ms, or stop music when the room has none; cross-fade between distinct tracks over [0.5, 5.0]s ending old at 0 and new at full; treat a request for the already-playing track as a no-op continuation
    - Implement per-stem fades over [0.5, 5.0]s without affecting other stems; play exactly one SFX on the SFX bus per gameplay event
    - _Requirements: 10.1, 10.2, 10.3, 10.4, 10.5, 10.6, 10.7, 10.8_

  - [x] 11.2 Write property test for music cross-fade endpoints and bounds
    - **Property 25: Music cross-fade endpoints and bounds**
    - **Validates: Requirements 10.4**

  - [x] 11.3 Write property test for stem fade isolation
    - **Property 26: Stem fade isolation**
    - **Validates: Requirements 10.5**

  - [x] 11.4 Write mock-based tests for SFX one-shots and music transitions
    - Test SFX one-shot counts (Req 10.6), room-entry/stop-on-no-track (Req 10.3, 10.7), and already-playing no-op (Req 10.8)
    - _Requirements: 10.3, 10.6, 10.7, 10.8_

- [x] 12. Implement the DialogueSystem and dialogue data
  - [x] 12.1 Implement the dialogue schema, loader, and validation
    - Create `scripts/systems/dialogue_loader.gd` loading content exclusively from external JSON/Resource files (no hardcoded strings), with the schema documented as an inline comment listing every field (name, type, required) plus a complete example entry
    - Implement `DialogueEntry`/`DialogueChoice` models and pure parse/validate/serialize functions enforcing field bounds (speaker 1–64, portrait 1–64, text 1–1000, 0–10 choices)
    - Isolate parse failures per file (report failing file + location, load zero entries from it); reject invalid entries with a field-and-entry-specific validation error
    - _Requirements: 12.1, 12.2, 12.3, 12.5, 12.6, 19.10_

  - [x] 12.2 Implement dialogue presentation, advancement, choices, and portrait fallback
    - Create `scripts/systems/dialogue_system.gd` rendering a bottom dialogue box over gameplay with typewriter reveal at a constant [15, 60] cps rate, a boop SFX per character, the speaker name, and the portrait by ID (placeholder fallback when the ID is unknown)
    - Advance behavior: reveal-all while typing, advance to next entry when fully revealed, close when none; present choices as selectable options and branch on Confirm to the chosen entry's target
    - Pause flag suspends gameplay while shown; cleared pause flag allows gameplay to continue
    - _Requirements: 11.1, 11.2, 11.3, 11.4, 11.5, 11.6, 11.7, 11.8, 11.9, 11.10, 11.11, 11.12, 11.13_

  - [x] 12.3 Write property test for dialogue choice branching
    - **Property 27: Dialogue choice branching**
    - **Validates: Requirements 11.8, 11.11**

  - [x] 12.4 Write property test for portrait fallback
    - **Property 28: Portrait fallback**
    - **Validates: Requirements 11.13**

  - [x] 12.5 Write property test for dialogue validation by field bounds
    - **Property 29: Dialogue validation by field bounds**
    - **Validates: Requirements 12.3, 12.6**

  - [x] 12.6 Write property test for dialogue round-trip
    - **Property 30: Dialogue round-trip**
    - **Validates: Requirements 12.4**

  - [x] 12.7 Write property test for dialogue parse-failure isolation
    - **Property 31: Dialogue parse-failure isolation**
    - **Validates: Requirements 12.5**

  - [x] 12.8 Write example tests for dialogue presentation and advance flow
    - Test box rendering, typewriter, boop, portrait/name display, reveal-all, advance, close, and pause-flag gameplay suspend/allow
    - _Requirements: 11.1, 11.2, 11.3, 11.4, 11.5, 11.6, 11.7, 11.9, 11.10, 11.12_

- [x] 13. Checkpoint - Ensure all tests pass
  - Ensure all tests pass, ask the user if questions arise.

- [x] 14. Implement the GameState autoload (respawn, checkpoints, collectibles)
  - [x] 14.1 Implement death/respawn, checkpoints, and collectible state
    - Create `autoloads/game_state.gd` owning the respawn checkpoint location and the per-session collectible-collected set
    - On hazard contact: trigger death within 100ms, play death SFX, suspend input/movement, respawn at the most recent checkpoint (or room entry when none) within 500ms, zero velocity and restore control on respawn, ignore additional hazard contact while a death is processing
    - Implement collectible overlap: mark uncollected on first overlap, play jingle, remove from display, idempotent on already-collected overlaps; persist collected state across death/respawn and room re-entry for the session
    - _Requirements: 15.1, 15.2, 15.3, 15.4, 15.5, 15.6, 15.7, 15.8, 16.1, 16.2, 16.3, 16.4, 16.5_

  - [x] 14.2 Write property test for respawn location resolution
    - **Property 32: Respawn location is last checkpoint**
    - **Validates: Requirements 15.3, 15.4, 15.5**

  - [x] 14.3 Write property test for respawn velocity reset
    - **Property 33: Respawn resets velocity**
    - **Validates: Requirements 15.7**

  - [x] 14.4 Write property test for single death per processing window
    - **Property 34: Single death per processing window**
    - **Validates: Requirements 15.8**

  - [x] 14.5 Write property test for collectible idempotence
    - **Property 35: Collectible idempotence**
    - **Validates: Requirements 16.1, 16.3, 16.4**

  - [x] 14.6 Write property test for collectible persistence across session events
    - **Property 36: Collectible persistence across session events**
    - **Validates: Requirements 16.5**

  - [x] 14.7 Write integration tests for hazard-death-respawn timing
    - Test hazard contact → death → respawn timing and input/movement suspension
    - _Requirements: 15.1, 15.3, 15.6_

- [x] 15. Implement the SettingsSystem
  - [x] 15.1 Implement settings model, application, and persistence
    - Create `autoloads/settings_system.gd` with the `Settings` model (music_volume, sfx_volume, haptics_enabled, colorblind, display_mode) persisted to `user://settings.cfg`
    - Map volume 0–100% to bus volume via `linear_to_db`, muting at 0%; gate haptics on/off; apply colorblind palette to all rooms; apply windowed/fullscreen on desktop
    - Restore each persisted value on launch, apply defaults for missing values, and on persistence failure retain the session value and report a descriptive error
    - _Requirements: 18.1, 18.2, 18.3, 18.4, 18.5, 18.6, 18.7, 18.8, 18.9, 18.10_

  - [x] 15.2 Write property test for volume control mapping
    - **Property 37: Volume control mapping**
    - **Validates: Requirements 18.1, 18.2**

  - [x] 15.3 Write property test for haptics gating
    - **Property 38: Haptics gating**
    - **Validates: Requirements 18.3, 18.4**

  - [x] 15.4 Write property test for settings persistence round-trip
    - **Property 39: Settings persistence round-trip**
    - **Validates: Requirements 18.7, 18.8, 18.9**

  - [x] 15.5 Write mock-based and example tests for colorblind, display mode, and persistence failure
    - Test colorblind/display application (Req 18.5, 18.6) and persistence-failure reporting (Req 18.10)
    - _Requirements: 18.5, 18.6, 18.10_

- [x] 16. Implement the SceneManager (transitions and menu flow)
  - [x] 16.1 Implement room loading and fade-to-black transitions
    - Create `autoloads/scene_manager.gd` owning room loading and transitions: fade to black over [0.2, 0.5]s, load destination and position the Player at the entry location, fade back in over [0.2, 0.5]s, suspend gameplay input until faded back in
    - _Requirements: 14.5, 14.6, 14.7, 14.8_

  - [x] 16.2 Implement main menu and pause menu flow
    - Build the Main_Menu scene (logo, platform-specific start prompt, settings entry); Confirm on start fades into the first room, Confirm on settings opens settings and returns on close, Confirm on neither does nothing
    - Build the Pause_Menu overlay: suspend gameplay and halt physics, ignore non-menu actions, offer resume/restart/settings/quit; resume restores preserved state, restart reloads the room at entry, quit returns to the main menu
    - Wire the gamepad-disconnected suspend/prompt/resume flow driven by InputSystem signals
    - _Requirements: 2.9, 2.10, 13.1, 13.2, 13.3, 13.4, 13.5, 13.6, 13.7, 13.8, 17.1, 17.2, 17.3, 17.4, 17.5, 17.6_

  - [x] 16.3 Write example tests for menu flows and room-transition sequencing
    - Test main menu and pause menu flows (Req 13, 17) and room-transition sequencing (Req 14.5–14.8)
    - _Requirements: 13.4, 13.6, 13.7, 14.5, 14.6, 14.7, 14.8, 17.3, 17.4, 17.6_

- [x] 17. Build the three vertical-slice rooms and wire systems together
  - [x] 17.1 Build the launch tutorial room and integrate the player and gameplay systems
    - Create the first Room (.tscn composition only) teaching the Launch_System, with the Player, CameraSystem, LaunchSystem, RenderSystem, hazards, and a checkpoint, wired to autoloads via signals
    - _Requirements: 14.1, 14.2, 19.5, 19.6_

  - [x] 17.2 Build the grapple + NPC room
    - Create the second Room introducing the Grapple_System and an NPC dialogue, with Grapple_Points, the GrappleSystem, the InteractionSystem, and the DialogueSystem loading external dialogue data
    - _Requirements: 14.1, 14.3_

  - [x] 17.3 Build the combined + collectible room
    - Create the third Room combining Launch_System and Grapple_System and containing a Collectible, wired to GameState collectible/checkpoint handling
    - _Requirements: 14.1, 14.4_

  - [x] 17.4 Write integration smoke test for room-to-room traversal
    - Verify the three rooms connect and transition end-to-end via automated scene-tree tests (no manual play-through)
    - _Requirements: 14.1_

- [x] 18. Create export presets and validation checks
  - [x] 18.1 Configure iOS, Android, and Windows export presets
    - Add complete export presets producing an installable iOS package, an installable Android package, and a runnable Windows desktop build suitable for Steam distribution
    - _Requirements: 1.1, 1.2, 1.3, 20.7_

  - [x] 18.2 Add static convention and validation-checkpoint checks
    - Add static/lint checks for GDScript-only/zero-C#, top docstrings, `@export` tunables, scene-composition-only, signals-over-direct-calls, node-group collision detection, `res://`-only resource loading, project structure, schema doc, palette ≤32 colors per room, and zero editor errors/warnings/absolute paths
    - _Requirements: 3.8, 19.1, 19.2, 19.3, 19.4, 19.5, 19.6, 19.7, 19.8, 19.9, 19.10, 20.1, 20.2, 20.8_

- [x] 19. Final checkpoint - Ensure all tests pass
  - Ensure all tests pass, ask the user if questions arise.

## Notes

- Tasks marked with `*` are optional and can be skipped for a faster MVP; they cover unit, property, and integration tests.
- This project has a Correctness Properties section, so each of Properties 1–39 is implemented as exactly one property-based test (minimum 100 generated cases), placed close to the code it validates.
- Each task references specific requirement sub-clauses for traceability; checkpoints provide incremental validation.
- Pure functions (power math, deadzone, layout, selection, physics step, parse/validate, settings mapping) are decoupled from nodes so property tests run without a scene tree.

## Task Dependency Graph

```json
{
  "waves": [
    { "id": 0, "tasks": ["1.1"] },
    { "id": 1, "tasks": ["1.2", "1.3"] },
    { "id": 2, "tasks": ["2.1", "3.1", "4.1", "5.1", "11.1", "12.1", "15.1"] },
    { "id": 3, "tasks": ["2.2", "3.2", "4.2", "4.3", "4.4", "4.5", "5.2", "5.3", "5.4", "7.1", "8.1", "9.1", "11.2", "11.3", "11.4", "12.2", "14.1", "15.2", "15.3", "15.4", "15.5"] },
    { "id": 4, "tasks": ["2.3", "2.4", "2.5", "2.6", "2.7", "7.2", "8.2", "8.3", "8.4", "9.2", "9.3", "9.4", "12.3", "12.4", "12.5", "12.6", "12.7", "12.8", "14.2", "14.3", "14.4", "14.5", "14.6", "14.7"] },
    { "id": 5, "tasks": ["7.3", "7.4", "7.5", "7.6", "7.7", "7.8", "7.9", "7.10", "7.11", "16.1"] },
    { "id": 6, "tasks": ["16.2"] },
    { "id": 7, "tasks": ["16.3", "17.1", "17.2", "17.3"] },
    { "id": 8, "tasks": ["17.4", "18.1", "18.2"] }
  ]
}
```
