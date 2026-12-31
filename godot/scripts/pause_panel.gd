extends CanvasLayer
## Pause overlay with explicit return-to-title and confirmed restart actions.

signal return_to_title_requested
signal settings_requested
signal resume_requested
signal restart_requested

var panel: PanelContainer
var resume_button: Button
var settings_button: Button
var restart_button: Button
var return_button: Button
var instructions: Label
var confirmation_overlay: Control
var confirm_restart_button: Button
var cancel_restart_button: Button


func _ready() -> void:
	layer = 25
	# The pause screen must animate and receive controls while the tree is frozen.
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()
	PadInput.prompts_changed.connect(_refresh_prompts)
	_refresh_prompts()


func _build() -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	var dim := ColorRect.new()
	dim.color = Color(0.03, 0.06, 0.10, 0.55)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(dim)

	panel = UiKit.make_panel(Color(0.11, 0.16, 0.22, 0.95), Palette.UI_BORDER)
	panel.custom_minimum_size = Vector2(420, 410)
	panel.anchor_left = 0.5
	panel.anchor_right = 0.5
	panel.anchor_top = 0.5
	panel.anchor_bottom = 0.5
	panel.offset_left = -210.0
	panel.offset_right = 210.0
	panel.offset_top = -205.0
	panel.offset_bottom = 205.0
	root.add_child(panel)

	var col := VBoxContainer.new()
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_theme_constant_override("separation", 10)
	panel.add_child(col)

	var title := UiKit.make_label("已暂停", 42, Palette.UI_TEXT)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(title)

	# This literal is a pre-`_ready()` fallback: `_refresh_prompts()` immediately
	# replaces it with `PadInput.hint("pause")` for the active device. It is
	# deliberately the SAME source string as that hint, so one catalog row covers
	# both, and deliberately SHORT enough to render on ONE line: the label shares the
	# buttons' VBox, so a second line pushes every button down ~30 px and silently
	# invalidates the hardcoded pause-panel click coordinates in
	# `_verification/verify_root_exe.py`.
	instructions = UiKit.make_label("空格 确认 · P/ESC 取消暂停 · R 重开", 18,
		Palette.UI_TEXT_DIM)
	instructions.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	instructions.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(instructions)

	resume_button = UiKit.make_button("返回游戏", 19)
	resume_button.custom_minimum_size = Vector2(210, 48)
	resume_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	resume_button.pressed.connect(_on_resume_pressed)
	col.add_child(resume_button)

	settings_button = UiKit.make_button("设置", 19)
	settings_button.custom_minimum_size = Vector2(210, 48)
	settings_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	settings_button.pressed.connect(_on_settings_pressed)
	col.add_child(settings_button)

	restart_button = UiKit.make_button("重新开始", 19)
	restart_button.custom_minimum_size = Vector2(210, 48)
	restart_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	restart_button.pressed.connect(request_restart)
	col.add_child(restart_button)

	return_button = UiKit.make_button("返回主菜单", 19)
	return_button.custom_minimum_size = Vector2(210, 48)
	return_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	return_button.pressed.connect(_on_return_pressed)
	col.add_child(return_button)
	UiKit.configure_focus(_pause_controls())
	_build_confirmation(root)


func _build_confirmation(root: Control) -> void:
	confirmation_overlay = Control.new()
	confirmation_overlay.name = "RestartConfirmation"
	confirmation_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	confirmation_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	confirmation_overlay.visible = false
	root.add_child(confirmation_overlay)

	var dim := ColorRect.new()
	dim.color = Color(0.025, 0.05, 0.08, 0.58)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	confirmation_overlay.add_child(dim)

	var card := UiKit.make_panel(Color(0.11, 0.16, 0.22, 0.98), Palette.UI_BORDER)
	card.set_anchors_preset(Control.PRESET_CENTER)
	card.offset_left = -230.0
	card.offset_right = 230.0
	card.offset_top = -130.0
	card.offset_bottom = 130.0
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	confirmation_overlay.add_child(card)

	var col := VBoxContainer.new()
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_theme_constant_override("separation", 14)
	card.add_child(col)
	var heading := UiKit.make_label("重新开始？", 32, Palette.UI_ACCENT)
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(heading)
	var note := UiKit.make_label("本次进度将重置，继续同一模式。", 18, Palette.UI_TEXT_DIM)
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(note)

	cancel_restart_button = UiKit.make_button("取消", 19)
	cancel_restart_button.custom_minimum_size = Vector2(210, 46)
	cancel_restart_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	cancel_restart_button.pressed.connect(_cancel_restart)
	col.add_child(cancel_restart_button)
	confirm_restart_button = UiKit.make_button("确认重新开始", 19)
	confirm_restart_button.custom_minimum_size = Vector2(210, 46)
	confirm_restart_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	confirm_restart_button.pressed.connect(_confirm_restart)
	col.add_child(confirm_restart_button)
	UiKit.configure_focus([cancel_restart_button, confirm_restart_button])


func _pause_controls() -> Array:
	return [resume_button, settings_button, restart_button, return_button]


func _refresh_prompts() -> void:
	instructions.text = PadInput.hint("pause")


func play_open() -> void:
	if panel == null:
		return
	confirmation_overlay.visible = false
	panel.visible = true
	resume_button.grab_focus()
	panel.pivot_offset = panel.size * 0.5
	panel.modulate.a = 0.0
	panel.scale = Vector2(0.94, 0.94)
	var transition := panel.create_tween().set_parallel(true)
	transition.tween_property(panel, "modulate:a", 1.0, 0.18)
	transition.tween_property(panel, "scale", Vector2.ONE, 0.26) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func restore_pause_focus() -> void:
	confirmation_overlay.visible = false
	panel.visible = true
	settings_button.grab_focus()
	PadInput.quarantine()


func request_restart() -> void:
	if not visible or confirmation_overlay.visible:
		return
	# Hide the underlying panel, so neither mouse nor keyboard can resume through
	# the modal. The existing full-screen dim remains behind the confirmation.
	panel.visible = false
	confirmation_overlay.visible = true
	cancel_restart_button.grab_focus()
	PadInput.quarantine()


func close() -> void:
	confirmation_overlay.hide()
	panel.hide()


func _cancel_restart() -> void:
	confirmation_overlay.hide()
	panel.show()
	restart_button.grab_focus()
	PadInput.quarantine()


func _confirm_restart() -> void:
	if not confirmation_overlay.visible:
		return
	# Close the modal FIRST and do not re-show the panel behind it. Re-showing the
	# panel before emitting is what produced the visible flicker on a controller
	# confirm: the pause card was painted for a frame before the new run hid it
	# again. The listener owns what happens next, so this is pure teardown.
	close()
	PadInput.quarantine()
	restart_requested.emit()


func handle_pad(command: StringName) -> void:
	if not visible:
		return
	if confirmation_overlay.visible:
		if command in [&"back", &"menu", &"extra"]:
			_cancel_restart()
		else:
			UiKit.pad_menu([cancel_restart_button, confirm_restart_button], command)
		return
	# X/□ opened this pause screen, so pressing it again resumes; Menu/Options and
	# B keep their existing resume/cancel meaning.
	if command in [&"back", &"menu", &"extra"]:
		_on_resume_pressed()
	else:
		UiKit.pad_menu(_pause_controls(), command)


func _on_resume_pressed() -> void:
	if not confirmation_overlay.visible:
		resume_requested.emit()


func _on_return_pressed() -> void:
	if not confirmation_overlay.visible:
		return_to_title_requested.emit()


func _on_settings_pressed() -> void:
	if not confirmation_overlay.visible:
		settings_requested.emit()
