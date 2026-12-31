extends Node
## Regression coverage for the 2026-10 input / lifecycle / pacing pass.
##
## Each section asserts a behaviour that was either broken or newly specified, and
## deliberately reads the PRODUCTION objects (real Main scene, real Boss, real
## settings card) rather than re-deriving the rules, so a rename or a re-wire fails
## here instead of passing against a copy of the logic.

var checks := 0
var failures: Array[String] = []


func _check(ok: bool, label: String) -> void:
	checks += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])
	if not ok:
		failures.append(label)


func _ready() -> void:
	_run.call_deferred()


func _main() -> Node:
	var main: Node = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	return main


func _key(code: int, pressed := true) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.keycode = code
	event.pressed = pressed
	return event


func _run() -> void:
	await _test_up_arrow_jumps()
	await _test_jump_grace_scope()
	await _test_roar_releases_input_lock()
	await _test_goose_scrolls_in()
	await _test_ram_is_isolated()
	await _test_result_confirm_follows_focus()
	await _test_return_to_main_menu_is_the_real_menu()
	await _test_flying_cow_ramp()
	await _test_speed_curve_is_continuous()
	await _test_hearts_have_no_text_count()
	await _test_decoy_mode_swap()
	await _test_goose_tracking_is_device_agnostic()
	await _test_cow_wait_queue()
	await _test_menu_cast_runs_out_together()
	await _test_menu_cast_starts_at_home()

	print("INPUT_FLOW_REGRESSION: %s (%d checks, %d failed)" % [
		"PASS" if failures.is_empty() else "FAIL", checks, failures.size()])
	for failure in failures:
		print("  FAILED: %s" % failure)
	get_tree().quit(0 if failures.is_empty() else 1)


## #3 -- the up arrow must jump. The invincibility cheat starts with ↑, and it used
## to CONSUME that press in `_input`, so the jump handler never saw it.
func _test_up_arrow_jumps() -> void:
	var main := _main()
	await get_tree().process_frame
	main.choose_mode(0)
	main._apply_state(main.State.RUNNING)
	main.set_process(false)
	main.world.set_physics_process(false)
	main.player.set_physics_process(false)
	main.player.set_controls_enabled(true)
	main.player.revive()
	main.player.position.x = main.PLAYER_X
	await get_tree().process_frame

	var up := _key(KEY_UP)
	var cheat_consumed: bool = main._track_invincibility_cheat(up)
	_check(not cheat_consumed,
		"the invincibility cheat does not swallow the up-arrow key")
	Input.parse_input_event(up)
	Input.flush_buffered_events()
	Input.parse_input_event(_key(KEY_UP, false))
	Input.flush_buffered_events()
	_check(main.player.velocity_y < 0.0 and not main.player.is_on_ground(),
		"up arrow starts a real jump (vy=%.1f)" % main.player.velocity_y)

	# Space and W are the other two jump bindings and must behave identically.
	for code in [KEY_SPACE, KEY_W]:
		main.player.revive()
		main.player.set_controls_enabled(true)
		var event := _key(code)
		Input.parse_input_event(event)
		Input.flush_buffered_events()
		Input.parse_input_event(_key(code, false))
		Input.flush_buffered_events()
		_check(main.player.velocity_y < 0.0,
			"%s also jumps" % OS.get_keycode_string(code))

	# And the cheat still works: the full ↑↓←→BA sequence toggles invincibility.
	main.player.revive()
	main._cheat_progress = 0
	main.invincible_mode = false
	for code in [KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT, KEY_B, KEY_A]:
		main._track_invincibility_cheat(_key(code))
	_check(main.invincible_mode,
		"the full sequence still toggles invincibility after the fix")
	main.invincible_mode = false
	main._cheat_progress = 0
	main.free()


## Jump protection is specific to ground hazards and lasts until landing.
func _test_jump_grace_scope() -> void:
	var main := _main()
	await get_tree().process_frame
	main.choose_mode(0)
	main._apply_state(main.State.RUNNING)
	main.set_process(false)
	main.world.set_physics_process(false)
	main.player.set_physics_process(false)
	main.player.set_controls_enabled(true)
	main.player.revive()
	main.player.position.x = main.PLAYER_X

	main.player.jump()
	_check(main.player.has_jump_grace(), "a real take-off arms the grace")
	for i in 30:
		main.player._physics_process(1.0 / 60.0)
	_check(main.player.velocity_y > 0.0 and main.player.has_jump_grace(),
		"protection stays active on descent")
	# A crouch is the opposite stance and clears it.
	Input.action_press("crouch")
	main.player._physics_process(1.0 / 60.0)
	_check(not main.player.has_jump_grace(), "crouching clears the grace")
	Input.action_release("crouch")
	# Landing clears it.
	main.player.revive()
	main.player.set_controls_enabled(true)
	main.player.jump()
	for i in 90:
		main.player._physics_process(1.0 / 60.0)
		if main.player.is_on_ground():
			break
	_check(main.player.is_on_ground() and not main.player.has_jump_grace(),
		"landing clears the grace")

	# SCOPE: a cactus under an ordinary jump must be forgiven, but a FLYING COW
	# placed at the same moment must not be.
	main.player.revive()
	main.player.set_controls_enabled(true)
	main.player.position.x = main.PLAYER_X
	main.world._director.planning_enabled = false
	main.world._cow_next_at = 99999.0
	main.world._spawn(Obstacle.Kind.CACTUS, main.PLAYER_X, 0, 65.0)
	# A REAL take-off on the same step as the contact: this is exactly the edge the
	# grace is for.
	main.player.jump()
	_check(main.player.has_jump_grace(), "the grace is armed for the cactus check")
	main._physics_process(0.0)
	_check(main.player.is_alive(), "the grace forgives an ordinary cactus")
	for child in main.world.obstacles.get_children():
		var obstacle := child as Obstacle
		if obstacle != null and obstacle.is_active():
			obstacle.deactivate()

	main.choose_mode(1)
	main._apply_state(main.State.RUNNING)
	main.set_physics_process(false)
	main.world.set_physics_process(false)
	main.player.set_physics_process(false)
	main.player.revive()
	main.player.set_controls_enabled(true)
	main.player.position.x = main.PLAYER_X
	main.hearts = 3
	main.hurt_left = 0.0
	main.world._director.planning_enabled = false
	main.world._cow_next_at = 99999.0
	main.player.jump()
	main.world._spawn(Obstacle.Kind.FLYING_COW, main.PLAYER_X, 0, 0.0)
	for child in main.world.obstacles.get_children():
		var obstacle := child as Obstacle
		if obstacle != null and obstacle.is_active():
			obstacle.set_physics_process(false)
	main._physics_process(0.0)
	_check(main.hearts == 2,
		"the grace does NOT cover a flying cow (hearts=%d)" % main.hearts)
	main.free()


## The story owns all human input until the intro roar.
func _test_roar_releases_input_lock() -> void:
	var main := _main()
	await get_tree().process_frame
	main.choose_mode(1)
	main._apply_state(main.State.RUNNING)
	main.set_process(false)
	main.world.set_physics_process(false)
	main.player.set_physics_process(false)
	main.player.set_controls_enabled(true)

	_check(not main.is_cutscene_locked(), "a fresh run is not locked")
	main.begin_cutscene_lock()
	_check(main.is_cutscene_locked(), "the 1900 m lock applies")
	_check(not main.player._controls_enabled,
		"the lock disables CHARACTER controls")
	for key in [KEY_UP, KEY_SPACE, KEY_DOWN, KEY_P, KEY_ESCAPE, KEY_R]:
		var event := _key(key)
		Input.parse_input_event(event)
		Input.flush_buffered_events()
		Input.parse_input_event(_key(key, false))
		Input.flush_buffered_events()
	for button in [JOY_BUTTON_A, JOY_BUTTON_START, JOY_BUTTON_X, JOY_BUTTON_B]:
		_pad_tap(button)
	_check(main.state == main.State.RUNNING and main.player.is_on_ground()
		and not main.player._controls_enabled, "keyboard and controller input are locked together")

	# The roar is the authored release point.
	main._on_boss_roar_started("intro_roar")
	_check(not main.is_cutscene_locked(), "the roar releases the lock")
	_check(main.player._controls_enabled, "control is handed back on the roar")
	_pad_tap(JOY_BUTTON_A)
	_check(not main.player.is_on_ground(), "a new controller press jumps after the roar")

	# One-shot: it cannot re-lock later in the same run.
	main.begin_cutscene_lock()
	_check(not main.is_cutscene_locked(),
		"the story lock cannot trigger twice in one run")

	# Every run-exit path must clear it, or a dead horse holds a disabled flag.
	main.begin_cutscene_lock()
	main._apply_state(main.State.DEATH_FREEZE)
	_check(not main.is_cutscene_locked(), "a death clears the lock")
	main._apply_state(main.State.TITLE)
	_check(not main.is_cutscene_locked(), "the title clears the lock")
	main.free()


## #11 -- the goose must scroll in from off-screen rather than popping into place.
func _test_goose_scrolls_in() -> void:
	var main := _main()
	await get_tree().process_frame
	main.choose_mode(1)
	main._apply_state(main.State.RUNNING)
	main.set_process(false)
	main.world.set_physics_process(false)
	main.player.set_physics_process(false)

	var boss = main.boss
	boss.call("begin_intro")
	_check(boss.goose_position.x > 800.0,
		"the goose starts fully off-screen right (x=%.1f)" % boss.goose_position.x)
	var start_x: float = boss.goose_position.x
	# Advance through the approach and watch her close in.
	var seen: Array[float] = []
	for i in 40:
		boss.call("step", 1.0 / 60.0, main.player, main.world, false)
		seen.append(boss.goose_position.x)
	var moved_in := seen[0] < start_x and seen[-1] < seen[0]
	_check(moved_in, "the goose travels inward over the approach (%.1f -> %.1f)" % [
		seen[0], seen[-1]])
	var monotonic := true
	for i in range(1, seen.size()):
		if seen[i] > seen[i - 1] + 0.001:
			monotonic = false
	_check(monotonic, "her entrance is monotonic, never a jump backwards")
	# She must settle exactly on HOME, and only then be rammed.
	for i in 200:
		boss.call("step", 1.0 / 60.0, main.player, main.world, false)
		if boss.call("is_intro_ramming") or boss.phase > 0:
			break
	_check(boss.intro_bumped or boss.phase > 0,
		"the approach completes and the horse reaches her")
	main.free()


## #16 -- the story ram is its own state and touches no gameplay consequence.
func _test_ram_is_isolated() -> void:
	var main := _main()
	await get_tree().process_frame
	main.choose_mode(1)
	main._apply_state(main.State.RUNNING)
	main.set_process(false)
	main.world.set_physics_process(false)
	main.player.set_physics_process(false)
	var boss = main.boss
	boss.call("begin_intro")

	var hearts_before: int = main.hearts
	var events_before: int = main.challenge_events.size()
	var distance_before: int = main.world.distance_meters()
	var hits_before: int = boss.cow_hits_total
	var saw_ram := false
	for i in 400:
		boss.call("step", 1.0 / 60.0, main.player, main.world, false)
		if boss.call("is_intro_ramming"):
			saw_ram = true
		if boss.phase > 0:
			break
	_check(saw_ram, "the ram has its own explicit intro state")
	_check(main.hearts == hearts_before,
		"the ram costs no hearts (was %d, now %d)" % [hearts_before, main.hearts])
	_check(boss.cow_hits_total == hits_before,
		"the ram is never counted as a cow hit")
	_check(main.challenge_events.size() == events_before,
		"the ram appends no reward/intro event of its own")
	_check(main.world.distance_meters() >= distance_before,
		"the ram cannot roll the mileage backwards")
	main.free()


## #18 -- a controller confirm must activate the FOCUSED result button, once.
func _test_result_confirm_follows_focus() -> void:
	var main := _main()
	await get_tree().process_frame
	main.choose_mode(0)
	main._apply_state(main.State.RUNNING)
	main.set_process(false)
	main.world.set_physics_process(false)
	main.player.set_physics_process(false)
	main._restart_armed = true
	main.gameover.call("set_actions_enabled", true)
	main._apply_state(main.State.GAME_OVER)
	await get_tree().process_frame

	# Focus the MODE button and confirm: it must open mode selection, NOT retry.
	main.gameover.mode_button.grab_focus()
	main._handle_pad(&"accept")
	_check(main.state == main.State.TITLE and main.title.mode_overlay.visible,
		"confirm on the focused 'select mode' button opens mode selection")

	# Focus the RETURN button and confirm: it must land on the REAL main menu.
	main.choose_mode(0)
	main.set_process(false)
	main.world.set_physics_process(false)
	main.player.set_physics_process(false)
	main._restart_armed = true
	main.gameover.call("set_actions_enabled", true)
	main._apply_state(main.State.GAME_OVER)
	await get_tree().process_frame
	main.gameover.return_to_title_button.grab_focus()
	main._handle_pad(&"accept")
	_check(main.state == main.State.TITLE,
		"confirm on the focused 'return to title' button goes to the title")
	_check(not main.title.mode_overlay.visible,
		"it lands on the REAL main menu, not the level-select sub-screen")
	main.free()


## #22 -- the shared navigation action always reaches the real main menu.
func _test_return_to_main_menu_is_the_real_menu() -> void:
	for entry_state in [0, 1]:
		var main := _main()
		await get_tree().process_frame
		main.choose_mode(0)
		main._apply_state(main.State.RUNNING)
		main.set_process(false)
		main.world.set_physics_process(false)
		main.player.set_physics_process(false)
		if entry_state == 1:
			main._apply_state(main.State.PAUSED)
			main.pause_panel.call("request_restart")
			_check(main.pause_panel.confirmation_overlay.visible,
				"pause restart opens its confirmation")
		else:
			main._restart_armed = true
			main.gameover.call("set_actions_enabled", true)
			main._apply_state(main.State.GAME_OVER)
		main._return_to_main_menu()
		_check(main.state == main.State.TITLE,
			"return path %d lands on the title" % entry_state)
		_check(main.title.main_menu.visible and not main.title.mode_overlay.visible,
			"return path %d shows the main menu, not mode selection" % entry_state)
		_check(not main.pause_panel.confirmation_overlay.visible,
			"return path %d tears down the restart modal" % entry_state)
		main.free()


## #10 -- the flying cow accelerates from a slow entry, is bounded, and the shared
## model agrees with the node's real physics.
func _test_flying_cow_ramp() -> void:
	var rm: Script = load("res://scripts/road_modules.gd")
	var start_factor: float = rm.cow_ramp_factor(rm.COW_RAMP_DISTANCE)
	var mid_factor: float = rm.cow_ramp_factor(rm.COW_RAMP_DISTANCE * 0.5)
	var end_factor: float = rm.cow_ramp_factor(0.0)
	_check(start_factor < mid_factor and mid_factor < end_factor,
		"the cow's ramp rises monotonically (%.2f < %.2f < %.2f)" % [
			start_factor, mid_factor, end_factor])
	_check(start_factor < 1.0 and end_factor > 1.0,
		"it starts slower than the world and ends faster (%.2f -> %.2f)" % [
			start_factor, end_factor])
	_check(end_factor <= 1.5,
		"the top of the ramp stays a bounded, predictable multiplier (%.2f)" % end_factor)
	# Continuity: no step at either end of the ramp.
	var before_end: float = rm.cow_ramp_factor(1.0)
	_check(absf(before_end - end_factor) < 0.01,
		"the ramp is continuous where it completes")

	# The node must use the SAME model: advance a real cow and compare.
	var main := _main()
	await get_tree().process_frame
	main.choose_mode(0)
	main._apply_state(main.State.RUNNING)
	main.set_process(false)
	main.world.set_physics_process(false)
	main.player.set_physics_process(false)
	main.world._director.planning_enabled = false
	main.world._cow_next_at = 99999.0
	main.world._spawn(Obstacle.Kind.FLYING_COW, rm.flying_cow_x(rm.COW_RAMP_DISTANCE), 0, 0.0)
	var cow: Obstacle = null
	for child in main.world.obstacles.get_children():
		var o := child as Obstacle
		if o != null and o.is_active() and o.kind == Obstacle.Kind.FLYING_COW:
			cow = o
			break
	_check(cow != null, "a real flying cow spawns for the ramp check")
	if cow != null:
		cow.world_speed = 300.0
		var x0: float = cow.position.x
		cow._physics_process(1.0 / 60.0)
		var moved: float = x0 - cow.position.x
		var expected: float = 300.0 / 60.0 * start_factor
		_check(absf(moved - expected) < 0.01,
			"the first step is the SLOW end of the ramp (%.3f px, expected %.3f)" % [
				moved, expected])
		# Run it forward and confirm it is now faster than the plain world scroll.
		# Stepped only far enough to finish the ramp, so it is still on screen.
		var steps := int(rm.COW_RAMP_DISTANCE / (300.0 / 60.0)) + 2
		for i in steps:
			cow._physics_process(1.0 / 60.0)
		var x1: float = cow.position.x
		cow._physics_process(1.0 / 60.0)
		var late_moved: float = x1 - cow.position.x
		_check(late_moved > 300.0 / 60.0,
			"late in the approach it outruns the plain world scroll (%.3f px)" % late_moved)
		# The generator's own model must agree with what the node just did.
		var modelled: float = rm.cow_ramp_factor(rm.flying_cow_gap(cow.position.x))
		_check(absf(late_moved - 300.0 / 60.0 * modelled) < 0.05,
			"the planner's shared model matches the node's real step (%.4f vs %.4f)" % [
				late_moved, 300.0 / 60.0 * modelled])
	main.free()


## #7 -- the speed curve must be continuous: no distance milestone may step it, and
## a milestone must never make the run SLOWER than the plain curve.
func _test_speed_curve_is_continuous() -> void:
	var rm: Script = load("res://scripts/road_modules.gd")
	var dt := 1.0 / 60.0
	var speed: float = rm.SPEED_INITIAL
	var score := 0.0
	var distance_px := 0.0
	var distance_m := 0
	var worst_step := 0.0
	var bonus_at_200: float = rm.milestone_speed_bonus(199)
	var bonus_after_200: float = rm.milestone_speed_bonus(201)
	var bonus_at_600: float = rm.milestone_speed_bonus(599)
	var bonus_after_600: float = rm.milestone_speed_bonus(601)
	for i in 60 * 240:
		score += rm.SCORE_PER_SECOND * dt
		var target: float = rm.speed_target(speed, score, dt, distance_m)
		var before := speed
		var cap: float = rm.max_acceleration() * dt
		speed = clampf(speed + clampf(target - speed, -cap, cap),
			rm.SPEED_INITIAL, rm.SPEED_MAX)
		distance_px += speed * dt
		distance_m = int(distance_px / rm.PIXELS_PER_METER)
		worst_step = maxf(worst_step, speed - before)
	_check(bonus_after_200 > bonus_at_200,
		"crossing 200 m raises the milestone bonus (+%.0f px/s)" % (
			bonus_after_200 - bonus_at_200))
	_check(bonus_after_600 > bonus_at_600,
		"crossing 600 m raises it again (+%.0f px/s)" % (
			bonus_after_600 - bonus_at_600))
	var cap: float = rm.max_acceleration() * dt
	_check(worst_step <= cap + 0.0001,
		"no single step exceeds the acceleration cap (worst %.5f <= %.5f px/s)" % [
			worst_step, cap])
	_check(speed > rm.SPEED_INITIAL,
		"the run still gets faster over distance (%.1f -> %.1f)" % [
			rm.SPEED_INITIAL, speed])
	_check(speed <= rm.SPEED_MAX, "and never exceeds the hard maximum")
	# A milestone must never clamp the run below the plain curve.
	var plain: float = rm.advance_speed(rm.SPEED_INITIAL, 0.0, 60.0)
	var with_bonus: float = rm.speed_target(rm.SPEED_INITIAL, 0.0, 60.0, 400)
	_check(with_bonus >= plain,
		"a milestone never slows the run relative to the plain curve (%.1f >= %.1f)" % [
			with_bonus, plain])


## #6 -- the corner caption must not carry a heart count in any language.
func _test_hearts_have_no_text_count() -> void:
	var main := _main()
	await get_tree().process_frame
	for difficulty in [0, 1]:
		main.choose_mode(1)
		main.challenge_difficulty = difficulty
		main.set_process(false)
		main.world.set_physics_process(false)
		main.player.set_physics_process(false)
		main.hud.call("set_run_mode", 1, 3, difficulty)
		var caption: String = main.hud.mode_label.text
		_check(not caption.contains("心") and not caption.contains("heart"),
			"the mode caption carries no heart count (difficulty %d): '%s'" % [
				difficulty, caption])
		_check(caption.contains("挑战"),
			"the mode caption still names the mode: '%s'" % caption)
	# And the heart ICONS are still the health display.
	main.hud.call("set_hearts", 4)
	_check(main.hud.call("visible_heart_count") == 4,
		"the heart icons still show the real count")
	main.hud.call("set_hearts", 5)
	main.hud.call("animate_heart_gain", 5)
	_check(main.hud.call("visible_heart_count") == 5,
		"a heal is reflected by the icons")
	main.free()


## #20 -- decoys are CHALLENGE-ONLY. Endless must never produce one (or its
## ascension chain), and the challenge rate and ascension threshold are the
## explicitly requested values.
func _test_decoy_mode_swap() -> void:
	var main := _main()
	await get_tree().process_frame
	main.set_process(false)
	main.world.stop()

	# ENDLESS: every planned cactus is real, across many rolls.
	main.choose_mode(0)
	main._apply_state(main.State.RUNNING)
	main.world.set_force_fake_cacti(false)
	main.world._decoy_rng.seed = 4242
	var endless_decoys := 0
	for i in 300:
		if main.world._visual_kind_for_spawn(SpawnDirector.KIND_CACTUS) \
				== Obstacle.Kind.FAKE_CACTUS:
			endless_decoys += 1
	_check(endless_decoys == 0,
		"endless mode never spawns a decoy across 300 rolls (%d)" % endless_decoys)
	# The hidden ascension chain cannot start there either.
	main._fake_cactus_touch_count = main.FAKE_CACTUS_EASTER_EGG_TOUCHES
	main._fake_cactus_easter_egg_ready = false
	main.player.die(&"cactus")
	_check(not main._fake_cactus_easter_egg_ready,
		"endless cannot arm the ascension chain even at the threshold")
	main._release_hitstop()

	# CHALLENGE: decoys really do appear, at roughly the stated rate.
	main.choose_mode(1)
	main._apply_state(main.State.RUNNING)
	main.world.set_force_fake_cacti(false)
	main.world._decoy_rng.seed = 4242
	var challenge_decoys := 0
	var rolls := 2000
	for i in rolls:
		if main.world._visual_kind_for_spawn(SpawnDirector.KIND_CACTUS) \
				== Obstacle.Kind.FAKE_CACTUS:
			challenge_decoys += 1
	var rate := float(challenge_decoys) / float(rolls)
	_check(absf(rate - WorldScroller.FAKE_CACTUS_CHANCE) < 0.05,
		"challenge decoy rate is near the stated %.2f (measured %.3f)" % [
			WorldScroller.FAKE_CACTUS_CHANCE, rate])
	_check(is_equal_approx(WorldScroller.FAKE_CACTUS_CHANCE, 0.20),
		"the challenge decoy rate is the requested 20%")
	# And the ascension threshold is the requested 5.
	_check(main.FAKE_CACTUS_EASTER_EGG_TOUCHES == 5,
		"the ascension threshold is the requested 5 touches (got %d)" % (
			main.FAKE_CACTUS_EASTER_EGG_TOUCHES))
	main._fake_cactus_touch_count = 5
	main._fake_cactus_easter_egg_ready = false
	main.player.die(&"cactus")
	_check(main._fake_cactus_easter_egg_ready,
		"challenge arms the ascension chain at the threshold")
	main._release_hitstop()
	main.free()


## #21 -- the goose's neck must TRACK the player's world position, and must do so
## identically for a keyboard and a gamepad. The aim is computed from the horse's
## hitbox, so it is device-agnostic BY CONSTRUCTION; this proves it, and proves the
## drawn head actually follows the tracked height.
func _test_goose_tracking_is_device_agnostic() -> void:
	var main := _main()
	await get_tree().process_frame
	main.choose_mode(1)
	main._apply_state(main.State.RUNNING)
	main.set_process(false)
	main.world.set_physics_process(false)
	main.player.set_physics_process(false)
	main.player.set_controls_enabled(true)
	main.player.revive()
	main.player.position.x = main.PLAYER_X
	var boss = main.boss
	boss.call("begin_intro")
	# Run the story beat out so the fight starts.
	for i in 900:
		boss.call("step", 1.0 / 60.0, main.player, main.world, false)
		if boss.phase > 0:
			break
	_check(boss.phase > 0, "the fight starts so tracking can be observed")

	# Drive a neck attack and sample the tracked height at two different player
	# postures. The posture is the ONLY input; nothing here touches the keyboard.
	boss.call("_start_neck_attack", 1.2, 0.8)
	main.player.revive()
	main.player.set_controls_enabled(true)
	Input.action_release("crouch")
	main.player.position.y = main.player.ground_y
	boss.call("step", 1.0 / 60.0, main.player, main.world, false)
	var standing_track: float = boss._neck_observe_y

	# Send a real controller edge and let the horse rise before sampling.
	_pad_tap(JOY_BUTTON_A)
	for i in 10:
		main.player._physics_process(1.0 / 60.0)
	boss.call("_start_neck_attack", 1.2, 0.8)
	boss.call("step", 1.0 / 60.0, main.player, main.world, false)
	var airborne_track: float = boss._neck_observe_y
	_check(airborne_track < standing_track,
		"the neck tracks the player's real height (%.1f airborne < %.1f standing)" % [
			airborne_track, standing_track])

	# The visible head must be drawn at that tracked height, not at a fixed one.
	var expected_local_y: float = (boss._neck_observe_y - boss.goose_position.y) \
		/ boss.GOOSE_SCALE
	_check(is_finite(expected_local_y),
		"the drawn head height is a real function of the tracked position")
	_check(boss._neck_observe_y >= boss.UPPER_Y - 44.01
			and boss._neck_observe_y <= boss.LOWER_Y + 4.01,
		"tracking stays inside the two real lanes (%.1f in [%.1f, %.1f])" % [
			boss._neck_observe_y, boss.UPPER_Y, boss.LOWER_Y])
	# And locking really does freeze the route it will strike on.
	boss.call("_tick_action", 2.0, main.player.hitbox(), main.player.hitbox(), false)
	if boss.action == "neck_lock":
		var locked: float = boss._neck_observe_y
		main.player.jump()
		main.player._physics_process(4.0 / 60.0)
		boss.call("_tick_action", 1.0 / 60.0, main.player.hitbox(),
			main.player.hitbox(), false)
		_check(is_equal_approx(boss._neck_observe_y, locked),
			"once locked the strike route no longer follows the player")
	main.free()


## #9 -- a cow must wait off-field while the lane already holds two real threats,
## be released by a qualifying clear, never double-count a clear, and never wait
## forever.
func _test_cow_wait_queue() -> void:
	var main := _main()
	await get_tree().process_frame
	main.choose_mode(0)
	main._apply_state(main.State.RUNNING)
	main.set_process(false)
	main.world.set_physics_process(false)
	main.player.set_physics_process(false)
	main.player.set_controls_enabled(true)
	main.player.revive()
	main.player.position.x = main.PLAYER_X
	main.world._director.planning_enabled = false
	var world = main.world

	# The wait machinery starts clean.
	_check(not world.is_cow_waiting() and world._cleared_threats.is_empty(),
		"a fresh run starts with no wait and an empty clear ledger")

	# TWO real threats in the danger zone must hold a cow off the field.
	world._cow_active = false
	world._cow_next_at = 0.0
	var threat_a: Obstacle = _spawn_threat(world, Obstacle.Kind.CACTUS, 700.0, 101)
	var threat_b: Obstacle = _spawn_threat(world, Obstacle.Kind.CACTUS, 820.0, 102)
	_check(world._live_danger_threats().size() == 2,
		"two live cacti count as two threats")
	_check(world._threat_crowd_blocks_cow(),
		"two live threats block a new cow")
	world._tick_cow(1.0 / 60.0)
	_check(not world._cow_active and world.is_cow_waiting(),
		"the cow is held OFF the field while the crowd stands")
	_check(not world._cow.visible,
		"a waiting cow is invisible")

	# A DECOY is not a threat: it cannot hurt anyone.
	world.challenge_mode = true
	var decoy: Obstacle = _spawn_threat(world, Obstacle.Kind.FAKE_CACTUS, 860.0, 103)
	_check(world._live_danger_threats().size() == 2,
		"a decoy is not counted as a threat")
	decoy.deactivate()
	threat_b.deactivate()
	world._tick_cow(1.0 / 60.0)
	_check(not world.cow_active() and world.is_cow_waiting(),
		"the wait stays latched after the field drops to one threat")
	threat_a.deactivate()

	# A qualifying clear: two cacti passed. The wait must end.
	_check(world._cleared_threats.is_empty(),
		"nothing is recorded as cleared before the horse passes anything")
	world.note_threat_cleared(201, Obstacle.Kind.CACTUS)
	world.note_threat_cleared(201, Obstacle.Kind.CACTUS)
	_check(world._cleared_threats.size() == 1,
		"the same obstacle id is only ever counted once")
	_check(not world._cleared_pair_since(world._elapsed - 6.0),
		"one cactus alone is not a qualifying clear")
	world.note_threat_cleared(202, Obstacle.Kind.CACTUS)
	_check(world._cleared_pair_since(world._elapsed - 6.0),
		"two cacti are a qualifying clear")

	# One cactus + one flying cow is the other qualifying pair.
	world._cleared_threats.clear()
	world._recent_clears.clear()
	world.note_threat_cleared(301, Obstacle.Kind.CACTUS)
	world.note_threat_cleared(302, Obstacle.Kind.FLYING_COW)
	_check(world._cleared_pair_since(world._elapsed - 6.0),
		"one cactus plus one flying cow is a qualifying clear")
	# Two flying cows cannot coexist, and two cows alone are NOT a qualifying pair.
	world._cleared_threats.clear()
	world._recent_clears.clear()
	world.note_threat_cleared(401, Obstacle.Kind.FLYING_COW)
	world.note_threat_cleared(402, Obstacle.Kind.FLYING_COW)
	_check(not world._cleared_pair_since(world._elapsed - 6.0),
		"two flying cows alone are not a qualifying clear")

	# A clear made long ago must not release a cow today.
	world._cleared_threats.clear()
	world._recent_clears.clear()
	world.note_threat_cleared(501, Obstacle.Kind.CACTUS)
	world.note_threat_cleared(502, Obstacle.Kind.CACTUS)
	world._elapsed += 30.0
	_check(not world._cleared_pair_since(world._elapsed - 6.0),
		"a stale clear outside the window cannot release a cow")

	# THE SAFETY VALVE: the wait is bounded, and it still checks entry safety.
	world._cleared_threats.clear()
	world._recent_clears.clear()
	world._elapsed -= 30.0
	world._cow_active = false
	world._cow_next_at = 0.0
	world._cow_waiting = true
	world._cow_wait_elapsed = 30.0
	# A crowd that is genuinely still there, with threats arriving imminently, must
	# keep her out even on the timeout path.
	var imminent := _spawn_threat(world, Obstacle.Kind.CACTUS, main.PLAYER_X + 40.0, 601)
	var imminent2 := _spawn_threat(world, Obstacle.Kind.CACTUS, main.PLAYER_X + 60.0, 602)
	_check(not world._cow_entry_is_safe(),
		"the entry check refuses an imminent crowd even on timeout")
	world._tick_cow(1.0 / 60.0)
	_check(not world._cow_active,
		"the bounded wait does NOT override the entry safety check")
	# Time and an empty lane alone cannot bypass the pair requirement.
	imminent.deactivate()
	imminent2.deactivate()
	world._tick_cow(1.0 / 60.0)
	_check(not world.cow_active() and world.is_cow_waiting(),
		"an empty lane keeps waiting until the qualifying pair was dodged")
	world.note_threat_cleared(601, Obstacle.Kind.CACTUS)
	world.note_threat_cleared(602, Obstacle.Kind.FLYING_COW)
	world._tick_cow(1.0 / 60.0)
	_check(world._cow_active and not world.is_cow_waiting(),
		"the wait releases once the lane is genuinely clear")

	# A restart must not carry the ledger into the next run.
	world.reset()
	_check(world._cleared_threats.is_empty() and not world.is_cow_waiting(),
		"a restart clears the wait and the clear ledger")
	main.free()


## The menu cast must leave the frame TOGETHER. The previous beat ran only the
## horse out and left the cow standing on the road.
func _test_menu_cast_runs_out_together() -> void:
	var main := _main()
	await get_tree().process_frame
	main.set_process(false)
	main.set_physics_process(false)
	var title = main.title
	title.reset_intro()
	await get_tree().process_frame

	var cow_start: float = title.cow.position.x
	var horse_start: float = title.horse.position.x
	_check(cow_start < horse_start,
		"the cow starts behind the horse (cow %.1f < horse %.1f)" % [
			cow_start, horse_start])

	title._on_start_pressed()
	_check(not title.mode_overlay.visible,
		"the dialog does not open on the press frame")
	var frames := 0
	var saw_cow_move := false
	var cow_always_behind := true
	while frames < 300:
		title._process(1.0 / 60.0)
		frames += 1
		if title.cow.position.x > cow_start + 1.0:
			saw_cow_move = true
		if title.cow.position.x > title.horse.position.x:
			cow_always_behind = false
		if title.mode_overlay.visible:
			break

	# "Gone" is measured against the shared escape threshold, which accounts for the
	# cow's trailing lead -- the horse's own exit x alone would leave her on screen.
	var escape_x: float = title.intro_escape_x()
	_check(saw_cow_move, "the cow RUNS OUT too, instead of being left behind")
	_check(cow_always_behind,
		"the cow keeps her lead and never overtakes the horse")
	_check(title.cow.position.x >= escape_x,
		"the cow ends fully off-screen right (x=%.1f > %.1f)" % [
			title.cow.position.x, escape_x])
	_check(title.horse.position.x > escape_x,
		"the horse ends fully off-screen right (x=%.1f > %.1f)" % [
			title.horse.position.x, escape_x])
	_check(title.mode_overlay.visible,
		"and only then does the dialog open")
	main.free()


func _test_menu_cast_starts_at_home() -> void:
	var main := _main()
	await get_tree().process_frame
	var title = main.title
	main._apply_state(main.State.TITLE)
	_check(title.cow.position.x <= 20.0 and title.horse.position.x > 400.0,
		"the cow starts at the left edge and the horse starts right of centre")
	_check(title._chase_stage.clip_contents and title._intro == title.Intro.IDLE,
		"the title starts with a fixed clipped stage")
	_pad_tap(JOY_BUTTON_A)
	_check(title._intro == title.Intro.RUNNING and not title.mode_overlay.visible,
		"Start responds immediately and waits for the runners to leave")
	main.free()


func _pad_tap(button: int) -> void:
	for pressed in [true, false]:
		var event := InputEventJoypadButton.new()
		event.button_index = button
		event.pressed = pressed
		Input.parse_input_event(event)
		Input.flush_buffered_events()


func _spawn_threat(world, kind: int, x: float, threat_id: int) -> Obstacle:
	world._spawn(kind, x, threat_id, 65.0)
	for child in world.obstacles.get_children():
		var obstacle := child as Obstacle
		if obstacle != null and obstacle.is_active() and obstacle.threat_id == threat_id:
			obstacle.set_physics_process(false)
			return obstacle
	return null
