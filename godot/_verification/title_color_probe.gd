extends SceneTree
## Run from source or against the published embedded EXE; never touch player saves.
const EXPECTED_YELLOW := Color("#ffd45e")
var failures := 0
var checks := 0
var output := ""

func _initialize() -> void:
	_run.call_deferred()

func _check(okay: bool, label: String) -> void:
	checks += 1
	if not okay:
		failures += 1
	print("[title-color] %s %s" % ["PASS" if okay else "FAIL", label])

func _run() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--title-out="):
			output = arg.trim_prefix("--title-out=")
	if output.is_empty():
		push_error("Pass --title-out= with an isolated writable verification directory")
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(output)
	var save: Node = root.get_node("SaveData")
	var language: Node = root.get_node("L10n")
	var palette: Node = root.get_node("Palette")
	var original_locale: String = language.get("locale")
	var original_colors: Dictionary = {}
	for name in palette.get("COLOR_NAMES"):
		original_colors[name] = palette.get(name)
	for name in ["persistence_path", "audio_persistence_path", "audio_fallback_persistence_path",
			"records_fallback_persistence_path", "accessibility_persistence_path",
			"accessibility_fallback_persistence_path"]:
		save.set(name, output.path_join(name + ".cfg"))
	language.set("persistence_path", output.path_join("language.cfg"))
	language.set("fallback_persistence_path", "")
	save.set("auto_pause_on_focus_loss", false)
	save.set("screen_reader_enabled", false)
	save.set("fullscreen", false)
	save.set("windowed_resolution_index", 0)
	save.set("resolution_index", 0)
	save.call("apply_resolution")
	var presets = load("res://scripts/a11y_presets.gd")
	for mode in 4:
		palette.call("apply_overrides", presets.overrides_for(mode))
		var accent: Color = palette.get("UI_ACCENT")
		var main = load("res://scenes/main.tscn").instantiate()
		root.add_child(main)
		await process_frame
		var title = main.get("title")
		var label: Label = title.get("_title_label")
		_check(label != null and label.name == "GameTitle", "identified decorative game title preset %d" % mode)
		for locale in language.get("LOCALES"):
			language.call("set_language", locale, false)
			await process_frame
			_check(label.get_theme_color("font_color") == EXPECTED_YELLOW,
				"original yellow in preset %d locale %s" % [mode, locale])
			_check(palette.get("UI_ACCENT") == accent,
				"gameplay/accessibility accent unchanged preset %d locale %s" % [mode, locale])
		_check(title.start_button.get_node("TextForeground").get_theme_color("font_color") == Color.WHITE,
			"menu text stays white preset %d" % mode)
		if mode == 0 and DisplayServer.get_name() != "headless":
			language.call("set_language", "zh_CN", false)
			await create_timer(0.35).timeout
			await RenderingServer.frame_post_draw
			_check(root.get_texture().get_image().save_png(output.path_join("yellow-title.png")) == OK,
				"rendered yellow title capture")
		main.queue_free()
		await process_frame
	for name in original_colors:
		palette.set(name, original_colors[name])
	language.call("set_language", original_locale, false)
	print("TITLE_COLOR_REGRESSION: %s (%d checks)" % ["PASS" if failures == 0 else "FAIL", checks])
	quit(0 if failures == 0 else 1)
