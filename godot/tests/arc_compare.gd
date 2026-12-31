extends Node
## Measure the ENGINE's real jump arc against the solver's `_traj` table.
##
## A hard watchdog guarantees this can never hang the suite, which is itself one of
## the defects being fixed: an earlier test in this repo could await forever.

var main: Node = null
var player = null
var _done := false


func _ready() -> void:
	# Watchdog: whatever happens, finish.
	get_tree().create_timer(20.0).timeout.connect(func():
		if not _done:
			_done = true
			print("[!] watchdog fired")
			get_tree().quit(1))
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	player = main.player
	await _measure()
	if _done:
		return
	_done = true
	get_tree().quit(0)


func _measure() -> void:
	var d := SpawnDirector.new()
	main._apply_state(main.State.TITLE)
	await get_tree().process_frame
	main.start_run()
	var n := 0
	while main.state != main.State.RUNNING and n < 900:
		await get_tree().process_frame
		n += 1
	print("state reached RUNNING=%s after %d frames" % [main.state == main.State.RUNNING, n])
	player.revive()
	Input.action_release("crouch")
	await get_tree().physics_frame

	var ground := 470.0
	player.jump()
	print("frame | solver_traj | engine_feet_height | diff")
	var worst := 0.0
	for i in 45:
		await get_tree().physics_frame
		var engine_h: float = ground - player.position.y
		var solver_h := 0.0
		if i < d._traj.size():
			solver_h = d._traj[i]
		var diff: float = absf(engine_h - solver_h)
		worst = maxf(worst, diff)
		if i < 12 or i % 5 == 0 or diff > 5.0:
			print("%5d | %11.1f | %18.1f | %5.1f" % [i, solver_h, engine_h, diff])
	print("solver air_frames=%d (%.3f s); worst diff=%.1f px"
		% [d.air_frames(), d.air_frames() / 60.0, worst])

	# Does the solver's posture walk ever come back down? `_advance`/`_fall_step`
	# move A[k] -> A[k+1] and return "G" past the end of the table, so a long flight
	# must land. If it does NOT, the solver believes the horse can stay airborne
	# indefinitely -- which would let it "survive" any ground hazard.
	print("--- solver posture walk: jump once, then fall ---")
	var st := d._advance("G", SpawnDirector.ACT_JUMP, true)
	print("   takeoff -> %s" % st)
	for i in range(1, 80):
		st = d._fall_step(st)
		if i in [5, 20, 35, 39, 40, 41, 45, 50, 60, 73]:
			print("   after %2d frames: %s" % [i, st])
	get_tree().quit(0)
