extends Node
## SIDE-BY-SIDE frame diff: solver model vs real engine, same case, same plan.
##
## Prints the solver's posture and the engine's posture on every frame. The first
## frame they disagree localises the remaining witness-replay bug exactly.
## A watchdog guarantees the test cannot hang.

var main: Node = null
var player = null
var world = null
var _done := false


func _ready() -> void:
	get_tree().create_timer(40.0).timeout.connect(func():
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
	var acts := []
	for p in plan:
		acts.append("%d@%d" % [int(p["act"]), int(p["frame"])])
	print("PLAN %s" % str(acts))

	# ---- solver side: walk the same transitions the search uses ----
	var solver_postures := {}
	var dt := 1.0 / 60.0
	var key := "G|0|0|0"
	var slot := 0
	var travelled := 0.0
	var sp := speed
	for f in range(1, 100):
		travelled += sp * dt
		var want := -1
		if slot < plan.size() and int(plan[slot]["frame"]) <= f:
			want = int(plan[slot]["act"])
			slot += 1
		var opens := int(key.split("|")[2]) == 0
		var chosen := ""
		for s in d._successors(key):
			var a := int(s.split("|")[1])
			if not opens:
				chosen = s
				break
			if want >= 0:
				if a == want:
					chosen = s
					break
			elif a == SpawnDirector.ACT_NONE:
				chosen = s
				break
		if chosen == "":
			break
		key = chosen
		solver_postures[f] = d._state_of(key)

	# ---- engine side ----
	main._apply_state(main.State.TITLE)
	await get_tree().process_frame
	main.start_run()
	var n := 0
	while main.state != main.State.RUNNING and n < 900:
		await get_tree().process_frame
		n += 1
	world.running = true
	world.speed = speed
	world._director = null
	player.revive()
	Input.action_release("crouch")
	Input.action_release("jump")
	await get_tree().physics_frame
	for child in world.obstacles.get_children():
		var o := child as Obstacle
		if o != null and o.is_active():
			world.recycle(o)
	await get_tree().physics_frame
	world._cow_active = false
	world._cow.visible = false
	world._spawn(0, 380.0 + lead)

	var frame_i := 0
	var wslot := 0
	print("frame | solver | engine | jump_held | engine_feet")
	while frame_i < 100 and main.state == main.State.RUNNING and player.is_alive():
		world.speed = speed
		world._cow_active = false
		await get_tree().physics_frame
		frame_i += 1
		# Apply the decision the same way the solver's frame numbering implies:
		# plan frames are 1-based and the first physics frame after the spawn is 1.
		if wslot < plan.size() and int(plan[wslot]["frame"]) <= frame_i:
			var a := int(plan[wslot]["act"])
			match a:
				0:
					Input.action_release("crouch")
				1:
					Input.action_release("crouch")
					if player.is_on_ground():
						player.jump()
				2:
					Input.action_press("crouch")
			wslot += 1
		var estate := "DUCK" if player.is_ducking() else ("AIR" if not player.is_on_ground() else "G")
		var spost: String = solver_postures.get(frame_i, "?")
		var sp_s: String = spost.substr(0, 1)
		# AIR in the solver covers A0..A39; engine AIR is the same condition.
		var agree := (sp_s == estate.substr(0, 1)) \
			or (sp_s == "A" and estate == "AIR")
		if not agree or frame_i <= 3 or frame_i in [39, 40, 41, 68, 70, 72, 73, 74]:
			print("%5d | %-6s | %-6s | feet=%6.1f  %s"
				% [frame_i, spost, estate, 470.0 - player.position.y,
					"" if agree else "  <-- DISAGREE"])
	print("alive=%s" % player.is_alive())
