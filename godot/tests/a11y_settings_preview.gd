extends Node
## Real title/settings UI regression; run only after the parent's import completes:
## Godot --headless --path godot res://tests/a11y_settings_preview.tscn
## Optional: -- --test-output=res://_verification/a11y_settings_preview_custom
## Headless checks prove UI/lifecycle/settings invariants, not audible speech or
## physical rumble support. Those still require a real device and listening test.

const MAIN_SCENE := "res://scenes/main.tscn"
const SAMPLE_IDS := ["instructions", "jump", "crouch", "counter", "damage", "death"]
const SAVE_PATH_FIELDS := ["persistence_path", "audio_persistence_path",
	"accessibility_persistence_path", "records_fallback_persistence_path",
	"audio_fallback_persistence_path", "accessibility_fallback_persistence_path"]
const PREF_FIELDS := ["screen_reader_enabled", "a11y_haptics_enabled",
	"haptics_enabled", "haptics_strength", "colorblind_mode", "earcons_enabled",
	"speech_rate", "speech_voice", "master_volume", "music_volume", "sfx_volume",
	"output_muted", "volume_before_mute", "muted"]

var main: Node
var title: Node
var _failures: Array[String] = []
var _checks := 0
var _saved_paths: Dictionary = {}
var _original_locale := ""
var _gameplay_events := 0
var _preview_completions := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_run.call_deferred()


func _run() -> void:
	_isolate_preferences()
	_check_legacy_feedback_preferences()
	main = load(MAIN_SCENE).instantiate()
	add_child(main)
	title = main.title
	await get_tree().process_frame
	await get_tree().create_timer(0.35).timeout
	Events.game_started.connect(_on_gameplay_event)
	Events.player_jumped.connect(_on_gameplay_event)
	Events.player_ducked.connect(_on_gameplay_event)
	Events.player_died.connect(_on_player_died)
	A11y.preview_finished.connect(_on_preview_finished)

	title.settings_button.grab_focus()
	_key(KEY_SPACE)
	await get_tree().process_frame
	_check(title.settings_overlay.visible, "keyboard opens real title settings")
	title.a11y_button.grab_focus()
	_key(KEY_SPACE)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(title.is_a11y_menu_open(), "keyboard opens real accessibility card")
	_check_defaults()
	# Prove a cold OFF-mode preview before ever enabling narration in this run.
	await _check_off_mode_samples()
	await _check_setting_controls()
	await _check_focus_navigation()
	await _check_native_popups()
	await _check_cancellation()

	_check(_gameplay_events == 0, "previews never emit fake gameplay events")
	_check(main.state == main.State.TITLE and not main.world.running
		and is_zero_approx(main.world.score) and is_zero_approx(main.world.distance),
		"preview tests leave the real game idle on TITLE")
	A11y.stop_preview()
	main.queue_free()
	await get_tree().process_frame
	_restore_preferences()
	if _failures.is_empty():
		print("A11Y_SETTINGS_PREVIEW: PASS (%d checks)" % _checks)
	else:
		for failure in _failures:
			push_error(failure)
		print("A11Y_SETTINGS_PREVIEW: FAIL (%d/%d checks)" % [_failures.size(), _checks])
	get_tree().quit(0 if _failures.is_empty() else 1)


func _isolate_preferences() -> void:
	for field in SAVE_PATH_FIELDS:
		_saved_paths[field] = SaveData.get(field)
	# Workspace output avoids AppData permission failures in sandboxed/headless
	# verification and never touches a player's real user:// preferences.
	var output := "res://_verification/a11y_settings_preview_%d" % Time.get_ticks_usec()
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--test-output="):
			output = argument.trim_prefix("--test-output=")
	_check(DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(output)) == OK,
		"isolated preference output directory is writable")
	SaveData.persistence_path = output.path_join("save.cfg")
	SaveData.audio_persistence_path = output.path_join("audio.cfg")
	SaveData.accessibility_persistence_path = output.path_join("accessibility.cfg")
	SaveData.records_fallback_persistence_path = ""
	SaveData.audio_fallback_persistence_path = ""
	SaveData.accessibility_fallback_persistence_path = ""
	SaveData.load_data()
	SaveData.auto_pause_on_focus_loss = false
	# Establish real baseline files before any sample. Byte equality must not pass
	# merely because persistence failed and every snapshot was an empty array.
	SaveData.save_data()
	SaveData.save_accessibility()
	for field in ["persistence_path", "audio_persistence_path", "accessibility_persistence_path"]:
		var path := String(SaveData.get(field))
		_check(FileAccess.file_exists(path) and not FileAccess.get_file_as_bytes(path).is_empty(),
			"baseline %s exists with nonempty persisted bytes" % field)
	_original_locale = L10n.locale
	L10n.set_language("zh_CN", false)


func _restore_preferences() -> void:
	L10n.set_language(_original_locale, false)
	for field in SAVE_PATH_FIELDS:
		SaveData.set(field, _saved_paths[field])
	SaveData.load_data()


func _check_legacy_feedback_preferences() -> void:
	# A genuine old config must load without reviving the removed action rumble or
	# silently changing the player's master switch/strength and other preferences.
	var config := ConfigFile.new()
	_check(config.load(SaveData.accessibility_persistence_path) == OK,
		"isolated accessibility config loads for legacy migration")
	config.set_value("accessibility", "a11y_haptics_enabled", true)
	config.set_value("accessibility", "haptics_enabled", false)
	config.set_value("accessibility", "haptics_strength", 0.35)
	_check(config.save(SaveData.accessibility_persistence_path) == OK,
		"legacy sound-plus-rumble config is persisted only to isolated output")
	SaveData.load_data()
	_check(not SaveData.a11y_haptics_enabled and not SaveData.haptics_enabled
		and is_equal_approx(SaveData.haptics_strength, 0.35),
		"legacy action rumble is ignored without changing master feedback preferences")
	SaveData.set_a11y_haptics_enabled(true)
	SaveData.a11y_haptics_enabled = true
	_check(not SaveData.a11y_haptics_enabled and not SaveData.haptics_enabled
		and is_equal_approx(SaveData.haptics_strength, 0.35),
		"obsolete setter and direct assignment cannot re-enable action rumble")
	SaveData.save_accessibility()
	_check(config.load(SaveData.accessibility_persistence_path) == OK
		and not bool(config.get_value("accessibility", "a11y_haptics_enabled", true))
		and not bool(config.get_value("accessibility", "haptics_enabled", true))
		and is_equal_approx(float(config.get_value("accessibility", "haptics_strength", 0.0)), 0.35),
		"resaving normalizes only obsolete rumble without overwriting player strength")
	SaveData.set_haptics_enabled(true)
	SaveData.set_haptics_strength(0.5)


func _check_defaults() -> void:
	_check(not SaveData.screen_reader_enabled and not title.screen_reader_check.button_pressed,
		"fresh settings default blind assistance OFF in real title UI")
	_check(not SaveData.a11y_haptics_enabled and not Haptics.capability_report().action_cues_enabled,
		"action guidance is sound-only with no obsolete rumble capability")
	_check(SaveData.haptics_enabled and title.haptics_check.button_pressed,
		"master vibration defaults ON while assistance stays sound-only")
	_check(is_equal_approx(SaveData.haptics_strength, 0.5)
		and is_equal_approx(title.haptics_strength_slider.value, 0.5)
		and title.haptics_strength_value.text == "50%",
		"default strength is 50 percent in UI and settings")
	_check(title._a11y_menu_card.find_child("A11yAssistanceOption", true, false) == null
		and title.haptics_check.text == "手柄震动（仅受伤、死亡）",
		"UI removes action-rumble selector and labels feedback as hurt/death only")
	_check(title.a11y_preview_option.item_count == SAMPLE_IDS.size()
		and title.A11Y_PREVIEW_IDS == SAMPLE_IDS,
		"preview selector maps to all six authored sample IDs")
	_check(not A11y.preview_active(), "opening the card does not autoplay a sample")
	_check(title.a11y_preview_play_button.tooltip_text.contains("预备")
		and title.a11y_preview_play_button.tooltip_text.contains("现在")
		and title.a11y_preview_play_button.tooltip_text.contains("背景音乐关闭")
		and title.a11y_preview_play_button.tooltip_text.contains("不会开始游戏或修改设置"),
		"preview instruction explains preparation vs now, BGM off and no settings changes")
	var dim: Control = title.a11y_menu_overlay.get_child(0)
	_check(dim.mouse_filter == Control.MOUSE_FILTER_STOP,
		"accessibility dim blocks hidden settings clickthrough")
	var scroll := _a11y_scroll()
	_check(scroll != null and scroll.follow_focus
		and scroll.horizontal_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED,
		"card follows focus vertically without horizontal scrolling")
	_check(title.a11y_preview_play_button.size.y <= UiKit.ROW_CONTROL_HEIGHT + 6.0
		and title.a11y_preview_stop_button.size.y <= UiKit.ROW_CONTROL_HEIGHT + 6.0,
		"preview actions use compact row buttons")


func _check_setting_controls() -> void:
	title.haptics_check.grab_focus()
	_key(KEY_SPACE)
	await get_tree().process_frame
	_check(not SaveData.haptics_enabled and not title.haptics_check.button_pressed,
		"keyboard toggles the master controller vibration switch")
	_check(title.a11y_preview_notice.text.contains("手柄震动已关闭"),
		"disabled master switch honestly reports sound-only previews")
	title.handle_pad(&"accept")
	_check(SaveData.haptics_enabled and not SaveData.a11y_haptics_enabled,
		"master feedback can be enabled without enabling obsolete action vibration")

	title.haptics_strength_slider.grab_focus()
	title.handle_pad(&"right")
	_check(is_equal_approx(SaveData.haptics_strength, 0.55)
		and title.haptics_strength_value.text == "55%",
		"controller adjusts persisted strength and numeric readout")
	_key(KEY_LEFT)
	await get_tree().process_frame
	_check(is_equal_approx(SaveData.haptics_strength, 0.5),
		"keyboard adjusts strength using the same slider")
	title.haptics_strength_slider.value = 1.0
	title.handle_pad(&"right")
	_check(is_equal_approx(SaveData.haptics_strength, 1.0), "strength stops at 100 percent")
	title.haptics_strength_slider.value = 0.0
	title.handle_pad(&"left")
	_check(is_zero_approx(SaveData.haptics_strength), "strength stops at zero percent")
	title.haptics_strength_slider.value = 0.5

	title.screen_reader_check.grab_focus()
	title.handle_pad(&"accept")
	_check(SaveData.screen_reader_enabled and not SaveData.a11y_haptics_enabled,
		"mode checkbox enables sound-only without changing assistance preference")
	title.handle_pad(&"accept")
	_check(not SaveData.screen_reader_enabled,
		"mode checkbox returns mode OFF without changing master vibration")


func _check_off_mode_samples() -> void:
	var before := _preferences()
	var music_before := _music_state()
	for index in SAMPLE_IDS.size():
		title.a11y_preview_option.select(index)
		title.a11y_preview_option.item_selected.emit(index)
		title.a11y_preview_play_button.grab_focus()
		if index == 0:
			_key(KEY_SPACE)
			await get_tree().process_frame
		else:
			title.handle_pad(&"accept")
		_check(A11y.preview_active(), "%s starts from real UI with blind mode OFF" % SAMPLE_IDS[index])
		_check(_preferences() == before,
			"%s preview does not write preferences or enable mode" % SAMPLE_IDS[index])
		title.a11y_preview_stop_button.grab_focus()
		title.handle_pad(&"accept")
		_check(not A11y.preview_active(), "%s stops immediately through UI" % SAMPLE_IDS[index])
		_check(_preferences() == before and _same_music_state(music_before, _music_state()),
			"%s stop restores effective music and preserves preferences" % SAMPLE_IDS[index])
	_check(_preview_completions >= SAMPLE_IDS.size(), "preview completion signal follows UI stops")
	if not bool(Haptics.capability_report().get("connected", false)):
		_check(title.a11y_preview_notice.text.contains("未连接手柄"),
			"no-pad notice is honest and leaves sound available")
	if not bool(A11y.capability_report().get("speech_available", false)):
		_check(title.a11y_preview_notice.text.contains("语音不可用"),
			"missing speech is reported even after a mode-OFF preview")


func _check_focus_navigation() -> void:
	var controls: Array = title._a11y_controls()
	for added in [title.haptics_check,
			title.haptics_strength_slider, title.a11y_preview_option,
			title.a11y_preview_play_button, title.a11y_preview_stop_button]:
		_check(controls.has(added) and added.focus_mode == Control.FOCUS_ALL,
			"new control %s is in keyboard/controller focus chain" % added.name)
	var available: Array[Control] = []
	for control in controls:
		if control is BaseButton and control.disabled:
			continue
		available.append(control)
	for source in ["keyboard", "controller"]:
		available[0].grab_focus()
		for index in available.size():
			await get_tree().process_frame
			await get_tree().process_frame
			_check(_focus() == available[index],
				"%s reaches %s in reading order" % [source, available[index].name])
			_check(title._a11y_menu_card.get_global_rect().encloses(available[index].get_global_rect()),
				"%s scroll keeps focused %s inside the card" % [source, available[index].name])
			if source == "keyboard":
				_key(KEY_DOWN)
			else:
				title.handle_pad(&"down")
		_check(_focus() == title.a11y_menu_back_button,
			"%s keeps Return reachable and bounds focus at the last row" % source)
		if source == "keyboard":
			_key(KEY_UP)
		else:
			title.handle_pad(&"up")
		await get_tree().process_frame
		_check(_focus() == title.a11y_preview_stop_button,
			"%s returns from Return to Stop" % source)


func _check_native_popups() -> void:
	for option in [title.a11y_preview_option]:
		_check(option.has_meta("ui_pad_popup"), "%s installs native-popup pad forwarding" % option.name)
		option.grab_focus()
		title.handle_pad(&"accept")
		await get_tree().process_frame
		_check(option.get_popup().visible, "%s opens its native popup" % option.name)
		var selected: int = option.selected
		title.handle_pad(&"down")
		title.handle_pad(&"accept")
		_check(not option.get_popup().visible and option.selected == mini(selected + 1, option.item_count - 1)
			and _focus() == option, "%s popup controller selection restores row focus" % option.name)
		title.handle_pad(&"accept")
		title.handle_pad(&"back")
		_check(not option.get_popup().visible and title.is_a11y_menu_open(),
			"Back dismisses %s popup without closing the card" % option.name)
		title.handle_pad(&"accept")
		title.close_a11y_menu()
		_check(not option.get_popup().visible and not title.is_a11y_menu_open()
			and _focus() == title.a11y_button,
			"closing card hides %s popup and restores settings entry focus" % option.name)
		title.open_a11y_menu()
		await get_tree().process_frame


func _check_cancellation() -> void:
	_start_instructions()
	var before := _preferences()
	title.close_a11y_menu()
	_check(not A11y.preview_active() and title.settings_overlay.visible and _preferences() == before,
		"closing accessibility cancels preview without writing settings")
	title.open_a11y_menu()
	_start_instructions()
	title._close_settings()
	_check(not A11y.preview_active() and not title.is_a11y_menu_open()
		and not title.settings_overlay.visible and _preferences() == before,
		"closing outer settings cancels preview and both cards")
	title._open_settings()
	title.open_a11y_menu()
	_start_instructions()
	L10n.set_language("en", false)
	_check(not A11y.preview_active() and title.is_a11y_menu_open() and _preferences() == before,
		"language change cancels old-language preview, not mode or preferences")
	L10n.set_language("zh_CN", false)
	title.screen_reader_check.grab_focus()
	title.handle_pad(&"accept")
	_start_instructions()
	title.screen_reader_check.grab_focus()
	title.handle_pad(&"accept")
	_check(not SaveData.screen_reader_enabled and not A11y.preview_active(),
		"turning blind mode OFF cancels an active sample")
	_start_instructions()
	title.handle_pad(&"back")
	_check(not A11y.preview_active() and not title.is_a11y_menu_open()
		and title.settings_overlay.visible, "controller Back cancels preview at deepest card only")
	title.open_a11y_menu()
	_start_instructions()
	_key(KEY_ESCAPE)
	await get_tree().process_frame
	_check(not A11y.preview_active() and not title.is_a11y_menu_open()
		and title.settings_overlay.visible, "keyboard Escape cancels preview at deepest card only")
	title.open_a11y_menu()
	_start_instructions()
	title.cancel_pause_settings()
	_check(not A11y.preview_active() and not title.is_a11y_menu_open(),
		"pause-settings cancellation also clears preview")


func _start_instructions() -> void:
	title.a11y_preview_option.select(0)
	title.a11y_preview_option.item_selected.emit(0)
	title.a11y_preview_play_button.pressed.emit()
	_check(A11y.preview_active(), "instructions sample is active before cancellation")


func _preferences() -> Dictionary:
	var result := {}
	for field in PREF_FIELDS:
		result[field] = SaveData.get(field)
	result["audio_revision"] = SaveData._audio_revision
	result["a11y_revision"] = SaveData._accessibility_revision
	for field in ["persistence_path", "audio_persistence_path", "accessibility_persistence_path"]:
		var path := String(SaveData.get(field))
		result[field] = FileAccess.get_file_as_bytes(path) if FileAccess.file_exists(path) else PackedByteArray()
	return result


func _music_state() -> Dictionary:
	var bus := AudioServer.get_bus_index("Music")
	return {"muted": AudioServer.is_bus_mute(bus), "bus_db": AudioServer.get_bus_volume_db(bus),
		"player_db": Audio._music.volume_db, "playing": Audio._music.playing,
		"paused": Audio._music.stream_paused, "stream": Audio._music.stream}


func _same_music_state(before: Dictionary, after: Dictionary) -> bool:
	return before["muted"] == after["muted"] and before["playing"] == after["playing"] \
		and before["paused"] == after["paused"] and before["stream"] == after["stream"] \
		and is_equal_approx(before["bus_db"], after["bus_db"]) \
		and is_equal_approx(before["player_db"], after["player_db"])


func _a11y_scroll() -> ScrollContainer:
	for child in title._a11y_menu_card.get_children():
		if child is ScrollContainer:
			return child
	return null


func _focus() -> Control:
	return get_viewport().gui_get_focus_owner()


func _key(code: int) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = pressed
		Input.parse_input_event(event)
	Input.flush_buffered_events()


func _on_gameplay_event() -> void:
	_gameplay_events += 1


func _on_player_died(_reason: StringName) -> void:
	_gameplay_events += 1


func _on_preview_finished() -> void:
	_preview_completions += 1


func _check(ok: bool, label: String) -> void:
	_checks += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])
	if not ok:
		_failures.append(label)
