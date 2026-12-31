extends Node
## Real two-mode collision probes: airborne height never bypasses a flying cow.
const DT := 1.0 / 60.0
var main: Node
var checks := 0
var failures: Array[String] = []

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_run.call_deferred()

func _check(ok: bool, label: String) -> void:
	checks += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])
	if not ok:
		failures.append(label)

func _new_run(mode: int) -> void:
	Input.action_release("crouch")
	main.choose_mode(mode)
	main._apply_state(main.State.RUNNING)
	main.set_process(false)
	main.set_physics_process(false)
	main.world.set_physics_process(false)
	main.player.set_physics_process(false)
	main.world._director.planning_enabled = false
	main.world._cow_next_at = 99999.0
	main.invincible_mode = false
	main.world.set_invincible_mode(false)

func _pose(kind: String) -> void:
	var p: PlayerHorse = main.player
	if kind in ["ascent", "apex", "descent"]:
		p.jump()
		var frames := 5 if kind == "ascent" else (20 if kind == "apex" else 27)
		for frame in frames:
			p._physics_process(DT)
	elif kind in ["duck", "duck_jump"]:
		Input.action_press("crouch")
		p._physics_process(DT)
		if kind == "duck_jump":
			p.jump()
			p._physics_process(DT)

func _cow(x: float, speed: float = 0.0) -> Obstacle:
	main.world._spawn(Obstacle.Kind.FLYING_COW, x)
	for child in main.world.obstacles.get_children():
		if child is Obstacle and child.is_active():
			child.set_physics_process(false)
			child.world_speed = speed
			return child as Obstacle
	return null

func _run() -> void:
	SaveData.persistence_path = "res://_verification/high_hazard_test_save.cfg"
	SaveData.audio_persistence_path = "res://_verification/high_hazard_test_audio.cfg"
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	main.set_process(false)
	main.set_physics_process(false)
	for mode in [0, 1]:
		var mode_name := "endless" if mode == 0 else "challenge"
		for posture in ["standing", "ascent", "apex", "descent", "duck", "duck_jump"]:
			_new_run(mode)
			_pose(posture)
			var cow := _cow(380.0)
			_check(cow != null and is_equal_approx(cow.position.y,
					RoadModules.GROUND_H - RoadModules.COW_UNDER) \
					and RoadModules.COW_UNDER < RoadModules.HEAD_LINE_CLEARANCE,
				"%s/%s: actual flying feet sit on the lowered cow flight line" % [mode_name, posture])
			if posture in ["standing", "apex"]:
				_check(not main.player.hitbox().intersects(cow.hitbox()),
					"%s/%s fixture proves ordinary vertical boxes alone would wrongly miss" % [mode_name, posture])
			main._physics_process(DT)
			var safe: bool = posture == "duck"
			var correct: bool = main.player.is_alive() if safe else not main.player.is_alive()
			if mode == 1:
				correct = main.player.is_alive() and main.hearts == (3 if safe else 2)
			_check(correct, "%s/%s: only grounded duck avoids real horizontal cow contact" % [mode_name, posture])
		for posture in ["standing", "ascent", "apex", "descent", "duck_jump"]:
			for x in [700.0, 100.0]:
				_new_run(mode)
				_pose(posture)
				_cow(x)
				main._physics_process(DT)
				_check(main.player.is_alive() and main.hearts == 3,
					"%s/%s: distant x%.0f never hurts just for jumping" % [mode_name, posture, x])
		for posture in ["standing", "apex", "duck"]:
			_new_run(mode)
			_pose(posture)
			var cow := _cow(500.0, 24000.0)
			cow._physics_process(DT) # From x500 to x100: both endpoints miss.
			_check(not main.player.hitbox().intersects(cow.hitbox()),
				"%s/%s: fast cow fixture has no endpoint overlap" % [mode_name, posture])
			main._physics_process(DT)
			var safe: bool = posture == "duck"
			var correct: bool = main.player.is_alive() if safe else not main.player.is_alive()
			if mode == 1:
				correct = main.player.is_alive() and main.hearts == (3 if safe else 2)
			_check(correct, "%s/%s: real fast crossing uses swept x, not endpoint-only y" % [mode_name, posture])
		_new_run(mode)
		var cow := _cow(520.0)
		var seen_frames: Dictionary = {}
		var stable := true
		for frame in 60:
			cow._physics_process(DT)
			seen_frames[cow.sprite.texture.resource_path] = true
			var used: Rect2i = Anchoring.used_rect(cow.sprite.texture)
			var feet: float = cow.position.y + cow.sprite.position.y \
				+ (cow.sprite.offset.y + float(used.end.y)) * cow.sprite.scale.y
			stable = stable and is_equal_approx(feet, RoadModules.GROUND_H - RoadModules.COW_UNDER) \
				and cow.sprite.rotation == 0.0 and used.end.y == 112 \
				and cow._cow_details.flying
		_check(stable and seen_frames.size() == 4,
			"%s: all four wing frames keep fixed feet/head alignment, no bob or pitch" % mode_name)
		_check(absf(cow.hitbox().size.x - RoadModules.COW_W) < 0.01 \
			and absf(cow.hitbox().size.y - (RoadModules.COW_TOP - RoadModules.COW_UNDER)) < 0.01,
			"%s: generator cow body dimensions match the actual obstacle" % mode_name)
		# The new posture-only rule must NOT spread to ground cacti or chasing cows.
		_new_run(mode)
		main.player.jump()
		main.player._physics_process(DT)
		main.world._spawn(Obstacle.Kind.CACTUS, 380.0)
		main._physics_process(DT)
		_check(main.player.is_alive() and main.hearts == 3,
			"%s: cactus ascent grace remains unchanged" % mode_name)
		_new_run(mode)
		_pose("duck")
		main.world._cow_active = true # Focused original ground-chaser body setup.
		main.world._cow_x = 355.0
		main._physics_process(DT)
		_check((not main.player.is_alive()) if mode == 0 else (main.hearts == 2),
			"%s: ducking does not make the original ground chaser harmless" % mode_name)
	Input.action_release("crouch")
	main._apply_state(main.State.TITLE)
	main.free()
	main = null
	await get_tree().process_frame
	await get_tree().process_frame
	if failures.is_empty():
		print("HIGH_HAZARD_REGRESSION: PASS (%d checks)" % checks)
	else:
		for failure in failures:
			push_error(failure)
		print("HIGH_HAZARD_REGRESSION: FAIL (%d/%d checks)" % [failures.size(), checks])
	get_tree().quit(0 if failures.is_empty() else 1)
