extends SceneTree
## Native mouse/keyboard acceptance, runnable against a compiled embedded EXE.
var failures := 0

func _initialize() -> void:
	_run.call_deferred()

func _check(okay: bool, label: String) -> void:
	print("[l10n-input] %s %s" % ["PASS" if okay else "FAIL", label])
	if not okay:
		failures += 1

func _find_scroll(node: Node) -> ScrollContainer:
	if node is ScrollContainer:
		return node as ScrollContainer
	for child in node.get_children(true):
		var found := _find_scroll(child)
		if found != null:
			return found
	return null

func _key(popup: PopupMenu, code: int) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.pressed = pressed
		Input.parse_input_event(event)
		Input.flush_buffered_events()

func _run() -> void:
	var language: Node = root.get_node("L10n")
	var save: Node = root.get_node("SaveData")
	# Only the explicit selection later in this probe writes a temporary file.
	var output := OS.get_executable_path().get_base_dir().path_join("_l10n_input_probe")
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--l10n-out="):
			output = arg.trim_prefix("--l10n-out=")
	DirAccess.make_dir_recursive_absolute(output)
	language.set("persistence_path", output.path_join("language.cfg"))
	language.set("fallback_persistence_path", "")
	save.set("persistence_path", output.path_join("save.cfg"))
	save.set("audio_persistence_path", output.path_join("audio.cfg"))
	save.set("audio_fallback_persistence_path", output.path_join("audio-fallback.cfg"))
	save.set("records_fallback_persistence_path", output.path_join("records.cfg"))
	save.set("accessibility_persistence_path", output.path_join("accessibility.cfg"))
	save.set("accessibility_fallback_persistence_path", output.path_join("accessibility-fallback.cfg"))
	save.set("auto_pause_on_focus_loss", false)
	save.set("screen_reader_enabled", false)
	save.set("fullscreen", false)
	save.set("windowed_resolution_index", 0)
	save.set("resolution_index", 0)
	save.call("apply_resolution")
	language.call("set_language", "zh_CN", false)
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await create_timer(0.4).timeout
	var title: Node = main.get("title")
	title.call("_open_settings")
	await create_timer(0.4).timeout
	var option: OptionButton = title.get("language_option")
	var popup := option.get_popup()
	option.grab_focus()
	option.show_popup()
	await create_timer(0.2).timeout
	print("POPUP size=%s max=%s shrink=%s contents_min=%s position=%s window_id=%s embedded=%s" % [popup.size, popup.max_size, popup.get_shrink_height(), popup.get_contents_minimum_size(), popup.position, popup.get_window_id(), popup.is_embedded()])
	var scroll := _find_scroll(popup)
	_check(scroll != null, "native scroll container exists")
	if scroll != null:
		var bar := scroll.get_v_scroll_bar()
		bar.value = bar.min_value
		print("POPUP scroll max=%s page=%s value=%s mode=%s" % [bar.max_value, bar.page, bar.value, scroll.vertical_scroll_mode])
		var before := bar.value
		var wheel := InputEventMouseButton.new()
		wheel.button_index = MOUSE_BUTTON_WHEEL_DOWN
		wheel.position = Vector2(popup.position) + Vector2(popup.size) * 0.5
		wheel.global_position = wheel.position
		wheel.pressed = true
		var motion := InputEventMouseMotion.new()
		motion.position = wheel.position
		motion.global_position = wheel.global_position
		motion.relative = Vector2(4, 4)
		Input.parse_input_event(motion)
		Input.flush_buffered_events()
		Input.parse_input_event(wheel)
		Input.flush_buffered_events()
		await create_timer(0.1).timeout
		_check(bar.value > before, "simulated mouse-wheel input scrolls native language options")
	popup.set_focused_item(0)
	for index in 3:
		_key(popup, KEY_DOWN)
	_check(popup.get_focused_item() == 3, "keyboard down follows Chinese English Japanese Spanish order")
	_key(popup, KEY_ENTER)
	await create_timer(0.1).timeout
	_check(language.get("locale") == "es" and not popup.visible,
		"keyboard Enter selects Spanish and closes only dropdown")
	_check(title.get("settings_overlay").visible, "settings remains open after keyboard selection")
	main.queue_free()
	await process_frame
	print("LOCALIZATION_INPUTS: %s" % ["PASS" if failures == 0 else "FAIL"])
	quit(0 if failures == 0 else 1)
