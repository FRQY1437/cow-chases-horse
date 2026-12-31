extends Node
## Diagnostic: replay the solver's witness for ONE compound encounter against the
## real engine, and report where (if anywhere) the two part company.
##
## Usage: set SPEED / CHASER_ON below, or run with `--speed=NNN` as a user arg.
##
## The point is attribution: "it died" is not a finding, but "it died at frame 173
## with the horse at feet=470 and a cactus at x=395" is. Every frame near a hazard
## is printed with the solver's intended action, the engine's posture, and the
## hazard boxes, so a divergence can be read off rather than guessed at.

var SPEED := 320.0
var CHASER_ON := true
var CHASER_MS := 2600.0
var SCORE := 0.0

var main: Node = null
var player = null
var world = null

var _plan: Array = []
var _slot := 0
var _frame := 0
var _running := false
var _dead_at := -1
var _cause := ""
var _act := ModuleSolver.ACT_NONE
var _entries: Array = []


func _ok(n: String, c: bool, d: String = "") -> void:
	print("  %s  %s  %s" % ["PASS" if c else "FAIL", n, d])


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if args[i] == "--speed" and i + 1 < args.size():
			SPEED = float(args[i + 1])
		if args[i] == "--score" and i + 1 < args.size():
			SCORE = float(args[i + 1])
		if args[i] == "--chaser-ms" and i + 1 < args.size():
			CHASER_MS = float(args[i + 1])
		if args[i] == "--no-chaser":
			CHASER_ON = false
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_physics_priority = -100
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	player = main.player
	world = main.world
	await _run()
	get_tree().quit(0)


func _run() -> void:
	main.world.set_seed(20260923)
	main.start_run()
	var n := 0
	while main.state != main.State.RUNNING and n < 900:
		await get_tree().process_frame
		n += 1
	await get_tree().physics_frame

	print("=== witness replay @ %.0f px/s  chaser=%s(%.0f ms) score=%.0f  world.distance=%.1f ==="
		% [SPEED, CHASER_ON, CHASER_MS, SCORE, world.distance])

	var d: SpawnDirector = world._director
	d.reset(world.distance, SPEED)
	d.set_elapsed(20.0)
	d.set_context(SPEED, 0.0)
	var chaser_x := -RoadModules.CHASER_W
	var chaser_ms := CHASER_MS
	d.set_chaser_state(CHASER_ON, chaser_x, chaser_ms)
	# `_distance_now` is set by `solve_with_plan`'s own conversion, but the walk's
	# starting speed and score come from `set_context`.
	d.set_context(SPEED, SCORE)

	var entries := []
	var at := 700.0
	entries.append(_e(RoadModules.K_COW, at, 0.0))
	at += RoadModules.net_clear(RoadModules.K_COW, RoadModules.K_CACTUS, SPEED, 0.0,
		0.0, false) + RoadModules.COW_W * 0.5 + RoadModules.CACTUS_HIT_W * 0.5
	entries.append(_e(RoadModules.K_CACTUS, at, 52.0))
	at += RoadModules.net_clear(RoadModules.K_CACTUS, RoadModules.K_CACTUS, SPEED,
		0.0, 0.0, false) + RoadModules.CACTUS_HIT_W
	entries.append(_e(RoadModules.K_CACTUS, at, 55.0))
	at += RoadModules.net_clear(RoadModules.K_CACTUS, RoadModules.K_COW, SPEED, 0.0,
		0.0, false) + RoadModules.CACTUS_HIT_W * 0.5 + RoadModules.COW_W * 0.5
	entries.append(_e(RoadModules.K_COW, at, 0.0))

	for e in entries:
		print("  hazard kind=%d arrival=%.1f -> screen x %.1f"
			% [int(e["kind"]), float(e["distance"]),
				RoadModules.PLAYER_X + float(e["distance"]) - world.distance])

	var solved := d.solve_with_plan(entries, world.distance, SPEED, SCORE)
	_ok("solver found a route", bool(solved["ok"]))
	if not bool(solved["ok"]):
		return
	_plan = solved["plan"]

	# Replay the witness with the SAME initial state the solver was given.
	d.planning_enabled = false
	for e in entries:
		var kind := Obstacle.Kind.CACTUS if int(e["kind"]) == RoadModules.K_CACTUS \
			else Obstacle.Kind.FLYING_COW
		var o: Obstacle = world._pool.acquire(WorldScroller.OBSTACLE_SCENE)
		world._pool.ensure_parent(o, world.obstacles)
		o.position.x = RoadModules.PLAYER_X + (float(e["distance"]) - world.distance)
		o.threat_id = 0
		o.cactus_vis = float(e["cactus_vis"])
		o.setup(kind, SPEED, world.ground_y, world.flying_cow_clearance())
		if not o.recycled.is_connected(world.recycle):
			o.recycled.connect(world.recycle)

	player.revive()
	player.set_controls_enabled(true)
	world.speed = SPEED
	world.score = SCORE
	world._cow_active = CHASER_ON
	world._cow_x = chaser_x
	world._cow_elapsed_ms = chaser_ms
	_slot = 0
	_frame = 0
	_dead_at = -1
	_cause = ""
	_act = ModuleSolver.ACT_NONE
	_entries = entries
	_engine_cow = []
	_seed_cow_x = chaser_x
	_seed_cow_ms = chaser_ms
	_running = true
	while _running:
		await get_tree().physics_frame

	print("")
	print("  RESULT died_at_frame=%d (%.3f s) alive=%s cause=%s"
		% [_dead_at, float(maxi(_dead_at, 0)) / 60.0, player.is_alive(), _cause])
	_compare_chaser()


## Compare the solver's predicted chaser x, frame by frame, against what the real
## engine produced.
##
## This is the decisive measurement for "the solver said yes and the engine said
## no": either the two models of the chaser drift apart (a real defect in one of
## them), or they agree and the divergence is in the harness.
func _compare_chaser() -> void:
	if _engine_cow.is_empty():
		return
	print("")
	print("  --- chaser model comparison (solver vs engine) ---")
	var dt := 1.0 / 60.0
	var cx := _seed_cow_x
	var cms := _seed_cow_ms
	var sp := SPEED
	var sc := SCORE
	var worst := 0.0
	var worst_f := -1
	var first_bad := -1
	for f in _engine_cow.size():
		sp = RoadModules.advance_speed(sp, sc, dt)
		sc += RoadModules.SCORE_PER_SECOND * dt
		cms += dt * 1000.0
		cx = ModuleSolver.chaser_step_raw(cx, cms, sp, dt)
		var ex := float(_engine_cow[f])
		var d := absf(cx - ex)
		if d > worst:
			worst = d
			worst_f = f
		if d > 1.0 and first_bad < 0:
			first_bad = f
	print("    frames compared      : %d" % _engine_cow.size())
	print("    worst |solver-engine|: %.3f px at frame %d" % [worst, worst_f])
	print("    first divergence >1px: frame %d" % first_bad)
	if first_bad >= 0:
		var i := maxi(0, first_bad - 3)
		for f in range(i, mini(first_bad + 4, _engine_cow.size())):
			print("      f%03d engine=%.2f" % [f, float(_engine_cow[f])])


var _engine_cow: Array = []
var _seed_cow_x := 0.0
var _seed_cow_ms := 0.0


func _e(kind: int, distance: float, vis: float) -> Dictionary:
	return {
		"kind": kind, "distance": distance,
		"cost": 1.0 if kind == RoadModules.K_CACTUS else 1.5,
		"cactus_top": RoadModules.real_cactus_top(vis) if kind \
			== RoadModules.K_CACTUS else RoadModules.COW_TOP,
		"cactus_vis": vis,
		"collider_w": RoadModules.real_cactus_w(vis) if kind \
			== RoadModules.K_CACTUS else RoadModules.COW_W,
		"id": 0,
	}


func _physics_process(_delta: float) -> void:
	if not _running:
		return
	var want := _act
	if _slot < _plan.size() and int(_plan[_slot]["frame"]) <= _frame + 1:
		want = int(_plan[_slot]["act"])
		_slot += 1
	# HOLD THE COMMITMENT, exactly as `ModuleSolver.successors` does: a slot means
	# "commit to this action for COMMIT_FRAMES frames", not for one. Applying a
	# crouch for a single frame and dropping back to ACT_NONE releases the stance,
	# and the horse stands up in the middle of the duck.
	_act = want
	_engine_cow.append(world._cow_x)

	# Trace every frame where anything is within 300 px of the player, plus all of
	# the first 40 frames, so the run-up and the contact are both visible.
	var near := ""
	var closest := 1e9
	for c in world.obstacles.get_children():
		var o := c as Obstacle
		if o == null or not o.is_active():
			continue
		var b: Rect2 = o.hitbox()
		closest = minf(closest, absf(b.position.x - RoadModules.PLAYER_X))
		if absf(o.position.x - RoadModules.PLAYER_X) < 300.0:
			near += " k%d[%.0f..%.0f y%.0f..%.0f]" % [int(o.kind), b.position.x,
				b.end.x, b.position.y, b.end.y]
	var cow := ""
	if world.cow_active():
		var cb: Rect2 = world.cow_hitbox()
		cow = " COW[%.0f..%.0f]" % [cb.position.x, cb.end.x]
	if _frame < 40 or near != "" or cow != "":
		print("    f%03d want=%2d feet=%.1f duck=%s ground=%s%s%s"
			% [_frame, want, player.position.y, player.is_ducking(),
				player.is_on_ground(), near, cow])

	_apply(want)
	if not player.is_alive() and _dead_at < 0:
		_dead_at = _frame
		_cause = _attribute()
		# A death is only useful if the frame that caused it is readable, so the
		# final state is printed in full: the action the solver asked for, the
		# posture that was actually in force, and the box that overlapped.
		print("    DEATH f%03d want=%2d cause=%s feet=%.1f duck=%s grounded=%s"
			% [_frame, want, _cause, player.position.y, player.is_ducking(),
				player.is_on_ground()])
		var pb: Rect2 = player.hitbox()
		print("      player box [%.2f..%.2f] x [%.2f..%.2f]"
			% [pb.position.x, pb.end.x, pb.position.y, pb.end.y])
		for c in world.obstacles.get_children():
			var o := c as Obstacle
			if o != null and o.is_active() and pb.intersects(o.hitbox()):
				var ob: Rect2 = o.hitbox()
				print("      overlapping hazard kind=%d [%.2f..%.2f] x [%.2f..%.2f]"
					% [int(o.kind), ob.position.x, ob.end.x, ob.position.y,
						ob.end.y])
		if world.cow_active() and pb.intersects(world.cow_hitbox()):
			var cb: Rect2 = world.cow_hitbox()
			print("      overlapping CHASER [%.2f..%.2f] x [%.2f..%.2f]"
				% [cb.position.x, cb.end.x, cb.position.y, cb.end.y])
		# What did the solver think this frame's posture would be?
		print("      solver index at death: slot=%d/%d" % [_slot, _plan.size()])
		_running = false
		return
	_frame += 1
	# The horizon mirrors what the witness actually covers: stop once the last
	# hazard has been passed. Chasing an indefinite "survives for ever" claim would
	# blame the solver for a later chaser sweep it never warranted.
	var last_d := 0.0
	for e in _entries:
		last_d = maxf(last_d, float(e["distance"]))
	if _frame > int((last_d / maxf(SPEED, 1.0)) * 60.0) + 30 or _frame > 1200:
		_running = false


## Which hazard is the horse actually inside at the moment of death?
func _attribute() -> String:
	var pb: Rect2 = player.hitbox()
	for c in world.obstacles.get_children():
		var o := c as Obstacle
		if o != null and o.is_active() and pb.intersects(o.hitbox()):
			return "cactus" if o.kind == Obstacle.Kind.CACTUS else "flying_cow"
	if world.cow_active() and pb.intersects(world.cow_hitbox()):
		return "chaser"
	return "unknown"


func _apply(act: int) -> void:
	match act:
		ModuleSolver.ACT_JUMP:
			if player.is_on_ground():
				player.jump()
			Input.action_release("crouch")
		ModuleSolver.ACT_CROUCH:
			Input.action_press("crouch")
		_:
			Input.action_release("crouch")
