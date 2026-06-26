# Requirements Document

## Introduction

Cid is a greenfield 2D pixel-art platformer built in Godot 4 using GDScript exclusively. The game pursues the tight, expressive, emotionally-driven feel of Celeste while delivering entirely original mechanics centered on physics-based slingshot launching and grappling/swinging. Cid targets three primary platforms: iOS and Android on mobile, and Windows on desktop. A Windows/Steam release is an explicit goal, so the Windows build is a first-class target alongside the mobile builds.

Because the game is multi-platform, gameplay input is no longer touch-only. On mobile (iOS and Android) the control scheme remains two-thumb touch: the left thumb drives slingshot launching and the right thumb drives grappling and interaction. On Windows the same gameplay actions are driven by an XInput-compatible (Xbox) gamepad, with a keyboard-and-mouse scheme as the fallback when no controller is present. To keep requirements coherent across platforms, input is described in terms of an abstract Input_System that maps each platform's physical input sources onto a common set of Game_Actions (aim, charge, launch release, grapple, interact, advance dialogue, pause, and confirm).

This document defines requirements for a vertical-slice proof of concept consisting of three connected rooms, plus the supporting systems: cross-platform input, custom physics, audio, dialogue, game structure (menus, checkpoints, collectibles), settings, and the project conventions that govern implementation. Requirements are written in EARS format and are intended to be testable and solution-free, deferring implementation detail to the design phase. The feature directory remains named `cid-mobile-platformer` for continuity even though the game now ships on mobile and desktop.

## Glossary

- **Cid_Game**: The complete cross-platform platformer application, including all scenes, systems, and autoloads.
- **Mobile_Platform**: An iOS or Android device target on which gameplay input is touch.
- **Desktop_Platform**: The Windows PC target on which gameplay input is an XInput Gamepad or Keyboard_Mouse. Also referred to as the Windows platform.
- **Player**: The controllable character entity implemented as a CharacterBody2D with custom physics.
- **Input_System**: The autoload subsystem that detects the Active_Input_Device, maps each platform's physical input sources onto Game_Actions, and exposes those Game_Actions to all other systems platform-agnostically.
- **Game_Action**: An abstract gameplay intent decoupled from any specific physical input. The defined Game_Actions are Aim, Charge, Launch_Release, Grapple, Interact, Advance_Dialogue, Pause, and Confirm.
- **Active_Input_Device**: The input source the Input_System is currently routing gameplay input from: touch on Mobile_Platform, and either a Gamepad or Keyboard_Mouse on Desktop_Platform.
- **Gamepad**: An XInput-compatible (Xbox-style) controller connected to the Desktop_Platform.
- **XInput**: The controller input standard used by Xbox-compatible controllers on Windows, supporting two analog sticks, a directional pad, four face buttons, two shoulder buttons, two analog triggers, Start/Back buttons, and rumble.
- **Keyboard_Mouse**: The keyboard-and-mouse input scheme used on Desktop_Platform when no Gamepad is connected.
- **Analog_Stick_Deflection**: The displacement of a Gamepad analog stick from its center, expressed as a normalized magnitude from 0.0 (centered) to 1.0 (full deflection) together with a direction vector.
- **Stick_Deadzone**: The configured Analog_Stick_Deflection magnitude threshold (default 0.20) below which stick input is treated as centered.
- **Aim_Vector**: The platform-agnostic direction-and-magnitude vector that aims a launch: the touch drag vector within the Left_Touch_Zone on Mobile_Platform, the left analog stick deflection vector on a Gamepad, and the mouse drag vector on Keyboard_Mouse.
- **Charge_Control**: The bound control that engages the Charge_State: a touch held in the Left_Touch_Zone on Mobile_Platform, the left trigger held on a Gamepad, and the left mouse button held on Keyboard_Mouse.
- **Grapple_Interact_Control**: The bound control whose Tap triggers the Grapple Game_Action and whose Hold triggers the Interact Game_Action: the Right_Touch_Zone on Mobile_Platform, the right shoulder button on a Gamepad, and the right mouse button on Keyboard_Mouse.
- **Launch_System**: The subsystem handling slingshot Aim and Charge input, charge state, trajectory preview, and launch impulse.
- **Grapple_System**: The subsystem handling grappling, rope attachment, pendulum swing, and release.
- **Interaction_System**: The subsystem handling Interact input with interactable objects.
- **Render_System**: The subsystem responsible for internal resolution, upscaling, and texture filtering.
- **Camera_System**: The subsystem responsible for smooth follow movement and screenshake.
- **Audio_Manager**: The autoload singleton responsible for music playback, transitions, and global sound-effect playback.
- **Dialogue_System**: The subsystem responsible for displaying dialogue boxes, typewriter text, portraits, and choices.
- **Room**: A single discrete play area (screen) containing geometry, hazards, collectibles, checkpoints, and transitions.
- **Room_Transition**: The mechanism that moves the Player between Rooms using a fade-to-black effect.
- **Checkpoint**: A crystal/gem object that, when passed through, sets the Player respawn location.
- **Collectible**: A hard-to-reach treasure item (strawberry-equivalent) the Player may collect.
- **Hazard**: An object or region that triggers Player death on contact.
- **Grapple_Point**: A world object designated as a valid attachment target for the Grapple_System.
- **Interactable**: A world object the Player can interact with (lever, treasure chest, door, NPC).
- **Main_Menu**: The title-screen scene presenting start and settings entry points.
- **Pause_Menu**: The in-game overlay presenting resume, restart, settings, and quit options.
- **Settings_System**: The subsystem managing and persisting music volume, SFX volume, haptics, colorblind mode, and (on Desktop_Platform) display mode.
- **Left_Touch_Zone**: On Mobile_Platform, the left half of the screen, reserved for Launch_System input.
- **Right_Touch_Zone**: On Mobile_Platform, the right half of the screen, reserved for Grapple_System and Interaction_System input.
- **Internal_Resolution**: The fixed low pixel-art render resolution (320x180 or 384x216) prior to upscaling.
- **Output_Display**: The surface the upscaled image is presented to: the device screen on Mobile_Platform and the application window on Desktop_Platform.
- **Charge_State**: The frozen windup state the Player enters while a launch is being aimed.
- **Tap**: A press of the bound Grapple_Interact_Control (or, for dialogue, the Advance_Dialogue control) lasting less than 200 milliseconds.
- **Hold**: A press of the bound Grapple_Interact_Control lasting 200 milliseconds or longer.
- **Haptic_Feedback**: Tactile feedback triggered on specified events: device vibration on Mobile_Platform and connected Gamepad rumble on Desktop_Platform.

## Requirements

### Requirement 1: Multi-Platform Targeting and Export

**User Story:** As a player, I want the game to run on my iOS or Android phone in landscape with touch controls and on my Windows PC in a desktop window with a gamepad or keyboard and mouse, so that I can play it natively on whichever device I own, including through Steam.

#### Acceptance Criteria

1. THE Cid_Game SHALL provide a complete export configuration for the iOS platform that produces an installable iOS application package.
2. THE Cid_Game SHALL provide a complete export configuration for the Android platform that produces an installable Android application package.
3. THE Cid_Game SHALL provide a complete export configuration for the Windows platform that produces a distributable Windows desktop build, comprising an executable and its supporting data, suitable for desktop distribution including distribution through Steam.
4. WHERE the Cid_Game runs on Mobile_Platform, THE Cid_Game SHALL set and lock the display orientation to landscape, accepting both landscape-left and landscape-right device orientations.
5. WHILE the Cid_Game runs on Mobile_Platform, WHEN the device is rotated to any portrait orientation, THE Cid_Game SHALL retain the landscape display orientation without reorienting gameplay content.
6. WHERE the Cid_Game runs on Desktop_Platform, THE Cid_Game SHALL run in a resizable desktop window with a configurable default windowed size of 1280x720 and a minimum window size of 640x360, and SHALL provide a fullscreen display mode that the player can enable and disable.
7. WHERE the Cid_Game runs on Mobile_Platform, THE Cid_Game SHALL accept gameplay input exclusively from touch input sources and SHALL ignore input from non-touch sources during gameplay.
8. WHERE the Cid_Game runs on Desktop_Platform, THE Cid_Game SHALL accept gameplay input from a connected XInput Gamepad and from Keyboard_Mouse.
9. WHERE the Cid_Game runs on Mobile_Platform, THE Cid_Game SHALL support a minimum of 2 simultaneous touch contact points for gameplay input.
10. WHERE the Cid_Game runs on Desktop_Platform with no touchscreen and no connected Gamepad, THE Cid_Game SHALL accept all gameplay Game_Actions through Keyboard_Mouse.

### Requirement 2: Input Abstraction, Gamepad, and Desktop Input

**User Story:** As a player, I want my platform's natural controls to drive the same in-game actions, so that launching, grappling, and interacting feel right whether I use touch, a gamepad, or a keyboard and mouse.

#### Acceptance Criteria

1. THE Input_System SHALL expose the Game_Actions Aim, Charge, Launch_Release, Grapple, Interact, Advance_Dialogue, Pause, and Confirm to all other subsystems independently of the Active_Input_Device.
2. WHERE the Active_Input_Device is touch on Mobile_Platform, THE Input_System SHALL map the Aim and Charge Game_Actions to touch input in the Left_Touch_Zone and SHALL map the Grapple, Interact, Advance_Dialogue, and Confirm Game_Actions to touch input in the Right_Touch_Zone.
3. WHERE the Active_Input_Device is a Gamepad, THE Input_System SHALL map the Aim Game_Action to the left analog stick, the Charge Game_Action to holding the left trigger, the Launch_Release Game_Action to releasing the left trigger, the Grapple_Interact_Control to the right shoulder button, the Advance_Dialogue and Confirm Game_Actions to the bottom face button, and the Pause Game_Action to the Start button.
4. WHERE the Active_Input_Device is Keyboard_Mouse, THE Input_System SHALL map the Aim and Charge Game_Actions to a held left mouse button drag, the Launch_Release Game_Action to releasing the left mouse button, the Grapple_Interact_Control to the right mouse button, the Advance_Dialogue and Confirm Game_Actions to the left mouse button or the Space or Enter key, and the Pause Game_Action to the Escape key.
5. WHEN the Grapple_Interact_Control is pressed and released in less than 200 milliseconds, THE Input_System SHALL classify the input as a Tap and SHALL emit the Grapple Game_Action.
6. WHEN the Grapple_Interact_Control is pressed and held for 200 milliseconds or longer before release, THE Input_System SHALL classify the input as a Hold and SHALL emit the Interact Game_Action.
7. WHILE the Cid_Game runs on Desktop_Platform, WHEN a Gamepad connects, THE Input_System SHALL set the Active_Input_Device to that Gamepad within 1 second of connection.
8. WHILE the Cid_Game runs on Desktop_Platform with no connected Gamepad, THE Input_System SHALL set the Active_Input_Device to Keyboard_Mouse.
9. IF the Gamepad serving as the Active_Input_Device disconnects during active gameplay, THEN THE Cid_Game SHALL suspend gameplay within 1 second of detecting the disconnection, SHALL preserve the suspended gameplay state, and SHALL display a controller-disconnected prompt until either a Gamepad reconnects or the player chooses to continue with Keyboard_Mouse.
10. WHEN a Gamepad reconnects while the controller-disconnected prompt is displayed, THE Cid_Game SHALL set the Active_Input_Device to that Gamepad and resume gameplay from the preserved suspended state.
11. WHERE the Active_Input_Device is a Gamepad, THE Input_System SHALL treat any Analog_Stick_Deflection whose normalized magnitude is below the Stick_Deadzone of 0.2 on a 0.0 to 1.0 scale as a centered stick with deflection magnitude 0.0.
12. THE Input_System SHALL provide a complete binding for every Game_Action on each supported Active_Input_Device, such that no Game_Action is left unbound on touch, Gamepad, or Keyboard_Mouse.

### Requirement 3: Pixel-Art Rendering

**User Story:** As a player, I want crisp pixel-art visuals, so that the game has a clean retro aesthetic without blur on my phone screen or desktop window.

#### Acceptance Criteria

1. THE Render_System SHALL render gameplay at a fixed Internal_Resolution equal to exactly one of 320x180 or 384x216, and SHALL hold that Internal_Resolution constant for the entire session.
2. THE Render_System SHALL upscale the rendered Internal_Resolution image to the Output_Display using equal horizontal and vertical scale factors.
3. THE Render_System SHALL apply nearest-neighbor texture filtering to all sprites, tiles, and UI textures.
4. THE Render_System SHALL apply no linear texture filtering to any pixel-art texture.
5. WHERE the Output_Display aspect ratio differs from the Internal_Resolution aspect ratio, THE Render_System SHALL preserve the Internal_Resolution aspect ratio and fill the remaining display area with black letterbox or pillarbox bars.
6. WHERE the Output_Display aspect ratio matches the Internal_Resolution aspect ratio, THE Render_System SHALL upscale the Internal_Resolution to cover the entire Output_Display with no bars.
7. WHILE the Cid_Game runs on Desktop_Platform, WHEN the application window is resized, THE Render_System SHALL recompute the upscale factor and letterbox or pillarbox bars to preserve the Internal_Resolution aspect ratio within the resized window.
8. THE Cid_Game SHALL use no more than 32 distinct colors per Room.

### Requirement 4: Camera Behavior

**User Story:** As a player, I want the camera to follow my character smoothly and react to impacts, so that the game feels responsive and dynamic.

#### Acceptance Criteria

1. THE Camera_System SHALL follow the Player position with positional smoothing such that, while the Player is moving, the camera lags behind the Player target position by no more than 32 pixels.
2. WHILE the Player remains stationary, THE Camera_System SHALL converge the camera position to within 1 pixel of the Player target position within 0.5 seconds.
3. WHEN a screenshake is requested with a duration between 0.05 and 2.0 seconds and a magnitude between 1 and 32 pixels, THE Camera_System SHALL apply a screenshake offset bounded by the requested magnitude for the requested duration.
4. IF a screenshake is requested with a duration or magnitude outside the supported range, THEN THE Camera_System SHALL clamp the requested value to the nearest range bound before applying the screenshake offset.
5. IF a screenshake is requested while a screenshake is already active, THEN THE Camera_System SHALL replace the active screenshake with the newly requested screenshake.
6. WHEN a screenshake completes, THE Camera_System SHALL return the camera offset to zero within one rendered frame.

### Requirement 5: Launch Input and Aiming

**User Story:** As a player, I want to aim a slingshot launch by dragging on the left side of the screen, deflecting the left stick, or dragging the mouse, so that I can control where and how hard my character launches on any platform.

#### Acceptance Criteria

1. THE Launch_System SHALL derive the launch Aim_Vector from the Active_Input_Device, using the touch drag vector within the Left_Touch_Zone on Mobile_Platform, the left analog stick deflection vector on a Gamepad, and the mouse drag vector on Keyboard_Mouse.
2. WHEN the Charge_Control is engaged, THE Launch_System SHALL display a visual anchor within one rendered frame, centered on the touch origin position on Mobile_Platform, on the mouse press position on Keyboard_Mouse, and on the Player position when the Active_Input_Device is a Gamepad.
3. WHILE the Charge_Control is engaged AND the Aim_Vector magnitude is at or above the minimum launch threshold, THE Launch_System SHALL display a directional trajectory arc preview oriented opposite the current Aim_Vector.
4. WHILE the Charge_Control is engaged, THE Launch_System SHALL update the trajectory arc preview every physics frame to match the current Aim_Vector.
5. WHEN the Charge_Control is engaged, THE Launch_System SHALL place the Player in the Charge_State.
6. WHILE the Player is in the Charge_State, THE Launch_System SHALL suspend Player movement until the Charge_State is exited.
7. WHILE the Charge_Control is engaged, THE Launch_System SHALL display a power indicator whose color transitions continuously and monotonically from a cool hue at minimum launch power (0 percent of maximum) toward a warm hue at maximum launch power (100 percent of maximum).
8. WHERE the Active_Input_Device is touch on Mobile_Platform or is Keyboard_Mouse, THE Launch_System SHALL compute a launch power value, normalized between 0.0 at minimum and 1.0 at maximum, from the combination of the drag distance and the drag release velocity.
9. WHERE the Active_Input_Device is a Gamepad, THE Launch_System SHALL compute a launch power value, normalized to 0.0 at the Stick_Deadzone and to 1.0 at full left-stick deflection, from the left-stick Analog_Stick_Deflection magnitude.
10. WHERE the Active_Input_Device is a Gamepad AND charge-over-time scaling is enabled, THE Launch_System SHALL additionally scale the computed launch power by the Charge_Control hold duration, increasing from a factor of 1.0 at zero hold up to a configured maximum factor between 1.0 and 3.0 reached at a configured hold cap between 0.3 and 2.0 seconds.
11. WHERE the Active_Input_Device is touch on Mobile_Platform or is Keyboard_Mouse AND the drag distance exceeds the configured maximum launch radius of 120 Internal_Resolution pixels, THE Launch_System SHALL clamp the drag-distance contribution to launch power to the value produced at the maximum launch radius.
12. IF aiming input begins outside the Left_Touch_Zone while the Active_Input_Device is touch on Mobile_Platform, THEN THE Launch_System SHALL ignore the input and SHALL NOT place the Player in the Charge_State.
13. WHILE the Charge_Control is engaged AND the Aim_Vector magnitude is below the minimum launch threshold, THE Launch_System SHALL display no directional trajectory arc preview.
14. WHEN the Launch_System computes a launch power value, THE Launch_System SHALL constrain the resulting launch power value to the inclusive range 0.0 to 1.0.

### Requirement 6: Launch Execution

**User Story:** As a player, I want releasing the drag, trigger, or mouse button to fling my character in the opposite direction, so that launching feels like a satisfying slingshot.

#### Acceptance Criteria

1. WHEN the Charge_Control is released with the computed launch power at or above the minimum launch threshold, THE Launch_System SHALL apply a launch impulse to the Player within 100 milliseconds of release, directed opposite to the Aim_Vector.
2. WHEN a launch impulse is applied, THE Launch_System SHALL scale the impulse magnitude in linear proportion to the computed launch power, where launch power is normalized from 0.0 at the minimum launch threshold to 1.0 at maximum power.
3. WHEN a launch impulse is applied, THE Launch_System SHALL exit the Charge_State within 100 milliseconds of release.
4. WHEN a launch impulse is applied, THE Launch_System SHALL restore Player physics movement within 100 milliseconds of release.
5. WHERE Haptic_Feedback is enabled, WHEN a launch impulse is applied, THE Cid_Game SHALL trigger a single Haptic_Feedback pulse of no more than 50 milliseconds, expressed as device vibration on Mobile_Platform and as Gamepad rumble on Desktop_Platform.
6. WHEN a launch impulse is applied, THE Audio_Manager SHALL play the launch whoosh sound effect within 100 milliseconds of release.
7. IF the Charge_Control is released with the computed launch power below the minimum launch threshold, THEN THE Launch_System SHALL exit the Charge_State without applying a launch impulse and SHALL leave the Player at rest at the launch origin with zero residual velocity.
8. WHERE the Active_Input_Device is touch on Mobile_Platform or is Keyboard_Mouse, THE Launch_System SHALL set the minimum launch threshold to a drag distance of 8 screen pixels.
9. WHERE the Active_Input_Device is a Gamepad, THE Launch_System SHALL set the minimum launch threshold to a left-stick Analog_Stick_Deflection magnitude equal to the Stick_Deadzone.

### Requirement 7: Grapple Attachment and Swing

**User Story:** As a player, I want to tap the right side of the screen, the right shoulder button, or the right mouse button to grapple onto a nearby point and swing, so that I can traverse gaps with momentum on any platform.

#### Acceptance Criteria

1. WHEN a Grapple Game_Action occurs while no rope is attached and at least one valid Grapple_Point exists within the configured maximum grapple range (default 120 pixels, measured at the Internal_Resolution) from the Player, THE Grapple_System SHALL attach a rope from the Player to the nearest valid Grapple_Point, selecting the Grapple_Point with the smallest vertical (y) coordinate when two or more valid Grapple_Points are equidistant.
2. WHILE a rope is attached, THE Grapple_System SHALL constrain the Player to a pendulum swing along an arc whose radius equals the Player-to-Grapple_Point distance measured at the instant of attachment.
3. WHEN a Grapple Game_Action occurs while a rope is attached, THE Grapple_System SHALL release the rope and restore unconstrained Player physics movement within 1 physics frame.
4. IF a Grapple Game_Action occurs while no rope is attached and no valid Grapple_Point exists within the configured maximum grapple range, THEN THE Grapple_System SHALL leave the Player ungrappled and create no rope attachment.
5. WHEN a rope attaches to a Grapple_Point, THE Audio_Manager SHALL play the grapple hook fire sound effect and then play the grapple attach clunk sound effect after the grapple hook fire sound effect completes.
6. WHILE no rope is attached and at least one valid Grapple_Point is within the configured maximum grapple range of the Player, THE Grapple_System SHALL display a highlight reticle on the nearest valid Grapple_Point.
7. WHILE no valid Grapple_Point is within the configured maximum grapple range of the Player, THE Grapple_System SHALL display no grapple highlight reticle.
8. IF the attached Grapple_Point becomes invalid while a rope is attached, THEN THE Grapple_System SHALL release the rope and restore unconstrained Player physics movement within 1 physics frame.

### Requirement 8: Object Interaction

**User Story:** As a player, I want to hold the right side of the screen, the right shoulder button, or the right mouse button near an object to interact with it, so that I can operate levers, open chests, unlock doors, and talk to NPCs on any platform.

#### Acceptance Criteria

1. WHEN an Interact Game_Action occurs while the Player is within interaction range of one or more Interactables, THE Interaction_System SHALL trigger the interaction for exactly one Interactable, selecting the valid Interactable at the shortest distance from the Player, and where two or more valid Interactables are equidistant, selecting exactly one of them and triggering only that one.
2. WHEN a lever Interactable is triggered, THE Interaction_System SHALL toggle the lever state between its open state and its closed state.
3. WHEN a treasure chest Interactable is triggered, THE Interaction_System SHALL open the chest and collect its contents.
4. WHEN a door Interactable is triggered AND the door unlock condition is satisfied, THE Interaction_System SHALL unlock the door.
5. WHEN an NPC Interactable is triggered, THE Interaction_System SHALL start the associated dialogue.
6. WHILE the Player is within interaction range of one or more Interactables, THE Interaction_System SHALL display a highlight on exactly the single nearest valid Interactable and SHALL display no highlight on any other Interactable.
7. IF an Interact Game_Action occurs while the Player is not within interaction range of any Interactable, THEN THE Interaction_System SHALL trigger no interaction.
8. IF a door Interactable is triggered AND the door unlock condition is not satisfied, THEN THE Interaction_System SHALL leave the door locked and present a feedback indication that the door cannot be opened.
9. WHILE the Player is not within interaction range of any Interactable, THE Interaction_System SHALL display no Interactable highlight.

### Requirement 9: Player Physics

**User Story:** As a player, I want gravity and momentum to feel snappy and physical, so that launching and swinging are satisfying to control.

#### Acceptance Criteria

1. THE Player SHALL be implemented as a CharacterBody2D with custom physics.
2. WHILE the Player is not in the Charge_State, THE Player SHALL increase the Player downward velocity by a configured gravity acceleration each physics frame, where the configured gravity acceleration is within the range 800 to 3000 pixels per second squared.
3. WHEN the Player downward speed reaches the configured terminal velocity, THE Player SHALL clamp the Player downward speed to the configured terminal velocity, where the configured terminal velocity is within the range 200 to 1200 pixels per second.
4. WHILE the Player is not in the Charge_State, THE Player SHALL reduce the magnitude of the Player horizontal velocity by a configured horizontal drag deceleration each physics frame until the horizontal velocity reaches zero, where the configured horizontal drag deceleration is within the range 100 to 4000 pixels per second squared.
5. WHILE the Player is in the Charge_State, THE Player SHALL hold the Player velocity at zero.
6. THE Cid_Game SHALL assign collision membership using the layers Player, Ground_Walls, Grappleable, Interactable, Hazard, and Collectible.

### Requirement 10: Audio Playback and Management

**User Story:** As a player, I want emotional chiptune music and crisp 8-bit sound effects, so that the game feels alive and responsive.

#### Acceptance Criteria

1. THE Audio_Manager SHALL be registered as an autoload singleton.
2. THE Audio_Manager SHALL route audio through a Master bus, a Music bus, and an SFX bus, where the Music bus and the SFX bus are children of the Master bus.
3. WHEN a Room is entered, THE Audio_Manager SHALL begin playing the single music track associated with that Room in .ogg format within 200 milliseconds of room entry.
4. WHEN a music transition between two distinct tracks is requested, THE Audio_Manager SHALL cross-fade from the current track to the requested track over a configurable duration between 0.5 and 5.0 seconds, ending with the current track at zero volume and the requested track at full Music bus volume.
5. WHERE a music track defines layered stems, WHEN an individual stem fade is requested, THE Audio_Manager SHALL fade that stem in or out over a configurable duration between 0.5 and 5.0 seconds without altering the volume of any other stem.
6. WHEN a launch, grapple hook fire, grapple attach, collectible pickup, footstep, dialogue character, or death-respawn event occurs, THE Audio_Manager SHALL play exactly one corresponding 8-bit sound effect routed through the SFX bus.
7. IF a Room is entered that has no associated music track, THEN THE Audio_Manager SHALL stop any currently playing music track and play no music while that Room is active.
8. IF a music transition is requested to the track already playing, THEN THE Audio_Manager SHALL continue the current track without restarting it.

### Requirement 11: Dialogue Presentation

**User Story:** As a player, I want Celeste-style dialogue boxes with typewriter text and portraits, so that the story is delivered with charm.

#### Acceptance Criteria

1. WHEN a dialogue line is displayed, THE Dialogue_System SHALL render a dialogue box at the bottom of the screen overlaying gameplay.
2. WHEN a dialogue line is displayed, THE Dialogue_System SHALL reveal the line text one character at a time at a constant configured rate within the range of 15 to 60 characters per second.
3. WHEN each dialogue character is revealed, THE Audio_Manager SHALL play the dialogue boop sound effect.
4. WHEN a dialogue line is displayed, THE Dialogue_System SHALL display the speaker portrait identified by the line portrait ID in a corner of the dialogue box.
5. WHEN a dialogue line is displayed, THE Dialogue_System SHALL display the speaker name for the line.
6. WHEN an Advance_Dialogue Game_Action occurs while text is still being revealed, THE Dialogue_System SHALL reveal the full line text immediately.
7. WHEN an Advance_Dialogue Game_Action occurs while a line is fully revealed AND a subsequent dialogue entry exists, THE Dialogue_System SHALL advance to the next dialogue entry.
8. WHERE a dialogue entry defines choices, THE Dialogue_System SHALL present all defined choices as individually selectable options.
9. WHERE a dialogue entry sets the pause flag, THE Dialogue_System SHALL suspend gameplay while the entry is displayed.
10. WHERE a dialogue entry clears the pause flag, THE Dialogue_System SHALL allow gameplay to continue while the entry is displayed.
11. WHEN the player selects a presented dialogue choice with a Confirm Game_Action, THE Dialogue_System SHALL branch to the dialogue entry corresponding to the selected choice.
12. WHEN an Advance_Dialogue Game_Action occurs while a line is fully revealed AND no subsequent dialogue entry exists, THE Dialogue_System SHALL close the dialogue box and return control to gameplay.
13. IF the portrait ID for a displayed dialogue line does not match any available portrait, THEN THE Dialogue_System SHALL display a default placeholder portrait in the corner of the dialogue box.

### Requirement 12: Dialogue Data Definition

**User Story:** As a content author, I want dialogue defined in external data files, so that I can write and edit story content without changing code.

#### Acceptance Criteria

1. WHEN dialogue content is requested, THE Dialogue_System SHALL load that content exclusively from external JSON files or Godot Resource files.
2. THE Dialogue_System SHALL load no dialogue content from hardcoded source strings.
3. THE Dialogue_System SHALL support dialogue entries containing a speaker name of 1 to 64 characters, a portrait ID of 1 to 64 characters, line text of 1 to 1000 characters, and an optional list of 0 to 10 choices.
4. WHEN a parsed dialogue entry that originated from valid dialogue data is converted back to its data representation, THE Dialogue_System SHALL produce a data representation field-for-field equivalent to the original source, including speaker name, portrait ID, line text, and the ordered set of choices.
5. IF a dialogue file fails to parse, THEN THE Dialogue_System SHALL report a loading error that identifies the failing file and the parse failure location, and SHALL load no dialogue content from that file.
6. IF a parsed dialogue entry is missing a required field (speaker name, portrait ID, or line text) or contains a field outside its defined bounds, THEN THE Dialogue_System SHALL reject that entry and report a validation error indicating the offending field and entry.

### Requirement 13: Main Menu

**User Story:** As a player, I want a title screen, so that I can start the game or change settings.

#### Acceptance Criteria

1. WHILE the Main_Menu is displayed, THE Main_Menu SHALL display the pixel-art game logo.
2. WHILE the Main_Menu is displayed on Mobile_Platform, THE Main_Menu SHALL display a start prompt labeled "Tap to Start".
3. WHILE the Main_Menu is displayed on Desktop_Platform, THE Main_Menu SHALL display a start prompt labeled "Press Start" that the player can activate with a Confirm Game_Action.
4. WHEN the player activates the start prompt with a Confirm Game_Action, THE Cid_Game SHALL fade the screen to black, load the first Room, and fade the screen back in with the Player positioned at the first Room entry location.
5. WHILE the Main_Menu is displayed, THE Main_Menu SHALL display a settings entry control.
6. WHEN the player activates the settings entry control with a Confirm Game_Action, THE Cid_Game SHALL open the Settings_System interface.
7. WHEN the player closes the Settings_System interface that was opened from the Main_Menu, THE Cid_Game SHALL return to displaying the Main_Menu.
8. IF the player issues a Confirm Game_Action targeting neither the start prompt nor the settings entry control, THEN THE Main_Menu SHALL remain displayed and initiate no transition.

### Requirement 14: Room Structure and Transitions

**User Story:** As a player, I want to move between connected rooms with smooth transitions, so that the world feels continuous.

#### Acceptance Criteria

1. THE Cid_Game SHALL provide at least three connected Rooms in the vertical slice.
2. THE Cid_Game SHALL provide a tutorial Room that teaches the Launch_System.
3. THE Cid_Game SHALL provide a Room that introduces the Grapple_System and an NPC dialogue.
4. THE Cid_Game SHALL provide a Room that combines the Launch_System and Grapple_System and contains a Collectible.
5. WHEN the Player enters a Room_Transition, THE Cid_Game SHALL fade the screen to black over a duration between 0.2 and 0.5 seconds.
6. WHEN the screen has fully faded to black during a Room_Transition, THE Cid_Game SHALL load the destination Room and position the Player at the destination Room entry location.
7. WHEN the destination Room has finished loading during a Room_Transition, THE Cid_Game SHALL fade the screen back in over a duration between 0.2 and 0.5 seconds.
8. WHILE a Room_Transition is in progress, THE Cid_Game SHALL suspend Player gameplay input until the screen has fully faded back in.

### Requirement 15: Death, Respawn, and Checkpoints

**User Story:** As a player, I want instant respawn at my last checkpoint when I die, so that I can retry challenges quickly without losing progress.

#### Acceptance Criteria

1. WHEN the Player contacts a Hazard, THE Cid_Game SHALL trigger Player death within 100 milliseconds of contact.
2. WHEN Player death is triggered, THE Audio_Manager SHALL play the death-respawn sound effect.
3. WHEN Player death is triggered, THE Cid_Game SHALL respawn the Player at the most recently set Checkpoint location within 500 milliseconds of the death trigger.
4. WHEN the Player passes through a Checkpoint, THE Cid_Game SHALL set the Player respawn location to that Checkpoint, replacing any previously set respawn location.
5. WHERE no Checkpoint has been set in the current Room, THE Cid_Game SHALL respawn the Player at the Room entry location.
6. WHILE Player death is being processed, THE Cid_Game SHALL suspend Player input and Player movement until respawn completes.
7. WHEN the Player is respawned, THE Cid_Game SHALL set the Player velocity to zero and restore Player input control.
8. IF the Player contacts a Hazard while a Player death is already being processed, THEN THE Cid_Game SHALL ignore the additional Hazard contact without triggering a second death.

### Requirement 16: Collectibles

**User Story:** As a player, I want to find and collect hidden treasures, so that I am rewarded for exploring difficult areas.

#### Acceptance Criteria

1. WHEN the Player collision body overlaps a Collectible that is not already marked as collected, THE Cid_Game SHALL mark the Collectible as collected.
2. WHEN a Collectible is collected, THE Audio_Manager SHALL play the collect jingle sound effect.
3. WHEN a Collectible is collected, THE Collectible SHALL be removed from the Room display and SHALL no longer trigger collection on subsequent Player overlap.
4. IF the Player collision body overlaps a Collectible that is already marked as collected, THEN THE Cid_Game SHALL leave the Collectible state unchanged and SHALL trigger no collection sound effect or removal.
5. WHEN a Collectible is collected, THE Cid_Game SHALL retain the collected state of that Collectible for the remainder of the current game session, including after Player death and respawn and after re-entry to the Room.

### Requirement 17: Pause Menu

**User Story:** As a player, I want a pause menu, so that I can stop play and choose to resume, restart, change settings, or quit.

#### Acceptance Criteria

1. WHEN a Pause Game_Action occurs during active gameplay, THE Pause_Menu SHALL suspend gameplay and display the resume option, the restart room option, the settings option, and the quit option as selectable options.
2. WHILE the Pause_Menu is displayed, THE Cid_Game SHALL halt all Player physics and ignore all gameplay Game_Actions other than the controls used to navigate and confirm Pause_Menu options.
3. WHEN the player selects resume with a Confirm Game_Action, THE Pause_Menu SHALL close and resume Player physics and gameplay input from the state preserved at the moment of suspension.
4. WHEN the player selects restart room with a Confirm Game_Action, THE Cid_Game SHALL reload the current Room, respawn the Player at the Room entry location, and resume gameplay.
5. WHEN the player selects settings with a Confirm Game_Action, THE Cid_Game SHALL open the Settings_System interface.
6. WHEN the player selects quit with a Confirm Game_Action, THE Cid_Game SHALL return to the Main_Menu.

### Requirement 18: Settings

**User Story:** As a player, I want to adjust audio, haptics, accessibility, and (on desktop) display options, so that I can tailor the game to my preferences.

#### Acceptance Criteria

1. WHEN the player adjusts the music volume control to a value within the range 0% to 100%, THE Settings_System SHALL set the Music bus volume to the level corresponding to the selected value, where a value of 0% mutes the Music bus.
2. WHEN the player adjusts the SFX volume control to a value within the range 0% to 100%, THE Settings_System SHALL set the SFX bus volume to the level corresponding to the selected value, where a value of 0% mutes the SFX bus.
3. WHEN the player toggles the haptics control off, THE Cid_Game SHALL suppress all Haptic_Feedback, including device vibration on Mobile_Platform and Gamepad rumble on Desktop_Platform.
4. WHEN the player toggles the haptics control on, THE Cid_Game SHALL enable Haptic_Feedback for the Active_Input_Device.
5. WHERE the colorblind mode is enabled, THE Cid_Game SHALL apply the colorblind palette adjustment to all rendered Rooms.
6. WHERE the Cid_Game runs on Desktop_Platform, WHEN the player selects a display mode of windowed or fullscreen, THE Settings_System SHALL apply the selected display mode to the application window.
7. WHEN a setting value is changed, THE Settings_System SHALL persist the setting value so that it is retained after the Cid_Game is closed and reopened.
8. WHEN the Cid_Game launches, THE Settings_System SHALL restore each persisted setting value for music volume, SFX volume, haptics, colorblind mode, and, on Desktop_Platform, display mode.
9. WHERE no persisted value exists for a setting at launch, THE Settings_System SHALL apply that setting's default value.
10. IF persisting a setting value fails, THEN THE Settings_System SHALL retain the changed value for the current session and report a descriptive persistence error.

### Requirement 19: Code and Project Conventions

**User Story:** As a developer, I want the codebase to follow consistent conventions, so that the project stays maintainable and reviewable.

#### Acceptance Criteria

1. THE Cid_Game SHALL implement 100 percent of its script files in GDScript targeting Godot 4.
2. THE Cid_Game SHALL contain zero C# script files.
3. THE Cid_Game SHALL begin every script file with a top docstring comment that states the script's purpose in at least one non-empty line before any other code.
4. THE Cid_Game SHALL declare every tunable numeric value, defined as any numeric constant intended to be adjusted for gameplay balancing such as speeds, durations, distances, counts, and the Stick_Deadzone, as an @export variable rather than an inline numeric literal.
5. THE Cid_Game SHALL restrict scene files to node composition and property configuration only, containing zero embedded business logic in scene-attached scripts beyond node setup.
6. WHEN a component needs to notify an unrelated component of an event, THE Cid_Game SHALL communicate that event using a signal rather than a direct method call.
7. THE Cid_Game SHALL detect collisions using node groups rather than direct node type or path checks.
8. THE Cid_Game SHALL load every resource using a res:// path via preload or load, containing zero absolute filesystem paths in resource loading calls.
9. THE Cid_Game SHALL organize all project files exclusively into the scenes, scripts, assets, and autoloads directories located alongside project.godot at the project root.
10. THE Cid_Game SHALL document the dialogue JSON schema as an inline comment that lists every field with its name, data type, and whether it is required, accompanied by at least one complete example entry.
11. IF a resource referenced by a res:// path fails to load, THEN THE Cid_Game SHALL log an error message identifying the failed resource path and continue running without crashing.

### Requirement 20: Milestone Validation

**User Story:** As a developer, I want each milestone validated against quality checkpoints, so that defects are caught before progressing on every target platform.

#### Acceptance Criteria

1. WHEN a validation checkpoint is reached, THE Cid_Game SHALL produce zero editor errors.
2. WHEN a validation checkpoint is reached, THE Cid_Game SHALL produce zero editor warnings.
3. WHEN the game runs at the Internal_Resolution on a simulated mobile screen in landscape orientation, THE Left_Touch_Zone SHALL span the full screen height and extend from the left screen edge to the horizontal center, occupying 50 percent of the screen width.
4. WHEN the game runs at the Internal_Resolution on a simulated mobile screen in landscape orientation, THE Right_Touch_Zone SHALL span the full screen height and extend from the horizontal center to the right screen edge, occupying 50 percent of the screen width.
5. WHEN the game runs on Desktop_Platform with a connected Gamepad, THE Input_System SHALL bind every Game_Action to a Gamepad control, leaving no Game_Action unbound.
6. WHEN the game runs on Desktop_Platform with no connected Gamepad, THE Input_System SHALL bind every Game_Action to a Keyboard_Mouse control, leaving no Game_Action unbound.
7. WHEN a validation checkpoint is reached, THE Cid_Game SHALL provide a Windows export preset that produces a runnable Windows desktop build.
8. WHEN a validation checkpoint is reached, THE Cid_Game SHALL contain zero absolute filesystem paths in its scripts and resource references, referencing all resources exclusively through res:// paths.
