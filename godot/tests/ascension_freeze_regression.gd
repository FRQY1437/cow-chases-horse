extends Node
## Live-frame regression, not a manual zero-delta simulation or a test-owned freeze.
## Suggested invocation: Godot --headless --fixed-fps 60 --path godot
##   res://tests/ascension_freeze_regression.tscn [-- --repro-only]
## This runner stays a root sibling while the actual current Main is replaced.

const MAIN_SCENE := preload("res://scenes/main.tscn")
const PLANET_PATH := "res://scenes/fake_cactus_planet.tscn"
const DT := 1.0 / 60.0
const OBSERVE_MSEC := 420
const WAIT_MSEC := 2000
const FRAME_LIMIT := 100000
const SUITE_MSEC := 14000

var main: Node
var cactus: Obstacle
var fake: Obstacle
var flying: Obstacle
var dummy: Sprite2D
var bound_tween: Tween
var failures: Array[String] = []
var checks := 0
var _started_msec := 0
var _finished := false
var _render_delta_sum := 0.0
var _physics_delta_sum := 0.0
var _normal_modes: Dictionary = {}
var _saved_progress: Dictionary = {}


func _enter_tree() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_started_msec = Time.get_ticks_msec()
	for key in ["best_score", "best_distance_meters", "runs_played", "total_distance",
			"hardcore_unlocked", "colorblind_mode"]:
		_saved_progress[key] = SaveData.get(key)
	# Redirect every write channel BEFORE Main exists; leave them isolated at exit.
	var output := "res://_verification/ascension_freeze_%d" % Time.get_ticks_usec()
	var error := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(output))
	if error != OK:
		failures.append("cannot create isolated persistence directory: " + error_string(error))
	SaveData.persistence_path = output.path_join("save.cfg")
	SaveData.audio_persistence_path = output.path_join("audio.cfg")
	SaveData.accessibility_persistence_path = output.path_join("accessibility.cfg")
	SaveData.audio_fallback_persistence_path = ""
	SaveData.records_fallback_persistence_path = ""
	SaveData.accessibility_fallback_persistence_path = ""
	L10n.persistence_path = output.path_join("language.cfg")
	L10n.fallback_persistence_path = ""


func _ready() -> void:
	_run.call_deferred()


func _process(delta: float) -> void:
	_render_delta_sum += delta
	if not _finished and Time.get_ticks_msec() - _started_msec > SUITE_MSEC:
		_check(false, "suite exceeded its 14-second wall-clock watchdog")
		_finish()


func _physics_process(delta: float) -> void:
	_physics_delta_sum += delta


func _run() -> void:
	if not failures.is_empty():
		_finish()
		return
	SaveData.load_data()
	SaveData.auto_pause_on_focus_loss = false
	SaveData.screen_reader_enabled = false
	SaveData.earcons_enabled = false
	SaveData.hardcore_unlocked = false
	SaveData.set_colorblind_mode(SaveData.Colorblind.HIGH_CONTRAST)
	L10n.set_language("zh_CN", false)
	_neutral_keys()
	main = MAIN_SCENE.instantiate()
	get_tree().root.add_child(main)
	get_tree().current_scene = main
	_check(get_parent() == get_tree().root and main.get_parent() == get_tree().root
		and get_tree().current_scene == main, "persistent runner is the actual Main's root sibling")
	await _frames(3)

	if not await _enter_ascension("live freeze / R"):
		_finish()
		return
	await _observe_ascension("live freeze / R")
	if _finished:
		return
	if OS.get_cmdline_user_args().has("--repro-only"):
		_finish()
		return
	await _restart_interruption()
	if _finished:
		return

	if not await _enter_ascension("live freeze / ESC"):
		_finish()
		return
	await _observe_ascension("live freeze / ESC")
	if _finished:
		return
	await _title_interruption()
	if _finished:
		return

	if not await _enter_ascension("normal planet handoff"):
		_finish()
		return
	await _observe_ascension("normal planet handoff")
	if _finished:
		return
	# Only the final handoff is accelerated. All sampled ascent motion, rotor
	# animation and freeze behavior above came from production's live callbacks.
	main._tick_ascension(main._ascension_started_at + main.ASCENSION_DURATION + 0.01)
	var start := Time.get_ticks_msec()
	var frames := 0
	while not _finished and frames < FRAME_LIMIT and Time.get_ticks_msec() - start < WAIT_MSEC:
		var current: Node = get_tree().current_scene
		if is_instance_valid(current) and current.scene_file_path == PLANET_PATH:
			break
		frames += 1
		await get_tree().process_frame
	var planet: Node = get_tree().current_scene
	_check(is_instance_valid(planet) and planet is FakeCactusPlanet
		and planet.scene_file_path == PLANET_PATH, "completed production ascension reaches actual FakeCactusPlanet")
	_check(is_inside_tree() and get_parent() == get_tree().root and planet != self,
		"runner survives the real Main -> planet scene replacement")
	_check(not get_tree().paused and is_equal_approx(Engine.time_scale, 1.0),
		"planet handoff leaves the engine clock and tree live")
	_finish()


func _enter_ascension(label: String) -> bool:
	_neutral_keys()
	main.choose_mode(main.RunMode.CHALLENGE)
	_check(main.state == main.State.COUNTDOWN and main.run_mode == main.RunMode.CHALLENGE,
		label + ": real Challenge selection starts COUNTDOWN")
	# Focused safe setup BEFORE death. No processing flag is changed by the test,
	# and every actor retains a positive real issued speed throughout observation.
	main._apply_state(main.State.RUNNING)
	main.world.set_seed(18731)
	main.world.speed = 720.0
	cactus = _spawn(Obstacle.Kind.CACTUS, 650.0)
	fake = _spawn(Obstacle.Kind.FAKE_CACTUS, 560.0)
	flying = _spawn(Obstacle.Kind.FLYING_COW, 750.0)
	_check(cactus != null and fake != null and flying != null,
		label + ": production pool issues all three actual obstacle kinds")
	if cactus == null or fake == null or flying == null:
		return false
	# Establish an already-visible road chaser without activating the Boss arena.
	# Its real world._tick_cow owns subsequent motion, animation and detail syncing.
	main.world._cow_active = true
	main.world._cow_departed = false
	main.world._cow_x = 60.0
	main.world._cow_elapsed_ms = 0.0
	main.world._cow.visible = true
	main.world._cow.position = Vector2(60.0, main.GROUND_Y)
	main.world._cow_details.set_chaser_aiming(true)
	main.fx.emit_dust(Vector2(230.0, main.GROUND_Y - 10.0), 3)
	main.fx.shake(0.4, 2.0)
	# Existing external colorblind damage presentation is a safe pre-death fixture,
	# just like the dust/shake above. Its actual autoload owns every subsequent tick.
	A11y._damage_flash = 0.9
	A11y._hearts_seen = main.hearts
	A11y._overlay.sync()
	if not is_instance_valid(dummy):
		dummy = Sprite2D.new()
		dummy.name = "BoundTweenFieldFixture"
		# Deliberately ALWAYS: merely pausing inherited/pausable siblings is not a
		# complete field freeze. Production must temporarily hold this mode too.
		dummy.process_mode = Node.PROCESS_MODE_ALWAYS
		dummy.texture = main.sky._clouds[0].texture
		dummy.scale = Vector2.ONE * 0.12
		main.add_child(dummy)
	if is_instance_valid(bound_tween):
		bound_tween.kill()
	dummy.position = Vector2(220.0, 260.0)
	bound_tween = dummy.create_tween()
	bound_tween.tween_property(dummy, "position", Vector2(380.0, 260.0), 20.0)
	var before := _snapshot()
	await _frames(6)
	if _finished:
		return false
	var moving := _snapshot()
	for group in ["cactus", "fake", "flying", "chaser", "sky", "scenery", "ground", "sun", "fx", "bound_tween"]:
		_check(before[group] != moving[group], label + ": " + group + " was already moving before death")
	_check(main.state == main.State.RUNNING and main.player.is_alive(),
		label + ": live warmup remains safe RUNNING gameplay")
	if main.state != main.State.RUNNING or not main.player.is_alive():
		return false

	var initial_hearts: int = main.hearts
	for episode in range(5):
		fake.position.x = main.PLAYER_X + 250.0
		main._physics_process(DT)
		_check(not main._touching_fake_cactus, "%s: episode %d has actual hitbox separation" % [label, episode + 1])
		fake.position.x = main.PLAYER_X
		_check(main.player.hitbox().intersects(fake.hitbox()), label + ": fake contact uses overlapping real hitboxes")
		main._physics_process(DT)
		main._physics_process(DT) # Continuous overlap must not add another episode.
		_check(main._fake_cactus_touch_count == episode + 1,
			"%s: separated real overlap counts exactly %d" % [label, episode + 1])
	_check(main._fake_cactus_easter_egg_ready and main._fake_cactus_touch_count == 5
		and main.player.is_alive() and main.hearts == initial_hearts,
		label + ": five harmless contact episodes arm only the hidden death handoff")
	# Last fixture writes occur BEFORE the actual fatal hit. Preserve live clocks,
	# textures, process callbacks and positive speeds of every on-screen actor.
	fake.position.x = 570.0
	flying.position.x = 710.0
	cactus.position.x = main.PLAYER_X
	main.hearts = 1
	main.hurt_left = 0.0
	_normal_modes.clear()
	_collect_modes(main, _normal_modes)
	_check(cactus.world_speed > 0.0 and fake.world_speed > 0.0 and flying.world_speed > 0.0
		and cactus.is_physics_processing() and fake.is_physics_processing() and flying.is_physics_processing(),
		label + ": live obstacle physics and positive velocities are not neutralized")
	main._physics_process(DT)
	_check(main.state == main.State.DEATH_FREEZE and not main.player.is_alive()
		and main.hearts == 0 and main._death_reason == &"cactus",
		label + ": actual cactus collision causes real fatal Challenge damage")
	if main.state != main.State.DEATH_FREEZE:
		return false
	_key_tap(KEY_SPACE) # Real death-skip input; never call _begin_ascension.
	_check(main.state == main.State.ASCENSION and main._ascension_effect != null
		and not main.player.is_alive(), label + ": physical death skip enters actual ASCENSION")
	return main.state == main.State.ASCENSION


func _observe_ascension(label: String) -> void:
	var baseline := _snapshot() # At entry, BEFORE any subsequent live process tick.
	_check(A11y.colorblind_active() and A11y._overlay.visible
		and A11y.damage_flash() > 0.0 and A11y._overlay.damage_flash > 0.0,
		label + ": real external high-contrast damage ring is visible and mid-fade at entry")
	var horse_position: Vector2 = main.player.position
	var effect: Node2D = main._ascension_effect
	var rotor: Node2D = effect._front_rotor
	var rotor_angle: float = rotor.rotation
	var effect_clock: float = effect._clock
	var effect_progress: float = effect._progress
	var render_start := _render_delta_sum
	var physics_start := _physics_delta_sum
	var physics_frame_start := Engine.get_physics_frames()
	var start := Time.get_ticks_msec()
	var frames := 0
	var drift: Dictionary = {}
	var actors_stayed_visible := true
	while not _finished and is_instance_valid(main) and main.state == main.State.ASCENSION \
			and frames < FRAME_LIMIT and Time.get_ticks_msec() - start < OBSERVE_MSEC:
		await get_tree().process_frame
		frames += 1
		if _finished or not is_instance_valid(main) or main.state != main.State.ASCENSION:
			break
		var current := _snapshot()
		for group in baseline:
			if baseline[group] != current[group] and not drift.has(group):
				drift[group] = _first_change(baseline[group], current[group], String(group))
		actors_stayed_visible = actors_stayed_visible and _actors_visible()
	var elapsed := Time.get_ticks_msec() - start
	_check(is_instance_valid(main) and get_tree().current_scene == main
		and main.state == main.State.ASCENSION and elapsed >= OBSERVE_MSEC
		and elapsed < 1800 and frames < FRAME_LIMIT,
		"%s: bounded ~0.4s live ASCENSION observation precedes 2.4s handoff (%dms / %d render frames)" % [label, elapsed, frames])
	_check(frames >= 2 and Engine.get_physics_frames() > physics_frame_start
		and _render_delta_sum - render_start > 0.001 and _physics_delta_sum - physics_start > 0.001
		and is_equal_approx(Engine.time_scale, 1.0),
		label + ": actual positive process and physics deltas keep ticking (use --fixed-fps 60)")
	for group in baseline:
		_check(not drift.has(group), label + ": nonhorse " + String(group) + " remains exactly frozen"
			+ ("; first drift: " + String(drift[group]) if drift.has(group) else ""))
	_check(actors_stayed_visible and _actors_visible(),
		label + ": actual cactus, fake cactus, flying cow and active chaser stay on screen and visible")
	_check(is_instance_valid(main) and main.player.position.y < horse_position.y
		and main.player.position.x == horse_position.x, label + ": only the horse continues its production ascent")
	_check(is_instance_valid(effect) and effect._clock > effect_clock
		and effect._progress > effect_progress and rotor.rotation != rotor_angle,
		label + ": production horse effect clock, progress and leg rotor remain animated")


func _restart_interruption() -> void:
	var main_id: int = main.get_instance_id()
	_key_tap(KEY_R)
	_check(get_tree().current_scene == main and main.get_instance_id() == main_id
		and main.state == main.State.COUNTDOWN and main.run_mode == main.RunMode.CHALLENGE
		and main.challenge_difficulty == main.ChallengeDifficulty.CASUAL and main.hearts == 3,
		"R interruption starts a fresh same-mode Challenge COUNTDOWN on actual Main")
	_assert_restored("R interruption")
	await _presentation_resumes("R COUNTDOWN")
	await _await_running("R countdown")
	await _fresh_obstacles_resume("R RUNNING")


func _title_interruption() -> void:
	_key_tap(KEY_ESCAPE)
	_check(get_tree().current_scene == main and main.state == main.State.TITLE
		and main.title.visible and not main.world.running and not main.player.visible,
		"ESC interruption returns actual Main to TITLE without a hidden run")
	_assert_restored("ESC interruption")
	await _presentation_resumes("ESC TITLE")
	_check(main.state == main.State.TITLE and not main.world.running,
		"title remains idle while restored field presentation animates")
	main.choose_mode(main.RunMode.CHALLENGE)
	_check(main.state == main.State.COUNTDOWN, "explicit Challenge selection after ESC starts COUNTDOWN")
	await _await_running("ESC -> new countdown")
	await _fresh_obstacles_resume("ESC -> new RUNNING")


func _assert_restored(label: String) -> void:
	_check(not get_tree().paused and is_equal_approx(Engine.time_scale, 1.0)
		and not main.world._paused and main.player.is_physics_processing()
		and main._ascension_effect == null and main._ascension_started_at < 0.0,
		label + ": world, player and ascension cleanup return to normal lifecycle state")
	var current_modes: Dictionary = {}
	_collect_modes(main, current_modes)
	var unrestored: Array[String] = []
	for path in _normal_modes:
		if not current_modes.has(path) or current_modes[path] != _normal_modes[path]:
			unrestored.append(String(path))
	_check(unrestored.is_empty(), label + ": original nonhorse processing modes restore, including pooled actors and bound tween"
		+ ("; " + ", ".join(unrestored) if not unrestored.is_empty() else ""))


func _presentation_resumes(label: String) -> void:
	await _frames(2) # Let Main publish the destination state's ordinary speeds.
	var before := _snapshot()
	await _frames(12)
	var after := _snapshot()
	_check(main.sky.is_processing() and main.scenery.is_processing()
		and main.ground.is_processing() and main.fx.is_processing(),
		label + ": normal presentation callbacks are enabled again")
	for group in ["sky", "scenery", "ground", "sun", "bound_tween"]:
		_check(before[group] != after[group], label + ": " + group + " resumes real presentation ticks")
	_check(A11y._overlay.damage_flash == A11y.damage_flash()
		and A11y._overlay.hearts == main.hearts,
		label + ": external accessibility overlay resumes production visual synchronization")


func _await_running(label: String) -> void:
	var start := Time.get_ticks_msec()
	var frames := 0
	while not _finished and main.state == main.State.COUNTDOWN and frames < FRAME_LIMIT \
			and Time.get_ticks_msec() - start < WAIT_MSEC:
		frames += 1
		await get_tree().process_frame
	_check(main.state == main.State.RUNNING and main.run_mode == main.RunMode.CHALLENGE
		and main.world.challenge_mode and main.world.running and main.world.is_physics_processing()
		and main.player._controls_enabled, label + ": actual wall-clock countdown reaches the same live Challenge RUNNING")


func _fresh_obstacles_resume(label: String) -> void:
	if main.state != main.State.RUNNING:
		return
	# Fresh ordinary issuance must undo any inherited cinematic hold on pooled nodes.
	cactus = _spawn(Obstacle.Kind.CACTUS, 650.0)
	fake = _spawn(Obstacle.Kind.FAKE_CACTUS, 570.0)
	flying = _spawn(Obstacle.Kind.FLYING_COW, 750.0)
	if cactus == null or fake == null or flying == null:
		_check(false, label + ": fresh pooled obstacles available")
		return
	var before := _snapshot()
	await _frames(8)
	var after := _snapshot()
	for group in ["cactus", "fake", "flying", "world"]:
		_check(before[group] != after[group], label + ": " + group + " resumes real world/obstacle animation")
	var fake_details := fake._cactus_details as CactusDetails
	_check(cactus.is_physics_processing() and fake.is_physics_processing() and flying.is_physics_processing()
		and fake_details.is_processing() and fake_details._float_time > 0.0 and flying._anim_time > 0.0
		and cactus.world_speed > 0.0 and fake.world_speed > 0.0 and flying.world_speed > 0.0,
		label + ": all obstacle physics, fake spine drift and flying animation resume normally")
	main.world.recycle_all() # Clean safe fixture before the next independent death.


func _spawn(kind: int, x: float) -> Obstacle:
	main.world._spawn(kind, x)
	for child in main.world.obstacles.get_children():
		var obstacle := child as Obstacle
		if obstacle != null and obstacle.is_active() and obstacle.kind == kind:
			return obstacle
	return null


func _snapshot() -> Dictionary:
	var world: WorldScroller = main.world
	var sky: SkyBackdrop = main.sky
	var ground: ScrollingGround = main.ground
	var fx: FxLayer = main.fx
	var sun: Node2D = main.get_node("SunOverlay")
	return {
		"cactus": _obstacle_snapshot(cactus), "fake": _obstacle_snapshot(fake),
		"flying": _obstacle_snapshot(flying),
		"chaser": {"visual": _visuals(world._cow), "x": world._cow_x,
			"anim": world._cow_anim, "elapsed_ms": world._cow_elapsed_ms,
			"active": world._cow_active, "departed": world._cow_departed,
			"aiming": (world._cow_details as CowCartoonDetails).chaser_aiming},
		"world": {"speed": world.speed, "score": world.score, "distance": world.distance,
			"elapsed": world._elapsed, "cow_next": world._cow_next_at},
		"sky": {"clock": sky._clock, "visual": _visuals(sky)},
		"scenery": _visuals(main.scenery),
		"ground": {"scroll": ground._scroll, "fill_scroll": ground._fill_scroll, "visual": _visuals(ground)},
		"sun": {"clock": float(sun.get("clock")), "visual": _visuals(sun)},
		"fx": {"visual": _visuals(fx), "dust_life": fx._dust_life.duplicate(),
			"dust_velocity": fx._dust_vel.duplicate(), "dust_gravity": fx._dust_gravity.duplicate(),
			"dust_max": fx._dust_max.duplicate(), "dust_size": fx._dust_size.duplicate(),
			"dust_alpha": fx._dust_alpha_start.duplicate(), "dust_next": fx._dust_next,
			"dust_clock": fx._run_dust_clock, "shake": fx._shake, "shake_offset": fx._shake_offset,
			"shake_decay": fx._shake_decay, "hitstop_frames": fx._hitstop_frames_left},
		"bound_tween": {"position": dummy.position, "elapsed": bound_tween.get_total_elapsed_time()},
		"accessibility": {"flash": A11y.damage_flash(), "overlay_flash": A11y._overlay.damage_flash,
			"visible": A11y._overlay.visible, "hearts": A11y._overlay.hearts,
			"cue_kind": A11y._overlay.cue_kind, "cue_eta": A11y._overlay.cue_eta,
			"cue_stage": A11y._overlay.cue_stage, "cue_lane": A11y._overlay.cue_lane},
		# There is no Camera2D in shipped Main. Canvas transforms plus Fx shake are
		# the real camera/presentation state; an added camera is covered by field.
		"camera_canvas": {"canvas": get_viewport().canvas_transform,
			"global_canvas": get_viewport().global_canvas_transform, "main": main.global_transform},
		"field": _visuals(main),
	}


func _obstacle_snapshot(obstacle: Obstacle) -> Dictionary:
	var spines := obstacle._cactus_details as CactusDetails
	var details := obstacle._cow_details as CowCartoonDetails
	return {"visual": _visuals(obstacle), "active": obstacle.is_active(), "speed": obstacle.world_speed,
		"anim": obstacle._anim_time, "previous_hitbox": obstacle.previous_hitbox(),
		"spine_clock": spines._float_time, "detached_spines": spines.detached_spines,
		"spine_roots": spines.spine_roots.duplicate(), "spine_tips": spines.spine_tips.duplicate(),
		"cow_flying": details.flying, "cow_aiming": details.chaser_aiming}


func _visuals(root: Node) -> Dictionary:
	var output: Dictionary = {}
	_collect_visuals(root, output)
	return output


func _collect_visuals(node: Node, output: Dictionary) -> void:
	if node == main.player or node is CanvasLayer:
		return # The ONLY live field actor is horse and its ascension descendants.
	if node is Node2D:
		var visual := node as Node2D
		var value := {"local": visual.transform, "global": visual.global_transform,
			"canvas": visual.get_global_transform_with_canvas(), "visible": visual.visible,
			"modulate": visual.modulate, "self_modulate": visual.self_modulate}
		if visual is Sprite2D:
			var sprite := visual as Sprite2D
			value.merge({"texture": sprite.texture, "offset": sprite.offset, "centered": sprite.centered,
				"region": sprite.region_rect, "frame": sprite.frame, "flip_h": sprite.flip_h, "flip_v": sprite.flip_v})
		if visual is Line2D:
			var line := visual as Line2D
			value.merge({"points": line.points.duplicate(), "color": line.default_color, "width": line.width})
		if visual is Camera2D:
			var camera := visual as Camera2D
			value.merge({"offset": camera.offset, "zoom": camera.zoom, "enabled": camera.enabled})
		output[String(main.get_path_to(node))] = value
	for child in node.get_children():
		_collect_visuals(child, output)


func _collect_modes(node: Node, output: Dictionary) -> void:
	if node == main.player or node is CanvasLayer:
		return
	output[String(main.get_path_to(node))] = node.process_mode
	for child in node.get_children():
		_collect_modes(child, output)


func _actors_visible() -> bool:
	if not is_instance_valid(main):
		return false
	for obstacle in [cactus, fake, flying]:
		if not is_instance_valid(obstacle) or not obstacle.is_active() or not obstacle.is_visible_in_tree() \
				or obstacle.position.x < 0.0 or obstacle.position.x > 800.0 or obstacle.world_speed <= 0.0:
			return false
	return main.world._cow_active and main.world._cow.is_visible_in_tree() \
		and main.world._cow.position.x >= 0.0 and main.world._cow.position.x <= 800.0


func _first_change(before: Variant, after: Variant, path: String) -> String:
	if before is Dictionary and after is Dictionary:
		for key in before:
			if not after.has(key):
				return path + "/" + String(key) + " disappeared"
			if before[key] != after[key]:
				return _first_change(before[key], after[key], path + "/" + String(key))
	return path + ": " + str(before) + " -> " + str(after)


func _frames(count: int) -> void:
	var start := Time.get_ticks_msec()
	for frame in range(count):
		if _finished or Time.get_ticks_msec() - start >= WAIT_MSEC:
			return
		await get_tree().process_frame


func _key_tap(key: int) -> void:
	_key_event(key, true)
	_key_event(key, false)


func _key_event(key: int, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = key
	event.keycode = key
	event.pressed = pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()


func _neutral_keys() -> void:
	for key in [KEY_R, KEY_ESCAPE, KEY_SPACE, KEY_P, KEY_S, KEY_DOWN]:
		_key_event(key, false)
	Input.action_release("jump")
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
	_neutral_keys()
	for key in _saved_progress:
		SaveData.set(key, _saved_progress[key])
	if failures.is_empty():
		print("ASCENSION_FREEZE_REGRESSION: PASS")
	else:
		for failure in failures:
			push_error(failure)
		print("ASCENSION_FREEZE_REGRESSION: FAIL (%d / %d checks)" % [failures.size(), checks])
	get_tree().quit(0 if failures.is_empty() else 1)
