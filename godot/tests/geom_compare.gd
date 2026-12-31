extends Node
## DIRECT GEOMETRY COMPARISON: for one cactus, put the solver's notion of "am I
## hit?" next to the engine's, on the same frame, and print both.
##
## This is the measurement that decides whether the remaining disagreement is a
## modelling error in the solver or a timing error in the replay.

var main: Node = null
var player = null
var world = null


func _ready() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	player = main.player
	world = main.world
	await _compare()
	get_tree().quit(0)


func _compare() -> void:
	var speed := 900.0
	var d := SpawnDirector.new()
	d.configure(1)
	d.set_chaser_state(false, -50.0, 0.0)
	var lead := speed * SpawnDirector.LEAD_BASE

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

	# Spawn the cactus exactly the way the replay does.
	world._spawn(0, 380.0 + lead)
	var es := [{"kind": 0, "distance": lead, "cactus_top": 52.0, "cost": 1.0}]

	# Do nothing at all: just stand there. Both models should agree that this dies.
	var travelled := 0.0
	print("frame | solver_G_hit | engine_hit | obstacle_x | player_feet | obs_top")
	var reported := false
	for i in 140:
		await get_tree().physics_frame
		world.speed = speed
		travelled += speed / 60.0
		var solver_hit := d._state_hits("G", es, travelled, 0.0)
		var engine_hit := false
		var obs_x := -1.0
		var obs_top := -1.0
		var pbox: Rect2 = player.hitbox()
		for child in world.obstacles.get_children():
			var o := child as Obstacle
			if o == null or not o.is_active():
				continue
			var hb: Rect2 = o.hitbox()
			obs_x = hb.position.x
			obs_top = hb.position.y
			if pbox.intersects(hb):
				engine_hit = true
		if solver_hit or engine_hit:
			print("%5d | %-12s | %-10s | %10.1f | %11.1f | %7.1f"
				% [i, str(solver_hit), str(engine_hit), obs_x,
					player.position.y, obs_top])
			reported = true
		if not player.is_alive():
			print("   -> engine killed the player at frame %d" % i)
			break
	if not reported:
		print("   (neither model reported a hit)")
	print("solver says impact at travelled=%.0f (frame %.0f)"
		% [lead, lead / speed * 60.0])
