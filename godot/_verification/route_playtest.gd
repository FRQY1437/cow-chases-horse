extends Node

const DT := 1.0 / 60.0
const MAIN := preload("res://scenes/main.tscn")

func _ready() -> void:
	_run.call_deferred()

func _run() -> void:
	SaveData.persistence_path = "user://route_records.cfg"
	SaveData.auto_pause_on_focus_loss = false
	var main: Node = MAIN.instantiate()
	add_child(main)
	await get_tree().process_frame
	main.auto_play = true
	var initial_speed := RoadModules.SPEED_INITIAL
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--route-speed="):
			initial_speed = clampf(argument.trim_prefix("--route-speed=").to_float(),
				RoadModules.SPEED_INITIAL, RoadModules.SPEED_MAX)
	var failures := 0
	for mode in [0, 1]:
		for seed in [19, 73, 271, 20260923]:
			Input.action_release("crouch")
			main.world.set_seed(seed)
			main.choose_mode(mode)
			main._apply_state(main.State.RUNNING)
			main.world.speed = initial_speed
			main.set_process(false)
			main.set_physics_process(false)
			main.world.set_physics_process(false)
			main.player.set_physics_process(false)
			var cow_count := 0
			var chaser_overlap := 0
			var prior_cow := false
			var waited := false
			var meter_target := 1900 if mode == 1 else (1600 if initial_speed > 900.0 else 1000)
			for i in 160 * 60:
				if initial_speed >= 1200.0:
					_drive_fast_route(main)
				else:
					main._tick_auto(DT)
				main.world._physics_process(DT)
				for item in main.world.obstacles.get_children():
					if item is Obstacle and item.is_active():
						item._physics_process(DT)
				main.player._physics_process(DT)
				main._physics_process(DT)
				var is_cow: bool = main.world.cow_active()
				if is_cow and not prior_cow:
					cow_count += 1
				prior_cow = is_cow
				waited = waited or main.world.is_cow_waiting()
				var horse_rect := Rect2(340.0, 410.0, 40.0, 60.0)
				if is_cow and main.world.cow_hitbox().intersects(horse_rect):
					for item in main.world.obstacles.get_children():
						if item is Obstacle and item.is_active() and item.kind != Obstacle.Kind.FAKE_CACTUS:
							var rect: Rect2 = item.hitbox()
							if rect.position.x < horse_rect.end.x and rect.end.x > horse_rect.position.x:
								chaser_overlap += 1
				if main.state != main.State.RUNNING or main.world.distance_meters() >= meter_target:
					break
			var road_log: Array = main.world.spawn_log()
			var air_count := road_log.filter(func(entry): return entry.kind == SpawnDirector.KIND_COW).size()
			var caps: int = main.world._caps_violated
			var ok: bool = main.world.distance_meters() >= meter_target and air_count > 0 \
				and cow_count > 0 and chaser_overlap == 0 and caps == 0
			print("ROUTE %s mode=%d seed=%d start_speed=%.0f meters=%d hearts=%d obstacles=%d flying=%d chasers=%d wait=%s overlap=%d caps=%d death=%s" % [
				"PASS" if ok else "FAIL", mode, seed, initial_speed, main.world.distance_meters(), main.hearts, road_log.size(),
				air_count, cow_count, waited, chaser_overlap, caps, main._death_reason])
			failures += 0 if ok else 1
	Input.action_release("crouch")
	main.free()
	get_tree().quit(failures)


## At top speed, delay take-off to carry a single jump across compact cactus groups.
func _drive_fast_route(main: Node) -> void:
	var horse: PlayerHorse = main.player
	var world: WorldScroller = main.world
	var left := horse.position.x - PlayerHorse.BODY_WIDTH * 0.5
	var right := left + PlayerHorse.BODY_WIDTH
	var grounded_eta := INF
	var duck_now := false
	for item in world.obstacles.get_children():
		var hazard := item as Obstacle
		if hazard == null or not hazard.is_active() or hazard.kind == Obstacle.Kind.FAKE_CACTUS:
			continue
		var rect := hazard.hitbox()
		if rect.end.x <= left:
			continue
		if hazard.kind == Obstacle.Kind.FLYING_COW:
			var gap := RoadModules.flying_cow_gap(hazard.position.x) \
				- RoadModules.flying_cow_gap(right + rect.size.x * 0.5)
			duck_now = duck_now or gap / world.speed <= 0.15
		else:
			grounded_eta = minf(grounded_eta, (rect.position.x - right) / world.speed)
	if world.cow_active() and world.cow_hitbox().position.x < right:
		var reach := world._cow_x + left - world.cow_hitbox().end.x
		grounded_eta = minf(grounded_eta,
			RoadModules.chaser_travel_px(world._cow_x, reach) / world.speed)
	if duck_now:
		Input.action_press("crouch")
	else:
		Input.action_release("crouch")
		if horse.is_on_ground() and grounded_eta <= DT * 2.0:
			horse.jump()
