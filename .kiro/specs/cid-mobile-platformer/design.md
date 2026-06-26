# Design Document

## Overview

Cid is a cross-platform 2D pixel-art platformer built in Godot 4 with GDScript only. It targets iOS, Android, and Windows from a single project. The vertical slice is three connected rooms that teach and combine two original mechanics: a physics-based slingshot launch and a pendulum grapple-swing.

The architecture is organized around a small set of **autoload singletons** (global, always-loaded subsystems) plus **per-scene node trees** for rooms and the player. The central design decision is an **input abstraction layer**: a single `InputSystem` autoload detects the active input device per platform and republishes all physical input as a fixed set of platform-agnostic `Game_Action` signals/queries. Every other system (launch, grapple, interaction, dialogue, menus) consumes only `Game_Action`s and never touches raw touch/gamepad/keyboard events. This keeps the gameplay code identical across mobile and desktop and satisfies the multi-platform requirements without per-system branching.

Key design themes:

- **Determinism where it matters.** Power computation, deadzone handling, grapple selection, interaction selection, dialogue parsing, and settings persistence are implemented as pure, testable functions separated from node side effects. These are the property-test surfaces.
- **Resolution independence.** A fixed internal resolution (default 320x180) is rendered once and integer/letterbox-upscaled to whatever the output display is, on both mobile screens and resizable desktop windows.
- **Signal-driven decoupling.** Cross-system events (launch fired, collectible collected, room entered, death) are broadcast via signals, per project conventions, so audio/haptics/camera react without direct coupling.
- **Data-driven content.** Dialogue lives in external JSON/Resource files validated against a documented schema; no dialogue is hardcoded.

This design addresses Requirements 1–20. Sections below map each system to the requirements it satisfies, with correctness properties derived from the testable acceptance criteria.

## Architecture

### Runtime layering

```mermaid
graph TD
    subgraph Autoloads["Autoload Singletons (always loaded)"]
        IS[InputSystem]
        AM[AudioManager]
        SS[SettingsSystem]
        GS[GameState]
        SM[SceneManager]
    end

    subgraph Scenes["Active Scene Tree"]
        Room[Room]
        Player[Player CharacterBody2D]
        Cam[CameraSystem]
        Launch[LaunchSystem]
        Grap[GrappleSystem]
        Inter[InteractionSystem]
        Dlg[DialogueSystem]
        UI[HUD / Menus]
    end

    IS -- Game_Action signals --> Launch
    IS -- Game_Action signals --> Grap
    IS -- Game_Action signals --> Inter
    IS -- Game_Action signals --> Dlg
    IS -- Game_Action signals --> UI
    Launch -- impulse --> Player
    Grap -- constraint --> Player
    Player -- position --> Cam
    Launch -- sfx/haptics events --> AM
    Grap -- sfx events --> AM
    SS -- bus volumes --> AM
    SM -- load/transition --> Room
    GS -- checkpoint/collectible state --> Room
```

### Platform input resolution

```mermaid
graph LR
    subgraph Mobile
        T[Touch zones]
    end
    subgraph Desktop
        GP[XInput Gamepad]
        KM[Keyboard + Mouse]
    end
    T --> IS[InputSystem maps to Game_Actions]
    GP --> IS
    KM --> IS
    IS --> Actions["Aim, Charge, Launch_Release, Grapple, Interact, Advance_Dialogue, Pause, Confirm"]
```

### Autoloads and ownership

- **InputSystem** (Req 1, 2, 20): Detects platform and `Active_Input_Device`, owns device-hotplug handling, deadzone math, and tap/hold classification. Exposes `Game_Action` signals and polled state (`aim_vector`, `charge_engaged`, `charge_hold_seconds`).
- **AudioManager** (Req 10): Owns bus graph (Master → Music, SFX), music playback/cross-fade/stems, and SFX one-shots. Listens to gameplay signals.
- **SettingsSystem** (Req 18): Owns persisted settings, applies them to buses/window/palette/haptics, restores on launch.
- **GameState** (Req 15, 16): Owns respawn checkpoint location and per-session collectible-collected set; survives room reloads and respawns.
- **SceneManager** (Req 13, 14, 17): Owns room loading, fade-to-black room transitions, and menu flow (main menu ↔ settings ↔ gameplay ↔ pause).

Scene-local systems (LaunchSystem, GrappleSystem, InteractionSystem, CameraSystem, DialogueSystem, RenderSystem) live in the gameplay scene and reference autoloads through signals.

### Project structure (Req 19.9)

```
project.godot
scenes/      # .tscn composition only, no business logic
scripts/     # all GDScript logic, grouped by system
assets/      # sprites, audio (.ogg), dialogue data, fonts
autoloads/   # InputSystem, AudioManager, SettingsSystem, GameState, SceneManager
```

## Components and Interfaces

### InputSystem (autoload)

Responsible for converting platform input into `Game_Action`s (Req 2.1, 2.12).

Interface (signals and queries):

```gdscript
signal action_charge_started()
signal action_charge_released(power: float, aim_vector: Vector2)
signal action_grapple()           # tap of Grapple_Interact_Control
signal action_interact()          # hold of Grapple_Interact_Control
signal action_advance_dialogue()
signal action_confirm()
signal action_pause()
signal input_device_changed(device: int)   # TOUCH, GAMEPAD, KEYBOARD_MOUSE
signal gamepad_disconnected()
signal gamepad_reconnected()

func get_aim_vector() -> Vector2          # platform-agnostic aim (Req 5.1)
func is_charge_engaged() -> bool
func get_charge_hold_seconds() -> float
func get_active_device() -> int
```

Behavior:

- **Device detection** (Req 1.7, 1.8, 2.7, 2.8): On mobile, device is always `TOUCH` and non-touch input is ignored. On desktop, a connected gamepad makes device `GAMEPAD` within 1 s of connect; with no gamepad it is `KEYBOARD_MOUSE`.
- **Hotplug** (Req 2.9, 2.10): Gamepad disconnect during gameplay emits `gamepad_disconnected`; SceneManager suspends and shows the prompt. Reconnect emits `gamepad_reconnected` and resumes.
- **Deadzone** (Req 2.11): `apply_deadzone(deflection: Vector2, deadzone: float) -> Vector2` returns zero vector when magnitude < deadzone; otherwise passes through. Default deadzone `@export` 0.20.
- **Tap/Hold classification** (Req 2.5, 2.6): `classify_press(duration_ms: float) -> int` returns `TAP` when `< 200`, `HOLD` when `>= 200`. Tap emits Grapple; Hold emits Interact.
- **Zone routing** (Req 2.2, 20.3, 20.4): On mobile, `Left_Touch_Zone` is the left 50% of screen width (full height); `Right_Touch_Zone` is the right 50%. Aim/Charge route from left, Grapple/Interact/Advance/Confirm from right.

### LaunchSystem

Owns aiming, charge state, trajectory preview, power computation, and launch impulse (Req 5, 6).

```gdscript
# Pure power computation, isolated for testing
func compute_drag_power(drag_distance_px: float, release_velocity: float,
        max_radius_px: float) -> float          # Req 5.8, 5.11, 5.14 -> [0,1]
func compute_stick_power(deflection_magnitude: float, deadzone: float) -> float  # Req 5.9, 5.14
func apply_charge_over_time(base_power: float, hold_seconds: float,
        max_factor: float, hold_cap_seconds: float) -> float  # Req 5.10
func power_color(power: float) -> Color          # Req 5.7 cool->warm, monotonic
func launch_impulse(power: float, aim_vector: Vector2,
        max_impulse: float) -> Vector2           # Req 6.1, 6.2 opposite aim, linear scale
```

Behavior:

- On `Charge_Control` engaged: place Player in `Charge_State`, freeze movement, show anchor within one frame, update trajectory preview each physics frame opposite the aim vector (Req 5.2–5.6). Below minimum threshold, suppress the arc (Req 5.13).
- Touch input beginning outside `Left_Touch_Zone` is ignored and does not enter `Charge_State` (Req 5.12).
- On release: if power ≥ minimum threshold, apply impulse within 100 ms opposite aim, scaled linearly by power, exit `Charge_State`, restore physics, fire haptic pulse (≤50 ms) and launch whoosh (Req 6.1–6.6). Below threshold: exit `Charge_State`, no impulse, Player at rest with zero residual velocity (Req 6.7).
- Minimum threshold: drag distance 8 screen px for touch/mouse (Req 6.8); deadzone magnitude for gamepad (Req 6.9).
- All `@export` tunables: `max_launch_radius_px` (120), `max_impulse`, `charge_max_factor` (1–3), `charge_hold_cap_seconds` (0.3–2.0), `min_drag_px` (8) (Req 19.4).

### GrappleSystem

Owns grapple-point selection, rope attachment, pendulum constraint, release, and reticle (Req 7).

```gdscript
func select_grapple_point(player_pos: Vector2, points: Array[Vector2],
        max_range: float) -> int                 # Req 7.1 nearest, tie -> smallest y; -1 if none
func pendulum_radius(player_pos: Vector2, point: Vector2) -> float  # Req 7.2
```

Behavior: A `Grapple` action with no rope attached attaches to the nearest valid point within range; ties resolved by smallest y (Req 7.1). While attached, Player is constrained to a pendulum arc of the attachment-instant radius (Req 7.2). A `Grapple` action while attached releases within 1 physics frame (Req 7.3). No valid point in range → no attachment (Req 7.4). Attach plays hook-fire then attach-clunk in sequence (Req 7.5). Reticle highlights the nearest valid point when one is in range, otherwise none (Req 7.6, 7.7). If the attached point becomes invalid, release within 1 physics frame (Req 7.8). `@export` `max_grapple_range_px` (120).

### InteractionSystem

Owns nearest-interactable selection and per-type interaction (Req 8).

```gdscript
func select_interactable(player_pos: Vector2, interactables: Array,
        interaction_range: float) -> int   # Req 8.1 nearest valid in range; exactly one; -1 if none
```

Behavior: `Interact` action triggers exactly one interaction — the nearest valid interactable in range; ties resolve to exactly one (Req 8.1). Lever toggles open/closed (Req 8.2). Chest opens and collects contents (Req 8.3). Door unlocks if its condition holds, else stays locked with feedback (Req 8.4, 8.8). NPC starts dialogue (Req 8.5). Highlight is shown on exactly the single nearest valid interactable, none otherwise (Req 8.6, 8.9). Out of range → no interaction (Req 8.7).

### RenderSystem

Owns internal resolution, upscaling, and filtering (Req 3).

```gdscript
func compute_viewport_layout(internal: Vector2i, output: Vector2i) -> Dictionary
# returns { scale: int/float, content_rect: Rect2i, bars: Array[Rect2i] }
```

Behavior: Fixed `Internal_Resolution` (320x180 or 384x216), constant for the session (Req 3.1). Upscale with equal H/V factors (Req 3.2). Nearest-neighbor filtering, no linear filtering on pixel-art textures (Req 3.3, 3.4). Aspect mismatch → preserve aspect, add black letterbox/pillarbox bars; match → fill, no bars (Req 3.5, 3.6). On desktop window resize, recompute layout (Req 3.7). Palette discipline ≤32 colors per room (Req 3.8, enforced as an asset/CI check).

### CameraSystem

Owns smooth follow and screenshake (Req 4).

```gdscript
func screenshake_offset(elapsed: float, duration: float, magnitude: float,
        seed: int) -> Vector2                    # bounded by magnitude
func clamp_shake_params(duration: float, magnitude: float) -> Dictionary  # Req 4.4
```

Behavior: Follows player with smoothing; while moving, lag ≤ 32 px (Req 4.1); while stationary, converge to within 1 px in ≤0.5 s (Req 4.2). Screenshake offset bounded by requested magnitude for requested duration (Req 4.3); out-of-range duration/magnitude clamped to nearest bound (Req 4.4); a new shake replaces an active one (Req 4.5); on completion the offset returns to zero within one frame (Req 4.6). `@export` bounds: duration [0.05, 2.0], magnitude [1, 32], max lag 32, converge time 0.5.

### AudioManager (autoload)

Owns the bus graph and playback (Req 10). Master → Music, SFX buses (Req 10.2). On room entry, play the room's single `.ogg` music track within 200 ms, or stop music if the room has none (Req 10.3, 10.7). Cross-fade between distinct tracks over [0.5, 5.0] s, ending old at 0 and new at full (Req 10.4); requesting the already-playing track is a no-op continuation (Req 10.8). Per-stem fades over [0.5, 5.0] s without affecting other stems (Req 10.5). Each gameplay event plays exactly one SFX on the SFX bus (Req 10.6).

### DialogueSystem

Owns dialogue presentation and data loading (Req 11, 12). Renders a bottom dialogue box over gameplay (Req 11.1), typewriter reveal at a constant [15, 60] cps rate (Req 11.2) with a boop per character (Req 11.3), portrait by ID with placeholder fallback (Req 11.4, 11.13), and speaker name (Req 11.5). Advance behavior: reveal-all while typing, advance when fully revealed with a next entry, close when none (Req 11.6, 11.7, 11.12). Choices presented as selectable options; Confirm branches to the chosen entry (Req 11.8, 11.11). Pause flag suspends/allows gameplay (Req 11.9, 11.10). Content loads only from external JSON/Resource files, never hardcoded (Req 12.1, 12.2). Schema validation and round-trip described under Data Models.

### SceneManager (autoload)

Owns room transitions and menu flow (Req 13, 14, 17). Provides at least three connected rooms: launch tutorial, grapple+NPC, combined+collectible (Req 14.1–14.4). Room transition fades to black over [0.2, 0.5] s, loads destination and positions player at entry, fades back in over [0.2, 0.5] s, suspends gameplay input until faded back in (Req 14.5–14.8). Main menu shows logo, platform-specific start prompt, settings entry; Confirm on start fades into first room, Confirm on settings opens settings and returns to menu on close; Confirm on neither does nothing (Req 13). Pause menu suspends gameplay, offers resume/restart/settings/quit, halts physics and ignores non-menu actions; resume restores preserved state, restart reloads room at entry, quit returns to main menu (Req 17).

### GameState (autoload)

Owns respawn and collectibles (Req 15, 16). Death triggers within 100 ms of hazard contact, plays death SFX, respawns at most recent checkpoint within 500 ms, suspends input/movement during processing, zeroes velocity and restores control on respawn, and ignores additional hazard contact while a death is processing (Req 15.1–15.8). Checkpoints replace the respawn location when passed (Req 15.4); no checkpoint → respawn at room entry (Req 15.5). Collectibles: overlap of an uncollected collectible marks collected, plays jingle, removes from display, and is idempotent on already-collected overlaps; collected state persists for the session across death/respawn and room re-entry (Req 16).

### SettingsSystem (autoload)

Owns persisted settings and application (Req 18). Music/SFX volume 0–100% maps to bus volume, 0% mutes (Req 18.1, 18.2). Haptics toggle suppresses/enables feedback (Req 18.3, 18.4). Colorblind mode applies palette adjustment to all rooms (Req 18.5). Desktop display mode windowed/fullscreen applied to window (Req 18.6). Settings persist and restore on launch; missing values use defaults; persistence failure retains session value and reports an error (Req 18.7–18.10).

## Data Models

### Game_Action enum and device

```gdscript
enum Device { TOUCH, GAMEPAD, KEYBOARD_MOUSE }
enum PressKind { TAP, HOLD }   # boundary at 200 ms
```

### Dialogue schema (Req 12.3, 12.10, 19.10)

Documented inline in the loader script and authored as external JSON:

```jsonc
// Dialogue entry schema
// id:        string,  required, unique key for the entry
// speaker:   string,  required, 1-64 chars, displayed speaker name
// portrait:  string,  required, 1-64 chars, portrait ID (placeholder if unknown)
// text:      string,  required, 1-1000 chars, line text
// pause:     bool,    optional, default false, suspend gameplay while shown
// next:      string,  optional, id of the following entry (null/absent = end)
// choices:   array,   optional, 0-10 items, each { "label": string, "target": string }
{
  "id": "intro_01",
  "speaker": "Cid",
  "portrait": "cid_neutral",
  "text": "So this is the old observatory...",
  "pause": true,
  "next": "intro_02",
  "choices": []
}
```

In-memory model:

```gdscript
class DialogueEntry:
    var id: String
    var speaker: String      # 1-64
    var portrait: String     # 1-64
    var text: String         # 1-1000
    var pause: bool
    var next: String
    var choices: Array        # ordered Array[DialogueChoice]

class DialogueChoice:
    var label: String
    var target: String
```

Validation (Req 12.5, 12.6): a parse failure reports failing file + location and loads nothing from that file; an entry missing a required field or out of bounds is rejected with a field/entry-specific validation error. Round-trip (Req 12.4): parsing a valid entry then serializing it back yields a field-for-field equivalent representation, including ordered choices.

### Settings model (Req 18)

```gdscript
class Settings:
    var music_volume: int      # 0-100, default 80
    var sfx_volume: int        # 0-100, default 90
    var haptics_enabled: bool  # default true
    var colorblind: bool       # default false
    var display_mode: int      # WINDOWED|FULLSCREEN, desktop only, default WINDOWED
```

Persisted to `user://settings.cfg`. Volume percent maps to bus dB via `linear_to_db(percent/100.0)` with 0% → muted.

### Collision layers (Req 9.6)

`Player`, `Ground_Walls`, `Grappleable`, `Interactable`, `Hazard`, `Collectible` — assigned as named layers; detection uses node groups (Req 19.7).

### Player physics model (Req 9)

`CharacterBody2D` with custom integration. `@export` tunables: `gravity` (800–3000 px/s²), `terminal_velocity` (200–1200 px/s), `horizontal_drag` (100–4000 px/s²). Outside `Charge_State`: apply gravity per frame, clamp downward speed to terminal velocity, decay horizontal speed by drag toward zero. In `Charge_State`: velocity held at zero (Req 9.2–9.5).

## Correctness Properties

*A property is a characteristic or behavior that should hold true across all valid executions of a system — essentially, a formal statement about what the system should do. Properties serve as the bridge between human-readable specifications and machine-verifiable correctness guarantees.*

The following properties are derived from the prework classification, with redundant criteria consolidated. Each is universally quantified and maps to the acceptance criteria it validates. Properties cover the testable, input-varying logic of Cid; configuration, build, UI-presentation, and static-convention criteria are covered by smoke/example/lint tests in the Testing Strategy instead.

### Property 1: Input binding completeness

*For any* supported `Active_Input_Device` (touch, gamepad, keyboard-and-mouse) and *for any* `Game_Action` in {Aim, Charge, Launch_Release, Grapple, Interact, Advance_Dialogue, Pause, Confirm}, the InputSystem resolves a non-null binding, so no Game_Action is ever left unbound on any device.

**Validates: Requirements 2.1, 2.12, 20.5, 20.6**

### Property 2: Tap/Hold classification boundary

*For any* press duration `d` milliseconds, `classify_press(d)` returns TAP if and only if `d < 200` and HOLD if and only if `d >= 200`, and a TAP emits the Grapple action while a HOLD emits the Interact action.

**Validates: Requirements 2.5, 2.6**

### Property 3: Stick deadzone

*For any* analog stick deflection vector, `apply_deadzone` returns the zero vector if and only if the deflection's normalized magnitude is below the `Stick_Deadzone` (0.20), and otherwise returns the deflection unchanged.

**Validates: Requirements 2.11**

### Property 4: Viewport layout integrity

*For any* `Output_Display` size and fixed `Internal_Resolution`, `compute_viewport_layout` produces equal horizontal and vertical scale factors, a content rectangle whose aspect ratio equals the internal aspect ratio and that fits entirely within the output, with letterbox/pillarbox bars exactly filling the remaining area (no bars when the aspect ratios match). This holds for any window size, including after a resize.

**Validates: Requirements 3.2, 3.5, 3.6, 3.7**

### Property 5: Touch-zone partition

*For any* simulated mobile screen size in landscape, the `Left_Touch_Zone` and `Right_Touch_Zone` are disjoint, together cover the full screen, each span the full screen height, and each occupy exactly 50% of the screen width (left from the left edge to center, right from center to the right edge).

**Validates: Requirements 20.3, 20.4**

### Property 6: Camera follow lag bound

*For any* sequence of Player positions, while the Player is moving the simulated camera position lags the Player target by no more than 32 pixels.

**Validates: Requirements 4.1**

### Property 7: Camera convergence when stationary

*For any* initial camera offset, after simulating 0.5 seconds with the Player stationary, the camera position is within 1 pixel of the Player target position.

**Validates: Requirements 4.2**

### Property 8: Screenshake bounds and settling

*For any* requested screenshake duration and magnitude, after clamping to the supported ranges (duration [0.05, 2.0] s, magnitude [1, 32] px), the offset magnitude at any elapsed time within the duration never exceeds the (clamped) magnitude, and the offset is exactly zero at and after the duration completes.

**Validates: Requirements 4.3, 4.6**

### Property 9: Screenshake parameter clamping

*For any* requested duration and magnitude, the clamped values lie within the supported ranges, and equal the nearest range bound whenever the request falls outside the range.

**Validates: Requirements 4.4**

### Property 10: Launch power is normalized

*For any* inputs to any launch-power computation (drag distance and release velocity, stick deflection magnitude, or charge-over-time scaling), the resulting launch power value lies within the inclusive range 0.0 to 1.0.

**Validates: Requirements 5.8, 5.9, 5.10, 5.14**

### Property 11: Drag power monotonicity and radius clamp

*For any* fixed release velocity, `compute_drag_power` is non-decreasing in drag distance, and for any drag distance greater than the maximum launch radius (120 internal-resolution px) the power equals the value produced exactly at the maximum launch radius.

**Validates: Requirements 5.8, 5.11**

### Property 12: Stick power normalization endpoints

*For any* stick deflection magnitude, `compute_stick_power` is non-decreasing in magnitude, equals 0.0 at the deadzone, and equals 1.0 at full deflection.

**Validates: Requirements 5.9**

### Property 13: Charge-over-time factor bounds

*For any* hold duration, the charge-over-time factor is at least 1.0, never exceeds the configured maximum factor (between 1.0 and 3.0), is non-decreasing in hold duration, and saturates at the maximum factor for holds at or beyond the configured hold cap.

**Validates: Requirements 5.10**

### Property 14: Trajectory preview visibility and orientation

*For any* aim vector while the Charge_Control is engaged, the directional trajectory arc is displayed if and only if the aim magnitude is at or above the minimum launch threshold, and when displayed its direction equals the normalized negation of the aim vector.

**Validates: Requirements 5.3, 5.4, 5.13**

### Property 15: Launch zone gating (touch)

*For any* touch origin position on a mobile screen, the Launch_System places the Player in the Charge_State only if the origin lies within the `Left_Touch_Zone`; origins in the `Right_Touch_Zone` never enter the Charge_State.

**Validates: Requirements 5.12**

### Property 16: Launch impulse direction and linear magnitude

*For any* aim vector and *for any* launch power at or above the minimum threshold, the applied launch impulse is directed opposite to the aim vector (direction equals the normalized negation of the aim), and its magnitude is linearly proportional to the launch power (scaling power by a factor k scales the impulse magnitude by k).

**Validates: Requirements 6.1, 6.2**

### Property 17: Sub-threshold launch is inert

*For any* computed launch power below the minimum launch threshold, releasing the Charge_Control applies no impulse and leaves the Player at rest at the launch origin with zero residual velocity.

**Validates: Requirements 6.7**

### Property 18: Grapple point selection

*For any* Player position and *for any* set of Grapple_Points, the GrappleSystem selects the nearest valid point within the maximum grapple range, breaking ties by smallest y-coordinate, and selects none (creating no rope) when no valid point is within range; the displayed highlight reticle targets exactly the selected point and is absent when none is selected.

**Validates: Requirements 7.1, 7.4, 7.6, 7.7**

### Property 19: Pendulum radius equals attachment distance

*For any* Player and Grapple_Point positions, the pendulum swing radius equals the Player-to-point distance measured at the instant of attachment.

**Validates: Requirements 7.2**

### Property 20: Interactable selection

*For any* Player position and *for any* set of Interactables, the InteractionSystem triggers exactly one interaction — the nearest valid Interactable within interaction range (exactly one chosen when several are equidistant) — and triggers none when no valid Interactable is in range; the displayed highlight is shown on exactly that selected Interactable and on no other.

**Validates: Requirements 8.1, 8.6, 8.7, 8.9**

### Property 21: Lever toggle involution

*For any* lever state, triggering the lever once flips it between open and closed, and triggering it twice returns it to its original state.

**Validates: Requirements 8.2**

### Property 22: Gravity accumulation and terminal-velocity clamp

*For any* sequence of physics frames while the Player is not in the Charge_State, the downward velocity increases by the configured gravity acceleration each frame and is clamped so that the downward speed never exceeds the configured terminal velocity.

**Validates: Requirements 9.2, 9.3**

### Property 23: Horizontal drag decays to zero without sign flip

*For any* horizontal velocity while the Player is not in the Charge_State, a physics frame reduces the horizontal speed by the configured drag deceleration toward zero and never reverses its direction (clamping at zero rather than overshooting).

**Validates: Requirements 9.4**

### Property 24: Charge_State freezes velocity

*For any* sequence of physics frames while the Player is in the Charge_State, the Player velocity remains zero on every frame.

**Validates: Requirements 9.5**

### Property 25: Music cross-fade endpoints and bounds

*For any* cross-fade duration within [0.5, 5.0] seconds, the outgoing track volume starts at full and decreases monotonically to zero while the incoming track volume starts at zero and increases monotonically to full, with both volumes remaining within [0, full Music-bus volume] throughout.

**Validates: Requirements 10.4**

### Property 26: Stem fade isolation

*For any* layered-stem music track and *for any* single stem fade request, the volume of every other stem is unchanged after the fade.

**Validates: Requirements 10.5**

### Property 27: Dialogue choice branching

*For any* dialogue entry that defines choices and *for any* presented choice the player selects with Confirm, the Dialogue_System branches to the entry whose id equals the selected choice's target.

**Validates: Requirements 11.8, 11.11**

### Property 28: Portrait fallback

*For any* portrait ID on a displayed dialogue line, the resolved portrait is the matching portrait if the ID exists and the default placeholder portrait otherwise.

**Validates: Requirements 11.13**

### Property 29: Dialogue validation by field bounds

*For any* candidate dialogue entry, the Dialogue_System accepts it if and only if every required field is present and every field is within its defined bounds (speaker 1–64 chars, portrait 1–64 chars, text 1–1000 chars, 0–10 choices); when rejected, the reported validation error names the offending field and entry.

**Validates: Requirements 12.3, 12.6**

### Property 30: Dialogue round-trip

*For any* valid dialogue entry, converting it from its data representation to the in-memory model and back produces a field-for-field equivalent data representation, including speaker name, portrait ID, line text, and the ordered set of choices.

**Validates: Requirements 12.4**

### Property 31: Dialogue parse-failure isolation

*For any* malformed dialogue file, the loader reports a loading error identifying the failing file and the parse-failure location and loads zero entries from that file.

**Validates: Requirements 12.5**

### Property 32: Respawn location is last checkpoint

*For any* sequence of checkpoint activations within a room, a triggered death respawns the Player at the most recently activated checkpoint, or at the room entry location when no checkpoint has been activated in the current room.

**Validates: Requirements 15.3, 15.4, 15.5**

### Property 33: Respawn resets velocity

*For any* triggered death, after respawn completes the Player velocity is zero and Player input control is restored.

**Validates: Requirements 15.7**

### Property 34: Single death per processing window

*For any* number of hazard contacts that occur while a Player death is already being processed, exactly one death is triggered for that window; additional contacts are ignored.

**Validates: Requirements 15.8**

### Property 35: Collectible idempotence

*For any* collectible, the first Player overlap marks it collected, plays exactly one collect jingle, and removes it from display; every subsequent overlap leaves its state unchanged and triggers no further sound or removal.

**Validates: Requirements 16.1, 16.3, 16.4**

### Property 36: Collectible persistence across session events

*For any* sequence of deaths, respawns, and room re-entries occurring after a collectible has been collected, the collectible remains collected for the remainder of the session.

**Validates: Requirements 16.5**

### Property 37: Volume control mapping

*For any* volume percentage in [0, 100], the SettingsSystem maps it to a bus volume that is non-decreasing in the percentage, mutes the bus at 0%, and reaches full level at 100%; this holds for both the Music and SFX buses.

**Validates: Requirements 18.1, 18.2**

### Property 38: Haptics gating

*For any* haptic-triggering event, the SettingsSystem causes feedback to fire if and only if haptics are enabled for the Active_Input_Device.

**Validates: Requirements 18.3, 18.4**

### Property 39: Settings persistence round-trip

*For any* Settings value, saving and then loading reproduces the same Settings; and for any persisted store missing some keys, the loaded values use each missing setting's default.

**Validates: Requirements 18.7, 18.8, 18.9**

## Error Handling

- **Resource load failure (Req 19.11):** All resource access goes through a `safe_load(path)` helper that, on failure, logs an error naming the failed `res://` path and returns null so callers degrade gracefully rather than crash. Systems treat a null resource as "feature unavailable" and continue.
- **Dialogue parse/validation failure (Req 12.5, 12.6):** The loader isolates failures per file. A JSON parse error is caught, reported with file name and byte/line location, and that file contributes zero entries. Each entry is validated against the schema bounds; invalid entries are skipped with a field-and-entry-specific validation error. Valid files/entries continue to load.
- **Settings persistence failure (Req 18.10):** If writing `user://settings.cfg` fails, the SettingsSystem keeps the changed value in memory for the session and surfaces a descriptive persistence error; it does not revert or crash.
- **Gamepad disconnect (Req 2.9, 2.10):** Treated as a recoverable interruption. Gameplay is suspended within 1 s, state is snapshotted, and a controller-disconnected prompt is shown. Reconnect restores from the snapshot; the player may also choose to continue on keyboard-and-mouse.
- **Out-of-range parameters (Req 4.4):** Screenshake and other tunable requests clamp to supported bounds rather than rejecting, so callers cannot drive the systems into undefined states.
- **Missing portrait / missing room music (Req 11.13, 10.7):** Resolved to safe fallbacks — a placeholder portrait and silence, respectively.

## Testing Strategy

### Dual approach

The project uses **GUT (Godot Unit Test)** for example/edge/integration tests and a GDScript property-based testing helper for the universal properties above. Property tests and example tests are complementary: property tests verify universal correctness over generated inputs, while example tests pin down specific scenarios, side-effect ordering, and UI/scene flow.

### Property-based testing

PBT applies to Cid because the core logic — power computation, deadzone, viewport layout, selection algorithms, physics integration, fade curves, dialogue parsing/validation, respawn and collectible state, and settings mapping — consists of pure or pure-extractable functions with universal properties over large input spaces.

- **Library:** Use an existing GDScript property-testing addon (e.g., a QuickCheck-style generator helper for GUT). Do **not** implement a PBT framework from scratch.
- **Iterations:** Each property test runs a minimum of 100 generated cases.
- **Tagging:** Each property test is tagged with a comment in the format `# Feature: cid-mobile-platformer, Property {number}: {property_text}`.
- **Coverage:** Exactly one property-based test per correctness property (Properties 1–39).
- **Design for testability:** Power math, deadzone, tap/hold classification, viewport layout, screenshake offset/clamp, grapple/interactable selection, physics step, fade curves, dialogue parse/serialize/validate, respawn-location resolution, collectible state, and settings mapping are implemented as pure static functions decoupled from nodes so they can be exercised without a running scene tree.

### Example, edge, integration, and smoke tests

- **Example tests** (GUT) for: per-device action mappings (Req 2.2–2.4), device selection (Req 2.7, 2.8), aim source per device (Req 5.1), anchor placement (Req 5.2), charge-state transitions and physics restore (Req 5.5, 5.6, 6.3, 6.4), threshold constants (Req 6.8, 6.9), grapple/point invalidation transitions (Req 7.3, 7.8), chest/door/NPC interactions (Req 8.3–8.5, 8.8), dialogue presentation and advance flow (Req 11.1–11.7, 11.9, 11.10, 11.12), main menu and pause menu flows (Req 13, 17), room-transition sequencing (Req 14.5–14.8), and colorblind/display application (Req 18.5, 18.6).
- **Mock-based tests** for one-shot side effects and ordering: haptic pulse on launch (Req 6.5), SFX one-shots and counts (Req 6.6, 10.6, 15.2, 16.2), grapple SFX ordering (Req 7.5), music room-entry and stop-on-no-track (Req 10.3, 10.7), already-playing no-op (Req 10.8), and persistence-failure reporting (Req 18.10).
- **Integration tests** for the gamepad disconnect/reconnect suspend-resume cycle (Req 2.9, 2.10) and hazard-death-respawn timing (Req 15.1, 15.3, 15.6).
- **Smoke/static checks** (run at validation checkpoints, Req 20) for: export presets producing runnable iOS/Android/Windows builds (Req 1.1–1.3, 20.7), orientation lock and window sizing (Req 1.4–1.6), texture-filter and palette discipline (Req 3.3, 3.4, 3.8), node-type and collision-layer setup (Req 9.1, 9.6), autoload and bus-graph registration (Req 10.1, 10.2), and the GDScript-only/`@export`/signals/groups/`res://`/structure/schema-doc conventions plus zero editor errors/warnings and zero absolute paths (Req 19.1–19.10, 20.1, 20.2, 20.8).

### Validation checkpoints (Req 20)

Each milestone runs the full GUT suite (example + property tests), the static/lint convention checks, and a build of all three export presets, gating progress on zero editor errors and warnings.
