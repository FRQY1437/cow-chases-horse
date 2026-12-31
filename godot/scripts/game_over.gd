extends CanvasLayer
## Endless/challenge results. The controller owns retries, modes and saving.

signal retry_requested
signal return_to_title_requested
signal mode_selection_requested

var _t := 0.0
var _open_tween: Tween
var panel: PanelContainer
var title_label: Label
var score_label: Label
var record: Label
var hint: Label
var dist_label: Label
var best_distance_label: Label
var result_description: Label
var retry_button: Button
var mode_button: Button
var return_to_title_button: Button
var _actions_enabled := true
var _score_caption: Label
var _result_buttons: HBoxContainer


func _ready() -> void:
	layer = 30
	_build()
	PadInput.prompts_changed.connect(_refresh_prompts)
	_refresh_prompts()


func _build() -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	panel = UiKit.make_panel(Color(0.11, 0.16, 0.22, 0.94), Palette.UI_BORDER)
	panel.set_anchors_preset(Control.PRESET_CENTER)
	root.add_child(panel)
	_set_panel_size(Vector2(480, 320))

	var col := VBoxContainer.new()
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_theme_constant_override("separation", 8)
	panel.add_child(col)

	title_label = UiKit.make_label("被奶牛追上了!", 36, Palette.UI_DANGER)
	title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(title_label)

	_score_caption = UiKit.make_label("本次得分", 16, Palette.UI_TEXT_DIM)
	_score_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(_score_caption)

	score_label = UiKit.make_label("0", 64, Palette.UI_ACCENT)
	score_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(score_label)

	record = UiKit.make_label("★ 新纪录 ★", 24, Palette.UI_ACCENT)
	record.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	record.visible = false
	col.add_child(record)

	result_description = UiKit.make_label("", 18, Palette.UI_TEXT)
	result_description.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	result_description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	result_description.visible = false
	col.add_child(result_description)

	dist_label = UiKit.make_label("", 16, Palette.UI_TEXT_DIM)
	dist_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(dist_label)

	best_distance_label = UiKit.make_label("", 16, Palette.UI_TEXT_DIM)
	best_distance_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(best_distance_label)

	hint = UiKit.make_label("按 R 立即重来 / 空格再来一次", 18, Palette.UI_TEXT)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(hint)

	_result_buttons = HBoxContainer.new()
	_result_buttons.add_theme_constant_override("separation", 12)
	_result_buttons.visible = true
	_result_buttons.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(_result_buttons)
	retry_button = UiKit.make_button("同模式重开 (R)", 17)
	retry_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	retry_button.custom_minimum_size.y = 46.0
	retry_button.pressed.connect(_on_retry_pressed)
	_result_buttons.add_child(retry_button)
	mode_button = UiKit.make_button("选择模式", 17)
	mode_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mode_button.custom_minimum_size.y = 46.0
	mode_button.pressed.connect(_on_mode_pressed)
	_result_buttons.add_child(mode_button)
	return_to_title_button = UiKit.make_button("返回标题 (ESC)", 17)
	return_to_title_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return_to_title_button.custom_minimum_size.y = 46.0
	return_to_title_button.pressed.connect(_on_return_to_title_pressed)
	_result_buttons.add_child(return_to_title_button)
	UiKit.configure_focus([retry_button, mode_button, return_to_title_button])

	# Labels are presentation only; only the explicit buttons consume clicks.
	for label in [title_label, _score_caption, score_label, record,
			result_description, dist_label, best_distance_label, hint]:
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		if label not in [score_label, _score_caption, record]:
			label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	for button in [retry_button, mode_button, return_to_title_button]:
		button.clip_text = true
		button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		button.resized.connect(_fit_result_buttons)
	panel.resized.connect(func(): panel.pivot_offset = panel.size * 0.5)
	panel.pivot_offset = panel.size * 0.5


func show_result(score: int, is_best: bool, distance_meters: int, best: int,
		best_distance_meters: int, reason: StringName) -> void:
	# Restore EVERY challenge-specific presentation detail before endless results.
	L10n.bind_text(title_label, _death_text(reason))
	title_label.add_theme_color_override("font_color", Palette.UI_DANGER)
	title_label.add_theme_font_size_override("font_size", 36)
	L10n.bind_text(_score_caption, "本次得分")
	L10n.bind_text(score_label, "%d", [score])
	score_label.add_theme_font_size_override("font_size", 64)
	record.visible = is_best
	if is_best:
		L10n.bind_text(record, "★ 新纪录 ★")
	else:
		L10n.bind_text(record, "最高分  %d", [best])
	result_description.visible = false
	L10n.bind_text(result_description, "")
	L10n.bind_text(dist_label, "本次距离  %d 米", [distance_meters])
	L10n.bind_text(best_distance_label, "最高米数  %d 米", [best_distance_meters])
	_refresh_prompts()
	hint.add_theme_font_size_override("font_size", 18)
	_result_buttons.visible = true
	_set_panel_size(Vector2(660, 386))
	_animate_open()
	# Speak the whole result, not just the cause: a blind player cannot read the
	# score, distance or record off the panel.
	A11y.speak(tr("%s。得分 %d，距离 %d 米，最高分 %d，最高米数 %d 米%s")
		% [title_label.text, score, distance_meters, best, best_distance_meters,
			tr("，新纪录") if is_best else ""], A11y.Priority.HIGH, "result", 0.0, false)


func show_challenge_result(won: bool, score: int, distance_meters: int,
		hearts: int, reason: StringName = &"", difficulty: int = 0,
		newly_unlocked: bool = false) -> void:
	var hardcore := difficulty == 1
	L10n.bind_text(title_label,
		("硬核挑战胜利！" if won else "硬核挑战结束") if hardcore \
		else ("挑战胜利！" if won else "挑战失败"))
	title_label.add_theme_color_override("font_color",
		Color("#8be3b0") if won else Palette.UI_DANGER)
	title_label.add_theme_font_size_override("font_size", 34)
	L10n.bind_text(_score_caption, "挑战得分")
	L10n.bind_text(score_label, "%d", [score])
	score_label.add_theme_font_size_override("font_size", 52)
	record.visible = false
	L10n.bind_text(record, "")
	var description := "诺米已安全送医，硬核挑战完成！" if hardcore and won \
		else ("诺米已安全送医，挑战完成！" if won else _challenge_reason_text(reason))
	if newly_unlocked:
		description = "诺米已安全送医，挑战完成！\n硬核模式已解锁！"
	L10n.bind_text(result_description, description)
	result_description.visible = true
	L10n.bind_text(dist_label, "本次距离  %d 米", [maxi(0, distance_meters)])
	# Keep the nested source and number, not a pretranslated progress string.
	var progress: Dictionary = L10n.message("已抵达诺米") if distance_meters >= 2000 \
		else L10n.message("距 2000 米还有 %d 米", [maxi(0, 2000 - distance_meters)])
	var difficulty_name := tr("硬核模式") if hardcore else tr("休闲模式")
	L10n.bind_text(best_distance_label, "难度  %s · 剩余心数  %d · %s",
		[difficulty_name, maxi(0, hearts), progress])
	var progress_text := tr("已抵达诺米") if distance_meters >= 2000 \
		else tr("距 2000 米还有 %d 米") % maxi(0, 2000 - distance_meters)
	_refresh_prompts()
	hint.add_theme_font_size_override("font_size", 17)
	_result_buttons.visible = true
	_set_panel_size(Vector2(660, 456))
	_animate_open()
	A11y.speak(tr("%s。%s得分 %d，距离 %d 米，剩余 %d 心。%s")
		% [title_label.text, result_description.text, score,
			maxi(0, distance_meters), maxi(0, hearts), progress_text],
		A11y.Priority.HIGH, "result", 0.0, false)


## The root owns the restart-guard clock; all three mouse/keyboard actions share
## its gate, just like the root-routed A/B/X commands. Enabling restores Retry.
func set_actions_enabled(enabled: bool) -> void:
	_actions_enabled = enabled
	for button in [retry_button, mode_button, return_to_title_button]:
		button.disabled = not enabled
		button.focus_mode = Control.FOCUS_ALL if enabled else Control.FOCUS_NONE
		if not enabled and button.has_focus():
			button.release_focus()
	if enabled:
		_focus_retry.call_deferred()


func _focus_retry() -> void:
	if visible and _actions_enabled and retry_button.is_visible_in_tree():
		retry_button.grab_focus()


func handle_pad(command: StringName) -> void:
	if not visible or not _actions_enabled:
		return
	match command:
		&"back": _on_return_to_title_pressed()
		&"extra": _on_mode_pressed()
		_: UiKit.pad_menu([retry_button, mode_button, return_to_title_button], command, true)


func _refresh_prompts() -> void:
	hint.text = PadInput.hint("results")
	if PadInput.is_gamepad():
		L10n.bind_text(retry_button, "同模式重开")
	else:
		L10n.bind_text(retry_button, "同模式重开 (%s)", ["R"])
	L10n.bind_text(return_to_title_button, "返回主菜单 (%s)", [
		PadInput.button_label("back") if PadInput.is_gamepad() else "ESC"])
	if PadInput.is_gamepad():
		L10n.bind_text(mode_button, "选择模式 (%s)", [PadInput.button_label("extra")])
	else:
		L10n.bind_text(mode_button, "选择模式")
	_fit_result_buttons.call_deferred()


func _fit_result_buttons() -> void:
	for button in [retry_button, mode_button, return_to_title_button]:
		var font_size := 17
		var available: float = maxf(100.0, button.size.x - 44.0)
		while font_size > 12 and L10n.font.get_string_size(button.text,
				HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > available:
			font_size -= 1
		button.add_theme_font_size_override("font_size", font_size)


func _on_retry_pressed() -> void:
	if _actions_enabled:
		retry_requested.emit()


func _on_return_to_title_pressed() -> void:
	if _actions_enabled:
		return_to_title_requested.emit()


func _on_mode_pressed() -> void:
	if _actions_enabled:
		mode_selection_requested.emit()


func _set_panel_size(value: Vector2) -> void:
	panel.custom_minimum_size = value
	panel.offset_left = -value.x * 0.5
	panel.offset_right = value.x * 0.5
	panel.offset_top = -value.y * 0.5
	panel.offset_bottom = value.y * 0.5


func _animate_open() -> void:
	if _open_tween != null and _open_tween.is_valid():
		_open_tween.kill()
	_t = 0.0
	_focus_retry.call_deferred()
	hint.modulate.a = 1.0
	panel.modulate.a = 0.0
	panel.scale = Vector2(0.92, 0.92)
	panel.pivot_offset = panel.size * 0.5
	_open_tween = create_tween().set_parallel(true)
	_open_tween.tween_property(panel, "modulate:a", 1.0, 0.25)
	_open_tween.tween_property(panel, "scale", Vector2.ONE, 0.36)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _challenge_reason_text(reason: StringName) -> String:
	if reason == &"" or reason == &"hearts_empty":
		return "心数耗尽，挑战结束。"
	return _death_text(reason)


func _death_text(reason: StringName) -> String:
	match reason:
		&"cactus":
			return "撞到仙人掌了!"
		&"flying_cow":
			return "撞到飞牛了!"
		&"boss_feather":
			return "被诺米的鹅毛击中了！"
		&"boss_head":
			return "撞上诺米的头部了！"
		&"boss_dive":
			return "被诺米俯冲撞中了！"
		&"hearts_empty":
			return "心数耗尽了！"
		_:
			return "被奶牛追上了!"


func _process(delta: float) -> void:
	_t += delta
	hint.modulate.a = 0.5 + 0.5 * (0.5 + 0.5 * sin(_t * 3.6))
	if record.visible:
		record.scale = Vector2.ONE * (1.0 + 0.06 * sin(_t * 6.0))
		record.pivot_offset = record.size * 0.5
