extends Node
## Verifies the FLYING COW flight line is genuinely LOWER than the shared horse-head
## line, and that lowering it did not disturb anything else that shares that line:
## the high feather lane and the Boss dive lane must all keep HEAD_LINE_CLEARANCE.
##
## This is the invariant the shipped pack must satisfy, so it reads the real
## constants and the real obstacle placement rather than re-deriving them.

var checks := 0
var failures: Array[String] = []

func _check(ok: bool, label: String) -> void:
	checks += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])
	if not ok:
		failures.append(label)

func _ready() -> void:
	_run.call_deferred()

func _run() -> void:
	var rm: Script = load("res://scripts/road_modules.gd")
	var head: float = rm.get_script_constant_map()["HEAD_LINE_CLEARANCE"]
	var under: float = rm.get_script_constant_map()["COW_UNDER"]
	var top: float = rm.get_script_constant_map()["COW_TOP"]

	_check(under < head, "flying cow flies below the horse-head line (%.1f < %.1f)" % [under, head])
	_check(head - under == 25.0, "the drop is the deliberate 25 px the user asked for")
	# The cow was ENLARGED by request (art 50 -> 60). Its collision body must grow
	# with the art -- a bigger silhouette inside an unchanged box is exactly the
	# "decorative pixels deal damage / real pixels do not" mismatch the brief warns
	# about. The body height is therefore asserted against the new pinned art.
	_check(absf((top - under) - 38.9053) < 0.001,
		"cow body height matches the enlarged artwork (%.4f)" % (top - under))
	_check(absf((top - under) - rm.COW_BODY_H) < 0.001,
		"cow body height is derived from the pinned visual height, not hand-set")
	# Even at 25 px the duck-only rule needs headroom: the cow's underside must
	# stay clear of the tallest a ducking horse can be.
	var duck_top: float = rm.GROUND_H - 35.0 + 10.0
	_check((rm.GROUND_H - under) < duck_top,
		"lowered cow still clears a ducking horse (%.1f < %.1f)" % [rm.GROUND_H - under, duck_top])

	# The cow's own art must land on the lowered line, at the real spawn path.
	var main: Node = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	main.choose_mode(1)
	main._apply_state(main.State.RUNNING)
	main.set_process(false)
	main.set_physics_process(false)
	main.world.set_physics_process(false)
	main.player.set_physics_process(false)
	main.world._director.planning_enabled = false
	main.world._cow_next_at = 99999.0
	main.world._spawn(Obstacle.Kind.FLYING_COW, 600.0)
	var cow: Obstacle = null
	for child in main.world.obstacles.get_children():
		if child is Obstacle and child.is_active():
			cow = child as Obstacle
			break
	_check(cow != null, "a real flying cow spawns")
	if cow != null:
		cow.set_physics_process(false)
		_check(is_equal_approx(cow.position.y, rm.GROUND_H - under),
			"spawned cow's feet sit on the lowered flight line (y=%.1f)" % cow.position.y)
		_check(cow.position.y > rm.head_line(),
			"on screen the cow now sits lower than the head line (%.1f > %.1f)" % [
				cow.position.y, rm.head_line()])
		# The DECORATIVE accents must not be damageable: the collider has to be the
		# cow's body box, strictly inside the drawn silhouette, not the sprite rect.
		var box := cow.hitbox()
		_check(absf(box.size.x - rm.COW_W) < 0.01,
			"the enlarged cow's real collider width matches the planner's %.2f" % rm.COW_W)
		_check(box.size.x < cow.sprite.get_rect().size.x,
			"the collider stays inside the drawn sprite (%s vs %s)" % [
				box.size, cow.sprite.get_rect().size])
		_check(box.size.x > 75.37,
			"the cow really did get bigger than the previous build (%.2f > 75.37)" % box.size.x)

	# Sharing must not have been disturbed: the Boss dive lane stays on the head
	# line, and the high feather lane is now a SMALL deliberate shift below it (the
	# brief asks for the upward volley to launch lower). The shift must stay small
	# enough that the lane is still clearly the "high" one.
	var nomi: Script = load("res://scripts/nomi_boss.gd")
	var nc: Dictionary = nomi.get_script_constant_map()
	_check(is_equal_approx(nc["UPPER_Y"], nc["GROUND_Y"] - head),
		"Boss upper dive lane still uses the untouched head line")
	_check(is_equal_approx(nc["FEATHER_UPPER_Y"],
			nc["GROUND_Y"] - head - nc["FEATHER_LOWER_SHIFT"]),
		"high feather lane is the head line shifted down by the stated amount")
	_check(float(nc["FEATHER_LOWER_SHIFT"]) > 0.0
			and float(nc["FEATHER_LOWER_SHIFT"]) <= 30.0,
		"the high-feather shift is small (%s px), not a lane change" % nc["FEATHER_LOWER_SHIFT"])
	_check(nc["FEATHER_UPPER_Y"] < nc["LOWER_Y"],
		"the high feather lane is still well above the low lane")
	# The lowered lane must still be dodgeable by a GROUNDED duck: the feather's
	# own body has to fit over the crouching horse's head with margin.
	var feather_half_h: float = float(nc["FEATHER_SIZE"].y) * 0.5
	var feather_duck_top: float = nc["GROUND_Y"] - 35.0 + 10.0
	_check(nc["FEATHER_UPPER_Y"] + feather_half_h < feather_duck_top,
		"lowered high feather still clears a ducking horse (%.1f < %.1f)" % [
			nc["FEATHER_UPPER_Y"] + feather_half_h, feather_duck_top])

	# The duck-only rule is a HORIZONTAL posture rule, so lowering the cow must not
	# change which postures survive. Prove it against the real collision path.
	for posture in ["standing", "duck"]:
		main.choose_mode(1)
		main._apply_state(main.State.RUNNING)
		main.world.set_physics_process(false)
		main.player.set_physics_process(false)
		main.world._director.planning_enabled = false
		main.world._cow_next_at = 99999.0
		main.invincible_mode = false
		main.hurt_left = 0.0
		Input.action_release("crouch")
		if posture == "duck":
			Input.action_press("crouch")
			main.player._physics_process(1.0 / 60.0)
		main.world._spawn(Obstacle.Kind.FLYING_COW, main.player.position.x)
		var live: Obstacle = null
		for child in main.world.obstacles.get_children():
			if child is Obstacle and child.is_active():
				live = child as Obstacle
				break
		if live != null:
			live.set_physics_process(false)
			main._physics_process(1.0 / 60.0)
		var survived: bool = main.player.is_alive() and main.hearts == 3
		_check(survived == (posture == "duck"),
			"lowered cow keeps the duck-only rule: %s %s" % [
				posture, "survives" if survived else "is hit"])
	Input.action_release("crouch")

	main.free()
	print("COW_ALTITUDE_REGRESSION: %s (%d checks)" % [
		"PASS" if failures.is_empty() else "FAIL", checks])
	for message in failures:
		push_error(message)
	get_tree().quit(0 if failures.is_empty() else 1)
