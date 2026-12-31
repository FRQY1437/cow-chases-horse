extends Node
## Focused acceptance for nested difficulty selection, persisted unlock, Hardcore's
## one-heart invariant, and the complete non-graphic rescue hand-off.

const MAIN_SCENE := preload("res://scenes/main.tscn")
const DT := 1.0 / 60.0
const SAVE_PATH := "res://_verification/hardcore_rescue_test_save.cfg"
const AUDIO_PATH := "res://_verification/hardcore_rescue_test_audio.cfg"

var main: Node
var checks := 0
var failures: Array[String] = []
var rescue_started_count := 0
var rescue_finished_count := 0
var rescue_outcomes: Array[bool] = []


func _ready() -> void:
	_run.call_deferred()


func _check(condition: bool, label: String) -> void:
	checks += 1
	print("[%s] %s" % ["PASS" if condition else "FAIL", label])
	if not condition:
		failures.append(label)


func _remove_fixture(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _run() -> void:
	_remove_fixture(SAVE_PATH)
	_remove_fixture(AUDIO_PATH)
	SaveData.persistence_path = SAVE_PATH
	SaveData.audio_persistence_path = AUDIO_PATH
	SaveData.records_fallback_persistence_path = ""
	SaveData.audio_fallback_persistence_path = ""
	SaveData.load_data()
	L10n.set_language("zh_CN", false)

	main = MAIN_SCENE.instantiate()
	add_child(main)
	await get_tree().process_frame
	main.set_process(false)
	main.set_physics_process(false)
	main.world.set_physics_process(false)
	main.player.set_physics_process(false)
	main.boss.rescue_started.connect(_on_rescue_started)
	main.boss.rescue_finished.connect(_on_rescue_finished)

	_check(not SaveData.hardcore_unlocked, "fresh progress keeps Hardcore locked")
	main.title.show_mode_selection()
	main.title.select_mode(1)
	_check(main.title.challenge_difficulty_overlay.visible
		and main.state == main.State.TITLE,
		"Challenge opens a second-level difficulty selector before play")
	_check(main.title.hardcore_button.disabled
		and main.title.hardcore_button.focus_mode == Control.FOCUS_NONE
		and main.title.hardcore_lock_icon.visible
		and main.title.hardcore_status.text.contains("通关休闲模式后解锁"),
		"locked Hardcore shows a lock and the required unlock hint")
	main.title._confirm_challenge_difficulty(1)
	_check(main.state == main.State.TITLE
		and main.title.challenge_difficulty_overlay.visible,
		"locked Hardcore cannot be entered")

	# Both side-by-side cards must put their rows on identical y positions. The two
	# buttons previously measured 61 px and 58 px of their own content height, which
	# pushed the description under the taller one 3 px lower and visibly misaligned
	# the two columns. Checked in every language, because the wrap differs per locale.
	var misaligned: Array[String] = []
	var wrong_heights: Array[String] = []
	for locale in L10n.LOCALES:
		L10n.set_language(locale, false)
		await get_tree().process_frame
		await get_tree().process_frame
		var left_btn: Control = main.title.casual_button
		var right_btn: Control = main.title.hardcore_button
		var left_desc: Control = main.title._casual_desc
		var right_desc: Control = main.title._hardcore_desc
		if not is_equal_approx(left_btn.global_position.y, right_btn.global_position.y) \
				or not is_equal_approx(left_btn.size.y, right_btn.size.y) \
				or not is_equal_approx(left_desc.global_position.y, right_desc.global_position.y) \
				or not is_equal_approx(left_desc.size.y, right_desc.size.y):
			misaligned.append(locale)
		if not is_equal_approx(left_btn.size.y, main.title.MODE_CHOICE_BUTTON_HEIGHT) \
				or not is_equal_approx(right_btn.size.y, main.title.MODE_CHOICE_BUTTON_HEIGHT):
			wrong_heights.append("%s(%s/%s)" % [locale, left_btn.size.y, right_btn.size.y])
	L10n.set_language("zh_CN", false)
	await get_tree().process_frame
	_check(misaligned.is_empty(),
		"both difficulty cards align their button and description rows in every language  %s" % str(misaligned))
	_check(wrong_heights.is_empty(),
		"both difficulty buttons use the shared fixed row height  %s" % str(wrong_heights))
	_check(main.title._casual_desc.text.contains("\n")
		and main.title._hardcore_desc.text.contains("\n"),
		"difficulty descriptions use explicit breaks so no line is a lone punctuation mark")

	main.title._confirm_challenge_difficulty(0)
	_check(main.state == main.State.COUNTDOWN
		and main.challenge_difficulty == main.ChallengeDifficulty.CASUAL
		and main.hearts == 3,
		"Casual is available by default and keeps the existing three-heart start")
	main._apply_state(main.State.RUNNING)
	main.boss.begin_rescue_cinematic(true)
	_check(main.state == main.State.RESCUE and not main.gameover.visible
		and not main.player._controls_enabled and not main.player.is_physics_processing(),
		"rescue immediately locks controls, physics, and the result panel")

	var expected := ["rescue_cow_charge", "rescue_launch", "rescue_landed",
		"rescue_run_in", "rescue_load", "rescue_carry",
		"rescue_ambulance_load", "rescue_depart"]
	var seen: Array[String] = []
	var original_locale := L10n.locale
	var score_before: float = main.world.score
	var distance_before: float = main.world.distance
	var player_before: Vector2 = main.player.position
	var boss: Node = main.boss
	# Framing must hold inside the fixed 800x600 canvas, or an actor would be drawn
	# off screen and the "one continuous shot" claim would be false. Only what is
	# actually RENDERED is checked: once Nomi is inside the ambulance she is not
	# drawn, and that vehicle is allowed to finish its exit off screen.
	var offscreen := 0
	var cow_ever_right_of_nomi := false
	var stretcher_reached_door := false
	var ambulance_started_off_frame := false
	var ambulance_left_frame := false
	var steps := 0
	while main.state == main.State.RESCUE and steps < 900:
		if boss.action not in seen:
			seen.append(boss.action)
		if boss.action in ["rescue_cow_charge", "rescue_launch"]:
			cow_ever_right_of_nomi = cow_ever_right_of_nomi \
				or boss.rescue_cow_nose_x() > boss.RESCUE_GOOSE_START.x
		if boss.action == "rescue_ambulance_load":
			stretcher_reached_door = stretcher_reached_door \
				or boss.rescue_stretcher_head_x() >= boss.RESCUE_AMBULANCE_PARK_X
		if boss.action == "rescue_run_in":
			ambulance_started_off_frame = ambulance_started_off_frame \
				or boss._ambulance_x >= 800.0
		if boss.action == "rescue_depart":
			ambulance_left_frame = ambulance_left_frame or boss._ambulance_x >= 800.0
		var includes_nomi: bool = boss.action != "rescue_depart" \
			and not (boss.action == "rescue_ambulance_load" \
				and boss._action_progress() > 0.62)
		if includes_nomi:
			var p: Vector2 = boss.goose_position
			if p.x < -80.0 or p.x > 880.0 or p.y < 0.0 or p.y > 540.0:
				offscreen += 1
		main._physics_process(DT)
		steps += 1
	_check(seen == expected,
		"rescue stages run in order: cow, flight, landing, team, stretcher, ambulance")
	_check(offscreen == 0,
		"every drawn rescue frame stays inside the fixed canvas with no camera work  [%d off-frame frames]" % offscreen)
	_check(cow_ever_right_of_nomi,
		"the cow really charges in from the right before the impact")
	_check(stretcher_reached_door,
		"the stretcher is carried all the way to the ambulance's rear opening")
	_check(ambulance_started_off_frame and ambulance_left_frame,
		"the ambulance drives in from off-screen and later leaves the frame")
	# Every rescue caption must exist in, and fit inside its strip in, all six
	# supported languages; a Chinese-sized box would otherwise overflow on a
	# longer translation.
	var caption_sources := ["紧急救援！", "小心——奶牛来了！", "诺米起飞了！", "救援队，出动！",
		"担架来了！", "一、二、三——抬！", "大家一起送诺米上车！", "稳稳送上救护车",
		"诺米已安全送医"]
	var available: float = main.boss.RESCUE_CAPTION_BOX.size.x - 16.0
	var widest := 0.0
	var widest_text := ""
	var missing: Array[String] = []
	var shortage := 0
	for locale in L10n.LOCALES:
		L10n.set_language(locale, false)
		for source in caption_sources:
			var text: String = tr(source)
			if text == source and locale != L10n.DEFAULT_LOCALE:
				if not missing.has(source):
					missing.append(source)
				continue
			# The drawing code auto-shrinks down to 13 px, so a caption only
			# overflows if it is still too wide at that minimum.
			var at_floor := L10n.font.get_string_size(text,
				HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
			if at_floor > available:
				shortage += 1
			var at_full := L10n.font.get_string_size(text,
				HORIZONTAL_ALIGNMENT_LEFT, -1,
				int(main.boss.RESCUE_CAPTION_FONT_SIZE)).x
			if at_full > widest:
				widest = at_full
				widest_text = "%s: %s" % [locale, text]
	L10n.set_language(original_locale, false)
	_check(missing.is_empty(),
		"every rescue caption is translated in all six languages  %s" % str(missing))
	_check(shortage == 0,
		"no localized rescue caption overflows the strip even at the minimum size  [%d]" % shortage)
	print("[rescue-caption] widest full-size line: %.1f px of %.1f available (%s)" % [
		widest, available, widest_text])
	_check(main.world.score == score_before and main.world.distance == distance_before
		and main.player.position == player_before,
		"world, score, damage simulation, and player motion stay frozen during rescue")
	_check(main.state == main.State.GAME_OVER and main.gameover.visible
		and main.challenge_won and main.boss._rescue_finished_sent,
		"results appear only after the ambulance departure finishes")
	_check(rescue_started_count == 1 and rescue_finished_count == 1
		and rescue_outcomes == [true],
		"rescue start and completion each emit exactly once")
	_check(SaveData.hardcore_unlocked and main.hardcore_unlocked_this_run,
		"a completed Casual challenge unlocks Hardcore")
	var persisted := ConfigFile.new()
	_check(persisted.load(SAVE_PATH) == OK
		and bool(persisted.get_value("challenge", "hardcore_unlocked", false)),
		"Hardcore unlock is written to disk immediately")
	SaveData.hardcore_unlocked = false
	SaveData.load_data()
	_check(SaveData.hardcore_unlocked,
		"Hardcore unlock survives a full save reload")

	main._apply_state(main.State.TITLE)
	main.title.show_mode_selection()
	main.title.select_mode(1)
	_check(not main.title.hardcore_button.disabled
		and not main.title.hardcore_lock_icon.visible,
		"reopened selector reflects the persisted unlocked state")
	main.title._confirm_challenge_difficulty(1)
	_check(main.state == main.State.COUNTDOWN
		and main.challenge_difficulty == main.ChallengeDifficulty.HARDCORE
		and main.hearts == 1 and main.hud._hearts == 1,
		"Hardcore always starts with exactly one heart")
	main._apply_state(main.State.RUNNING)
	main.world.distance = 1000.0 * WorldScroller.PIXELS_PER_METER
	main._tick_challenge_progress()
	_check(main.hearts == 1,
		"Hardcore milestone processing cannot heal above one heart")
	main.hearts = 5
	main._tick_challenge_progress()
	_check(main.hearts == 1,
		"Hardcore clamps attempted external health increases back to one")
	var first_hit: bool = bool(main._challenge_damage(&"cactus"))
	var second_hit: bool = bool(main._challenge_damage(&"cactus"))
	_check(first_hit and not second_hit and main.hearts == 0
		and not main.player.is_alive() and main.state == main.State.DEATH_FREEZE,
		"one valid Hardcore hit ends the run and repeat damage is rejected")
	# Hardcore failure is a HORSE death, so it takes the ordinary death beat and
	# never the Nomi rescue: that cinematic belongs to the Boss finale, where the
	# goose is the one carried off.
	_check(not main.boss.is_cinematic() and not main.boss.active,
		"Hardcore failure never starts the Nomi rescue cinematic")
	_check(not main.gameover.visible,
		"Hardcore failure waits for its own death beat before results")
	main._finish_death_beat()
	_check(main.state == main.State.GAME_OVER and not main.challenge_won,
		"Hardcore failure opens its result after the ordinary death beat")

	SaveData.reset_progress()
	var reset_cfg := ConfigFile.new()
	_check(not SaveData.hardcore_unlocked and reset_cfg.load(SAVE_PATH) == OK
		and not bool(reset_cfg.get_value("challenge", "hardcore_unlocked", true)),
		"reset progress clears the Hardcore unlock")

	main.free()
	_remove_fixture(SAVE_PATH)
	_remove_fixture(AUDIO_PATH)
	await get_tree().process_frame
	for failure in failures:
		push_error(failure)
	print("HARDCORE_RESCUE_REGRESSION: %s (%d checks)" % [
		"PASS" if failures.is_empty() else "FAIL", checks])
	get_tree().quit(0 if failures.is_empty() else 1)


func _on_rescue_started(won: bool) -> void:
	rescue_started_count += 1
	rescue_outcomes.append(won)


func _on_rescue_finished(_won: bool) -> void:
	rescue_finished_count += 1
