extends Node
## Decisive test: run the solver's own plan through the ENGINE, and for each frame
## print the solver's expected state next to the engine's actual state. The first
## frame they diverge localises the remaining bug exactly.

var main: Node = null
var player = null
var world = null
var _done := false


func _ready() -> void:
	get_tree().create_timer(25.0).timeout.connect(func():
		if not _done:
			_done = true
			print("[!] watchdog fired")
			get_tree().quit(1))
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	player = main.player
	world = main.world
	await _run()
	if not _done:
		_done = true
		get_tree().quit(0)


func _run() -> void:
	var speed := 900.0
	var d := SpawnDirector.new()
	d.configure(1)
	d.set_chaser_state(false, -50.0, 0.0)
	var lead := speed * SpawnDirector.LEAD_BASE
	var es := [{"kind": 0, "distance": lead, "cactus_top": 52.0, "cost": 1.0}]
	var res := d.solve_with_plan(es, 0.0, speed, 3000.0)
	var plan: Array = res["plan"]
	print("plan = %s" % str(plan.map(func(p): return "%d@%d" % [int(p["act"]), int(p["frame"])])))

	main._apply_state(main.State.TITLE)
	await get_tree().process_frame
	main.start_run()
	var n := 0
	while main.state != main.State.RUNNING and n < 900:
		await get_tree().process_frame
		n += 1
	world.running = true
	world.speed = speed
	player.revive()
	Input.action_release("crouch")
	await get_tree().physics_frame
	for child in world.obstacles.get_children():
		var o := child as Obstacle
		if o != null and o.is_active():
			world.recycle(o)
	await get_tree().physics_frame
	world._cow_active = false
	world._cow.visible = false
	world._spawn(0, 380.0 + lead)

	# Drive with the plan and compare states.
	var frame_i := 0
	var slot := 0
	var travelled := 0.0
	print("frame | plan_act | engine_state | solver_state_if_followed | engine_hit")
	while frame_i < 90 and player.is_alive():
		await get_tree().physics_frame
		world.speed = speed
		frame_i += 1
		travelled += speed / 60.0
		var acted := -1
		while slot < plan.size() and int(plan[slot]["frame"]) <= frame_i:
			acted = int(plan[slot]["act"])
			match acted:
				0:
					Input.action_release("crouch")
				1:
					Input.action_release("crouch")
					if player.is_on_ground():
						player.jump()
				2:
					Input.action_press("crouch")
			slot += 1
		# engine state description
		var estate := "DUCK" if player.is_ducking() else ("AIR" if not player.is_on_ground() else "G")
		# engine hit?
		var ehit := false
		var pbox: Rect2 = player.hitbox()
		for child in world.obstacles.get_children():
			var o := child as Obstacle
			if o == null or not o.is_active():
				continue
			if pbox.intersects(o.hitbox()):
				ehit = true
		if acted >= 0 or ehit or frame_i >= 68:
			print("%5d | %8d | %-12s | %-24s | %s"
				% [frame_i, acted, estate, "-", str(ehit)])
		if ehit:
			print("   -> ENGINE HIT at frame %d (solver expected impact ~%.0f)"
				% [frame_i, lead / speed * 60.0])
			break
	print("alive=%s" % player.is_alive())
