# Integration tests for the hazard -> death -> respawn flow on the live GameState
# autoload script (autoloads/game_state.gd), exercising the timed coordination
# across the scene tree rather than the pure decision functions.
#
# These drive a real GameState node plus a fake Player CharacterBody2D in the
# "player" group (so it is discoverable in the tree and its suspension is
# observable), and verify that a hazard contact synchronously triggers death and
# suspends the Player (Req 15.1, 15.6), the respawn completes within the 500 ms
# budget restoring control and zeroing velocity (Req 15.3, 15.7), and a second
# contact while a death is in flight is ignored (Req 15.8).
extends GutTest

const GameStateScript = preload("res://autoloads/game_state.gd")

# Respawn budget from Req 15.3, in milliseconds.
const RESPAWN_BUDGET_MS: int = 500
# Small respawn delay so the timed flow resolves quickly in tests.
const TEST_RESPAWN_DELAY: float = 0.05

var _gs: Node = null
var _player: CharacterBody2D = null

# Entry/respawn location used for the room under test.
const ENTRY_LOCATION: Vector2 = Vector2(128.0, 64.0)


func before_each() -> void:
	_gs = GameStateScript.new()
	_gs.respawn_delay_seconds = TEST_RESPAWN_DELAY
	add_child_autofree(_gs)

	_player = CharacterBody2D.new()
	_player.add_to_group(GameStateScript.PLAYER_GROUP)
	# Start the Player away from the respawn point and moving, so the respawn
	# reposition and velocity-zeroing are observable changes.
	_player.global_position = Vector2(900.0, 900.0)
	_player.velocity = Vector2(250.0, -175.0)
	add_child_autofree(_player)

	# GameState._ready wires player_died/collectible_collected to the live
	# AudioManager autoload's play_sfx (Req 15.2, 16.2). That SFX delivery is out
	# of scope for this death/respawn timing test, and play_sfx pushes an error
	# when no clip is registered for the event. Drop those audio connections so the
	# run stays deterministic and free of unrelated push_error trips.
	_disconnect_all(_gs.player_died)
	_disconnect_all(_gs.collectible_collected)

	watch_signals(_gs)


# Remove every connection currently attached to [param sig].
func _disconnect_all(sig: Signal) -> void:
	for connection in sig.get_connections():
		sig.disconnect(connection["callable"])


func test_hazard_contact_triggers_death_and_suspends_player() -> void:
	_gs.enter_room(ENTRY_LOCATION)

	var triggered: bool = _gs.notify_hazard_contact()

	assert_true(triggered, "First hazard contact should trigger a death (Req 15.1)")
	assert_signal_emitted(_gs, "player_died", "player_died emitted on hazard contact (Req 15.1)")
	assert_signal_emitted(_gs, "gameplay_input_suspended",
		"gameplay_input_suspended emitted on death (Req 15.6)")
	assert_true(_gs.is_death_processing(), "Death should be in progress after contact (Req 15.6)")
	# Player movement is suspended immediately: physics halted and velocity zeroed.
	assert_false(_player.is_physics_processing(),
		"Player physics processing suspended during death (Req 15.6)")
	assert_eq(_player.velocity, Vector2.ZERO, "Player velocity zeroed on death (Req 15.6)")


func test_respawn_completes_within_budget_and_restores_control() -> void:
	_gs.enter_room(ENTRY_LOCATION)

	var start_ms: int = Time.get_ticks_msec()
	assert_true(_gs.notify_hazard_contact(), "Hazard contact should trigger death")

	# Wait for the scheduled respawn to complete (well under the 500 ms budget).
	await wait_for_signal(_gs.player_respawned, 1.0)
	var elapsed_ms: int = Time.get_ticks_msec() - start_ms

	assert_signal_emitted(_gs, "player_respawned",
		"player_respawned emitted once respawn completes (Req 15.3)")
	assert_signal_emitted(_gs, "gameplay_input_restored",
		"gameplay_input_restored emitted on respawn (Req 15.7)")
	assert_lt(elapsed_ms, RESPAWN_BUDGET_MS,
		"Respawn completes within the 500 ms budget (Req 15.3)")

	# Player is repositioned to the respawn (room entry) location with control back.
	assert_eq(_player.global_position, ENTRY_LOCATION,
		"Player repositioned to respawn location (Req 15.3, 15.5)")
	assert_eq(_player.velocity, Vector2.ZERO, "Player velocity zeroed on respawn (Req 15.7)")
	assert_true(_player.is_physics_processing(),
		"Player physics processing restored on respawn (Req 15.7)")
	assert_false(_gs.is_death_processing(),
		"Death window cleared after respawn so a new death can occur (Req 15.7, 15.8)")

	# Respawn carries the respawn location on the signal.
	var params: Array = get_signal_parameters(_gs, "player_respawned")
	assert_eq(params[0], ENTRY_LOCATION, "player_respawned carries the respawn location (Req 15.3)")


func test_respawn_uses_latest_checkpoint() -> void:
	_gs.enter_room(ENTRY_LOCATION)
	var checkpoint: Vector2 = Vector2(512.0, 256.0)
	_gs.set_checkpoint(checkpoint)

	assert_true(_gs.notify_hazard_contact(), "Hazard contact should trigger death")
	await wait_for_signal(_gs.player_respawned, 1.0)

	assert_eq(_player.global_position, checkpoint,
		"Player respawns at the most recent checkpoint (Req 15.3, 15.4)")


func test_second_contact_during_death_is_ignored() -> void:
	_gs.enter_room(ENTRY_LOCATION)

	assert_true(_gs.notify_hazard_contact(), "First contact triggers a death")
	# A second contact while the death is still processing must be ignored so no
	# second death occurs (Req 15.8).
	var second: bool = _gs.notify_hazard_contact()
	assert_false(second, "Second contact during death processing is ignored (Req 15.8)")

	# After the respawn completes, the window reopens and a fresh contact can
	# trigger another death.
	await wait_for_signal(_gs.player_respawned, 1.0)
	assert_false(_gs.is_death_processing(), "Death window cleared after respawn (Req 15.8)")
	assert_true(_gs.notify_hazard_contact(),
		"A new hazard contact after respawn triggers another death (Req 15.8)")
