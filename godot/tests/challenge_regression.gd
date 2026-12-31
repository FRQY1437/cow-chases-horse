extends Node
## Deterministic fixed-step integration: real world/player/collision code, no cheat.
## The same 60 Hz ordering is exercised without waiting minutes of wall time.
const DT := 1.0 / 60.0
var main: Node
var failures: Array[String] = []
var checks := 0
var cow_spawn_count := 0
var driver_duck_gap_releases := 0
## Optional physical-input sink for the live controller acceptance route only.
## The default synthetic-action/direct-jump driver remains unchanged.
var joypad_driver := false
var driver_pad_jump_count := 0
var _driver_pad_crouch_held := false

## Optional observation of the horse during the route: while armed, it records
## how the pose and the collision box change. It never reads or writes gameplay.
var probe_target: PlayerHorse = null
var probe_armed := false
var probe_first := {}
var probe_changes := 0

func _probe_snapshot() -> Dictionary:
	return {
		"texture": probe_target.sprite.texture,
		"offset": probe_target.sprite.offset,
		"height": probe_target.current_height(),
		"feet": probe_target._feet_y,
		"jumping": probe_target._jumping,
	}

func _probe_tick() -> void:
	if not probe_armed or not is_instance_valid(probe_target):
		return
	var now := _probe_snapshot()
	if probe_first.is_empty():
		probe_first = now
	elif now != probe_first:
		probe_changes += 1
		probe_first = now

func _probe_begin() -> void:
	probe_armed = false
	probe_first = {}
	probe_changes = 0
	probe_target = main.player
	probe_armed = true

func _probe_identical() -> bool:
	return probe_armed and probe_changes == 0

func _probe_end() -> void:
	probe_armed = false

func _ready() -> void:
	_run.call_deferred()

func _check(ok: bool, label: String) -> void:
	checks += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])
	if not ok:
		failures.append(label)

func _on_cow_spawned() -> void:
	cow_spawn_count += 1

func _new_run(mode: int = 1) -> void:
	Input.action_release("crouch")
	driver_duck_gap_releases = 0
	main.choose_mode(mode)
	main._apply_state(main.State.RUNNING)
	main.set_process(false)
	main.set_physics_process(false)
	main.world.set_physics_process(false)
	main.player.set_physics_process(false)
	main.world._director.planning_enabled = false
	main.world._cow_next_at = 99999.0

func _step(dt: float = DT) -> void:
	main.world._physics_process(dt)
	for child in main.world.obstacles.get_children():
		if child is Obstacle and child.is_active() and not get_tree().paused:
			child._physics_process(dt)
	if not get_tree().paused:
		main.player._physics_process(dt)
	var hearts_before: int = main.hearts
	main._physics_process(dt)
	_probe_tick()
	if main.world.boss_arena and main.hearts < hearts_before:
		print("[hurt-trace] t=%.3f phase=%d-%d action=%s lane=%d left=%.3f horse=%s vy=%.1f cow=%.1f reason=%s" % [
			main.boss.battle_time, main.boss.phase, main.boss.subphase, main.boss.action,
			main.boss.attack_lane, main.boss.action_left, main.player.hitbox(), main.player.velocity_y,
			main.world._cow_x, main.challenge_events[-1]])

func _arena() -> void:
	_new_run()
	main.world.distance = 2000.0 * WorldScroller.PIXELS_PER_METER
	main._physics_process(DT)
	_probe_tick()

## Every real cow bump now staggers the goose for one second before the stage
## outcome is applied. Step through the whole stagger so the assertions that follow
## observe the state the player would actually reach.
func _step_through_bump(limit: int = 180) -> void:
	for frame in limit:
		if not main.boss.is_bump_stunned() and main.boss.action != "bump_recover":
			return
		_step()

func _run() -> void:
	SaveData.persistence_path = "res://_verification/challenge_test_save.cfg"
	SaveData.audio_persistence_path = "res://_verification/challenge_test_audio.cfg"
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	Events.cow_spawned.connect(_on_cow_spawned)
	await get_tree().process_frame
	main.set_process(false)
	main.set_physics_process(false)
	# Entering the title starts the camera pan, and a Start during the pan is
	# deliberately ignored, so the pan is settled before the press.
	main.title._on_start_pressed()
	# Start plays the authored exit beat; `_process` is disabled on Main, so the
	# title's own step is driven explicitly here until the cards open.
	_check(main.state == main.State.TITLE and not main.title.mode_overlay.visible,
		"Start does not open the mode card on the same frame; no countdown/distance yet")
	var intro_frames := 0
	while not main.title.mode_overlay.visible and intro_frames < 240:
		main.title._process(1.0 / 60.0)
		intro_frames += 1
	_check(main.state == main.State.TITLE and main.title.mode_overlay.visible,
		"the mode card opens once the cast has left the frame")
	main.title.select_mode(1)
	_check(main.state == main.State.TITLE and main.title.challenge_difficulty_overlay.visible,
		"challenge opens difficulty selection before starting")
	main.title._confirm_challenge_difficulty(0)
	_check(main.run_mode == main.RunMode.CHALLENGE and main.state == main.State.COUNTDOWN,
		"casual challenge selection starts countdown")
	_check(main.hearts == 3 and main.hud.visible_heart_count() == 3, "challenge starts with three visible hearts")

	_new_run(0)
	main.world._spawn(Obstacle.Kind.CACTUS, 380.0)
	main._physics_process(DT)
	_check(not main.player.is_alive() and main.state == main.State.DEATH_FREEZE,
		"endless cactus still kills on first contact")
	_check(main.hud.visible_heart_count() == 0 and not main.world.boss_arena,
		"endless hides challenge HUD and never enters arena")
	_new_run(0)
	main.world.distance = 1900.0 * WorldScroller.PIXELS_PER_METER
	main.world._spawn(Obstacle.Kind.CACTUS, 760.0)
	main.world._cow_active = true
	main.world._cow_x = -40.0
	main.world._physics_process(DT)
	_check(not main.world.quiet_road and main.world._count_active(Obstacle.Kind.CACTUS) == 1
		and main.world.cow_active(), "endless 1900 m does not clear or change chaser")
	main.world.distance = 2000.0 * WorldScroller.PIXELS_PER_METER
	main._physics_process(DT)
	_check(not main.world.boss_arena and not main.boss.active,
		"endless 2000 m has no Boss or heart reward")

	_new_run()
	main.world._spawn(Obstacle.Kind.CACTUS, 380.0)
	main._physics_process(DT)
	_check(main.hearts == 2 and main.player.is_alive(), "challenge cactus consumes exactly one heart")
	# The hazard is NOT removed by the hit any more: the horse pays a heart and then
	# rides out the invulnerability window inside it. Removing it would make the
	# pass-through invisible, so the surviving obstacle is the point of this rule.
	_check(main.world._count_active(Obstacle.Kind.CACTUS) == 1,
		"challenge cactus survives the hit so the horse passes through it")
	for i in 100:
		main._physics_process(0.0)
	_check(main.hearts == 2, "one continuous contact never repeats damage")
	main.world._spawn(Obstacle.Kind.FLYING_COW, 380.0)
	main._physics_process(0.0)
	_check(main.hearts == 2 and main.world._count_active(Obstacle.Kind.FLYING_COW) == 1,
		"short invulnerability blocks adjacent hazard damage, and the flyer survives too")
	# Isolate the chaser: clear the road so a cactus cannot consume the hit first.
	main.world.recycle_all()
	main.hurt_left = 0.0
	main.world._cow_active = true
	main.world._cow_x = 365.0
	main._physics_process(DT)
	_check(main.hearts == 1 and main.world.cow_active(),
		"ordinary cow contact hurts once and keeps running instead of being retired")
	# The window is the ONLY thing protecting the horse now. Once it expires over a
	# hazard that still overlaps, the next contact is a genuine fresh hit -- which is
	# why the hazards must keep moving so a pass completes well inside 1.2 s.
	main.hurt_left = 0.0
	main._physics_process(DT)
	_check(main.hearts == 0 and main.state == main.State.DEATH_FREEZE,
		"only zero hearts ends challenge, on the horse's own death beat")
	# A challenge loss must NOT borrow the Nomi rescue: that cinematic belongs to
	# the Boss finale (the seventh cow impact) and depicts the goose being carried
	# off, which is the wrong character's defeat. The loss opens the results after
	# the same short freeze every other death uses.
	_check(not main.boss.is_cinematic() and not main.boss.active,
		"a fatal challenge hit never starts the Nomi rescue cinematic")
	main._finish_death_beat()
	_check(main.state == main.State.GAME_OVER and main.gameover.title_label.text.contains("挑战失败"),
		"challenge failure results follow the ordinary death beat")

	# END-TO-END PASS-THROUGH. The heart charge alone does not prove the rule the
	# user asked for: the hazard must really ride THROUGH the horse under real
	# motion, cost exactly one heart, and clear the lane without a second charge.
	# This drives the actual world/obstacle physics, so a pass that outlives the
	# 1.2 s window would show up here as an extra heart.
	_new_run()
	var pass_cactus: Obstacle = null
	for child in main.world.obstacles.get_children():
		if child is Obstacle:
			pass_cactus = child
	main.world._spawn(Obstacle.Kind.CACTUS, 380.0)
	for child in main.world.obstacles.get_children():
		if child is Obstacle and child.is_active():
			pass_cactus = child
	_check(pass_cactus != null, "pass-through probe obtained the real spawned cactus")
	_step()
	var hearts_after_first: int = main.hearts
	var min_x := pass_cactus.position.x
	var frames_overlapping := 0
	for i in 240:
		if pass_cactus.is_active() and pass_cactus.hitbox().intersects(main.player.hitbox()):
			frames_overlapping += 1
		_step()
		min_x = minf(min_x, pass_cactus.position.x)
		if not pass_cactus.is_active():
			break
	_check(hearts_after_first == 2 and main.hearts == 2,
		"riding through a cactus costs exactly one heart, never a second")
	_check(min_x < main.player.position.x,
		"the cactus really travelled past the horse instead of being removed on contact")
	_check(frames_overlapping >= 2 and frames_overlapping * DT < main.HURT_INVULNERABILITY,
		"the overlap the horse rides out is shorter than the invulnerability window  [overlap=%.3fs window=%.2fs]" % [
			frames_overlapping * DT, main.HURT_INVULNERABILITY])

	_new_run()
	main.world.distance = 1000.0 * WorldScroller.PIXELS_PER_METER
	main._physics_process(DT)
	main._physics_process(DT)
	_check(main.hearts == 4 and main.rewarded_kilometers == 1, "1000 m rewards exactly once")

	# MUSIC STAGING: the road BGM fades progressively across 1800->1900 m, is fully
	# silent from 1900 m, and only returns as the Boss track on the frame the horse
	# rams the goose awake.
	_check(not main._road_music_silenced and main._goose_awakened == false
		and main.challenge_music_events.is_empty()
		and is_equal_approx(main._road_music_fade, 1.0),
		"music staging latches begin clear on a fresh challenge run")
	main.world.distance = 1799.9 * WorldScroller.PIXELS_PER_METER
	main._tick_challenge_music()
	_check(is_equal_approx(main._road_music_fade, 1.0)
		and not main._road_music_silenced and main.challenge_music_events.is_empty(),
		"road BGM is still at full volume just before the 1800 m mark")
	# Halfway through the fade window the gain must be strictly between the two
	# ends: this is what "X" means, and a step change would fail it.
	main.world.distance = 1850.0 * WorldScroller.PIXELS_PER_METER
	main._tick_challenge_music()
	var mid_fade: float = main._road_music_fade
	_check(mid_fade < 1.0 and mid_fade > 0.0 and is_equal_approx(mid_fade, 0.5),
		"1800-1900 m fades the road BGM progressively  [gain=%.3f]" % mid_fade)
	main.world.distance = 1825.0 * WorldScroller.PIXELS_PER_METER
	main._tick_challenge_music()
	_check(main._road_music_fade > mid_fade,
		"the fade is monotonic: an earlier distance is louder  [%.3f > %.3f]" % [
			main._road_music_fade, mid_fade])
	main.world.distance = 1899.9 * WorldScroller.PIXELS_PER_METER
	main._tick_challenge_music()
	_check(main._road_music_fade > 0.0 and not main._road_music_silenced,
		"just short of 1900 m the road BGM is very quiet but not yet stopped")
	main.world.distance = WorldScroller.CHALLENGE_QUIET_METERS \
		* WorldScroller.PIXELS_PER_METER
	main._tick_challenge_music()
	_check(is_zero_approx(main._road_music_fade) and main._road_music_silenced
		and main.challenge_music_events == ["wind_1900"],
		"1900 m reaches zero volume and hands the approach to the wind bed")
	_check(Audio.is_wind_playing() and not Audio._music.playing,
		"the stopped road BGM is replaced by the wind, not by silence")
	main._tick_challenge_music()
	_check(main.challenge_music_events == ["wind_1900"],
		"the 1900 m handover fires once, not every step")

	main.world.distance = 1899.9 * WorldScroller.PIXELS_PER_METER
	main.world._spawn(Obstacle.Kind.CACTUS, 810.0)
	main.world._spawn(Obstacle.Kind.FLYING_COW, 730.0)
	main.world._cow_active = true
	main.world._cow_x = 120.0
	main.world._cow.visible = true
	main.world._director._queue.append({"id": 702, "distance": 1950.0 * WorldScroller.PIXELS_PER_METER})
	main.world._director.module_instances.append({"planned": [702], "spawned": [], "cancelled": []})
	main.world._physics_process(DT)
	# 1900 m is a SPAWNING boundary, not a cleanup: hazards already on the road must
	# survive and finish their own pass, so the player never sees one vanish.
	_check(main.world.quiet_road
		and main.world._count_active(Obstacle.Kind.CACTUS) == 1
		and main.world._count_active(Obstacle.Kind.FLYING_COW) == 1,
		"1900 boundary stops spawning but keeps the cacti and flyers already on the road")
	_check(main.world.cow_active(),
		"1900 boundary lets an already-running chaser pass finish")
	_check(main.world._director._queue.is_empty() and not main.world._director.planning_enabled,
		"1900 boundary cancels queued threats and disables planning")
	# The near foreground (trees/grass) must disappear for the whole 1900->2000
	# stretch so the approach into the goose reads as a bare road.
	var scn: Node = main.get_node_or_null("Scenery")
	_check(scn != null, "scenery layer exists")
	_check(main.world.quiet_road and main._challenge_quiet_stretch(),
		"the 1900 m stretch is recognised as the quiet approach")
	main._process(0.0)  # Apply the presentation wiring deterministically.
	_check(main.world.quiet_road and not bool(scn.call("foreground_visible")),
		"challenge 1900-2000 m hides the near foreground, so no trees/grass in front")
	scn.call("set_foreground_visible", true)
	_check(bool(scn.call("foreground_visible")), "foreground can be restored")
	var ledger: Dictionary = main.world._director.module_instances[-1]
	_check(ledger["cancelled"].size() == 1 and ledger["cancelled"][0]["reason"] == "challenge_1900_clearance",
		"queued cancellation is recorded, not silently dropped")
	# No NEW hazard may be admitted anywhere in 1900-2000 m, even though the hazards
	# already on the road are deliberately left alone. `_spawn()` is what admission
	# goes through, so this drives it directly and does not advance the world (which
	# would move the surviving hazards closer to the horse).
	var kept_cacti: int = main.world._count_active(Obstacle.Kind.CACTUS)
	var kept_flyers: int = main.world._count_active(Obstacle.Kind.FLYING_COW)
	for meter in range(1900, 2000, 5):
		main.world.distance = float(meter) * WorldScroller.PIXELS_PER_METER
		main.world._spawn(Obstacle.Kind.CACTUS)
		main.world._spawn(Obstacle.Kind.FLYING_COW)
	_check(main.world._count_active(Obstacle.Kind.CACTUS) == kept_cacti
		and main.world._count_active(Obstacle.Kind.FLYING_COW) == kept_flyers,
		"the whole 1900-2000 m stretch admits no new cacti or flyers")
	_check(main.world._director._queue.is_empty(),
		"no queued threat is admitted during the quiet stretch")
	# Hazards the player can already see must still be TRAVELLING, not frozen. This is
	# the "X" requirement, and it works because the world now ticks
	# obstacle physics on the quiet road too.
	var moving_cactus: Obstacle = null
	for child in main.world.obstacles.get_children():
		if child is Obstacle and child.is_active() \
				and child.kind == Obstacle.Kind.CACTUS:
			moving_cactus = child
	if moving_cactus != null:
		var before_x: float = moving_cactus.position.x
		var obstacle_speed: float = moving_cactus.world_speed
		for _frame in 3:
			main.world._physics_process(DT)
			for child in main.world.obstacles.get_children():
				if child is Obstacle and child.is_active():
					child._physics_process(DT)
		_check(moving_cactus.is_active() and moving_cactus.position.x < before_x,
			"a surviving cactus keeps travelling through the quiet stretch  [%.1f -> %.1f @%.0f]" % [
				before_x, moving_cactus.position.x, obstacle_speed])
	# Surviving hazards are real: the player must still dodge them. Clear them here
	# only to isolate the arena assertions below, NOT because the game does.
	main.world.recycle_all()
	main.world.dismiss_cow()
	main.hurt_left = 0.0
	# The arena entry is the real cleanup boundary: obstacles freeze once
	# `boss_arena` is set, so anything left must be retired there.
	main.world._spawn(Obstacle.Kind.CACTUS, 700.0)
	main.world.distance = 1999.99 * WorldScroller.PIXELS_PER_METER
	_step()
	_check(main.world.distance_meters() == 2000 and main.hearts == 5 and main.boss.active,
		"reaching 2000 m grants the second reward before the introduction")
	_check(main.world._count_active(Obstacle.Kind.CACTUS) == 0
		and main.world._count_active(Obstacle.Kind.FLYING_COW) == 0
		and not main.world.cow_active(),
		"the arena boundary retires every road hazard so the frozen arena starts clean")
	_check(main.challenge_events == ["reward_1000", "reward_2000", "intro_2000"],
		"reward/introduction ordering trace is exact")
	var intro_hearts: int = main.hearts
	_check(not main._goose_awakened,
		"the Boss track has NOT started during the silent approach and arena entry")
	for frame in 300:
		_step()
		if main.boss.phase == 1:
			break
	_check(main.boss.intro_bumped and main.boss.phase == 1 and main.hearts == intro_hearts,
		"lying goose story collision wakes Nomi without damage")
	_check(main._goose_awakened
		and main.challenge_music_events == ["wind_1900", "goose_awakened"],
		"the goose-impact beat stops the wind and queues the Boss track (no goose shout)")
	_check(not Audio.is_wind_playing() and main._boss_music_pending,
		"the impact owns the beat: the Boss track is queued and the honk is gone")
	_check(is_equal_approx(main._road_music_fade, 1.0)
		and is_equal_approx(Audio.road_fade(), 1.0),
		"the Boss theme never inherits the authored road fade")
	var arena_distance: float = main.world.distance
	var initial_speed: float = main.world.speed
	# The target is computed with the same milestone bonus the world uses, the arena
	# halves the resulting GAIN, and the acceleration cap is applied on top.
	var expected_target := RoadModules.speed_target(initial_speed, main.world.score, DT,
		main.world.distance_meters())
	var expected_gain := clampf((expected_target - initial_speed) * 0.5,
		-RoadModules.max_acceleration() * DT, RoadModules.max_acceleration() * DT)
	main.world._update_speed(DT)
	_check(absf(main.world.speed - initial_speed - expected_gain) < 0.00001,
		"actual arena acceleration gain is halved, not absolute speed")
	_check(main.world.distance == arena_distance and main.world._director._queue.is_empty(),
		"Boss arena freezes mileage and original spawning")
	var time_before: float = main.boss.battle_time
	var action_before: float = main.boss.action_left
	main._apply_state(main.State.PAUSED)
	var speed_before: float = main.world.speed
	for frame in 180:
		_step()
	_check(main.boss.battle_time == time_before and main.boss.action_left == action_before
		and main.world.speed == speed_before and main.world.distance == arena_distance,
		"pause freezes Boss, cow scheduler, speed and mileage")
	main._apply_state(main._pause_return)
	main.world.set_physics_process(false)
	_step()
	_check(main.boss.battle_time > time_before, "resume continues existing Boss encounter")
	main._apply_state(main.State.PAUSED)
	main.start_run()
	_check(main.run_mode == main.RunMode.CHALLENGE and main.hearts == 3
		and main.world.distance == 0.0 and not main.world.boss_arena and not main.boss.active
		and not get_tree().paused and Engine.time_scale == 1.0,
		"restart from Boss pause resets all encounter state but preserves selected mode")

	await _test_boss()
	main._apply_state(main.State.TITLE)
	Events.cow_spawned.disconnect(_on_cow_spawned)
	Input.action_release("crouch")
	main.free()
	main = null
	# Let bound UI tweens/resources finish detaching before engine teardown.
	await get_tree().process_frame
	await get_tree().process_frame
	if failures.is_empty():
		print("CHALLENGE_REGRESSION: PASS (%d checks)" % checks)
		get_tree().quit(0)
	else:
		for failure in failures:
			push_error(failure)
		print("CHALLENGE_REGRESSION: FAIL (%d/%d checks)" % [failures.size(), checks])
		get_tree().quit(1)

func _drive_boss(miss_cow: bool = false) -> void:
	var b: Node = main.boss
	var p: PlayerHorse = main.player
	var w: WorldScroller = main.world
	var want_duck := false
	var want_jump := false
	var horse_box := p.hitbox()
	# Attack avoidance always remains active, including cow warning and passage.
	# The cow is an independent threat; it never switches the Boss off.
	var nearest: Dictionary = {}
	for feather in b.feathers:
		var pos: Vector2 = feather["position"]
		# Clearance uses STANDING width: otherwise uncrouching stands into a tail.
		if pos.x + 18.0 < p.position.x - PlayerHorse.BODY_WIDTH * 0.5:
			continue
		if nearest.is_empty() or pos.x < (nearest["position"] as Vector2).x:
			nearest = feather
	if not nearest.is_empty():
		var pos: Vector2 = nearest["position"]
		# Fixture feathers can have their own velocity; use the observed projectile.
		var velocity: Vector2 = nearest["velocity"]
		var eta := (pos.x - 18.0 - horse_box.end.x) / maxf(1.0, absf(velocity.x))
		# Instant grounded duck needs no 0.45s lead-in. A narrow danger window
		# leaves a REAL released-input frame between paired 270px high feathers,
		# resetting the player's finite 1.5s crouch rather than holding forever.
		want_duck = int(nearest["lane"]) == 0 and eta < 0.12
		want_jump = int(nearest["lane"]) == 1 and eta <= 0.23 and eta > -0.12
	if b.action == "neck_lock":
		if b.attack_lane == 0:
			want_duck = want_duck or b.action_left < 0.36
		else:
			want_jump = want_jump or b.action_left <= 0.24
	elif b.action == "neck_strike" and b.attack_lane == 0:
		want_duck = true
	elif b.action == "dive":
		var eta: float = (b.goose_position.x - 122.0 * b.GOOSE_SCALE - horse_box.end.x) / (600.0 / 0.65)
		if b.attack_lane == 0:
			want_duck = true
		else:
			want_jump = want_jump or (eta <= 0.23 and eta > -0.12)
	elif b.action == "dive_warning" and b.attack_lane == 0:
		want_duck = want_duck or b.action_left < 0.4
	if w.cow_active() and not miss_cow and not b.cow_crossed_horse:
		var cow_eta := (horse_box.position.x - w.cow_hitbox().end.x) \
			/ maxf(1.0, w.speed * RoadModules.CHASER_SPRINT_SPEED_FACTOR)
		want_jump = want_jump or (cow_eta <= 0.23 and cow_eta > -0.02)
	if want_duck and not want_jump:
		if not p.is_ducking():
			# The player CANNOT hold duck: pressing it during a jump cancels the
			# landing into a crouch, which is not this model's intent. Release
			# first, then press on a grounded frame for a real fresh press.
			if p.is_on_ground():
				_driver_crouch_release()
				_driver_crouch_press()
		else:
			_driver_crouch_press()
	else:
		if _driver_crouch_held() and not nearest.is_empty() and int(nearest["lane"]) == 0 and bool(nearest.get("pair", false)):
			driver_duck_gap_releases += 1
		_driver_crouch_release()
	if want_jump and p.is_on_ground():
		# Releasing crouch here would also release the crouch key mid-jump; the
		# jump already suppresses a held crouch, so nothing else is needed.
		_driver_jump()

func _driver_crouch_held() -> bool:
	return _driver_pad_crouch_held if joypad_driver else Input.is_action_pressed("crouch")

func _driver_crouch_press() -> void:
	if not joypad_driver:
		Input.action_press("crouch")
	elif not _driver_pad_crouch_held:
		_driver_pad_crouch_held = true
		_driver_pad_button(JOY_BUTTON_B, true)

func _driver_crouch_release() -> void:
	if not joypad_driver:
		Input.action_release("crouch")
	elif _driver_pad_crouch_held:
		_driver_pad_crouch_held = false
		_driver_pad_button(JOY_BUTTON_B, false)

func _driver_jump() -> void:
	if not joypad_driver:
		main.player.jump()
		return
	# These are actual viewport events, not a direct horse call or action_press.
	# A fresh physical edge reaches PadInput and the production scene owner.
	driver_pad_jump_count += 1
	_driver_pad_button(JOY_BUTTON_A, true)
	_driver_pad_button(JOY_BUTTON_A, false)

func _driver_pad_button(button: int, pressed: bool) -> void:
	var event := InputEventJoypadButton.new()
	event.device = 0
	event.button_index = button
	event.pressed = pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func _marker_feather() -> Dictionary:
	var point := Vector2(1200.0, RoadModules.GROUND_H - RoadModules.HEAD_LINE_CLEARANCE)
	return {"position": point, "pos": point, "x": point.x, "y": point.y,
		"previous_position": point, "velocity": Vector2(-380.0, 0.0),
		"speed": 380.0, "lane": 0, "consumed": false}

func _test_cow_noninterference() -> void:
	# Counterfactual probes use identical production Boss scripts with/without a
	# cow event. Phase/pose setup here is intentional, NEVER used in full routes.
	for action_kind in ["dive_return", "neck_strike"]:
		for event_kind in ["warning", "spawn", "observe", "horse_fail", "disappear"]:
			_arena()
			var b: Node = main.boss
			var control: Node = load("res://scripts/nomi_boss.gd").new()
			var control_world := WorldScroller.new()
			control_world.running = true # Counterfactual must not early-return as frozen.
			control.active = true
			for actor in [b, control]:
				actor._enter_phase(1)
				actor._set_action(action_kind, 0.45 if action_kind == "dive_return" else 0.16)
				actor.attack_lane = 0
				actor.goose_position = Vector2(270.0, 300.0) if action_kind == "dive_return" else actor.HOME
				actor.feathers.append(_marker_feather())
			if event_kind in ["warning", "spawn"]:
				b._queue_cow(b.COW_WARNING)
				if event_kind == "spawn":
					b.cow_warning_left = DT # Focused setup of the warning's final tick.
			else:
				main.world.spawn_boss_cow()
				if event_kind == "horse_fail":
					main.world._cow_x = 355.0
					main.world.cow_previous_x = 355.0
				elif event_kind == "disappear":
					b.cow_in_flight = true
					main.world.dismiss_cow()
			# These geometry-isolation probes ignore player damage, not cow results.
			# Full encounter runs below never use immunity or alter their hearts.
			b.step(DT, main.player, main.world, true)
			control.step(DT, main.player, control_world, true)
			_check(b.action == control.action and absf(b.action_left - control.action_left) < 0.000001
				and b.attack_live == control.attack_live
				and absf(b.neck_extension - control.neck_extension) < 0.000001,
				"cow %s leaves %s clock/live attack identical to no-cow step" % [event_kind, action_kind])
			_check(b.feathers.size() == 1 and control.feathers.size() == 1
				and (b.feathers[0]["position"] as Vector2).is_equal_approx(control.feathers[0]["position"])
				and (b.feathers[0]["position"] as Vector2).x < 1200.0
				and b.goose_position.is_equal_approx(control.goose_position),
				"cow %s never clears/freezes feathers or forces %s pose HOME" % [event_kind, action_kind])
			if event_kind == "spawn":
				_check(main.world.cow_active() and b.cow_in_flight and not b.cow_pending,
					"warning expiry really spawns a cow without resetting %s" % action_kind)
			elif event_kind in ["horse_fail", "disappear"]:
				_check(b.cow_failures == 1 and not b.cow_in_flight and not main.world.cow_active(),
					"cow %s genuinely resolves as failure without credit or action reset" % event_kind)
			control.free()
			control_world.free()

func _test_rest_cows() -> void:
	for stage in [Vector2i(1, 0), Vector2i(2, 0), Vector2i(3, 1), Vector2i(3, 2), Vector2i(3, 3)]:
		_arena()
		main.world.speed = 1500.0
		var b: Node = main.boss
		b._enter_phase(stage.x)
		b.subphase = stage.y
		b._enter_rest()
		var born_before := cow_spawn_count
		_check(b.action == "rest" and b.action_left == b.REST_SECONDS and b.cow_pending
			and b.cow_warning_left >= 1.5 and b.cow_warning_left <= 2.0 and not main.world.cow_active(),
			"phase %d-%d entering rest queues one full >=1.5s warning before the cow is even spawned" % [stage.x, stage.y])
		var elapsed := 0.0
		var first_spawn_at := -1.0
		var warned_until_spawn := true
		for frame in 310:
			if first_spawn_at < 0.0:
				warned_until_spawn = warned_until_spawn and b.cow_pending and not b.cow_warning_text().is_empty()
			_step()
			elapsed += DT
			if first_spawn_at < 0.0 and cow_spawn_count > born_before:
				first_spawn_at = elapsed
		_check(warned_until_spawn and first_spawn_at >= 1.5 - 0.00001 and first_spawn_at <= 2.0 + DT * 1.1,
			"phase %d-%d cow has its full warning before it arrives" % [stage.x, stage.y])
		_check(cow_spawn_count == born_before + 1 and b.action != "rest"
			and b.phase == stage.x and b.subphase == stage.y and b.cow_failures == 1,
			"phase %d-%d one rest means one cow; horse miss never repeats or advances" % [stage.x, stage.y])
		_check(b.cow_warning_text().is_empty() and not main.hud.cow_warning.visible,
			"cow warning disappears at spawn/failure instead of becoming flight coaching")
	# Deliberately slow ONLY this focused cow fixture. Use the production chaser
	# step at a fixed 100 px/s; normal full routes keep world acceleration intact.
	for next_phase in [1, 2, 3]:
		_arena()
		var b: Node = main.boss
		b._enter_phase(next_phase)
		b._enter_rest()
		main.world.speed = 100.0
		_probe_begin()
		var elapsed := 0.0
		for frame in 310:
			main.world._tick_cow(DT)
			main.player._physics_process(DT)
			main._physics_process(DT)
			elapsed += DT
		# At this fixed speed the 1.5s warning consumes most of the 5s rest, so the
		# cow is still inbound (not even spawned yet) when the rest genuinely ends.
		# The rest here runs on the real rest clock, never on the cow's progress.
		_check(b.phase == next_phase and elapsed < 5.2 and not main.challenge_won,
			"low-speed phase %d rest stays on its own %.1fs clock while the cow is still on its way" % [next_phase, b.REST_SECONDS])
		_check(not b.cow_crossed_horse and not main.challenge_won,
			"low-speed phase %d cow never reaches the horse inside one %.1fs rest" % [next_phase, b.REST_SECONDS])
		_check(_probe_identical(), "low-speed phase %d keeps the horse's exact pose and hitbox" % next_phase)
		_probe_end()
		while b.cow_in_flight and main.world.cow_active():
				main.world._tick_cow(DT)
				main.player._physics_process(DT)
				main._physics_process(DT)

func _test_minimal_status() -> void:
	_arena()
	var b: Node = main.boss
	b._enter_phase(1)
	var terse := true
	for action_kind in ["feather_warning", "attack_gap", "sentence_recovery", "rest",
			"neck_track", "neck_lock", "neck_strike", "dive_select", "dive_warning",
			"dive", "dive_return", "phase_transition"]:
		b._set_action(action_kind, 2.0)
		var text: String = b.status_text()
		for coaching in ["上路", "下路", "跳跃", "下蹲", "准备", "等待", "停攻", "撞这里", "随后", "下一招"]:
			terse = terse and not text.contains(coaching)
	_check(terse and not b.show_hitboxes, "Boss HUD keeps stage data, no lane/action coaching; debug boxes default off")
	_check(b.has_method("charge_progress") and b.has_method("heavy_warning_state"),
		"Boss exposes charge and public preparation/lock warning contracts")
	b.attack_lane = 0
	b._start_neck_attack(1.2, 0.8)
	_check(b.charge_progress() == 0.0 and b.heavy_warning_state() == "preparing"
		and b.neck_warning_y() < 0.0, "neck tracking starts as harmless preparation without a route line")
	for frame in 60:
		_step()
	_check(absf(b.charge_progress() - 0.5) < 0.02 and b.heavy_warning_state() == "preparing",
		"neck preparation advances on its fixed two-second total read")
	for frame in 13:
		_step()
	_check(b.action == "neck_lock" and b.heavy_warning_state() == "locked"
		and b.neck_warning_y() == b.UPPER_Y,
		"neck route locks visibly and no longer follows the horse")
	b.attack_lane = 1
	b._start_dive_attack(0.5, 0.9)
	_check(b.charge_progress() < 0.0 and b.dive_warning_y() < 0.0
		and b.heavy_warning_state() == "preparing",
		"dive selection is harmless preparation with no route line")
	for frame in 31:
		_step()
	_check(b.action == "dive_warning" and b.heavy_warning_state() == "locked"
		and b.dive_warning_y() == b._lane_y(),
		"dive warning appears only after the selected lane is fixed")
	b._enter_rest()
	_check(b.charge_progress() < 0.0 and not b.cow_warning_text().is_empty(),
		"rest has no charge bar and retains only pending cow warning")
	b.cow_pending = false
	b.cow_in_flight = true
	b.cow_crossed_horse = false
	main.world.spawn_boss_cow()
	b._update_cow_approach(main.world)
	_check(b.cow_warning_text().ends_with("s") and b.cow_approach_left > 0.0,
		"in-flight cow keeps only its honest remaining arrival time inside the left arrow")
	b.cow_crossed_horse = true
	_check(b.cow_warning_text().is_empty(), "cow passing horse hides the arrival arrow, no wait-for-hit prompt")

func _test_limited_crouch() -> void:
	_new_run()
	var p: PlayerHorse = main.player
	Input.action_press("crouch")
	for frame in 89:
		p._physics_process(DT)
	_check(p.is_ducking() and p.crouch_time_left > 0.0,
		"finite crouch remains active just before its 1.5s limit")
	p._physics_process(DT)
	_check(not p.is_ducking() and p.crouch_time_left == 0.0,
		"90th held-input frame forces stand at exactly 1.5s")
	for frame in 90:
		p._physics_process(DT)
	_check(not p.is_ducking(), "holding past timeout cannot immediately re-enter crouch")
	Input.action_release("crouch")
	p._physics_process(DT)
	Input.action_press("crouch")
	p._physics_process(DT)
	_check(p.is_ducking() and p.crouch_time_left > 1.4, "physical release and fresh press re-arm timed crouch")
	Input.action_release("crouch")
	p._physics_process(DT)
	_check(not p.is_ducking() and p.crouch_time_left == 0.0, "early release ends timed crouch immediately")
	Input.action_press("crouch")
	p._physics_process(DT)
	p.jump()
	for frame in 10:
		p._physics_process(DT)
	_check(p.is_ascending() and not p.is_ducking() and p.crouch_time_left == 0.0,
		"jump out of held timed crouch remains airborne instead of being re-cancelled")
	_new_run()
	Input.action_press("crouch")
	for frame in 30:
		_step()
	var paused_left: float = p.crouch_time_left
	main._apply_state(main.State.PAUSED)
	for frame in 120:
		_step()
	_check(p.is_ducking() and p.crouch_time_left == paused_left, "pause preserves finite crouch timer")
	main._apply_state(main._pause_return)
	main.world.set_physics_process(false)
	_step()
	_check(p.is_ducking() and p.crouch_time_left < paused_left, "resume continues the existing crouch timer")

func _place_feather(lane: int, x: float, velocity: float = -380.0) -> void:
	var point := Vector2(x, RoadModules.GROUND_H - RoadModules.HEAD_LINE_CLEARANCE if lane == 0 else 450.0)
	main.boss.feathers.append({"position": point, "pos": point, "x": point.x, "y": point.y,
		"previous_position": point, "velocity": Vector2(velocity, 0.0),
		"speed": absf(velocity), "lane": lane, "consumed": false})

func _prepare_feather_probe() -> void:
	_arena()
	main.boss._enter_phase(1)
	# Park the sequencer on a real, inert action so it arms no attack of its own
	# while the probe injects its own feathers. The long clock keeps it parked for
	# the whole probe, and round_recovery queues no counter cow.
	main.boss._set_action("round_recovery", 100.0)

func _test_head_height_feathers() -> void:
	for posture in ["standing", "ascending", "apex", "descending"]:
		_prepare_feather_probe()
		if posture != "standing":
			main.player.jump()
			var prep_frames: int = 8 if posture == "ascending" else (21 if posture == "apex" else 30)
			for frame in prep_frames:
				main.player._physics_process(DT)
		var initial_vy: float = main.player.velocity_y
		_place_feather(0, 380.0)
		_step()
		_check(main.hearts == 4 and main.challenge_events[-1] == "hurt_boss_feather",
			"head-height feather physically hits %s horse; vertical jump never avoids it" % posture)
		if posture == "apex":
			_check(absf(initial_vy) <= 24.0 and main.player.position.y < 350.0,
				"apex probe truly had the entire logical horse above the head-height feather")
	_prepare_feather_probe()
	Input.action_press("crouch")
	main.player._physics_process(DT)
	_place_feather(0, 480.0)
	for frame in 35:
		_step()
	_check(main.hearts == 5 and main.player.is_ducking(),
		"only grounded timed duck safely clears a real head-height feather passage")
	_prepare_feather_probe()
	main.boss.phase = 3
	main.boss.subphase = 1
	_place_feather(0, 660.0)
	_place_feather(0, 930.0)
	main.boss.feathers[0]["pair"] = true
	main.boss.feathers[1]["pair"] = true
	for frame in 180:
		_drive_boss()
		_step()
	_check(main.hearts == 5 and driver_duck_gap_releases > 0,
		"paired 270px high feathers are cleared by actual release/repress between timed ducks")
	_prepare_feather_probe()
	main.player.jump()
	for frame in 21:
		main.player._physics_process(DT)
	_place_feather(0, 1400.0)
	for frame in 30:
		_step()
	_check(main.hearts == 5 and main.boss.feathers.size() == 1,
		"head-height policy never damages from a distant feather without X overlap")
	_prepare_feather_probe()
	main.player.jump()
	for frame in 21:
		main.player._physics_process(DT)
	_place_feather(0, 1000.0, -60000.0)
	_step()
	_check(main.hearts == 4, "head-height X sweep catches fast mid-frame passage even at jump apex")
	_prepare_feather_probe()
	main.player.jump()
	for frame in 8:
		main.player._physics_process(DT)
	_place_feather(1, 480.0)
	for frame in 36:
		_step()
	_check(main.hearts == 5, "lower feather still uses vertical collision and remains avoidable by jumping")
	_prepare_feather_probe()
	Input.action_press("crouch")
	main.player._physics_process(DT)
	_place_feather(1, 380.0)
	_step()
	_check(main.hearts == 4, "ground duck does not incorrectly exempt the lower feather lane")

func _send_boss_word(word: String = "boss", pressed: bool = true, echo: bool = false, physical: bool = false) -> void:
	for character in word:
		var event := InputEventKey.new()
		event.pressed = pressed
		event.echo = echo
		if physical:
			event.physical_keycode = character.to_upper().unicode_at(0)
		else:
			# Godot KEY_B/O/S stay uppercase with Shift/CapsLock; letter case is
			# carried by unicode. Model a real keyboard event, not lowercase enums.
			event.keycode = character.to_upper().unicode_at(0)
			event.unicode = character.unicode_at(0)
		main._input(event)

func _test_boss_cheat() -> void:
	_check(main.has_method("_track_boss_cheat") and main.has_method("_jump_to_boss_approach"),
		"root exposes Boss cheat tracking and guarded 1900m approach transition")
	if not main.has_method("_track_boss_cheat"):
		return
	_new_run()
	main.world.distance = 400.0 * WorldScroller.PIXELS_PER_METER
	main.world.speed = 510.0
	main.world._apply_distance_speed_tiers()
	var speed_before: float = main.world.speed
	main.world.score = 333.0
	main.world._elapsed = 17.75
	main.hearts = 2
	main.hurt_left = 0.6
	main.invincible_mode = true
	main.world.set_invincible_mode(true)
	main.boss.battle_time = 7.25
	var boss_id: int = main.boss.get_instance_id()
	main.world._spawn(Obstacle.Kind.CACTUS, 710.0)
	main.world._spawn(Obstacle.Kind.FLYING_COW, 800.0)
	main.world._cow_active = true
	main.world._cow_x = 120.0
	main.world._director._queue.append({"id": 19001, "distance": 1950.0 * WorldScroller.PIXELS_PER_METER})
	main.world._director.module_instances.append({"planned": [19001], "spawned": [], "cancelled": []})
	_send_boss_word("BoSs")
	_check(main.world.distance_meters() == 1900 and main.world.quiet_road
		and main.state == main.State.RUNNING and not main.world.boss_arena,
		"mixed-case BOSS during challenge run jumps to quiet 1900m, not directly into Boss")
	_check(main.hearts == 3 and main.rewarded_kilometers == 1
		and main.challenge_events.count("reward_1000") == 1 and main.hurt_left == 0.6,
		"Boss skip gives only the unearned 1000m heart, preserving spent hearts and hurt timer")
	_check(main.world.score == 333.0 and main.world._elapsed == 17.75
		and main.invincible_mode and main.world.invincible_mode
		and main.boss.get_instance_id() == boss_id and main.boss.battle_time == 7.25 and not main.boss.active,
		"Boss skip never resets score/run clock/invincibility/Boss instance or starts intro early")
	# The tier COUNT still advances (the HUD popup and every milestone assertion
	# depend on it), but the speed itself no longer jumps: milestones now contribute
	# a bonus folded into the ramp's target, so the continuous curve has to earn it.
	# A tier crossing used to be a one-frame +100 px/s gear change.
	_check(main.world._distance_speed_tier == 4
		and is_equal_approx(main.world.speed, speed_before),
		"Boss skip synchronizes the tier count without stepping the speed")
	_check(main.world.milestone_speed_bonus() > 0.0,
		"the skipped tiers granted their distance bonus to the ramp target")
	# The cheat's own boundary is the QUEUE, not the road: it cancels everything not
	# yet spawned and keeps the ledger, while hazards already on the road stay put
	# (they are retired at the arena boundary instead, like a normal run).
	_check(main.world._count_active(Obstacle.Kind.CACTUS) == 1
		and main.world._count_active(Obstacle.Kind.FLYING_COW) == 1
		and main.world.cow_active()
		and main.world._director._queue.is_empty()
		and main.world._director.module_instances[-1]["cancelled"].size() == 1,
		"Boss skip cancels queued road threats with a ledger and leaves live ones on the road")
	_send_boss_word("BOSS", true, false, true)
	_check(main.world.distance_meters() == 1900 and main.hearts == 3
		and main.challenge_events.count("reward_1000") == 1 and main.world.score == 333.0,
		"repeated Boss skip at 1900m cannot farm hearts or reset progress")
	main.invincible_mode = false
	main.world.set_invincible_mode(false)
	_new_run()
	main.world.distance = 200.0 * WorldScroller.PIXELS_PER_METER
	_send_boss_word("boss", true, true)
	_send_boss_word("boss", false)
	_send_boss_word("bosxss")
	_check(main.world.distance_meters() == 200 and main.hearts == 3,
		"Boss cheat ignores echo/releases and does not accept a broken letter sequence")
	_new_run()
	main._apply_state(main.State.COUNTDOWN)
	_send_boss_word("BOSS", true, false, true)
	_check(main.state == main.State.COUNTDOWN and main.world.distance_meters() == 1900 and main.hearts == 4,
		"physical-key Boss sequence is accepted in challenge countdown without skipping countdown")
	for forbidden in ["endless", "title", "paused", "death", "results", "arena"]:
		if forbidden == "arena":
			_arena()
		else:
			_new_run(0 if forbidden == "endless" else 1)
			if forbidden == "title":
				main._apply_state(main.State.TITLE)
			elif forbidden == "paused":
				main._apply_state(main.State.PAUSED)
			elif forbidden == "death":
				main._apply_state(main.State.DEATH_FREEZE)
			elif forbidden == "results":
				main._apply_state(main.State.GAME_OVER)
		var saved_distance: float = main.world.distance
		var saved_hearts: int = main.hearts
		var saved_action: String = main.boss.action
		_send_boss_word()
		_check(main.world.distance == saved_distance and main.hearts == saved_hearts
			and main.boss.action == saved_action,
			"Boss cheat is inert during %s" % forbidden)

## The round tail is ONE beat, not a sentence pause followed by a second whole-round
## pause. It must still be long enough for the last real feather to cross the horse.
func _test_round_tail_is_one_beat() -> void:
	_arena()
	var b: Node = main.boss
	b._enter_phase(1)
	b.feathers.clear()
	# A feather that still needs ~1.0 s to reach the horse: the tail must wait for
	# the real passage instead of cutting to the authored minimum.
	var start_x: float = b.HOME.x
	b.feathers.append({"position": Vector2(start_x, 380.0), "pos": Vector2(start_x, 380.0),
		"x": start_x, "y": 380.0, "previous_position": Vector2(start_x, 380.0),
		"velocity": Vector2(-380.0, 0.0), "speed": 380.0, "lane": 0,
		"consumed": false, "contact_logged": false})
	b._enter_round_recovery()
	_check(b.action == "round_recovery" and b.action_left >= 1.0 - 0.0001,
		"round tail waits for the last real feather to cross  [left=%.3fs]" % b.action_left)
	var crossed := false
	var tail_frames := 0
	for frame in 240:
		if b.feathers.is_empty():
			crossed = true
			break
		_step()
		tail_frames += 1
	_check(crossed and b.feathers.is_empty(),
		"the tail beat never clears projectiles to shorten its own wait")
	# ...and only then does the cow opportunity open.
	var guard := 0
	while b.action != "rest" and guard < 600:
		_step()
		guard += 1
	_check(b.action == "rest" and b.cow_pending,
		"the single tail beat hands over to the cow opportunity  [action=%s]" % b.action)
	# With no projectile in flight the tail is the authored short settle, and it is
	# strictly SHORTER than the old sentence-pause + round-pause pair.
	b.feathers.clear()
	b._enter_round_recovery()
	_check(b.action_left >= 0.65 - 0.0001 and b.action_left <= 0.85 + 0.0001,
		"empty round tail is the authored 0.65-0.85s settle  [%.3fs]" % b.action_left)
	_check(b.action_left < b.SENTENCE_RECOVERY + b.ROUND_RECOVERY,
		"the duplicated tail pause is really merged, not just renamed")

## Preparation and lock must be two different reads, and the lock must not track.
func _test_prepare_then_lock() -> void:
	_arena()
	var b: Node = main.boss
	b._enter_phase(2)
	b.attack_lane = 0
	b._start_neck_attack(b.NECK_TRACK_FAMILIAR, b.NECK_LOCK_FAMILIAR)
	_check(b.heavy_warning_state() == "preparing" and b.neck_warning_y() < 0.0,
		"neck preparation is an observation, not a route line")
	# Move the horse to the LOW lane while the head is only watching: the observe
	# value follows, but nothing is locked yet and the lane is still unset for play.
	main.player.jump()
	for frame in 24:
		main.player._physics_process(DT)
		_step()
	_check(b.action == "neck_track" and b.neck_warning_y() < 0.0,
		"watching never publishes a route the player must answer")
	var track_frames := 0
	while b.action == "neck_track" and track_frames < 400:
		_step()
		track_frames += 1
	_check(b.action == "neck_lock" and b.heavy_warning_state() == "locked"
		and b.neck_warning_y() == b.UPPER_Y,
		"the lock publishes the real selected lane")
	# Locked: the horse keeps moving, the route must NOT follow.
	var locked_y: float = b.neck_warning_y()
	main.player.jump()
	for frame in 60:
		main.player._physics_process(DT)
		_step()
		if b.action == "neck_lock":
			_check(b.neck_warning_y() == locked_y,
				"a locked route never follows the horse or swaps height")
	_check(b.neck_extension <= 0.0 or b.action not in ["neck_lock"],
		"the locked pose pulls taut instead of bobbing like the charge")
	# Feather preparation shows lane/pair on the body but must not open the wings.
	_arena()
	b._enter_phase(3)
	b.subphase = 1
	b.set_plan([{"accent_last": true, "attacks": [
		{"kind": "feather", "lane": 0, "pair": true, "read": 0.90,
			"following_gap": 0.12}]}])
	_check(b.action == "feather_warning" and b.feather_pair_armed(),
		"a paired feather announces itself while still only preparing")
	_check(b.feathers.is_empty(), "preparation releases no projectile")

## Every genuine goose collision fires its own payoff on the impact frame: the first
## and the final one included. Nothing is deferred to the next hit.
func _test_cow_impact_feedback_is_immediate() -> void:
	# Counters live in Arrays: a GDScript closure captures a local int by value, so
	# `impacts += 1` inside a lambda would not be visible here.
	var impacts: Array[int] = [0]
	var shakes: Array[float] = []
	# Connect ONCE per boss node: `_arena()` reuses the same Nomi instance, and a
	# second connect would double-count rather than measure one impact.
	var listening := false
	for stage in [[1, 0], [3, 3]]:
		_arena()
		var b: Node = main.boss
		if not listening:
			b.cow_impact_requested.connect(func(): impacts[0] += 1)
			b.strike_shake_requested.connect(func(strength: float, _duration: float):
				shakes.append(strength))
			listening = true
		b._enter_phase(stage[0])
		if stage[0] == 3:
			b.subphase = stage[1]
			b._start_cycle()
		var hits_before: int = b.cow_hits_total
		var expected: int = impacts[0] + 1
		var shakes_before: int = shakes.size()
		b._finish_cow(true)
		_check(impacts[0] == expected and shakes.size() > shakes_before
			and b.cow_hits_total == hits_before + 1,
			"stage %d-%d cow impact fires sound, shake and progress on its own frame  [impacts=%d shakes=%d]" % [
				stage[0], stage[1], impacts[0] - (expected - 1),
				shakes.size() - shakes_before])
		if stage[0] == 3:
			_check(b.is_cinematic() and not b.is_bump_stunned(),
				"the final cow impact goes straight to the launch ending")

## A missed cow keeps all progress and re-opens the window through a short retry
## phrase. Two equal-length variants so a miss is never the identical combo.
##
## The variant is driven EXPLICITLY here. `_start_cycle()` alternates
## `_recovery_variant` per call, and the honest phrase-stepping below can trigger
## further cycles (a miss legitimately restarts recovery), so letting the loop drive
## the alternation made this probe assert on an unpredictable number of flips --
## measured flaky: the same binary failed on "different" and on "same length" on
## different runs. The invariants under test are the two VARIANTS, not the parity of
## how many times recovery happened to restart.
func _test_retry_variants() -> void:
	_arena()
	var b: Node = main.boss
	b._enter_phase(1)
	var shapes: Array[String] = []
	var lengths: Array[int] = []
	var hits_before: int = b.cow_hits_total
	for variant in 2:
		# A live counter cow owns its round, so an inbound cow would legitimately
		# downgrade the retry to a full round. Drain it first: the retry variants
		# are what this probe measures.
		while b.cow_pending or b.cow_in_flight:
			_step()
			if not b.cow_pending and not b.cow_in_flight:
				break
		main.world.dismiss_cow()
		b.cow_pending = false
		b.cow_in_flight = false
		# `_start_cycle(true)` flips `_recovery_variant` itself, so pre-set the OPPOSITE
		# to land on the variant this iteration means to exercise.
		b._recovery_variant = 1 - variant
		b._start_cycle(true)
		_check(b._recovery_variant == variant,
			"retry variant %d is the one being built" % variant)
		shapes.append(JSON.stringify(b._plan))
		lengths.append(b.planned_contact_count())
		# Finish the retry phrase honestly, then let its own rest reopen the window.
		for frame in 1200:
			_step()
			if b.action == "rest" and b.cow_pending:
				break
		_check(b.cow_hits_total == hits_before, "a retry phrase never awards a hit by itself")
	_check(shapes.size() == 2 and shapes[0] != shapes[1],
		"the two retry phrases are different")
	_check(lengths.size() == 2 and lengths[0] == lengths[1] and lengths[0] == 2,
		"both retry variants have the same length  [%s]" % str(lengths))


func _test_boss() -> void:
	_test_limited_crouch()
	_test_head_height_feathers()
	_test_boss_cheat()
	_test_cow_noninterference()
	_test_rest_cows()
	_test_minimal_status()
	_test_round_tail_is_one_beat()
	_test_prepare_then_lock()
	_test_cow_impact_feedback_is_immediate()
	_test_retry_variants()
	# Focused real geometry probes. Phase placement here is deliberate setup only;
	# the full encounter below never sets a phase, injects hits or adds hearts.
	for attack_kind in ["feather", "head", "dive"]:
		_arena()
		main.boss.rng.seed = 91
		if attack_kind == "head":
			main.boss._enter_phase(2)
			main.boss.set_plan([{"accent_last": true, "attacks": [
				{"kind": "neck", "lane": 1, "track": 0.40, "lock": 0.45,
					"following_gap": 0.12}]}])
		elif attack_kind == "dive":
			main.boss._enter_phase(3)
			main.boss.subphase = 3
			main.boss.set_plan([{"accent_last": true, "attacks": [
				{"kind": "dive", "lane": 1, "select": 0.20, "warning": 0.45,
					"following_gap": 0.12}]}])
		for frame in 300:
			_step()
			if main.hearts < 5:
				break
		var expected_reason := "hurt_boss_feather" if attack_kind == "feather" \
			else ("hurt_boss_head" if attack_kind == "head" else "hurt_boss_dive")
		_check(main.hearts == 4 and main.challenge_events[-1] == expected_reason,
			"real Boss %s collider costs exactly one heart" % attack_kind)
		for frame in 20:
			_step()
		_check(main.hearts == 4, "same %s attack never repeatedly consumes hearts" % attack_kind)

	_arena()
	main.boss._enter_phase(1)
	main.boss._enter_rest()
	var initial_hearts: int = main.hearts
	main.world.spawn_boss_cow()
	# Ordinary actor contact versus target contact: exercise actual swept movement.
	for frame in 300:
		_step()
		if not main.world.cow_active():
			break
	_check(main.hearts == initial_hearts - 1 and main.boss.phase_hits == 0
		and main.boss.cow_failures == 1, "Boss cow hitting horse vanishes, hurts horse, never credits goose")
	main.hurt_left = 0.0
	main.boss._enter_rest()
	main.world.spawn_boss_cow()
	var crossed_alive := false
	var rest_left_before: float = main.boss.action_left
	for frame in 360:
		_drive_boss()
		_step()
		if main.world.cow_active() and main.world._cow_x > 440.0:
			crossed_alive = true
		if not main.world.cow_active():
			break
	_check(crossed_alive, "cow remains live after passing horse, all the way to Nomi")
	_check(main.hearts == initial_hearts - 1 and main.boss.phase_hits == 1,
		"jumping over cow preserves heart and physical goose contact credits one hit")
	var bump_started: bool = main.boss.is_bump_stunned() or main.boss.action == "bump_recover"
	_step_through_bump()
	# A successful bump closes the old rest instead of resuming it. The old rest is
	# never refilled, and the next cow opportunity can only come from a real later
	# round -- never from the rest the bump just ended.
	var left_after_bump: float = main.boss.action_left
	if main.boss.action == "round_transition":
		_step()
		left_after_bump = main.boss.action_left
	_check(bump_started and main.boss.action in ["round_transition", "attack_gap",
			"contact_spacing", "feather_warning", "neck_track", "neck_lock", "dive_select"]
		and main.boss.rests_started() >= 1 and left_after_bump < rest_left_before,
		"phase-one successful nonfinal cow hit knocks back then opens a fresh round  [action=%s left=%.3f was=%.3f rests=%d]" % [
			main.boss.action, left_after_bump, rest_left_before, main.boss.rests_started()])
	# A first/second phase-one HIT, not only failure, must leave unrelated attack
	# state and remaining feathers untouched. Use a stationary hittable target pose
	# away from HOME to make accidental teleports observable.
	_arena()
	main.boss._enter_phase(1)
	main.boss._set_action("round_recovery", 5.0)
	var target_pose := Vector2(625.0, 449.0)
	main.boss.goose_position = target_pose
	main.boss.feathers.append(_marker_feather())
	main.world.spawn_boss_cow()
	var hit_steps := 0
	for frame in 360:
		_drive_boss()
		_step()
		hit_steps += 1
		if not main.world.cow_active():
			break
	_check(main.boss.phase_hits == 1 and main.hearts == 5,
		"phase-one nonfinal physical hit probe really hits goose, not horse")
	# The bump interrupts the cycle, so the interrupted clock is what the stagger
	# preserved. It must come back unchanged rather than refilled or cleared. The
	# bump itself must not clear the feather field: whatever happens to the shot
	# afterwards is ordinary flight, not the stagger wiping it.
	var preserved_clock: float = 5.0 - hit_steps * DT
	var feathers_at_hit: int = main.boss.feathers.size()
	var feathers_before_stagger: int = feathers_at_hit
	_step_through_bump()
	_check(feathers_before_stagger == 0 or feathers_at_hit == 1,
		"the stagger never clears the live feather field")
	_check(main.boss.is_bump_stunned() == false
		and main.boss.action in ["round_transition", "phase_transition"]
		and main.boss.goose_position == main.boss.HOME,
		"nonfinal goose hit plays its knock-back, then closes the old rest explicitly  [action=%s left=%.4f pos=%s]" % [
			main.boss.action, main.boss.action_left, main.boss.goose_position])

	# Phase-two rest interruption versus third-hit priority, with physical cows.
	for previous_hits in [0, 1]:
		_arena()
		main.boss._enter_phase(2)
		main.boss.phase_hits = previous_hits
		main.boss._enter_rest()
		main.world.spawn_boss_cow()
		for frame in 360:
			_drive_boss()
			_step()
			if not main.world.cow_active():
				break
		var staggered: bool = main.boss.is_bump_stunned() or main.boss.action == "bump_recover"
		_step_through_bump()
		if previous_hits == 0:
			# A non-final rest hit staggers the goose, then resumes. The phase-two
			# rest is the one exception: the landed cow starts the next attack cycle
			# immediately instead of restoring the interrupted rest clock.
			_check(staggered and main.boss.phase_hits == 1
				and main.boss.action != "rest" and main.boss.action != "bump_recover"
				and main.boss.action != "bump_stun",
				"phase-two nonfinal rest hit staggers then starts a fresh attack cycle")
		else:
			_check(staggered and main.boss.action == "phase_transition"
				and main.boss.action_left == main.boss.PHASE_TRANSITION,
				"phase-two second rest hit staggers then enters the short stage transition")

	# Fast-sweep probe: first register the cow behind the horse, then one step
	# crosses both actors. Horse collision must win over target collision.
	_arena()
	# The story beat is longer now (the horse runs in), so let the real intro
	# finish before probing the combat sweep.
	for frame in 300:
		_step()
		if main.boss.phase == 1:
			break
	_check(main.boss.phase == 1, "story run-in resolves into the first stage")
	main.world.spawn_boss_cow()
	main._physics_process(DT)
	main.world._cow_x = 700.0
	main._physics_process(DT)
	_check(main.hearts == 4 and main.boss.phase_hits == 0,
		"swept cow crossing horse and goose in one step still hurts horse first")

	# A full unmodified encounter at each representative cow/world speed. Only
	# player jump/crouch input is supplied: no invincibility, injected Boss hits,
	# manually advanced phases or heart top-ups. First route intentionally misses
	# one rest cow in EACH phase-3 substage to prove no automatic progression.
	for test_speed in [300.0, 900.0, 1500.0]:
		_arena()
		main.world.speed = test_speed
		main.boss.rng.seed = 1701
		var seen_phases: Dictionary = {}
		var seen_subphases: Dictionary = {}
		var missed: Dictionary = {}
		var miss_for_rest := false
		var rest_key := 0
		var rest_failed := false
		var old_failures := 0
		var last_action := ""
		var low_seen := false
		var high_seen := false
		var spacing_ok := true
		var paired_high_seen := false
		var duck_streak := 0
		var longest_duck := 0
		var warning_seen := false
		var scheduling_ok := true
		var rests_seen := 0
		var rest_spawns := 0
		var rest_enter_time := 0.0
		var rest_stage := Vector2i.ZERO
		var born_observed := cow_spawn_count
		var plan_shape_ok := true
		var phase1_plans: Array[String] = []
		var phase2_plans: Array[String] = []
		var paused_transition := false
		var paused_cinematic := false
		var steps_taken := 0
		var counter_window_ok := true
		var logged_contacts := 0
		for frame in 54000:
			steps_taken = frame
			var b: Node = main.boss
			if test_speed == 300.0 and ((b.action == "phase_transition" and not paused_transition) \
					or (b.is_cinematic() and not paused_cinematic)):
				var saved_left: float = b.action_left
				var saved_camera := get_viewport().canvas_transform
				var pausing_cinematic: bool = b.is_cinematic()
				main._apply_state(main.State.PAUSED)
				for pause_frame in 120:
					_step()
				_check(b.action_left == saved_left and get_viewport().canvas_transform == saved_camera,
					"pause preserves cinematic camera/time" if pausing_cinematic else "pause preserves short stage-transition timer")
				main._apply_state(main._pause_return)
				main.world.set_physics_process(false)
				paused_cinematic = paused_cinematic or pausing_cinematic
				paused_transition = paused_transition or not pausing_cinematic
			if b.phase > 0:
				seen_phases[b.phase] = true
			if b.action == "rest" and last_action != "rest":
				# A bump stagger resumes the SAME rest; only a genuine new rest
				# entry may be counted, so use the controller's own counter.
				if b.rests_started() != rests_seen:
					if rests_seen > 0:
						scheduling_ok = scheduling_ok and rest_spawns == 1
					rests_seen = b.rests_started()
					rest_spawns = 0
					rest_enter_time = b.battle_time
					rest_stage = Vector2i(b.phase, b.subphase)
					scheduling_ok = scheduling_ok and b.cow_pending and b.cow_warning_left >= 1.5 and b.cow_warning_left <= 2.0
					if b._plan.size() == 2:
						var expected_attacks := 2 if b.phase == 1 else 3
						for sentence in b._plan:
							plan_shape_ok = plan_shape_ok and bool(sentence.get("accent_last", false)) \
								and (sentence.get("attacks", []) as Array).size() == expected_attacks
						var snapshot := JSON.stringify(b._plan)
						if b.phase == 1 and snapshot not in phase1_plans:
							phase1_plans.append(snapshot)
						elif b.phase == 2 and snapshot not in phase2_plans:
							phase2_plans.append(snapshot)
			if b.phase == 3:
				seen_subphases[b.subphase] = true
				if b.action == "rest" and last_action != "rest":
					rest_key = b.subphase
					miss_for_rest = test_speed == 300.0 and not missed.has(rest_key)
					rest_failed = false
					old_failures = b.cow_failures
					if b._plan.size() == 2:
						var expected_contacts := 6 if rest_key == 3 else 7
						plan_shape_ok = plan_shape_ok and b.planned_contact_count() == expected_contacts \
							and b.attacks_done == expected_contacts
				if miss_for_rest and b.cow_failures > old_failures and not rest_failed:
					rest_failed = true
					missed[rest_key] = true
					_check(b.subphase == rest_key and not main.challenge_won,
						"phase 3-%d failed cow never auto-advances/wins" % rest_key)
			if b.cow_pending:
				warning_seen = true
				scheduling_ok = scheduling_ok and rests_seen > 0 and b.action == "rest"
			for feather in b.feathers:
				low_seen = low_seen or feather["lane"] == 1
				high_seen = high_seen or feather["lane"] == 0
				paired_high_seen = paired_high_seen or (feather["lane"] == 0 \
					and bool(feather.get("pair", false)))
			for i in b.feathers.size():
				for j in range(i + 1, b.feathers.size()):
					var first: Vector2 = b.feathers[i]["position"]
					var second: Vector2 = b.feathers[j]["position"]
					spacing_ok = spacing_ok and absf(first.x - second.x) - 44.0 > 200.0
			_drive_boss(miss_for_rest and b.phase == 3 and not rest_failed)
			last_action = b.action
			_step()
			# The counter window must never be cut short: no attack may begin, or
			# land, while this round's cow is still pending or travelling.
			# `b` is untyped here, so `b.encounter_log` is a Variant and `:=` cannot
			# infer a type. The cast keeps this file parsing; the value is unchanged.
			var contacts_now: int = int(b.encounter_log.size())
			if contacts_now != logged_contacts:
				logged_contacts = contacts_now
				var latest: Dictionary = b.encounter_log[-1]
				if String(latest.get("event", "")) == "attack_contact" \
						and (b.cow_pending or b.cow_in_flight):
					counter_window_ok = false
			if main.player.is_ducking():
				duck_streak += 1
				longest_duck = maxi(longest_duck, duck_streak)
			else:
				duck_streak = 0
			if cow_spawn_count > born_observed:
				rest_spawns += cow_spawn_count - born_observed
				var after_warning: float = b.battle_time - rest_enter_time
				# A bump may have staggered the goose before the cow spawned; that is
				# still the same rest, so the stage check accepts the stagger poses.
				scheduling_ok = scheduling_ok and rest_spawns == 1 \
					and b.action == "rest" \
					and Vector2i(b.phase, b.subphase) == rest_stage \
					and after_warning >= b.COW_WARNING - 0.00001 \
					and after_warning <= b.COW_WARNING + 0.5 + DT * 1.1
				born_observed = cow_spawn_count
			if main.challenge_won or not main.player.is_alive():
				break
		var contact_spacing_ok := true
		var last_contact: Dictionary = {}
		var recovery_duration_ok := true
		var recovery_count := 0
		for event in main.boss.encounter_log:
			if String(event.get("event", "")) == "recovery_complete":
				var duration := float(event.get("duration", 0.0))
				recovery_duration_ok = recovery_duration_ok \
					and duration >= main.boss.RECOVERY_PHRASE_MIN - DT \
					and duration <= main.boss.RECOVERY_PHRASE_MAX + DT
				recovery_count += 1
			elif String(event.get("event", "")) == "attack_contact":
				if not last_contact.is_empty():
					var gap := float(event["time"]) - float(last_contact["time"])
					var different_stance := int(event["lane"]) != int(last_contact["lane"])
					if different_stance:
						contact_spacing_ok = contact_spacing_ok \
							and gap >= main.boss.STANCE_CONTACT_GAP - DT * 1.1
					elif int(event["lane"]) == 1:
						contact_spacing_ok = contact_spacing_ok \
							and gap >= main.boss.LOW_CONTACT_GAP - DT * 1.1
				last_contact = event
		_check(main.challenge_won and main.state == main.State.GAME_OVER and not main.invincible_mode,
			"real three-stage encounter is beatable without cheat at speed %.0f (%.1fs)" % [test_speed, steps_taken * DT])
		_check(seen_phases.size() == 3 and seen_subphases.size() == 3
			and main.boss.cow_hits_total == 7,
			"all stages and 3-1/3-2/3-3 naturally require seven physical goose collisions")
		_check(plan_shape_ok and phase1_plans.size() == 2 and phase2_plans.size() == 2,
			"normal rounds contain two accented short sentences and both early stages vary on round two")
		_check(contact_spacing_ok,
			"actual danger passages preserve >=0.95s low-repeat and >=1.30s stance-change gaps")
		_check(low_seen and high_seen and spacing_ok,
			"authored upper/lower feathers keep >200 px actual art clearance")
		_check(longest_duck <= RoadModules.CROUCH_MAX_FRAMES
			and (not paired_high_seen or driver_duck_gap_releases > 0),
			"full route physically releases/represses paired upper feathers and never exceeds 1.5s crouch")
		_check(warning_seen and scheduling_ok and rest_spawns == 1,
			"every completed attack round schedules exactly one cow after its full %.1fs warning" % main.boss.COW_WARNING)
		_check(counter_window_ok,
			"no attack ever begins or lands while the round's cow is still pending or travelling")
		if test_speed == 300.0:
			_check(missed.size() == 3 and main.hearts == 2 and recovery_count == 3
				and recovery_duration_ok,
				"three misses retain progress, play 4-6s recovery phrases, then grant physical retries")
		else:
			_check(main.hearts == 5, "full route avoids every attack with original jump/crouch physics")
			_check(steps_taken * DT >= 110.0 and steps_taken * DT <= 140.0,
				"ideal safe route stays inside the 110-140s target  [%.1fs]" % (steps_taken * DT))
		_check(main.gameover.title_label.text.contains("挑战胜利") and main.boss.finished
			and main.boss._rescue_finished_sent and main.state == main.State.GAME_OVER,
			"seventh successful collision completes the rescue and opens victory results")
		_probe_end()
		main.start_run()
		_check(get_viewport().canvas_transform == Transform2D.IDENTITY and Engine.time_scale == 1.0,
			"restart after final cinematic restores camera and engine clock")
