extends Node
## Unmodified SceneTree physics/input integration, run with --fixed-fps 60 to
## simulate the complete encounter faster than wall time without changing delta.
## --pad-driver reuses the same route decisions through real joypad events.
var main: Node
var driver: Node
var ticks := 0
var ending := false
var pad_driver := false
var route_speed := 900.0
var checks := 0
var failures: Array[String] = []
var seen_phases: Dictionary = {}
var seen_subphases: Dictionary = {}
var route_seeded := false
var high_seen := false
var low_seen := false
var paired_high_seen := false
var duck_streak := 0
var longest_duck := 0

func _ready() -> void:
	process_physics_priority = -200 # Publish held inputs before world/player motion.
	set_physics_process(false)
	pad_driver = "--pad-driver" in OS.get_cmdline_user_args()
	if pad_driver:
		for argument in OS.get_cmdline_user_args():
			if argument.begins_with("--route-speed="):
				route_speed = argument.trim_prefix("--route-speed=").to_float()
	_begin.call_deferred()

func _begin() -> void:
	SaveData.persistence_path = "res://_verification/challenge_live_save.cfg"
	SaveData.audio_persistence_path = "res://_verification/challenge_live_audio.cfg"
	SaveData.auto_pause_on_focus_loss = false
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	driver = load("res://tests/challenge_regression.gd").new()
	driver.main = main
	if pad_driver:
		driver.joypad_driver = true
		_check(route_speed in [900.0, 1500.0], "pad route speed is a supported 900/1500 fixture")
		await _enter_challenge_with_pad()
		if not failures.is_empty():
			ending = true
			_finish.call_deferred()
			return
	else:
		# Preserve the original no-flag live route and its setup exactly.
		main.choose_mode(1)
		main._apply_state(main.State.RUNNING)
	main.world.speed = route_speed
	# Only setup is the route's end: let the REAL engine cross 2000 m, clear the
	# road, award hearts and start the lying-goose story in its normal tick order.
	main.world.distance = 1999.95 * WorldScroller.PIXELS_PER_METER
	set_physics_process(true)

func _enter_challenge_with_pad() -> void:
	# Entering the title starts the camera pan, and a Start pressed during the pan is
	# deliberately ignored, so the pan is settled before the first confirm.
	await _run_menu_intro()
	# Every choice enters via viewport input -> PadInput -> the actual UI owner.
	_pad_tap(JOY_BUTTON_A)
	# The production Start now plays an authored exit beat before the card opens.
	await _run_menu_intro()
	_check(main.state == main.State.TITLE and main.title.mode_overlay.visible
		and not main.world.running, "title A opens mode selection without starting play")
	_pad_tap(JOY_BUTTON_DPAD_RIGHT)
	_check(get_viewport().gui_get_focus_owner() == main.title.challenge_button,
		"pad navigation focuses the real Challenge button")
	_pad_button(JOY_BUTTON_A, true)
	_check(main.state == main.State.TITLE and main.title.challenge_difficulty_overlay.visible
		and not main.world.running,
		"pad A opens challenge difficulty selection without starting play")
	_pad_button(JOY_BUTTON_A, false)
	_pad_button(JOY_BUTTON_A, true)
	_check(main.run_mode == main.RunMode.CHALLENGE and main.state == main.State.COUNTDOWN
		and main.challenge_difficulty == main.ChallengeDifficulty.CASUAL
		and main.hearts == 3 and not main.player._jumping,
		"second pad A selects Casual into countdown without leaking a jump")
	# Wall-clock fixture only: exercise the real countdown completion, not a
	# direct state/route skip. Keep A held across RUNNING to prove quarantine.
	main._countdown_started_at = Time.get_ticks_msec() / 1000.0 - main.COUNTDOWN_TIME - 0.01
	main._process(0.0)
	_pad_button(JOY_BUTTON_A, true)
	_check(main.state == main.State.RUNNING and main.player.is_on_ground()
		and not main.player._jumping and main.player._controls_enabled,
		"held mode-confirm cannot jump when the real countdown enables controls")
	_pad_button(JOY_BUTTON_A, false)

func _physics_process(_delta: float) -> void:
	if ending or main == null:
		return
	ticks += 1
	if main.world.boss_arena and main.boss.active:
		if pad_driver:
			if not route_seeded:
				# Intro has now naturally begun; seed only its random attack lanes.
				main.boss.rng.seed = 1701
				route_seeded = true
			_observe_pad_route()
		driver._drive_boss()
	if main.challenge_won or not main.player.is_alive() or ticks > 24000:
		ending = true
		set_physics_process(false)
		_finish.call_deferred()

func _observe_pad_route() -> void:
	var b: Node = main.boss
	if b.phase > 0:
		seen_phases[b.phase] = true
	if b.phase == 3:
		seen_subphases[b.subphase] = true
	for feather in b.feathers:
		high_seen = high_seen or int(feather["lane"]) == 0
		low_seen = low_seen or int(feather["lane"]) == 1
		paired_high_seen = paired_high_seen or (b.phase == 3 and b.subphase == 1
			and int(feather["lane"]) == 0)
	if main.player.is_ducking():
		duck_streak += 1
		longest_duck = maxi(longest_duck, duck_streak)
	else:
		duck_streak = 0

func _check(ok: bool, label: String) -> void:
	checks += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])
	if not ok:
		failures.append(label)

func _pad_button(button: int, pressed: bool) -> void:
	var event := InputEventJoypadButton.new()
	event.device = 0
	event.button_index = button
	event.pressed = pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func _pad_tap(button: int) -> void:
	_pad_button(button, true)
	_pad_button(button, false)


## Step the title's authored menu-intro beat until the mode card opens. The
## production Start button plays an exit animation first, so the card is not up on
## the frame the pad confirm lands. The camera pan is settled first, because a Start
## pressed during the pan is deliberately ignored.
##
## Safe to call when the card is ALREADY open (the pan-settle and exit loops simply
## do nothing), which is what lets the caller use it as "make sure the menu is ready"
## before the first confirm.
func _run_menu_intro() -> void:
	var frames := 0
	while not main.title.mode_overlay.visible and frames < 300:
		main.title._process(1.0 / 60.0)
		frames += 1

func _arm_results_wall_fixture() -> void:
	# Only after the complete physical encounter has already been accepted.
	# Advance the real wall-clock guard through its production _process path.
	main._over_started_at = Time.get_ticks_msec() / 1000.0 - main.RESTART_GUARD - 0.01
	main._process(0.0)

func _test_pad_results_boundaries() -> void:
	driver._driver_crouch_release()
	_check(not main._restart_armed, "new victory results begin inside the restart guard")
	_pad_button(JOY_BUTTON_A, true)
	_check(main.state == main.State.GAME_OVER and main.challenge_won,
		"pad A cannot retry during the victory results guard")
	_arm_results_wall_fixture()
	_pad_button(JOY_BUTTON_A, true)
	_check(main._restart_armed and main.state == main.State.GAME_OVER,
		"holding guarded A does not auto-retry when the guard expires")
	_pad_button(JOY_BUTTON_A, false)
	_pad_tap(JOY_BUTTON_A)
	_check(main.state == main.State.COUNTDOWN and main.run_mode == main.RunMode.CHALLENGE
		and main.hearts == 3 and not main.player._jumping
		and not main.player._controls_enabled and not main.boss.active,
		"fresh pad A retries the current mode without a countdown jump")
	_check(get_viewport().canvas_transform == Transform2D.IDENTITY
		and Engine.time_scale == 1.0 and not main.player.is_arena_pause_latched(),
		"pad retry clears the victory camera, engine clock and horse arena latch")
	# A separate POST-ROUTE result fixture tests X. It is not route evidence:
	# no Boss phases/hits/hearts are injected into the accepted encounter above.
	main._open_results()
	_pad_button(JOY_BUTTON_X, true)
	_check(main.state == main.State.GAME_OVER, "pad X also respects a fresh results guard")
	_arm_results_wall_fixture()
	_pad_button(JOY_BUTTON_X, true)
	_check(main.state == main.State.GAME_OVER, "held guarded X needs release after the guard")
	_pad_button(JOY_BUTTON_X, false)
	_pad_tap(JOY_BUTTON_X)
	_check(main.state == main.State.TITLE and main.title.mode_overlay.visible
		and not main.world.running and not main.boss.active,
		"fresh pad X returns to mode selection without starting a run")
	_pad_tap(JOY_BUTTON_DPAD_RIGHT)
	_pad_tap(JOY_BUTTON_A)
	_check(main.state == main.State.TITLE and main.title.challenge_difficulty_overlay.visible,
		"Challenge card returns to the difficulty selector")
	_pad_tap(JOY_BUTTON_A)
	_check(main.state == main.State.COUNTDOWN and main.run_mode == main.RunMode.CHALLENGE
		and main.challenge_difficulty == main.ChallengeDifficulty.CASUAL
		and not main.player._jumping and not main.player._controls_enabled,
		"Casual can be selected again with pad A without a countdown jump")

func _finish() -> void:
	var passed: bool = main.challenge_won and main.hearts == 5 \
		and main.boss.cow_hits_total == 7 and main.world.distance_meters() > 2000 \
		and main.state == main.State.GAME_OVER and not main.invincible_mode
	if pad_driver:
		print("[controller-route] speed=%.0f ticks=%d hearts=%d physical goose hits=%d A edges=%d B gap releases=%d" % [
			route_speed, ticks, main.hearts, main.boss.cow_hits_total,
			driver.driver_pad_jump_count, driver.driver_duck_gap_releases])
		_check(passed, "real joypad route wins with five hearts, seven physical hits and no cheats")
		_check(seen_phases.size() == 3 and seen_subphases.size() == 3,
			"joypad route naturally visits all three phases and phase-three substages")
		_check(main.challenge_events == ["reward_1000", "reward_2000", "intro_2000", "victory"],
			"joypad route uses natural rewards/intro and never injects damage or victory")
		_check(driver.driver_pad_jump_count > 0 and high_seen and low_seen,
			"route uses physical A edges and encounters seeded high/low feathers")
		_check(longest_duck <= RoadModules.CROUCH_MAX_FRAMES
			and paired_high_seen and driver.driver_duck_gap_releases > 0,
			"physical B releases/represses clear paired feathers within the 1.5s cap")
		if passed:
			_test_pad_results_boundaries()
		passed = passed and failures.is_empty()
		print("CONTROLLER_CHALLENGE_LIVE: %s (route speed=%.0f, engine physics ticks=%d, checks=%d)" % [
			"PASS" if passed else "FAIL", route_speed, ticks, checks])
		for failure in failures:
			push_error(failure)
	else:
		print("CHALLENGE_LIVE: %s (engine physics ticks=%d, hearts=%d, goose collisions=%d)" % [
			"PASS" if passed else "FAIL", ticks, main.hearts, main.boss.cow_hits_total])
	if not passed:
		push_error("live encounter failed: phase=%d-%d action=%s trace=%s" % [
			main.boss.phase, main.boss.subphase, main.boss.action, main.challenge_events])
	if pad_driver:
		driver._driver_crouch_release()
		for button in [JOY_BUTTON_A, JOY_BUTTON_B, JOY_BUTTON_X, JOY_BUTTON_DPAD_RIGHT]:
			_pad_button(button, false)
	else:
		Input.action_release("crouch")
	main._apply_state(main.State.TITLE)
	driver.free()
	main.free()
	main = null
	Audio.stop_music()
	for sound in Audio._sfx: sound.stop()
	await get_tree().create_timer(0.06).timeout
	get_tree().quit(0 if passed else 1)
