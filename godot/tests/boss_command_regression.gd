extends Node
## Rebuilt command matcher through the root's real input entry point.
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

func _fresh(mode: int = 1) -> void:
	Input.action_release("crouch")
	main.choose_mode(mode)
	main._apply_state(main.State.RUNNING)
	main.set_process(false)
	main.set_physics_process(false)
	main.world.set_physics_process(false)
	main.player.set_physics_process(false)
	main.world._director.planning_enabled = false
	main.world._cow_next_at = 99999.0
	main._cheat_progress = 0
	main.invincible_mode = false

func _key(code: int, pressed: bool = true, echo: bool = false,
		unicode_value: int = 0, physical: bool = true, ctrl: bool = false) -> void:
	var event := InputEventKey.new()
	event.pressed = pressed
	event.echo = echo
	event.keycode = code
	event.physical_keycode = code if physical else KEY_NONE
	event.unicode = unicode_value
	event.ctrl_pressed = ctrl
	main._input(event)

func _word(word: String, source: String = "physical") -> void:
	for letter in word:
		var code := letter.to_upper().unicode_at(0)
		var text := letter.unicode_at(0)
		if source == "unicode":
			_key(KEY_NONE, true, false, text, false)
			_key(KEY_NONE, false, false, text, false)
		elif source == "lowercase_keycode":
			_key(text, true, false, 0, false)
			_key(text, false, false, 0, false)
		elif source == "conflicting_unicode":
			_key(code, true, false, 0x4E2D)
			_key(code, false, false, 0x4E2D)
		else:
			_key(code, true, false, text if source == "keycode" else 0, source != "keycode")
			_key(code, false, false, text if source == "keycode" else 0, source != "keycode")

func _skipped() -> bool:
	return main.world.distance_meters() == 1900 and main.world.quiet_road \
		and not main.world.boss_arena and main.hearts == 4 \
		and main.hud.visible_heart_count() == 4

func _run() -> void:
	SaveData.persistence_path = "res://_verification/boss_command_test_save.cfg"
	SaveData.audio_persistence_path = "res://_verification/boss_command_test_audio.cfg"
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	for spelling in ["boss", "boos", "BOSS", "BoOs"]:
		for source in ["physical", "keycode", "unicode", "lowercase_keycode", "conflicting_unicode"]:
			_fresh()
			_word(spelling, source)
			_check(_skipped(), "%s/%s: release/repress input jumps to1900 with exactly one reward" % [spelling, source])
			_check(main._boss_cheat_buffer.is_empty(), "successful word clears its rolling buffer")
	_fresh()
	_word("bo")
	_key(KEY_SHIFT)
	_key(KEY_S)
	_key(KEY_S, false)
	_key(KEY_SHIFT, false)
	_key(KEY_CAPSLOCK)
	_key(KEY_CAPSLOCK, false)
	_key(KEY_S)
	_key(KEY_S, false)
	_check(_skipped(), "Shift/CapsLock BETWEEN letters no longer discard boss prefix")
	for spelling in ["boss", "boos"]:
		_fresh()
		_word(spelling.substr(0, 3))
		var last_code: int = String(spelling).to_upper().unicode_at(3)
		for echo_index in 12:
			_key(last_code, true, true)
		_check(main.world.distance_meters() == 0, "%s: held-key echoes cannot finish the command" % spelling)
		_key(last_code, false)
		_key(last_code)
		_key(last_code, false)
		_check(_skipped(), "%s: releasing/repressing the duplicate letter completes normally" % spelling)
	_fresh()
	_word("bo")
	for echo_index in 12:
		_key(KEY_O, true, true)
	_word("s")
	_check(main.world.distance_meters() == 0, "holding O with echoes is not the second O of boos")
	_fresh()
	_word("bo")
	_key(KEY_O, false)
	_key(KEY_O)
	_key(KEY_O, false)
	_word("s")
	_check(_skipped(), "a genuinely repressed O completes boos")
	for wrong in ["bosxss", "booxos", "boses", "bo", "bsso"]:
		_fresh()
		_word(wrong)
		_check(main.world.distance_meters() == 0 and main.hearts == 3,
			"wrong word %s never skips or heals" % wrong)
		_word("boss")
		_check(_skipped(), "a fresh boss works after wrong word %s" % wrong)
	_fresh()
	_word("bo")
	_key(KEY_SPACE)
	_key(KEY_SPACE, false)
	_word("ss")
	_check(main.world.distance_meters() == 0, "separator keys break the word instead of being silently skipped")
	_fresh()
	_word("bo")
	_key(KEY_S, true, false, 0, true, true)
	_word("s")
	_check(main.world.distance_meters() == 0, "Ctrl shortcuts do not complete the cheat")
	_fresh()
	for key_code in [KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT, KEY_B, KEY_A]:
		_key(key_code)
		_key(key_code, false)
	_check(main.invincible_mode and main.world.distance_meters() == 0, "original invincibility code remains independent")
	main.invincible_mode = false
	_word("boss")
	_check(_skipped(), "boss still works after the original code")
	_fresh(0)
	_word("boos")
	_check(main.world.distance_meters() == 0 and main.hud.visible_heart_count() == 0, "endless does not accept either challenge shortcut")
	_fresh()
	main._apply_state(main.State.PAUSED)
	_word("boos")
	_check(main.world.distance_meters() == 0, "paused input cannot trigger the alias")
	main._apply_state(main.State.RUNNING)
	main.set_physics_process(false)
	main.world.set_physics_process(false)
	main.player.set_physics_process(false)
	_fresh()
	main._apply_state(main.State.COUNTDOWN)
	_word("boos")
	_check(_skipped(), "alias is available during challenge countdown")
	_fresh()
	main.hearts = 5
	main.hud.set_hearts(5)
	main.world.distance = 1000.0 * WorldScroller.PIXELS_PER_METER
	main._tick_challenge_progress()
	_check(main.hearts == 5 and main.hud.visible_heart_count() == 5, "reward at full health does not create a sixth heart")
	main._challenge_damage(&"limit_probe")
	_check(main.hearts == 4 and main.hud.visible_heart_count() == 4, "damage removes one actual bottom-left heart")
	main._tick_challenge_progress()
	_check(main.hearts == 4, "already-consumed full-health reward is not banked for later healing")
	main.world.distance = 2000.0 * WorldScroller.PIXELS_PER_METER
	main._tick_challenge_progress()
	_check(main.hearts == 5 and main.hud.visible_heart_count() == 5, "next real milestone heals to five, never beyond")
	_word("boos")
	_check(main.world.distance_meters() == 2000 and main.world.boss_arena, "alias cannot rewind an active Boss arena")
	_fresh()
	main.hearts = 99
	main._tick_challenge_progress()
	_check(main.hearts == 5 and main.hud.visible_heart_count() == 5, "defensive gameplay clamp and HUD agree on the five-heart ceiling")
	main._challenge_damage(&"limit_probe")
	_check(main.hearts == 4 and main.hud.visible_heart_count() == 4, "post-clamp damage is one heart, not an overflow pool")
	_fresh()
	main.hearts = 1
	main.hud.set_hearts(1)
	main._challenge_damage(&"empty_probe")
	_check(main.hearts == 0 and main.hud.visible_heart_count() == 0 and not main.player.is_alive(),
		"last real damage removes the final icon and still ends the run")
	_word("boos")
	_check(main.world.distance_meters() == 0, "alias cannot revive a zero-heart run")
	_fresh()
	_check(main.hearts == 3 and main.hud.visible_heart_count() == 3, "restarting resets to the existing three-heart start")
	main._apply_state(main.State.TITLE)
	main.free()
	main = null
	await get_tree().process_frame
	await get_tree().process_frame
	print("BOSS_COMMAND_REGRESSION: %s (%d checks)" % ["PASS" if failures.is_empty() else "FAIL", checks])
	for failure in failures:
		push_error(failure)
	get_tree().quit(0 if failures.is_empty() else 1)
