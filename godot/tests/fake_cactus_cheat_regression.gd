extends Node
## Regression for the keypad-5 developer toggle, forced future cactus visuals,
## HUD state, and preservation of the ordinary 10% selection when disabled.

var _passed := 0
var _failed := 0


func _ready() -> void:
	call_deferred("_run")


func _check(label: String, condition: bool) -> void:
	if condition:
		_passed += 1
		print("  PASS  ", label)
	else:
		_failed += 1
		print("  FAIL  ", label)


func _run() -> void:
	var packed := load("res://scenes/main.tscn") as PackedScene
	if packed == null:
		_check("main scene can be loaded", false)
		_finish()
		return
	var main: Node = packed.instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	main.set_process(false)
	main.set_physics_process(false)
	# Decoys live in CHALLENGE now, so the cheat's own behaviour is exercised there.
	main.choose_mode(1)
	main.world.stop()

	_check("cheat status starts disabled", not main.fake_cactus_cheat_mode
		and not main.world.force_fake_cacti
		and not main.hud.fake_cactus_status.visible)
	_check("natural decoy spawn chance is the stated 20% (challenge only)",
		is_equal_approx(WorldScroller.FAKE_CACTUS_CHANCE, 0.20))
	_check("fake-cactus spines float farther from the body",
		is_equal_approx(CactusDetails.FLOAT_GAP, 16.0))
	var existing_real := _spawn_real_cactus(main)
	_check("test has an already-spawned real cactus", existing_real != null)

	var keypad5 := InputEventKey.new()
	keypad5.physical_keycode = KEY_KP_5
	# Num Lock can change the symbol reported by keycode; physical location wins.
	keypad5.keycode = KEY_CLEAR
	keypad5.pressed = true
	main._input(keypad5)
	_check("numpad 5 enables forced fake cacti", main.fake_cactus_cheat_mode
		and main.world.force_fake_cacti)
	_check("the cheat does not retroactively change an existing cactus",
		existing_real != null and existing_real.kind == Obstacle.Kind.CACTUS)
	_check("future planned cacti all select the harmless fake kind",
		_all_future_cacti_are_fake(main.world, 32))
	_check("non-cactus hazards retain their original kind",
		main.world._visual_kind_for_spawn(SpawnDirector.KIND_COW)
			== SpawnDirector.KIND_COW)

	main.start_run()
	main.world.stop()
	_check("cheat state persists through a normal run restart",
		main.fake_cactus_cheat_mode and main.world.force_fake_cacti)
	_check("active cheat is visibly marked in the gameplay HUD",
		main.hud.visible and main.hud.fake_cactus_status.visible
			and main.hud.fake_cactus_status.text == "伪人掌替换 ON")

	main._input(keypad5)
	_check("a second numpad-5 press disables the cheat and HUD mark",
		not main.fake_cactus_cheat_mode
			and not main.world.force_fake_cacti
			and not main.hud.fake_cactus_status.visible)
	var expected_rng := RandomNumberGenerator.new()
	expected_rng.seed = 712367
	var expected_fake := expected_rng.randf() < WorldScroller.FAKE_CACTUS_CHANCE
	main.world._decoy_rng.seed = 712367
	var actual_kind: int = int(main.world.call("_visual_kind_for_spawn",
		SpawnDirector.KIND_CACTUS))
	_check("disabled mode restores the natural challenge decoy roll",
		(actual_kind == Obstacle.Kind.FAKE_CACTUS) == expected_fake)

	# DECOYS ARE NOW CHALLENGE-ONLY. Endless must NEVER spawn one, even with the
	# forced-decoy cheat on, across many rolls; challenge keeps them at the stated
	# rate. This is the exact inverse of the previous rule, so both halves are
	# asserted rather than just flipping the old expectation.
	main.choose_mode(0)
	main._apply_state(main.State.RUNNING)
	main.world.set_force_fake_cacti(false)
	main.world._decoy_rng.seed = 712367
	var endless_all_real := true
	for i in 200:
		if main.world._visual_kind_for_spawn(SpawnDirector.KIND_CACTUS) \
				!= Obstacle.Kind.CACTUS:
			endless_all_real = false
			break
	_check("endless spawns only real cacti across 200 rolls", endless_all_real)
	main.world.set_force_fake_cacti(true)
	_check("endless ignores even the forced-decoy cheat",
		main.world._visual_kind_for_spawn(SpawnDirector.KIND_CACTUS) == Obstacle.Kind.CACTUS)

	# Challenge keeps the decoys, and the forced cheat works there.
	main.choose_mode(1)
	main._apply_state(main.State.RUNNING)
	main.world.set_force_fake_cacti(true)
	_check("challenge honours the forced-decoy cheat",
		main.world._visual_kind_for_spawn(SpawnDirector.KIND_CACTUS) \
			== Obstacle.Kind.FAKE_CACTUS)
	main.world.set_force_fake_cacti(false)
	main.world._decoy_rng.seed = 712367
	var challenge_has_decoys := false
	for i in 200:
		if main.world._visual_kind_for_spawn(SpawnDirector.KIND_CACTUS) \
				== Obstacle.Kind.FAKE_CACTUS:
			challenge_has_decoys = true
			break
	_check("challenge still rolls harmless decoys", challenge_has_decoys)

	var number_row5 := InputEventKey.new()
	number_row5.physical_keycode = KEY_5
	number_row5.keycode = KEY_5
	number_row5.pressed = true
	main._input(number_row5)
	_check("top-row 5 does not toggle the keypad cheat",
		not main.fake_cactus_cheat_mode and not main.world.force_fake_cacti)
	print("RESULT: %d passed, %d failed" % [_passed, _failed])
	if _failed == 0:
		print("FAKE_CACTUS_CHEAT_REGRESSION: PASS")
	else:
		print("FAKE_CACTUS_CHEAT_REGRESSION: FAIL")
	get_tree().quit(0 if _failed == 0 else 1)


func _all_future_cacti_are_fake(world: WorldScroller, count: int) -> bool:
	for i in count:
		if world._visual_kind_for_spawn(SpawnDirector.KIND_CACTUS) \
				!= Obstacle.Kind.FAKE_CACTUS:
			return false
	return true


func _spawn_real_cactus(main: Node) -> Obstacle:
	main.world._spawn(Obstacle.Kind.CACTUS, main.PLAYER_X)
	for child in main.world.obstacles.get_children():
		var obstacle := child as Obstacle
		if obstacle != null and obstacle.is_active() \
				and obstacle.kind == Obstacle.Kind.CACTUS:
			obstacle.world_speed = 0.0
			return obstacle
	return null


func _finish() -> void:
	print("FAKE_CACTUS_CHEAT_REGRESSION: FAIL")
	get_tree().quit(1)
