extends Node
## Real run-context lifecycle regression; no new Events handoff APIs are assumed.
## Run: Godot --headless --path godot res://tests/run_mode_lifecycle_regression.tscn
## Quick original-bug proof: append -- --repro-only
## The runner remains a ROOT SIBLING of Main, never the scene being replaced.

const MAIN_SCENE := preload("res://scenes/main.tscn")
const MAIN_PATH := "res://scenes/main.tscn"
const PLANET_PATH := "res://scenes/fake_cactus_planet.tscn"
const DT := 1.0 / 60.0
const WAIT_MSEC := 5000
const WAIT_FRAMES := 500000
const SUITE_MSEC := 120000
const TEST_PAD := 47

var main: Node
var failures: Array[String] = []
var checks := 0
var _started_msec := 0
var _finished := false
var _saved_hardcore_unlocked := false
var _saved_progress: Dictionary = {}
var _output := ""


func _enter_tree() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_started_msec = Time.get_ticks_msec()
	_saved_hardcore_unlocked = SaveData.hardcore_unlocked
	_saved_progress = {
		"best_score": SaveData.best_score,
		"best_distance_meters": SaveData.best_distance_meters,
		"runs_played": SaveData.runs_played,
		"total_distance": SaveData.total_distance,
	}
	# Redirect EVERY persistence channel before any Main is instantiated. Leave
	# these paths redirected at shutdown: SaveData may flush dirty progress then.
	_output = "res://_verification/run_mode_lifecycle_%d" % Time.get_ticks_usec()
	var error := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_output))
	if error != OK:
		failures.append("cannot create isolated persistence directory: %s" % error_string(error))
	SaveData.persistence_path = _output.path_join("save.cfg")
	SaveData.audio_persistence_path = _output.path_join("audio.cfg")
	SaveData.accessibility_persistence_path = _output.path_join("accessibility.cfg")
	SaveData.audio_fallback_persistence_path = ""
	SaveData.records_fallback_persistence_path = ""
	SaveData.accessibility_fallback_persistence_path = ""
	L10n.persistence_path = _output.path_join("language.cfg")
	L10n.fallback_persistence_path = ""
	get_tree().node_added.connect(_observe_scene_node)


func _ready() -> void:
	_run.call_deferred()


func _process(_delta: float) -> void:
	# Safety net even for an unexpected runtime error in an awaited fixture.
	if not _finished and Time.get_ticks_msec() - _started_msec > SUITE_MSEC:
		_check(false, "suite exceeded its 120-second wall-clock watchdog")
		_finish()


func _observe_scene_node(node: Node) -> void:
	if node.scene_file_path == MAIN_PATH:
		# Ready occurs AFTER Main's production _ready(), including any one-shot
		# scene handoff. Freeze before its first automatic simulation frame, not
		# before its production initialization has consumed that handoff.
		node.ready.connect(_freeze.bind(node), CONNECT_ONE_SHOT)


func _run() -> void:
	if not failures.is_empty():
		_finish()
		return
	SaveData.load_data()
	SaveData.auto_pause_on_focus_loss = false
	SaveData.screen_reader_enabled = false
	SaveData.earcons_enabled = false
	SaveData.hardcore_unlocked = false
	L10n.set_language("zh_CN", false)
	# Real hardware must not interfere with synthetic held-input fixtures.
	PadInput.set_physics_process(false)
	_neutral_inputs()

	main = MAIN_SCENE.instantiate()
	get_tree().root.add_child(main)
	get_tree().current_scene = main
	_freeze(main)
	_check(get_parent() == get_tree().root and main.get_parent() == get_tree().root
		and get_tree().current_scene != self, "persistent runner and Main are root siblings")
	_assert_title(main, "initial Main", false)
	# Backdated clocks must remain nonnegative: negative means 'not initialized'
	# to production, even when startup is faster than one countdown/death beat.
	await _wait_for_fixture_clock_floor()

	var repro_only := OS.get_cmdline_user_args().has("--repro-only")
	await _planet_restart_case(0, 1 if repro_only else 2)
	if repro_only:
		_finish()
		return
	if is_instance_valid(main):
		await _planet_return_cases(0)
	await _replace_main("before Hardcore planet fixture")
	if is_instance_valid(main):
		await _planet_restart_case(1, 2)
		await _planet_return_cases(1)

	# Each type starts on an independently loaded Main, not a direct enum repair.
	for fixture in [[1, 0, "Casual"], [1, 1, "Hardcore"], [0, 0, "Endless"]]:
		await _replace_main("before %s same-node matrix" % fixture[2])
		if not is_instance_valid(main):
			break
		_same_node_keyboard_matrix(int(fixture[0]), int(fixture[1]), String(fixture[2]))
		_pause_confirmation_matrix(int(fixture[0]), int(fixture[1]), String(fixture[2]))
		_guarded_results_retry(int(fixture[0]), int(fixture[1]), String(fixture[2]))
	_finish()


func _freeze(node: Node) -> void:
	if not is_instance_valid(node) or not node.is_node_ready():
		return
	node.set_process(false)
	node.set_physics_process(false)
	node.world.set_physics_process(false)
	node.player.set_physics_process(false)
	node.boss.set_physics_process(false)
	for child in node.world.obstacles.get_children():
		child.set_physics_process(false)


func _select_fixture(mode: int, difficulty: int) -> void:
	_neutral_inputs()
	# Never use choose_mode(1) to restore Hardcore: that legacy API selects Casual.
	SaveData.hardcore_unlocked = mode == 1 and difficulty == 1
	if mode == 1:
		main.choose_challenge_difficulty(difficulty)
	else:
		main.choose_mode(0)
	_freeze(main)


func _start_running_fixture() -> void:
	main._apply_state(main.State.RUNNING)
	_freeze(main)
	main.world.recycle_all()


func _five_real_contacts(label: String) -> bool:
	main.world.recycle_all()
	main.world._spawn(Obstacle.Kind.FAKE_CACTUS, main.PLAYER_X)
	var fake: Obstacle = null
	for child in main.world.obstacles.get_children():
		if child is Obstacle and child.is_active() and child.kind == Obstacle.Kind.FAKE_CACTUS:
			fake = child
			break
	_check(fake != null, label + ": real pooled fake cactus was spawned")
	if fake == null:
		return false
	fake.world_speed = 0.0
	fake.set_physics_process(false)
	var hearts_before: int = main.hearts
	for episode in range(5):
		fake.position.x = main.PLAYER_X + 300.0
		main._physics_process(DT)
		_check(not main._touching_fake_cactus, "%s: contact %d has a real separation" % [label, episode + 1])
		fake.position.x = main.PLAYER_X
		_check(main.player.hitbox().intersects(fake.hitbox()), label + ": actual hitboxes overlap")
		main._physics_process(DT)
		# Sustained overlap is still a SINGLE episode, not five fabricated counts.
		main._physics_process(DT)
		_check(main._fake_cactus_touch_count == episode + 1,
			"%s: separated overlap count is %d" % [label, episode + 1])
		_check(main.player.is_alive() and main.state == main.State.RUNNING
			and main.hearts == hearts_before, label + ": fake overlap is harmless")
	_check(main._fake_cactus_easter_egg_ready and main._fake_cactus_touch_count == 5,
		label + ": five real contact episodes arm ascension")
	# Fatal fixture happens only AFTER all decoys have been cleared.
	main.world.recycle_all()
	main._physics_process(DT)
	_check(not main._touching_fake_cactus, label + ": decoys cleared before actual death")
	return true


func _seed_run_residue(node: Node) -> void:
	# Focused setup, not Boss gameplay. All restart transitions remain production.
	# Cheats intentionally remain OFF; normal same-node retries preserve toggles.
	node._cheat_progress = 2
	node._boss_cheat_buffer = "bo"
	node.world.score = 321.0
	node.world.distance = 123.0 * node.world.PIXELS_PER_METER
	node.world._elapsed = 17.0
	node.world.quiet_road = true
	node.world.boss_arena = true
	node.world.warn_kind = 0
	node.world.warn_eta = 0.4
	node.world.warn_source = "live"
	node.boss.active = true
	node.boss.visible = true
	node.boss.phase = 3
	node.boss.phase_hits = 2
	node.boss.cow_hits_total = 6
	node.boss.finished = true
	node.player.set_arena_pause(true)
	node.rewarded_kilometers = 2
	node.challenge_won = true
	node.hardcore_unlocked_this_run = true
	node.challenge_events.append("old_run_fixture")
	node.challenge_music_events.append("old_music_fixture")
	node._road_music_fade = 0.2
	node._road_music_silenced = true
	node._goose_awakened = true
	node._boss_music_pending = true
	node._boss_music_at = Time.get_ticks_msec() / 1000.0 + 100.0
	node._cutscene_locked = false
	node._cutscene_used = true
	node._roar_released = true
	node._countdown = -8.0
	node._countdown_started_at = 0.0
	node._paused_at = Time.get_ticks_msec() / 1000.0
	node._pause_return = node.State.DEATH_FREEZE
	node._auto_time = 17.0
	node._auto_jump_cooldown = 2.0
	node._auto_jump_release = 1.0
	node.hud.set_boss_status("old boss", "0.4s")
	node.hud.show_challenge_notice("old notice", 5.0)


func _finish_ordinary_death_beat(label: String) -> void:
	_check(main.state == main.State.DEATH_FREEZE and not main.player.is_alive(),
		label + ": actual fatal hit enters ordinary DEATH_FREEZE")
	if main.state != main.State.DEATH_FREEZE:
		return
	# Advance the actual wall-clock death resolver, rather than emitting a death
	# signal or calling _begin_ascension/_open_results as a transition shortcut.
	main._freeze_started_at = Time.get_ticks_msec() / 1000.0 - main.DEATH_FREEZE_TIME - 0.01
	main._tick_death_freeze(0.0)
	_freeze(main)


func _enter_real_ascension(label: String, dirty := true) -> bool:
	_neutral_inputs()
	_start_running_fixture()
	if not _five_real_contacts(label):
		return false
	if dirty:
		_seed_run_residue(main)
	main.hearts = 1
	main.hurt_left = 0.0
	_check(main._challenge_damage(&"cactus"), label + ": real Challenge fatal damage accepted")
	_finish_ordinary_death_beat(label)
	_check(main.state == main.State.ASCENSION and main._ascension_effect != null
		and not main.player.is_alive(), label + ": death beat enters real ASCENSION")
	return main.state == main.State.ASCENSION


func _enter_real_planet(label: String) -> Node:
	if not _enter_real_ascension(label):
		return null
	var old_id: int = main.get_instance_id()
	main._tick_ascension(main._ascension_started_at + main.ASCENSION_DURATION + 0.01)
	var planet: Node = await _await_scene(PLANET_PATH, old_id, label + ": ascension handoff")
	main = null
	if planet != null:
		planet.set_physics_process(false)
		_check(planet is FakeCactusPlanet and get_tree().current_scene == planet,
			label + ": production FakeCactusPlanet is the actual current scene")
		_check(is_inside_tree() and get_parent() == get_tree().root,
			label + ": runner survived Main removal")
	return planet


func _planet_restart_case(difficulty: int, repetitions: int) -> void:
	var kind := "Hardcore" if difficulty == 1 else "Casual"
	if not is_instance_valid(main):
		return
	_select_fixture(1, difficulty)
	for attempt in range(repetitions):
		var label := "%s real planet R #%d" % [kind, attempt + 1]
		var planet: Node = await _enter_real_planet(label)
		if planet == null:
			return
		_hold_boundary_inputs()
		var planet_id: int = planet.get_instance_id()
		_key_tap(KEY_R)
		main = await _await_scene(MAIN_PATH, planet_id, label + ": physical R handoff")
		if main == null:
			return
		_assert_fresh_run(main, 1, difficulty, label)
		_complete_countdown(main, 1, difficulty, label)
		# Do not repair run_mode/difficulty between R repetitions. The second
		# planet trip must inherit the first replacement's restored run context.
		if main.run_mode != main.RunMode.CHALLENGE or main.challenge_difficulty != difficulty:
			return


func _planet_return_cases(difficulty: int) -> void:
	if not is_instance_valid(main) or main.run_mode != main.RunMode.CHALLENGE:
		return
	for exit_kind in ["Enter", "Escape", "back confirmation"]:
		var label := "%s planet -> %s" % ["Hardcore" if difficulty == 1 else "Casual", exit_kind]
		_select_fixture(1, difficulty)
		var planet: Node = await _enter_real_planet(label)
		if planet == null:
			return
		var planet_id: int = planet.get_instance_id()
		if exit_kind == "back confirmation":
			planet._handle_pad(&"back")
			_check(planet._exit_overlay.visible, label + ": actual back command opens confirmation")
			_check(get_viewport().gui_get_focus_owner() == planet._exit_buttons[1],
				label + ": safe default is Stay")
			planet._handle_pad(&"accept")
			_check(not planet._exit_overlay.visible and get_tree().current_scene == planet,
				label + ": default confirmation cancels without changing scenes")
			planet._handle_pad(&"back")
			planet._handle_pad(&"up")
			planet._handle_pad(&"accept")
		else:
			_key_tap(KEY_ENTER if exit_kind == "Enter" else KEY_ESCAPE)
		main = await _await_scene(MAIN_PATH, planet_id, label + ": title handoff")
		if main == null:
			return
		_assert_title(main, label, true, difficulty)
		await _title_stays_idle(main, label)
		# Explicit mode selection must still win over the preserved return context.
		main.choose_mode(0)
		_freeze(main)
		_assert_fresh_run(main, 0, int(main.challenge_difficulty), label + ": explicit Endless selection")
		_select_fixture(1, difficulty)
		_assert_fresh_run(main, 1, difficulty, label + ": explicit Challenge selection")
		await _replace_main(label + ": independent fresh Main (no stale autostart)")
		if main == null:
			return
		await _title_stays_idle(main, label + ": independent fresh Main")


func _same_node_keyboard_matrix(mode: int, difficulty: int, kind: String) -> void:
	for target in [main.State.COUNTDOWN, main.State.RUNNING, main.State.DEATH_FREEZE,
			main.State.GAME_OVER, main.State.ASCENSION]:
		_select_fixture(mode, difficulty)
		var selected_difficulty: int = main.challenge_difficulty
		var label := "%s same-node keyboard R from %s" % [kind, main.State.keys()[target]]
		if target == main.State.RUNNING:
			_start_running_fixture()
		elif target in [main.State.DEATH_FREEZE, main.State.GAME_OVER]:
			_start_running_fixture()
			main.player.die(&"cactus")
			if target == main.State.GAME_OVER:
				_finish_ordinary_death_beat(label)
		elif target == main.State.ASCENSION:
			if mode == 1:
				if not _enter_real_ascension(label, false):
					continue
			else:
				# Endless cannot earn decoy ascension. A focused defensive-state
				# fixture covers the production R branch without inventing gameplay.
				main._apply_state(main.State.ASCENSION)
				_freeze(main)
		_check(main.state == target, label + ": source state established")
		_seed_run_residue(main)
		if target != main.State.ASCENSION:
			main._fake_cactus_touch_count = 3
			main._touching_fake_cactus = true
		_hold_boundary_inputs()
		var before_id: int = main.get_instance_id()
		_key_tap(KEY_R)
		_freeze(main)
		_check(get_tree().current_scene == main and main.get_instance_id() == before_id,
			label + ": retry uses the same Main node")
		_assert_fresh_run(main, mode, selected_difficulty, label)
		_complete_countdown(main, mode, selected_difficulty, label)


func _pause_confirmation_matrix(mode: int, difficulty: int, kind: String) -> void:
	for route in ["buttons", "pad commands"]:
		_select_fixture(mode, difficulty)
		var selected_difficulty: int = main.challenge_difficulty
		_start_running_fixture()
		_seed_run_residue(main)
		_hold_boundary_inputs()
		var label := "%s pause-confirm retry via %s" % [kind, route]
		_key_tap(KEY_P)
		_check(main.state == main.State.PAUSED and get_tree().paused
			and main.world._paused, label + ": actual P opens a frozen pause")
		if route == "buttons":
			main.pause_panel.restart_button.pressed.emit()
		else:
			# Resume -> Settings -> Restart; UiKit presses the actual selected button.
			main._handle_pad(&"down")
			main._handle_pad(&"down")
			main._handle_pad(&"accept")
		_check(main.state == main.State.PAUSED and main.pause_panel.confirmation_overlay.visible,
			label + ": restart opens confirmation, not an immediate retry")
		if route == "buttons":
			main.pause_panel.cancel_restart_button.pressed.emit()
			_check(main.state == main.State.PAUSED and not main.pause_panel.confirmation_overlay.visible
				and is_equal_approx(main.world.score, 321.0), label + ": Cancel preserves the paused run")
			_key_tap(KEY_R)
			_check(main.pause_panel.confirmation_overlay.visible, label + ": pause R reopens confirmation")
			main.pause_panel.confirm_restart_button.pressed.emit()
		else:
			main._handle_pad(&"down")
			_check(get_viewport().gui_get_focus_owner() == main.pause_panel.confirm_restart_button,
				label + ": pad selects the actual confirmation button")
			main._handle_pad(&"accept")
		_freeze(main)
		_assert_fresh_run(main, mode, selected_difficulty, label)
		_check(not main.pause_panel.confirmation_overlay.visible, label + ": old modal is torn down")
		_complete_countdown(main, mode, selected_difficulty, label)


func _guarded_results_retry(mode: int, difficulty: int, kind: String) -> void:
	_select_fixture(mode, difficulty)
	var selected_difficulty: int = main.challenge_difficulty
	_start_running_fixture()
	_seed_run_residue(main)
	main.player.die(&"cactus")
	_finish_ordinary_death_beat(kind + " result guard")
	var label := kind + " guarded result retry"
	_check(main.state == main.State.GAME_OVER and not main._restart_armed
		and main.gameover.retry_button.disabled, label + ": result guard is closed")
	_key_tap(KEY_SPACE)
	main.gameover.retry_button.pressed.emit()
	_check(main.state == main.State.GAME_OVER, label + ": key and actual button cannot bypass guard")
	main._over_started_at = Time.get_ticks_msec() / 1000.0 - main.RESTART_GUARD - 0.01
	main._process(0.0)
	_check(main._restart_armed and not main.gameover.retry_button.disabled,
		label + ": real process clock arms retry after guard fixture")
	_hold_boundary_inputs()
	if difficulty == 0 and mode == 1:
		main.gameover.retry_button.pressed.emit()
	else:
		_key_tap(KEY_SPACE)
	_freeze(main)
	_assert_fresh_run(main, mode, selected_difficulty, label)
	_complete_countdown(main, mode, selected_difficulty, label)


func _assert_fresh_run(node: Node, mode: int, difficulty: int, label: String) -> void:
	var expected_hearts := 1 if mode == 1 and difficulty == 1 else 3
	_check(node.state == node.State.COUNTDOWN, label + ": a new retry begins in COUNTDOWN")
	_check(int(node.run_mode) == mode and int(node.challenge_difficulty) == difficulty,
		"%s: mode/difficulty preserved (actual %d/%d, expected %d/%d)" % [
			label, node.run_mode, node.challenge_difficulty, mode, difficulty])
	_check(node.world.challenge_mode == (mode == 1), label + ": actual world Challenge flag matches")
	_check(node.hearts == expected_hearts and node.hud._hearts == expected_hearts
		and node.hud._run_mode == mode and node.hud._challenge_difficulty == difficulty,
		label + ": real HUD difficulty and initial hearts match the selected rules")
	_check(node.hud.visible_heart_count() == (expected_hearts if mode == 1 else 0),
		label + ": rendered hearts are Casual 3 / Hardcore 1 / Endless hidden")
	_check(not node.invincible_mode and not node.fake_cactus_cheat_mode
		and not node.world.invincible_mode and not node.world.force_fake_cacti
		and not node.hud.invincible_status.visible and not node.hud.fake_cactus_status.visible,
		label + ": never-toggled cheats stay off (no cheat-reset policy assumed)")
	_check(node._cheat_progress == 0 and node._boss_cheat_buffer.is_empty(),
		label + ": incomplete cheat commands do not leak into retry")
	_check(is_zero_approx(node.world.score) and is_zero_approx(node.world.distance)
		and is_zero_approx(node.world._elapsed) and node.hud._score == 0 and node.hud._distance == 0,
		label + ": score, distance and world clock are fresh")
	_check(node.rewarded_kilometers == 0 and is_zero_approx(node.hurt_left)
		and not node.challenge_won and not node.hardcore_unlocked_this_run
		and node.challenge_events.is_empty() and node.challenge_music_events.is_empty(),
		label + ": rewards, damage and challenge outcome counters reset")
	_check(node._fake_cactus_touch_count == 0 and not node._touching_fake_cactus
		and not node._fake_cactus_easter_egg_ready and node._ascension_started_at < 0.0
		and not node._ascension_transition_requested and node._ascension_effect == null,
		label + ": fake-cactus and ascension progress reset")
	_check(not node.world.boss_arena and not node.world.quiet_road
		and not node.boss.active and not node.boss.visible and node.boss.phase == 0
		and node.boss.phase_hits == 0 and node.boss.cow_hits_total == 0 and not node.boss.finished
		and not node.player.is_arena_pause_latched(), label + ": Boss fixture cannot leak into retry")
	_check(not node._cutscene_locked and not node._cutscene_used and not node._roar_released
		and not node._road_music_silenced and not node._goose_awakened
		and not node._boss_music_pending and is_equal_approx(node._road_music_fade, 1.0),
		label + ": story and staged-music latches reset")
	_check(is_equal_approx(node._countdown, node.COUNTDOWN_TIME) and node._countdown_started_at < 0.0
		and node._paused_at < 0.0 and node._pause_return == node.State.RUNNING
		and node._freeze_started_at < 0.0 and is_zero_approx(node._freeze_left)
		and node._over_started_at < 0.0 and is_zero_approx(node._over_time),
		label + ": countdown, pause, death and result clocks are fresh")
	_check(node.player.is_alive() and node.player.is_on_ground() and not node.player._controls_enabled
		and is_equal_approx(node.player.position.x, node.PLAYER_X) and not node.world.running
		and not node.world._paused and not get_tree().paused and is_equal_approx(Engine.time_scale, 1.0),
		label + ": countdown has a live horse, gated controls and no paused/hitstop leak")
	_check(not node.hud.boss_label.visible and not node.hud.cow_arrow.visible
		and not node.hud.challenge_notice.visible and not node.hud.death_cause.visible
		and not node.hud.inbound.visible and not node.gameover.visible and not node.pause_panel.visible,
		label + ": previous Boss, warning, result and pause presentation is hidden")
	_assert_boundary_quarantine(label)


func _complete_countdown(node: Node, mode: int, difficulty: int, label: String) -> void:
	if node.state != node.State.COUNTDOWN:
		return
	node._process(0.0)
	_check(node.state == node.State.COUNTDOWN and node.hud.countdown.visible
		and not node.player._controls_enabled, label + ": actual countdown remains a control gate")
	# Accelerate only the clock; the real _process owns COUNTDOWN -> RUNNING.
	node._countdown_started_at = Time.get_ticks_msec() / 1000.0 - node.COUNTDOWN_TIME - 0.01
	node._process(0.0)
	_freeze(node)
	_check(node.state == node.State.RUNNING and int(node.run_mode) == mode
		and int(node.challenge_difficulty) == difficulty and node.world.running
		and node.player._controls_enabled and not node.hud.countdown.visible,
		label + ": actual countdown starts the SAME mode/difficulty")
	_assert_boundary_quarantine(label + ": RUNNING boundary")


func _assert_title(node: Node, label: String, preserve: bool, difficulty := 0) -> void:
	_check(node.state == node.State.TITLE and node.title.visible and not node.hud.visible
		and not node.world.running and not node.player.visible and not get_tree().paused
		and is_zero_approx(node.world.score) and is_zero_approx(node.world.distance),
		label + ": real TITLE with no automatic run")
	if preserve:
		_check(node.run_mode == node.RunMode.CHALLENGE and node.challenge_difficulty == difficulty,
			label + ": non-restart return preserves the selected Challenge context")


func _title_stays_idle(node: Node, label: String) -> void:
	var start := Time.get_ticks_msec()
	var frames := 0
	while Time.get_ticks_msec() - start < 1100 and frames < WAIT_FRAMES:
		node._process(0.0)
		if node.state != node.State.TITLE:
			break
		frames += 1
		await get_tree().process_frame
	_check(frames < WAIT_FRAMES and node.state == node.State.TITLE and not node.world.running
		and is_zero_approx(node.world.distance) and is_zero_approx(node.world.score),
		label + ": stays idle beyond an entire countdown (no stale autostart)")


func _wait_for_fixture_clock_floor() -> void:
	var start := Time.get_ticks_msec()
	var frames := 0
	while Time.get_ticks_msec() < 1100 and frames < WAIT_FRAMES \
			and Time.get_ticks_msec() - start < WAIT_MSEC:
		frames += 1
		await get_tree().process_frame
	_check(Time.get_ticks_msec() >= 1100,
		"bounded startup clock floor permits nonnegative production timer fixtures")


func _await_scene(path: String, previous_id: int, label: String) -> Node:
	var start := Time.get_ticks_msec()
	var frames := 0
	while frames < WAIT_FRAMES and Time.get_ticks_msec() - start < WAIT_MSEC:
		var current: Node = get_tree().current_scene
		if is_instance_valid(current) and current.scene_file_path == path \
				and current.get_instance_id() != previous_id and current.is_node_ready():
			if path == MAIN_PATH:
				_freeze(current)
			_check(true, label + ": fresh current scene arrived within bounded wait")
			return current
		frames += 1
		await get_tree().process_frame
	_check(false, "%s: scene handoff timed out (%d ms, %d frames)" % [
		label, Time.get_ticks_msec() - start, frames])
	return null


func _replace_main(label: String) -> void:
	_neutral_inputs()
	SaveData.hardcore_unlocked = false
	var current: Node = get_tree().current_scene
	var previous_id: int = current.get_instance_id() if is_instance_valid(current) else 0
	var error := get_tree().change_scene_to_packed(MAIN_SCENE)
	_check(error == OK, label + ": independent Main scene load requested")
	if error != OK:
		main = null
		return
	main = await _await_scene(MAIN_PATH, previous_id, label)
	if main != null:
		_assert_title(main, label, false)


func _key_tap(key: int) -> void:
	_key_event(key, true)
	_key_event(key, false)


func _key_event(key: int, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = key
	event.physical_keycode = key
	event.pressed = pressed
	# Publish to Input/the real viewport, never call Main/planet input callbacks.
	Input.parse_input_event(event)
	Input.flush_buffered_events()


func _hold_boundary_inputs() -> void:
	# Physical-state fixture only; no command/signal is emitted to restart a run.
	PadInput._buttons[Vector2i(TEST_PAD, JOY_BUTTON_A)] = true
	PadInput._buttons[Vector2i(TEST_PAD, JOY_BUTTON_B)] = true
	PadInput._triggers[TEST_PAD] = true
	PadInput._axes[TEST_PAD] = Vector2(0.9, 0.0)


func _assert_boundary_quarantine(label: String) -> void:
	if not PadInput._buttons.get(Vector2i(TEST_PAD, JOY_BUTTON_A), false):
		_check(not PadInput.crouch_pressed() and is_zero_approx(PadInput.movement_x()),
			label + ": neutral input remains neutral")
		return
	_check(PadInput._blocked_buttons.has(Vector2i(TEST_PAD, JOY_BUTTON_A))
		and PadInput._blocked_buttons.has(Vector2i(TEST_PAD, JOY_BUTTON_B))
		and PadInput._blocked_triggers.has(TEST_PAD) and PadInput._blocked_sticks.has(TEST_PAD)
		and not PadInput.crouch_pressed() and is_zero_approx(PadInput.movement_x()),
		label + ": held confirm/crouch/trigger/stick are release-to-rearm quarantined")


func _neutral_inputs() -> void:
	for key in [KEY_R, KEY_P, KEY_ENTER, KEY_ESCAPE, KEY_SPACE, KEY_S, KEY_DOWN]:
		_key_event(key, false)
	for button in [JOY_BUTTON_A, JOY_BUTTON_B]:
		var event := InputEventJoypadButton.new()
		event.device = TEST_PAD
		event.button_index = button
		event.pressed = false
		Input.parse_input_event(event)
		Input.flush_buffered_events()
	for axis in [JOY_AXIS_TRIGGER_LEFT, JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y]:
		var event := InputEventJoypadMotion.new()
		event.device = TEST_PAD
		event.axis = axis
		event.axis_value = 0.0
		Input.parse_input_event(event)
		Input.flush_buffered_events()
	Input.action_release("crouch")


func _check(ok: bool, label: String) -> void:
	checks += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])
	if not ok:
		failures.append(label)


func _finish() -> void:
	if _finished:
		return
	_finished = true
	get_tree().paused = false
	Engine.time_scale = 1.0
	_neutral_inputs()
	# Restore the original unlock value, but NEVER restore real persistence paths.
	SaveData.hardcore_unlocked = _saved_hardcore_unlocked
	for key in _saved_progress:
		SaveData.set(key, _saved_progress[key])
	if failures.is_empty():
		print("RUN_MODE_LIFECYCLE_REGRESSION: PASS")
	else:
		for failure in failures:
			push_error(failure)
		print("RUN_MODE_LIFECYCLE_REGRESSION: FAIL (%d / %d checks)" % [failures.size(), checks])
	get_tree().quit(0 if failures.is_empty() else 1)
