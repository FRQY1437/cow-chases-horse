extends Node
## The same external assertions can run against source or an exported PCK.
var failures := 0
var checks := 0
var _output := ""
var _visual := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_visual = DisplayServer.get_name() != "headless"
	_output = OS.get_executable_path().get_base_dir().path_join("_l10n_verification")
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--l10n-out="):
			_output = arg.trim_prefix("--l10n-out=")
	DirAccess.make_dir_recursive_absolute(_output)
	_run.call_deferred()


func _check(okay: bool, label: String) -> void:
	checks += 1
	if not okay:
		failures += 1
	print("[l10n] %s %s" % ["PASS" if okay else "FAIL", label])


func _settle() -> void:
	for frame in 6:
		await get_tree().process_frame
	if _visual:
		# Measure final layout, not the transient smaller opening animation.
		await get_tree().create_timer(0.4).timeout


func _capture(label: String) -> void:
	if not _visual:
		return
	await get_tree().create_timer(0.3).timeout
	await RenderingServer.frame_post_draw
	var path := _output.path_join(label + ".png")
	_check(get_viewport().get_texture().get_image().save_png(path) == OK,
		"real renderer capture " + label)


func _in_view(control: Control, label: String) -> void:
	_check(get_viewport().get_visible_rect().grow(2.0).encloses(control.get_global_rect()),
		"800x600 layout " + label + " " + str(control.get_global_rect()))
	var ancestor := control.get_parent()
	while ancestor != null:
		if ancestor is Control and ancestor.clip_contents:
			_check(ancestor.get_global_rect().grow(2.0).encloses(control.get_global_rect()),
				"not clipped by ancestor " + label)
		ancestor = ancestor.get_parent()


func _find_scroll(node: Node) -> ScrollContainer:
	if node is ScrollContainer:
		return node as ScrollContainer
	for child in node.get_children(true):
		var found := _find_scroll(child)
		if found != null:
			return found
	return null


func _run() -> void:
	var original_locale := L10n.locale
	L10n.persistence_path = _output.path_join("language.cfg")
	L10n.fallback_persistence_path = _output.path_join("language-fallback.cfg")
	SaveData.persistence_path = _output.path_join("save.cfg")
	SaveData.audio_persistence_path = _output.path_join("audio.cfg")
	SaveData.audio_fallback_persistence_path = _output.path_join("audio-fallback.cfg")
	SaveData.records_fallback_persistence_path = _output.path_join("records.cfg")
	SaveData.accessibility_persistence_path = _output.path_join("accessibility.cfg")
	SaveData.accessibility_fallback_persistence_path = _output.path_join("accessibility-fallback.cfg")
	SaveData.screen_reader_enabled = false
	SaveData.auto_pause_on_focus_loss = false
	SaveData.fullscreen = false
	SaveData.windowed_resolution_index = 0
	SaveData.resolution_index = 0
	SaveData.apply_resolution()
	_check(L10n.catalog_errors.is_empty(), "catalogs load with no missing translations/placeholders")
	_check(L10n.catalog.size() >= 100, "full UI and accessibility catalogs are present")
	_check(L10n.LOCALES == ["zh_CN", "en", "ja", "es", "ru", "ko"], "requested language order")
	_check(L10n.font != null, "bundled font loads")
	if L10n.font == null:
		get_tree().quit(1)
		return
	var missing_glyphs: Dictionary = {}
	# Check every translated character, including native language names. No system
	# fallback is counted as successful bundled glyph coverage.
	for source in L10n.catalog:
		for text in [source] + L10n.catalog[source].values():
			for character in String(text):
				if character in ["\n", "\t", "\r"]:
					continue
				if not L10n.font.has_char(character.unicode_at(0)):
					missing_glyphs[character] = true
	for name in L10n.NAMES:
		for character in name:
			if not L10n.font.has_char(character.unicode_at(0)):
				missing_glyphs[character] = true
	_check(missing_glyphs.is_empty(), "bundled glyph coverage: " + str(missing_glyphs.keys()))

	# FONT WEIGHT GUARD.
	#
	# The multilingual build swapped the previous default face for the bundled
	# Noto Sans CJK *Regular*, which visibly thinned every menu and HUD string.
	# The fix re-renders that single face with a global synthetic embolden, so
	# assert the weight is really applied to the shared theme hooks AND that the
	# bundled file itself is still the untouched Regular (a second font file, or a
	# quietly swapped face, would invalidate the measurement behind UI_EMBOLDEN).
	_check(L10n.UI_EMBOLDEN > 0.0,
		"UI weight offset is positive  [%.2f]" % L10n.UI_EMBOLDEN)
	var shipped_font := L10n.font as FontVariation
	_check(shipped_font != null and shipped_font.base_font != null,
		"shipped UI face is the bundled font with an added weight offset")
	if shipped_font != null:
		_check(is_equal_approx(shipped_font.variation_embolden, L10n.UI_EMBOLDEN),
			"shipped UI face carries exactly the declared UI weight  [%.2f]" % shipped_font.variation_embolden)
	_check(ThemeDB.fallback_font == L10n.font and ThemeDB.get_default_theme().default_font == L10n.font,
		"both global theme font hooks use the weighted UI face")
	var emphasised_control := Label.new()
	UiKit.apply_bold(emphasised_control)
	var emphasised: Font = emphasised_control.get_theme_font("font")
	emphasised_control.free()
	_check(emphasised is FontVariation
		and is_equal_approx((emphasised as FontVariation).variation_embolden,
			L10n.UI_EMBOLDEN + 0.75),
		"HUD emphasis adds weight on top of the shared UI weight instead of replacing it")

	L10n.set_language("zh_CN", false)
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await _settle()
	var title = main.title
	_check(title.start_button.get_node("TextForeground").get_theme_font("font") == L10n.font,
		"visible UI uses bundled font")
	_check(title.language_option.get_popup().get_theme_font("font") == L10n.font,
		"native popup uses bundled font")
	_check(title.language_option is OptionButton, "settings language dropdown exists")
	_check(title.language_option.item_count == 6, "six language options")
	for index in 6:
		_check(title.language_option.get_item_text(index) == L10n.NAMES[index],
			"native language name at index %d" % index)
	_check(title._settings_controls().has(title.language_option), "dropdown belongs to controller focus walk")
	title._open_settings()
	await _settle()
	title.language_option.grab_focus()
	title.handle_pad(&"accept")
	await _settle()
	var popup: PopupMenu = title.language_option.get_popup()
	_check(popup.visible and popup.max_size.y > 0 and popup.max_size.y <= 180,
		"bounded native popup enables scrolling")
	var popup_scroll := _find_scroll(popup)
	_check(popup_scroll != null, "native popup contains a real scroll container")
	if popup_scroll != null:
		var scrollbar := popup_scroll.get_v_scroll_bar()
		_check(scrollbar.max_value > scrollbar.page, "language list has scrollable overflow")
	for index in 5:
		title.handle_pad(&"down")
	_check(popup.get_focused_item() == 5, "controller reaches bottom language item")
	title.handle_pad(&"accept")
	_check(L10n.locale == "ko" and not popup.visible, "controller selects Korean without closing settings")
	_check(title.settings_overlay.visible and title.language_option.has_focus(), "selection preserves settings and focus")
	await _settle()
	_check(popup.size.y <= 180, "popup height is actually constrained")
	L10n.set_language("zh_CN", false)
	title.language_option.show_popup()
	await _settle()
	await _capture("language-dropdown")
	title._close_settings()
	_check(not popup.visible, "closing settings also closes language popup")

	for language in L10n.LOCALES:
		L10n.set_language(language, false)
		await _settle()
		_check(title._title_label.get_theme_color("font_color") == Color("#ffd45e"),
			"game title preserves original yellow " + language)
		_check(TranslationServer.get_locale().begins_with(language.split("_")[0]), "TranslationServer locale " + language)
		var start: Label = title.start_button.get_node("TextForeground")
		_check(start.tr(start.text) == tr("开始游戏"), "native static menu translation " + language)
		_check(PadInput.hint("menu") == tr("方向键导航 · Enter 确认 · ESC 返回"), "keyboard prompt translation " + language)
		_check(title.best.text == L10n.render("最高分  %d\n最高米数  %d 米", [SaveData.best_score, SaveData.best_distance_meters]),
			"record formats retranslate " + language)
		await _capture(language + "-title")
		title._open_settings()
		await _settle()
		for control in title._settings_controls():
			_in_view(control, language + " settings " + str(control.name))
		_check(title.language_option.selected == L10n.locale_index(), "selected language stays in sync " + language)
		await _capture(language + "-settings")
		title.open_a11y_menu()
		await _settle()
		for control in title._a11y_controls():
			if control.is_visible_in_tree():
				if control is BaseButton and control.disabled:
					continue
				# The enlarged card uses follow-focus scrolling; measure the row
				# after focus makes it reachable, not before scrolling to it.
				control.grab_focus()
				await _settle()
				_in_view(control, language + " accessibility " + str(control.name))
		await _capture(language + "-accessibility")
		title.close_a11y_menu()
		title._close_settings()
		title.show_mode_selection()
		await _settle()
		_in_view(title.endless_button, language + " endless mode")
		_in_view(title.challenge_button, language + " challenge mode")
		_in_view(title.mode_back_button, language + " mode back")
		await _capture(language + "-modes")
		title.close_mode_selection()
		main.gameover.visible = true
		main.gameover.show_challenge_result(false, 120, 1450, 0, &"hearts_empty")
		await _settle()
		_in_view(main.gameover.panel, language + " result panel")
		await _capture(language + "-results")
		main.gameover.visible = false

	# Language persistence is separate from records/audio/accessibility checkpoints.
	L10n.set_language("ru")
	var saved := ConfigFile.new()
	_check(saved.load(L10n.persistence_path) == OK and saved.get_value("language", "locale") == "ru", "primary preference saved")
	_check(saved.load(L10n.fallback_persistence_path) == OK and saved.get_value("language", "locale") == "ru", "portable preference mirror saved")
	L10n.set_language("en", false)
	L10n.load_preference()
	_check(L10n.locale == "ru", "restart reloads saved language")
	L10n.persistence_path = _output.path_join("missing-directory/language.cfg")
	L10n.set_language("ja")
	L10n.set_language("en", false)
	L10n.load_preference()
	_check(L10n.locale == "ja", "fallback restores when primary storage is unavailable")
	L10n.persistence_path = _output.path_join("language.cfg")
	L10n.set_language("invalid-locale", false)
	_check(L10n.locale == "zh_CN", "unknown language safely defaults to Chinese")

	main.choose_mode(1)
	await _settle()
	main._countdown = 0.0
	main.state = main.State.RUNNING
	main.world.boss_arena = true
	main.boss.active = true
	main.boss.phase = 2
	main.boss.cow_pending = true
	main.boss.cow_approach_left = 1.2
	main.hud.set_boss_status(main.boss.status_text(), main.boss.cow_warning_text())
	main._apply_state(main.State.PAUSED)
	title.open_pause_settings()
	await _settle()
	var before_score: float = main.world.score
	var before_hearts: int = main.get("hearts")
	var before_distance: float = main.world.distance
	L10n.set_language("es", false)
	await _settle()
	_check(main.hud.boss_label.text == main.boss.status_text(), "paused boss progression text changes language")
	_check(is_equal_approx(main.boss.cow_approach_left, 1.2)
		and main.hud.cow_warning.visible and main.hud.cow_warning.text == main.boss.cow_warning_text(),
		"paused language switch preserves cow warning and countdown")
	_check(get_tree().paused and title.is_pause_settings_open(), "language switching does not unpause gameplay")
	_check(is_equal_approx(main.world.score, before_score) and int(main.get("hearts")) == before_hearts
		and is_equal_approx(main.world.distance, before_distance), "language switching preserves score hearts distance")
	title._close_settings()
	get_tree().paused = false
	L10n.set_language(original_locale, false)
	main.queue_free()
	await _settle()
	print("LOCALIZATION_REGRESSION: %s (%d checks, %d failed)" % ["PASS" if failures == 0 else "FAIL", checks, failures])
	get_tree().quit(0 if failures == 0 else 1)
