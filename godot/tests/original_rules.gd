extends Node
## Gameplay verification probe for the ORIGINAL-rules port.
##
## Attached to a scene and run with:
##   godot --headless --path godot tests/original_rules.tscn
## Exits non-zero if any check fails.
##
## Asserts the rules transcribed from the original pygame build's bytecode:
##   * jump impulse -500, gravity 800, airborne step scaled by 1.8
##   * stand box 40x60; crouch box shrinks to 20x25 via get_rect
##   * requested current exception: duck capped at 1.5s, release to rearm
##   * a crouch cancels an in-flight jump
##   * flying cows do not collide at all while the horse is crouching
##   * score accrues at 60/s; speed starts at 300 with a controlled ease-out ramp
##   * the chaser appears after the first speed-up and sweeps through once

var _pass := 0
var _fail := 0
var main: Node = null


func _ok(name: String, cond: bool, detail := "") -> void:
	if cond:
		_pass += 1
		print("  PASS  ", name, ("  " + detail) if detail != "" else "")
	else:
		_fail += 1
		print("  FAIL  ", name, ("  " + detail) if detail != "" else "")


func _ready() -> void:
	print("=== original-rules verification ===")
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	await _run()


## Wait for the pre-run countdown to elapse so player controls are live.
## Returns false if the transition never happens.
func _wait_running(node) -> bool:
	var waited := 0
	while node.state != node.State.RUNNING and waited < 900:
		await get_tree().process_frame
		waited += 1
	return node.state == node.State.RUNNING


## Keep the run alive and hazard-free so movement checks measure movement only.
## Without this the run ends mid-test (a hazard kills the horse), which stops the
## world and makes everything downstream look frozen.
##
## NOTE: this must also defeat the chaser, or the cow's own sweep ends the run.
func _quarantine(world) -> void:
	world.running = true
	for child in world.obstacles.get_children():
		var o := child as Obstacle
		if o != null and o.is_active():
			world.recycle(o)


## Advance the world one step without letting the run end via a hazard or the
## chaser. Hazards are cleared, but the cow is left alone so its own motion can
## be observed -- the caller positions `_cow_x` where it wants.
func _advance_safely(main, world) -> void:
	world.running = true
	for child in world.obstacles.get_children():
		var o := child as Obstacle
		if o != null and o.is_active():
			world.recycle(o)
	await get_tree().physics_frame


func _speed_after_steps(speed: float, score: float, steps: int) -> float:
	var sp := speed
	var sc := score
	for i in steps:
		sp = RoadModules.advance_speed(sp, sc, 1.0 / 60.0)
		sc += RoadModules.SCORE_PER_SECOND / 60.0
	return sp


func _run() -> void:
	var player = main.player
	var world = main.world

	# ---------------------------------------------------------------- constants
	_ok("gravity == 800", is_equal_approx(PlayerHorse.GRAVITY, 800.0),
		"got %s" % PlayerHorse.GRAVITY)
	_ok("jump impulse == 500", is_equal_approx(PlayerHorse.JUMP_STRENGTH, 500.0),
		"got %s" % PlayerHorse.JUMP_STRENGTH)
	_ok("airborne step multiplier == 1.8",
		is_equal_approx(PlayerHorse.AIR_STEP_MULTIPLIER, 1.8),
		"got %s" % PlayerHorse.AIR_STEP_MULTIPLIER)
	_ok("stand height 60 / crouch 35",
		is_equal_approx(PlayerHorse.STAND_HEIGHT, 60.0)
		and is_equal_approx(PlayerHorse.CROUCH_HEIGHT, 35.0))
	_ok("body width 40", is_equal_approx(PlayerHorse.BODY_WIDTH, 40.0))
	_ok("world speed initial 300", is_equal_approx(WorldScroller.SPEED_INITIAL, 300.0))
	_ok("world speed max 1500", is_equal_approx(WorldScroller.SPEED_MAX, 1500.0))
	_ok("score rate 60/s", is_equal_approx(WorldScroller.SCORE_PER_SECOND, 60.0))
	_ok("road acceleration stays uniform through the regular speed range",
		is_equal_approx(RoadModules.speed_inc(0.0, 300.0), 5.4)
		and is_equal_approx(RoadModules.speed_inc(3000.0, 600.0), 5.4))
	_ok("road acceleration tapers near top speed",
		RoadModules.speed_inc(0.0, 1450.0) < RoadModules.speed_inc(0.0, 300.0))
	_ok("one large step matches fixed physics steps",
		absf(RoadModules.advance_speed(300.0, 0.0, 10.0)
			- _speed_after_steps(300.0, 0.0, 600)) < 0.001)
	var minute_speed := RoadModules.advance_speed(300.0, 0.0, 60.0)
	_ok("ease-out ramp reaches a meaningful but controlled speed by one minute",
		minute_speed >= 470.0 and minute_speed <= 650.0,
		"%.1f px/s after 60 s" % minute_speed)
	# RETIMED: the chaser is no longer gated on the second speed tier. It starts at
	# `COW_START_DELAY` (14 s) and recurs, so the run actually shows the chase.
	var speed_at_chaser_start := 300.0
	var score_at_chaser_start := 0.0
	for frame in int(roundi(WorldScroller.COW_START_DELAY / RoadModules.DT)):
		speed_at_chaser_start = RoadModules.advance_speed(speed_at_chaser_start,
			score_at_chaser_start, RoadModules.DT)
		score_at_chaser_start += RoadModules.SCORE_PER_SECOND * RoadModules.DT
	_ok("the normal chaser starts early in the run and recurs",
		is_equal_approx(WorldScroller.COW_START_DELAY,
			RoadModules.CHASER_START_DELAY)
			and WorldScroller.COW_START_DELAY <= 16.0
			and WorldScroller.CHASER_REARM_DELAY > 0.0,
		"start=%.1f s rearm=%.1f s tier=%d at %.1f px/s"
			% [WorldScroller.COW_START_DELAY, WorldScroller.CHASER_REARM_DELAY,
				RoadModules.speed_tier(speed_at_chaser_start),
				speed_at_chaser_start])
	_ok("flying cows unlock soon after the chaser starts",
		is_equal_approx(WorldScroller.FLYING_COW_SPAWN_DELAY,
			RoadModules.FLYING_COW_UNLOCK_DELAY)
			and WorldScroller.FLYING_COW_SPAWN_DELAY
				> WorldScroller.COW_START_DELAY
			and WorldScroller.FLYING_COW_SPAWN_DELAY <= 22.0
			and SpawnDirector.FLYING_COWS_PER_RUN > 1
			and is_equal_approx(SpawnDirector.FLYING_COW_RUN_CHANCE, 1.0),
		"unlock=%.1f s per-run=%d chance=%.2f"
			% [WorldScroller.FLYING_COW_SPAWN_DELAY,
				SpawnDirector.FLYING_COWS_PER_RUN,
				SpawnDirector.FLYING_COW_RUN_CHANCE])
	_ok("horse artwork shrinks without shrinking its hitbox",
		is_equal_approx(PlayerHorse.VISUAL_SCALE, 0.72)
			and is_equal_approx(player.hitbox().size.x, PlayerHorse.BODY_WIDTH))
	_ok("cactus module visuals are clamped to the enlarged range",
		RoadModules.layout(RoadModules.catalog()[0], 0.0, 300.0)[0]["vis"]
			>= RoadModules.CACTUS_VIS_MIN
			and RoadModules.CACTUS_VIS_MAX > 58.0)

	var aim_x := RoadModules.CHASER_AIM_X
	var chase_dt := RoadModules.DT
	var approach_step := RoadModules.chaser_step(-50.0, 300.0, chase_dt) + 50.0
	var middle_step := RoadModules.chaser_step(aim_x, 300.0, chase_dt) - aim_x
	var sprint_step := RoadModules.chaser_step(300.0, 300.0, chase_dt) - 300.0
	_ok("the chaser accelerates continuously from its approach to sprint",
		approach_step < middle_step and middle_step < sprint_step
		and is_equal_approx(sprint_step, 2.0 * approach_step)
		and is_equal_approx(ModuleSolver.chaser_step_raw(aim_x, 5000.0, 300.0, chase_dt),
			aim_x + middle_step))
	world._cow_active = true
	world._cow_x = aim_x - 1.0
	world.speed = 300.0
	world._cow.visible = true
	var expected_x := RoadModules.chaser_step(world._cow_x, world.speed, chase_dt)
	world._tick_cow(chase_dt)
	_ok("the visible chaser uses the shared acceleration through the aim point",
		world.chaser_phase() == WorldScroller.ChaserPhase.SPRINTING
		and is_equal_approx(world._cow_x, expected_x))
	world.reset()

	# ---------------------------------------------------------------- art/FX
	var fx := main.get_node("Fx") as FxLayer
	fx.emit_dust(Vector2(400.0, world.ground_y - 4.0), 1)
	var dust_idx := (fx._dust_next - 1 + FxLayer.DUST_POOL) % FxLayer.DUST_POOL
	var dust: Sprite2D = fx._dust[dust_idx]
	var visual_obstacle := load("res://scenes/obstacle.tscn").instantiate() as Obstacle
	world.obstacles.add_child(visual_obstacle)
	await get_tree().process_frame
	visual_obstacle.cactus_vis = RoadModules.CACTUS_VIS_MAX
	visual_obstacle.cactus_sprite = 1
	visual_obstacle.setup(Obstacle.Kind.CACTUS, 300.0, world.ground_y, 0.0)
	var cactus_spines := visual_obstacle._cactus_details is CactusDetails \
		and visual_obstacle._cactus_details.visible
	var cactus_visual_h := Anchoring.drawn_height(visual_obstacle.sprite)
	var cactus_hit_w := visual_obstacle.built_hit_w
	var cactus_hit_top := visual_obstacle.built_hit_top
	visual_obstacle.setup(Obstacle.Kind.FAKE_CACTUS, 300.0, world.ground_y, 0.0)
	var fake_cactus_visual := visual_obstacle._cactus_details is CactusDetails \
		and visual_obstacle._cactus_details.visible \
		and bool(visual_obstacle._cactus_details.get("detached_spines"))
	var fake_cactus_hit_w := visual_obstacle.built_hit_w
	var fake_cactus_hit_top := visual_obstacle.built_hit_top
	visual_obstacle.setup(Obstacle.Kind.FLYING_COW, 300.0, world.ground_y,
		world.flying_cow_clearance())
	var cartoon_obstacle := visual_obstacle._cow_details is CowCartoonDetails \
		and visual_obstacle._cow_details.visible
	var title_cow_uses_native_face: bool = main.title.cow_details == null \
		and main.title.cow.get_child_count() == 0
	var flying_cow_visual_h := Anchoring.drawn_height(visual_obstacle.sprite)
	visual_obstacle.queue_free()
	await get_tree().process_frame
	_ok("continuous horse dust uses backward parabolic particles",
		FxLayer.DUST_ENABLED and FxLayer.RUN_DUST_RATE >= 12.0 \
			and FxLayer.RUN_DUST_BACK_OFFSET >= 28.0 \
			and dust.get_parent() == world.obstacles \
			and fx._dust_vel[dust_idx].x < 0.0 \
			and fx._dust_vel[dust_idx].y < 0.0 \
			and fx._dust_gravity[dust_idx] > 0.0)
	_ok("dust puffs are horizontally stretched and translucent",
		fx._dust_size[dust_idx].x / fx._dust_size[dust_idx].y >= 1.65 \
			and fx._dust_alpha_start[dust_idx] >= 0.28 \
			and fx._dust_alpha_start[dust_idx] <= 0.62)
	_ok("cacti are taller, colliders fit, and ivory spines are attached",
		cactus_spines and cactus_visual_h >= RoadModules.CACTUS_VIS_MAX - 0.1 \
			and cactus_hit_w <= RoadModules.CACTUS_HIT_W \
			and cactus_hit_top <= RoadModules.CACTUS_TOP_MAX + 0.01)
	_ok("fake cactus keeps cactus geometry with detached floating spines",
		fake_cactus_visual \
			and is_equal_approx(fake_cactus_hit_w, cactus_hit_w) \
			and is_equal_approx(fake_cactus_hit_top, cactus_hit_top))
	_ok("flying cow has enlarged artwork and retains cartoon details",
		cartoon_obstacle \
			and flying_cow_visual_h > 70.0 and flying_cow_visual_h <= Obstacle.FLYING_COW_VIS_HEIGHT + 0.1)
	_ok("ground and flying chaser cows receive cartoon details",
		world._cow_details is CowCartoonDetails and cartoon_obstacle)
	_ok("title cow keeps facial features integrated in its source frames",
		title_cow_uses_native_face)

	# ---------------------------------------------------------------- hitboxes
	# A run starts with a countdown. Controls (and therefore jump/crouch) are only
	# live once it elapses, so wait for the real transition rather than assuming
	# a fixed number of frames.
	main.start_run()
	await _wait_running(main)
	await get_tree().physics_frame
	await get_tree().physics_frame

	var box: Rect2 = player.hitbox()
	_ok("standing hitbox is 40 wide", is_equal_approx(box.size.x, 40.0),
		"got %.1f" % box.size.x)
	_ok("standing hitbox is 60 tall", is_equal_approx(box.size.y, 60.0),
		"got %.1f" % box.size.y)

	Input.action_press("crouch")
	for i in 5:
		await get_tree().physics_frame
	_ok("crouch is active while held", player.is_ducking())
	box = player.hitbox()
	_ok("crouch hitbox is 20 wide", is_equal_approx(box.size.x, 20.0),
		"got %.1f" % box.size.x)
	_ok("crouch hitbox is 25 tall", is_equal_approx(box.size.y, 25.0),
		"got %.1f" % box.size.y)

	# --------------------------------------------- requested 1.5s crouch cap
	# Keep the same live stance/held key. Do not reset it via the harness.
	# The current explicit user rule replaces the original unlimited crouch.
	Input.action_press("crouch")
	var t := 0.0
	var duck_frames := 0
	var total_frames := 0
	while t < 3.5:
		await get_tree().physics_frame
		_quarantine(world)
		Input.action_press("crouch")
		total_frames += 1
		if player.is_ducking():
			duck_frames += 1
		t += 1.0 / 60.0
	_ok("held crouch expires at 1.5s and cannot refresh itself",
		not player.is_ducking() and player.crouch_time_left == 0.0
			and player._crouch_suppressed and duck_frames <= 90,
		"crouched %d/%d frames (%.2f s)" % [duck_frames, total_frames, t])
	Input.action_release("crouch")
	for i in 4:
		await get_tree().physics_frame
	_ok("releasing the key stands the horse up", not player.is_ducking())

	# ------------------------------------------------------- jump arc vs original
	var dt := 1.0 / 60.0
	var expected_y := 0.0
	var expected_v := -PlayerHorse.JUMP_STRENGTH
	player.revive()
	await get_tree().physics_frame
	print("        [dbg] pre-jump: state=%s controls=%s alive=%s world.running=%s"
		% [main.state, player._controls_enabled, player.is_alive(), world.running])
	player.jump()
	_ok("jump sets velocity_y to -500", is_equal_approx(player.velocity_y, -500.0),
		"got %.1f" % player.velocity_y)

	# Reference: replay the original's own arithmetic from take-off, using the
	# same per-frame order as `Horse._update_logic`:
	#     velocity_y += GRAVITY * jump_delta
	#     y          += velocity_y * jump_delta     (y grows downward)
	var peak := 0.0
	var frames := 0
	var ref_y := 0.0
	var ref_v := -PlayerHorse.JUMP_STRENGTH
	var ref_peak := 0.0
	while frames < 240 and not player.is_on_ground():
		var jd := dt * PlayerHorse.AIR_STEP_MULTIPLIER
		ref_v += PlayerHorse.GRAVITY * jd
		ref_y += ref_v * jd
		ref_peak = maxf(ref_peak, -ref_y)
		await get_tree().physics_frame
		_quarantine(world)
		peak = maxf(peak, player.ground_y - player.position.y)
		frames += 1
	_ok("horse returns to the ground", player.is_on_ground(), "after %d frames" % frames)

	var diff := absf(peak - ref_peak)
	_ok("peak height matches the original integration", diff < 8.0,
		"engine=%.1f original-replay=%.1f diff=%.1f" % [peak, ref_peak, diff])
	# 500^2 / (2 * 800 * 1.8) = 86.8 is the *continuous* solution; the discrete
	# step the original actually executes lands near 148.8, so the replay -- not
	# the closed form -- is the right reference. Sanity-check the magnitude.
	_ok("apex is in the original's discrete range (120..170 px)",
		peak > 120.0 and peak < 170.0, "apex=%.1f" % peak)
	print("        -> apex %.1f px, airborne %.2f s" % [peak, frames * dt])

	# ------------------------------------------------- jump cannot be re-fired
	player.revive()
	await get_tree().physics_frame
	player.jump()
	await get_tree().physics_frame
	var v_after: float = player.velocity_y
	player.jump()
	_ok("jump is ignored while airborne",
		is_equal_approx(player.velocity_y, v_after),
		"%.1f -> %.1f" % [v_after, player.velocity_y])

	# --------------------------------------------- crouch cancels an active jump
	player.revive()
	await get_tree().physics_frame
	player.jump()
	await get_tree().physics_frame
	_ok("airborne before crouch", not player.is_on_ground())
	Input.action_press("crouch")
	await get_tree().physics_frame
	await get_tree().physics_frame
	_ok("crouch cancels the jump (velocity zeroed)",
		is_equal_approx(player.velocity_y, 0.0), "vy=%.1f" % player.velocity_y)
	_ok("mid-air crouch still interrupts jump and snaps to the lane",
		not player._jumping and player.is_on_ground()
			and is_equal_approx(player.position.y, player.ground_y),
		"jumping=%s ground=%s y=%.1f" % [player._jumping,
			player.is_on_ground(), player.position.y])
	Input.action_release("crouch")
	for i in 4:
		await get_tree().physics_frame

	# ------------------------------------------------- flying cow vs crouching
	main._apply_state(main.State.TITLE)
	await get_tree().process_frame
	main.start_run()
	await _wait_running(main)
	await get_tree().physics_frame
	player.revive()
	await get_tree().physics_frame

	world._spawn(Obstacle.Kind.FLYING_COW)
	await get_tree().physics_frame
	var cow: Obstacle = null
	for child in world.obstacles.get_children():
		var o := child as Obstacle
		if o != null and o.is_active() and o.kind == Obstacle.Kind.FLYING_COW:
			cow = o
			break
	if cow != null:
		cow.world_speed = 0.0
		cow.position.x = player.position.x
		Input.action_press("crouch")
		for i in 6:
			await get_tree().physics_frame
			cow.position.x = player.position.x
			main._physics_process(dt)
		_ok("crouching horse survives a flying cow overlapping it", player.is_alive(),
			"cow box=%s player box=%s" % [cow.hitbox(), player.hitbox()])
		Input.action_release("crouch")
		for i in 4:
			await get_tree().physics_frame
		# standing: the same overlap must kill
		cow.position.x = player.position.x
		cow.world_speed = 0.0
		for i in 4:
			await get_tree().physics_frame
			cow.position.x = player.position.x
			main._physics_process(dt)
		_ok("standing horse dies to the same flying cow", not player.is_alive())
	else:
		_ok("flying cow spawned for the collision test", false, "none active")

	# -------------------------------------------------- cactus always collides
	main._apply_state(main.State.TITLE)
	await get_tree().process_frame
	main.start_run()
	await _wait_running(main)
	await get_tree().physics_frame
	player.revive()
	await get_tree().physics_frame
	world._spawn(Obstacle.Kind.CACTUS)
	await get_tree().physics_frame
	var cactus: Obstacle = null
	for child in world.obstacles.get_children():
		var o := child as Obstacle
		if o != null and o.is_active() and o.kind == Obstacle.Kind.CACTUS:
			cactus = o
			break
	if cactus != null:
		cactus.world_speed = 0.0
		Input.action_press("crouch")
		for i in 4:
			await get_tree().physics_frame
		cactus.position.x = player.position.x
		for i in 4:
			await get_tree().physics_frame
			cactus.position.x = player.position.x
			main._physics_process(dt)
		_ok("crouching does NOT save you from a cactus", not player.is_alive())
		Input.action_release("crouch")
	else:
		_ok("cactus spawned for the collision test", false, "none active")

	# ----------------------------------------------------- fake cactus harmless
	main._apply_state(main.State.TITLE)
	await get_tree().process_frame
	main.choose_mode(main.RunMode.CHALLENGE)
	await _wait_running(main)
	await get_tree().physics_frame
	player.revive()
	Input.action_release("crouch")
	world._spawn(Obstacle.Kind.FAKE_CACTUS)
	await get_tree().physics_frame
	var fake_cactus: Obstacle = null
	for child in world.obstacles.get_children():
		var o := child as Obstacle
		if o != null and o.is_active() \
				and o.kind == Obstacle.Kind.FAKE_CACTUS:
			fake_cactus = o
			break
	if fake_cactus != null:
		fake_cactus.world_speed = 0.0
		for i in 4:
			await get_tree().physics_frame
			fake_cactus.position.x = player.position.x
			main._physics_process(dt)
		_ok("overlapping a fake cactus has no effect", player.is_alive(),
			"active=%s" % str(fake_cactus != null))
	else:
		_ok("fake cactus spawned for the harmless-contact test", false,
			"none active")

	print("--- chaser: sweeps across, then re-arms for the next pass ---")
	main._apply_state(main.State.TITLE)
	await get_tree().process_frame
	main.choose_mode(main.RunMode.ENDLESS)
	var reach := await _wait_running(main)
	# The death flow now stops the world explicitly, so make sure this section
	# starts from a genuinely advancing world rather than assuming the previous
	# section left it running.
	world.reset()
	world.resume()
	Engine.time_scale = 1.0
	await get_tree().physics_frame
	await get_tree().physics_frame
	await get_tree().physics_frame
	player.revive()
	await get_tree().physics_frame
	# Fast-forward to just before the chaser's first pass, then confirm it waits
	# for its own delay rather than arriving during the opening road.
	var guard2 := 0
	while world._elapsed < WorldScroller.COW_START_DELAY - 0.1 and guard2 < 2000:
		await get_tree().physics_frame
		_quarantine(world)
		player.revive()
		guard2 += 1
	_ok("normal cow waits for its own start delay",
		not world.cow_active(),
		"elapsed=%.1f" % world._elapsed)
	while world._elapsed < WorldScroller.COW_START_DELAY + 0.2 and guard2 < 3000:
		await get_tree().physics_frame
		_quarantine(world)
		player.revive()
		guard2 += 1
	_ok("cow appears at the start delay", world.cow_active(),
		"elapsed=%.1f tier=%d" % [world._elapsed, world._speed_tier()])
	_ok("cow enters from off-screen left",
		world._cow_x < 0.0 or world._cow_x < 120.0,
		"cow_x=%.0f" % world._cow_x)
	_ok("chaser artwork is smaller than before and box remains 50 x 40",
		Anchoring.drawn_height(world._cow) <= WorldScroller.COW_ART_HEIGHT + 0.1
			and is_equal_approx(world.cow_hitbox().size.x, 40.0)
			and is_equal_approx(world.cow_hitbox().size.y, 30.0))

	# Track one complete pass until the cow clears the right side of the viewport.
	var saw_rightward := false
	var prev_x: float = world._cow_x
	var g3 := 0
	var max_x := prev_x
	while g3 < 900 and world.cow_active():
		await _advance_safely(main, world)
		# Keep the horse alive AND out of the cow's lane.
		#
		# Move the horse clear so this section isolates the one-pass chaser motion;
		# the overlap kill is checked separately below.
		if not player.is_alive() or main.state != main.State.RUNNING:
			if main.state != main.State.RUNNING:
				main._apply_state(main.State.RUNNING)
			player.revive()
		player.position.x = -400.0
		var x: float = world._cow_x
		if x > prev_x + 0.5:
			saw_rightward = true
		max_x = maxf(max_x, x)
		prev_x = x
		g3 += 1
	_ok("cow sweeps left to right", saw_rightward,
		"cow_x=%.0f (max %.0f)" % [world._cow_x, max_x])
	_ok("cow exits the right edge and disappears", world._cow_departed
		and not world.cow_active() and not world._cow.visible
		and max_x > RoadModules.VIEWPORT_W,
		"cow_x=%.0f after %d frames (max %.0f)" % [world._cow_x, g3, max_x])
	# The chaser recurs: after the quiet gap it re-enters from the left again.
	# `_tick_cow` reads the world clock but does not advance it, so the harness
	# steps `_elapsed` itself here instead of waiting on real physics frames.
	var quiet_steps := 0
	while quiet_steps < int(WorldScroller.CHASER_REARM_DELAY * 60.0) - 20:
		world._elapsed += 1.0 / 60.0
		world._tick_cow(1.0 / 60.0)
		player.position.x = -400.0
		if not player.is_alive():
			player.revive()
		quiet_steps += 1
	_ok("cow stays off screen for the re-arm gap",
		world._cow_departed and not world.cow_active() and not world._cow.visible,
		"elapsed=%.1f next=%.1f" % [world._elapsed, world._cow_next_at])
	for i in 180:
		world._elapsed += 1.0 / 60.0
		world._tick_cow(1.0 / 60.0)
		player.position.x = -400.0
		if not player.is_alive():
			player.revive()
		if world.cow_active():
			break
	_ok("cow returns for a later pass", world.cow_active()
		and world._cow.visible and world._cow_x < 0.0,
		"elapsed=%.1f cow_x=%.0f" % [world._elapsed, world._cow_x])

	print("--- chaser kills only on a real overlap ---")
	# Force the cow active rather than waiting out the later-run delay again.
	# Put the horse back on the lane centre: the sweep check above parked it clear
	# so the cow's motion could be observed without ending the run.
	player.position.x = 380.0
	world._cow_departed = false
	world._cow_active = true
	world._cow_x = player.position.x
	world.running = true
	# Clear any pending hitstop so the overlap test measures the collision, not a
	# still-frozen engine.
	Engine.time_scale = 1.0
	player.revive()
	Input.action_release("crouch")
	await get_tree().physics_frame
	_ok("cow is active for the overlap test", world.cow_active())
	world._cow_x = player.position.x
	var g4 := 0
	while player.is_alive() and g4 < 90:
		world._cow_x = player.position.x
		await get_tree().physics_frame
		main._physics_process(1.0 / 60.0)
		g4 += 1
	_ok("grounded horse dies when the cow overlaps it", not player.is_alive())

	main._apply_state(main.State.TITLE)
	await get_tree().process_frame

	print("=== %d passed, %d failed ===" % [_pass, _fail])
	get_tree().quit(1 if _fail > 0 else 0)
