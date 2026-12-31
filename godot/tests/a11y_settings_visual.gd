extends Node
## Independent real-render verification of the new accessibility card in six
## locales. No headless mode, editor/import/build, fake hazards or physics stepping.
## Run: Godot --path godot --rendering-method gl_compatibility --fixed-fps 60
##      res://tests/a11y_settings_visual.tscn
## Captures: res://_verification/a11y-ui/<locale>-preview/stop/return.png

const MAIN_SCENE := "res://scenes/main.tscn"
const OUTPUT_DIR := "res://_verification/a11y-ui"
const WAIT_TIMEOUT_MSEC := 5000
const WAIT_MAX_FRAMES := 20000

var main: Node
var title: Node
var _draw_count := 0
var _checks := 0
var _failures: Array[String] = []
var _captures: Array[Dictionary] = []
var _scroll: ScrollContainer
var _instruction: Label


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_run.call_deferred()


func _run() -> void:
	_check(DisplayServer.get_name() != "headless", "requires an actual display renderer")
	if DisplayServer.get_name() == "headless":
		get_tree().quit(1)
		return
	_check(DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUTPUT_DIR)) == OK,
		"render capture directory is writable")
	_isolate_preferences()
	main = load(MAIN_SCENE).instantiate()
	add_child(main)
	title = main.title
	_scroll = title._a11y_menu_card.get_child(0) as ScrollContainer
	_instruction = _find_instruction(_scroll)
	RenderingServer.frame_post_draw.connect(_on_frame_post_draw)
	await get_tree().create_timer(0.5).timeout
	title.settings_button.pressed.emit()
	await get_tree().create_timer(0.35).timeout
	_check(L10n.catalog_errors.is_empty(), "six-language catalogs have no placeholder errors")
	_check(_instruction != null, "real title card contains the preview instruction label")
	_check(get_viewport().get_visible_rect().size == Vector2(800, 600),
		"actual rendered viewport is the shipped 800 by 600 canvas")

	for locale in L10n.LOCALES:
		L10n.set_language(locale, false)
		title.a11y_button.grab_focus()
		title.a11y_button.pressed.emit()
		await _settle()
		_check(title.is_a11y_menu_open(), "%s real accessibility button opens the card" % locale)
		_check(get_viewport().get_visible_rect().grow(1.0).encloses(title._a11y_menu_card.get_global_rect()),
			"%s accessibility card stays inside the real canvas" % locale)
		_check(_scroll.follow_focus and _scroll.horizontal_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED,
			"%s uses native follow-focus vertical scrolling" % locale)
		_check(_horizontal_content_fits(_scroll.get_child(0)),
			"%s every translated row stays within the card horizontally" % locale)
		_check_button_text(title.haptics_check, locale + " vibration checkbox", true)
		_check(title._a11y_menu_card.find_child("A11yAssistanceOption", true, false) == null,
			"%s has no obsolete action vibration selector" % locale)
		_check_button_text(title.a11y_preview_option, locale + " sample selector")

		if locale == "zh_CN":
			title.colorblind_option.grab_focus()
			_key(KEY_UP)
			await _settle()
			_check_focus_visible(title.colorblind_option, locale + " top preset")
			_check(_scroll.scroll_vertical == 0, "Chinese top screenshot is at the top of the real scroll")
			await _capture(locale, "top", title.colorblind_option)

		# Counter is deliberately chosen because its selector translation is one of
		# the longer choices. Play is reached through an actual native keyboard step.
		title.a11y_preview_option.select(3)
		title.a11y_preview_option.item_selected.emit(3)
		title.a11y_preview_option.grab_focus()
		_key(KEY_DOWN)
		await _settle()
		_check_focus_visible(title.a11y_preview_play_button, locale + " Play sample")
		_check_button_text(title.a11y_preview_play_button, locale + " Play sample")
		_key(KEY_ENTER)
		await _settle()
		_check(A11y.preview_active(), "%s real Play button starts authored preview with mode OFF" % locale)
		_check(not SaveData.screen_reader_enabled,
			"%s rendered preview does not enable blind mode" % locale)
		_check_focus_visible(title.a11y_preview_play_button, locale + " active Play sample")
		_check_instruction(locale)
		await _capture(locale, "preview", title.a11y_preview_play_button)

		_key(KEY_DOWN)
		_key(KEY_ENTER)
		await _settle()
		_check(not A11y.preview_active(), "%s real Stop button cancels playback" % locale)
		_check_focus_visible(title.a11y_preview_stop_button, locale + " Stop")
		_check_button_text(title.a11y_preview_stop_button, locale + " Stop")
		await _capture(locale, "stop", title.a11y_preview_stop_button)

		# Both keyboard and controller share the actual focus chain; the rendered
		# Return state is reached using the existing controller-menu API.
		title.handle_pad(&"down")
		await _settle()
		_check_focus_visible(title.a11y_menu_back_button, locale + " Return")
		_check(_scroll.scroll_vertical > 0, "%s Return focus genuinely scrolls the tall card" % locale)
		_check_button_text(title.a11y_menu_back_button, locale + " Return")
		_check_instruction(locale)
		await _capture(locale, "return", title.a11y_menu_back_button)
		_key(KEY_ENTER)
		await _settle()
		_check(not title.is_a11y_menu_open() and title.settings_overlay.visible
			and get_viewport().gui_get_focus_owner() == title.a11y_button,
			"%s real Return closes only the card and restores settings focus" % locale)

	_check(_captures.size() == 19, "nineteen real framebuffer captures cover six locales and Chinese top")
	_check(main.state == main.State.TITLE and not main.world.running
		and is_zero_approx(main.world.distance) and is_zero_approx(main.world.score),
		"rendered previews never create or advance gameplay")
	var manifest := FileAccess.open(OUTPUT_DIR.path_join("captures.json"), FileAccess.WRITE)
	_check(manifest != null, "render provenance manifest opens")
	if manifest != null:
		manifest.store_string(JSON.stringify({"display": DisplayServer.get_name(),
			"renderer": RenderingServer.get_current_rendering_method(),
			"checks": _checks, "failures": _failures, "captures": _captures}, "\t"))
		manifest.close()
	RenderingServer.frame_post_draw.disconnect(_on_frame_post_draw)
	A11y.stop_preview()
	main.queue_free()
	await get_tree().process_frame
	for failure in _failures:
		push_error(failure)
	print("A11Y_SETTINGS_VISUAL: %s (%d checks, %d failed, %d captures)" % [
		"PASS" if _failures.is_empty() else "FAIL", _checks, _failures.size(), _captures.size()])
	get_tree().quit(0 if _failures.is_empty() else 1)


func _isolate_preferences() -> void:
	SaveData.persistence_path = OUTPUT_DIR.path_join("save.cfg")
	SaveData.audio_persistence_path = OUTPUT_DIR.path_join("audio.cfg")
	SaveData.accessibility_persistence_path = OUTPUT_DIR.path_join("accessibility.cfg")
	SaveData.records_fallback_persistence_path = ""
	SaveData.audio_fallback_persistence_path = ""
	SaveData.accessibility_fallback_persistence_path = ""
	L10n.persistence_path = OUTPUT_DIR.path_join("language.cfg")
	L10n.fallback_persistence_path = ""
	SaveData.auto_pause_on_focus_loss = false
	SaveData.set_window_mode(false)
	SaveData.set_resolution(0)
	SaveData.set_colorblind_mode(SaveData.Colorblind.OFF)
	SaveData.set_screen_reader_enabled(false)
	SaveData.set_haptics_enabled(true)
	SaveData.set_haptics_strength(0.5)
	SaveData.set_a11y_haptics_enabled(false)
	L10n.set_language("zh_CN", false)


func _settle() -> void:
	for frame in 8:
		await get_tree().process_frame
	var target := _draw_count + 1
	var deadline := Time.get_ticks_msec() + WAIT_TIMEOUT_MSEC
	var frames := 0
	while _draw_count < target and Time.get_ticks_msec() < deadline and frames < WAIT_MAX_FRAMES:
		await get_tree().process_frame
		frames += 1
	_check(_draw_count >= target, "bounded real rendering pass completes after focus/layout change")


func _on_frame_post_draw() -> void:
	_draw_count += 1


func _check_focus_visible(control: Control, label: String) -> void:
	_check(get_viewport().gui_get_focus_owner() == control and control.is_visible_in_tree(),
		label + " owns actual visible focus")
	_check(PadInput.focus_visible(), label + " has a rendered navigation focus ring")
	_check(title._a11y_menu_card.get_global_rect().grow(1.0).encloses(control.get_global_rect()),
		label + " rectangle fits the rendered card")
	_check(get_viewport().get_visible_rect().grow(1.0).encloses(control.get_global_rect()),
		label + " rectangle fits the real viewport")
	var ancestor := control.get_parent()
	while ancestor != null:
		if ancestor is Control and ancestor.clip_contents:
			_check(ancestor.get_global_rect().grow(1.0).encloses(control.get_global_rect()),
				label + " is not clipped by " + String(ancestor.name))
		ancestor = ancestor.get_parent()


func _check_button_text(button: Button, label: String, checkbox := false) -> void:
	var translated := button.tr(button.text)
	var font := button.get_theme_font("font")
	var size := button.get_theme_font_size("font_size")
	var text_width := font.get_string_size(translated, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var extra := button.get_theme_stylebox("normal").get_minimum_size().x
	if button is OptionButton:
		extra += button.get_theme_icon("arrow").get_width() + 4.0
	elif checkbox:
		extra += button.get_theme_icon("checked").get_width() + 4.0
	_check(text_width + extra <= button.size.x + 2.0,
		"%s full translated text fits without ellipsis (%.1f + %.1f <= %.1f)" % [
			label, text_width, extra, button.size.x])
	var missing: Array[String] = []
	for character in translated:
		if character not in ["\n", "\t", "\r"] and not font.has_char(character.unicode_at(0)):
			missing.append(character)
	_check(missing.is_empty(), label + " has complete bundled glyph coverage")


func _check_instruction(locale: String) -> void:
	if _instruction == null:
		return
	_check(_instruction.autowrap_mode != TextServer.AUTOWRAP_OFF
		and _instruction.get_visible_line_count() >= _instruction.get_line_count(),
		"%s long translated instruction wraps completely, not vertically truncated" % locale)
	_check(_instruction.size.x <= _scroll.size.x + 1.0,
		"%s long instruction fits the scroll width" % locale)
	if get_viewport().gui_get_focus_owner() == title.a11y_menu_back_button:
		_check(_scroll.get_global_rect().grow(1.0).encloses(_instruction.get_global_rect()),
			"%s full long instruction is visible within the actual scroll clip at Return" % locale)
		_check(_scroll.get_global_rect().grow(1.0).encloses(title.a11y_preview_notice.get_global_rect()),
			"%s complete capability notice is visible within the actual scroll clip at Return" % locale)


func _horizontal_content_fits(node: Node) -> bool:
	var scroll_rect := _scroll.get_global_rect()
	for child in node.get_children():
		if child is Control:
			var rect: Rect2 = child.get_global_rect()
			if rect.position.x < scroll_rect.position.x - 1.0 or rect.end.x > scroll_rect.end.x + 1.0:
				return false
		if not _horizontal_content_fits(child):
			return false
	return true


func _find_instruction(node: Node) -> Label:
	if node is Label and node.text == title.A11Y_PREVIEW_INSTRUCTION:
		return node as Label
	for child in node.get_children():
		var found := _find_instruction(child)
		if found != null:
			return found
	return null


func _capture(locale: String, pose: String, focused: Control) -> void:
	await _settle()
	var image := get_viewport().get_texture().get_image()
	_check(image != null and not image.is_empty(), locale + " " + pose + " real framebuffer is available")
	if image == null or image.is_empty():
		return
	_check(image.get_size() == Vector2i(800, 600), locale + " " + pose + " capture is full 800 by 600")
	_check(image.get_pixel(400, 300) != image.get_pixel(0, 0),
		locale + " " + pose + " actual rendered panel differs from background")
	var path := OUTPUT_DIR.path_join("%s-%s.png" % [locale, pose])
	_check(image.save_png(path) == OK, locale + " " + pose + " real framebuffer saves to PNG")
	_captures.append({"locale": locale, "pose": pose, "path": path,
		"provenance": "actual_main_title_ui_native_focus_after_real_frame_post_draw",
		"focused_control": String(focused.name), "focus_rect": str(focused.get_global_rect()),
		"card_rect": str(title._a11y_menu_card.get_global_rect()),
		"scroll_y": _scroll.scroll_vertical, "rendered_frames": _draw_count,
		"preview_active": A11y.preview_active(), "blind_mode_enabled": SaveData.screen_reader_enabled,
		"instruction_lines": _instruction.get_line_count() if _instruction != null else 0})
	print("CAPTURED ", path)


func _key(code: int) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = pressed
		Input.parse_input_event(event)
	Input.flush_buffered_events()


func _check(ok: bool, label: String) -> void:
	_checks += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])
	if not ok:
		_failures.append(label)
