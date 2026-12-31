class_name UiKit
extends RefCounted
## Small helpers for building the UI in code.
##
## The whole interface is constructed programmatically rather than stored as
## .tscn files: it keeps layout numbers next to the logic that uses them, avoids
## anchor/pivot mistakes that are invisible in a text diff, and means the UI can
## be rebuilt from one place if the design changes.

const FONT_PATH := "res://assets/fonts/NotoSansCJKsc-Regular.otf"


## The resource observes visibility without capturing its owning Control. The
## redraw receiver below is the Control itself, so Godot removes that connection
## automatically when the Control is freed; tree exit also detaches this resource.
class TransientFocusRing extends StyleBoxFlat:
	func refresh_visibility() -> void:
		border_color = Palette.UI_ACCENT if PadInput.focus_visible() else Color.TRANSPARENT

	func connect_visibility() -> void:
		if not PadInput.focus_visibility_changed.is_connected(refresh_visibility):
			PadInput.focus_visibility_changed.connect(refresh_visibility)
		refresh_visibility()

	func disconnect_visibility() -> void:
		if PadInput.focus_visibility_changed.is_connected(refresh_visibility):
			PadInput.focus_visibility_changed.disconnect(refresh_visibility)


## Emphasised variant of the bundled UI face, for HUD numbers that must stand out
## from the labels beside them. Weight is added ON TOP of the shared UI weight in
## `L10n.ui_font()` rather than re-wrapping `ThemeDB.fallback_font`, so `L10n`
## stays the single place that defines how heavy the Interface renders.
static func apply_bold(control: Control, strength := 0.75) -> void:
	var variation := L10n.ui_font(strength) if is_instance_valid(L10n) else null
	if variation == null:
		return
	control.add_theme_font_override("font", variation)


static func _tween_scale(control: Control, target: Vector2, duration: float) -> void:
	if not is_instance_valid(control):
		return
	var tween := control.create_tween()
	tween.tween_property(control, "scale", target, duration) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


static func attach_button_motion(button: Button) -> void:
	button.pivot_offset = button.size * 0.5
	button.resized.connect(func(): button.pivot_offset = button.size * 0.5)
	button.mouse_entered.connect(func():
		_tween_scale(button, Vector2.ONE * 1.035, 0.13))
	button.mouse_exited.connect(func():
		_tween_scale(button, Vector2.ONE, 0.14))
	button.button_down.connect(func():
		_tween_scale(button, Vector2.ONE * 0.96, 0.07))
	button.button_up.connect(func():
		_tween_scale(button, Vector2.ONE * (1.035 if button.is_hovered() else 1.0), 0.12))


static func panel_style(bg: Color, border: Color, radius := 14,
		border_width := 2) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_width)
	sb.set_corner_radius_all(radius)
	sb.shadow_color = Palette.UI_SHADOW
	sb.shadow_size = 8
	sb.shadow_offset = Vector2(0, 4)
	sb.content_margin_left = 22
	sb.content_margin_right = 22
	sb.content_margin_top = 16
	sb.content_margin_bottom = 16
	return sb


static func make_panel(bg := Palette.UI_PANEL,
		border := Palette.UI_BORDER) -> PanelContainer:
	var p := PanelContainer.new()
	# Panels are presentation only. Let Main receive click-to-start/retry input
	# instead of swallowing it in the central card.
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_theme_stylebox_override("panel", panel_style(bg, border))
	return p


static func make_label(text: String, size := 20, color := Palette.UI_TEXT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_shadow_color", Palette.UI_SHADOW)
	l.add_theme_constant_override("shadow_offset_x", 1)
	l.add_theme_constant_override("shadow_offset_y", 2)
	return l


## Label with an outline, for HUD text that sits over the moving world.
static func make_outlined_label(text: String, size := 20,
		color := Palette.UI_TEXT) -> Label:
	var l := make_label(text, size, color)
	l.add_theme_constant_override("outline_size", 6)
	l.add_theme_color_override("font_outline_color", Color(0.09, 0.14, 0.20, 0.85))
	return l


## Retain real focus for pad/keyboard navigation, but show its transparent ring
## only during recent intentional navigation. Never add decoration children to
## the title's two-label buttons. Sliders need an explicit draw hook because
## their native theme does not render the Button-style "focus" stylebox.
static func apply_focus_style(control: Control) -> void:
	control.focus_mode = Control.FOCUS_ALL
	var ring: TransientFocusRing
	if control.has_meta("ui_transient_focus_ring"):
		ring = control.get_meta("ui_transient_focus_ring") as TransientFocusRing
	if ring == null:
		ring = TransientFocusRing.new()
		ring.bg_color = Color.TRANSPARENT
		ring.set_border_width_all(3)
		ring.set_corner_radius_all(10)
		ring.set_expand_margin_all(3.0)
		control.set_meta("ui_transient_focus_ring", ring)
		# These Callables have real receiver objects, not singleton-owned lambdas
		# retaining Controls. Re-entering a tree reconnects the style observer.
		PadInput.focus_visibility_changed.connect(control.queue_redraw)
		control.tree_entered.connect(ring.connect_visibility)
		control.tree_exiting.connect(ring.disconnect_visibility)
	ring.connect_visibility()
	control.add_theme_stylebox_override("focus", ring)
	# Value changes are narrated from here for the same reason focus changes are
	# narrated centrally: a toggle flipped with left/right or A does not move focus,
	# so the focus hook alone would leave a blind player unable to hear the new
	# value. Guarded by metadata because this function can run more than once per
	# control, and a double connection would say every value twice.
	if control is BaseButton and not control.has_meta("a11y_value_hook"):
		control.set_meta("a11y_value_hook", true)
		(control as BaseButton).toggled.connect(_announce_toggle.bind(control))
	if control is OptionButton and not control.has_meta("a11y_option_hook"):
		control.set_meta("a11y_option_hook", true)
		(control as OptionButton).item_selected.connect(_announce_option.bind(control))
	if control is OptionButton and not control.has_meta("ui_pad_popup"):
		control.set_meta("ui_pad_popup", true)
		var popup := (control as OptionButton).get_popup()
		# A PopupMenu is its own Window/Viewport: root _input listeners do not
		# receive its events. Forward physical pad input to the same context owner
		# and consume the native A/B bindings; keyboard/mouse remain native.
		popup.window_input.connect(_forward_popup_input.bind(popup))
	if control is Slider and not control.has_meta("ui_focus_ring"):
		control.set_meta("ui_focus_ring", true)
		control.draw.connect(func():
			if control.has_focus() and PadInput.focus_visible():
				control.draw_style_box(control.get_theme_stylebox("focus"),
					Rect2(Vector2.ZERO, control.size)))
		control.focus_entered.connect(control.queue_redraw)
		control.focus_exited.connect(control.queue_redraw)


## A toggle's new value, spoken. Bound to the control so the announcement names the
## row it belongs to rather than only the new state.
static func _announce_toggle(pressed: bool, control: Control) -> void:
	if not SaveData.screen_reader_enabled:
		return
	var info := A11y.describe_control(control)
	A11y.speak(control.tr("%s，%s") % [String(info["name"]),
		control.tr("已开启" if pressed else "已关闭")],
		A11y.Priority.NORMAL, "", 0.0, false)


## An option row's newly chosen value, spoken.
static func _announce_option(index: int, control: Control) -> void:
	if not SaveData.screen_reader_enabled:
		return
	var option := control as OptionButton
	if index < 0 or index >= option.item_count:
		return
	var info := A11y.describe_control(control)
	A11y.speak(control.tr("%s，%s") % [String(info["name"]),
		control.tr(option.get_item_text(index))],
		A11y.Priority.NORMAL, "", 0.0, false)


static func _forward_popup_input(event: InputEvent, popup: PopupMenu) -> void:
	if event is InputEventJoypadButton or event is InputEventJoypadMotion:
		PadInput.handle_event(event)
		popup.set_input_as_handled()
	else:
		PadInput.observe_event(event)


## Explicit, bounded neighbors also keep keyboard focus inside each visible menu.
static func configure_focus(controls: Array) -> void:
	for i in controls.size():
		var control := controls[i] as Control
		var previous := controls[maxi(0, i - 1)] as Control
		var next := controls[mini(controls.size() - 1, i + 1)] as Control
		control.focus_neighbor_top = control.get_path_to(previous)
		control.focus_neighbor_bottom = control.get_path_to(next)
		control.focus_neighbor_left = control.get_path_to(previous)
		control.focus_neighbor_right = control.get_path_to(next)
		control.focus_previous = control.get_path_to(previous)
		control.focus_next = control.get_path_to(next)


## Controller events are consumed by the root controller, not the native GUI.
## In particular, an OptionButton's PopupMenu must be navigated explicitly.
## `horizontal` states how the caller laid the entries out. It defaults to false,
## because every stacked menu in this game reads left/right as "adjust the focused
## row"; the mode cards are the one side-by-side menu and pass true explicitly
## rather than relying on container positions that may not be resolved yet.
static func pad_menu(controls: Array, command: StringName,
		horizontal := false) -> bool:
	for item in controls:
		var option := item as OptionButton
		if is_instance_valid(option) and option.get_popup().visible:
			return _pad_popup(option, command)

	var available: Array[Control] = []
	for item in controls:
		var control := item as Control
		if not is_instance_valid(control) or not control.is_visible_in_tree() \
				or control.focus_mode == Control.FOCUS_NONE:
			continue
		if control is BaseButton and (control as BaseButton).disabled:
			continue
		available.append(control)
	if available.is_empty():
		return false

	var focused := available[0].get_viewport().gui_get_focus_owner()
	var index := available.find(focused)
	if index < 0:
		index = 0
		focused = available[0]
		focused.grab_focus()
		# Re-establish a lost focus before moving, rather than skipping the default.
		if command in [&"up", &"down", &"left", &"right"]:
			return true

	if command in [&"left", &"right"]:
		var direction := -1 if command == &"left" else 1
		if focused is HSlider:
			var slider := focused as HSlider
			if slider.editable:
				var amount := slider.step if slider.step > 0.0 \
					else (slider.max_value - slider.min_value) * 0.05
				slider.value = clampf(slider.value + direction * amount,
					slider.min_value, slider.max_value)
			return true
		if focused is OptionButton:
			var option := focused as OptionButton
			var selected := _option_step(option.get_popup(), option.selected, direction)
			if selected >= 0 and selected != option.selected:
				option.select(selected)
				option.item_selected.emit(selected)
			return true
		if focused is CheckBox or focused is CheckButton:
			# A toggle row is a two-state choice: left/right flips it just like A.
			var toggle := focused as BaseButton
			if not toggle.disabled:
				toggle.button_pressed = not toggle.button_pressed
			return true

	# Rows are stacked vertically in every menu of this game, so up/down moves the
	# highlight. Left/right never re-routes focus: it belongs to the focused row
	# (handled above), which is why this branch only accepts up/down.
	if command in [&"up", &"down"]:
		var direction := -1 if command == &"up" else 1
		available[clampi(index + direction, 0, available.size() - 1)].grab_focus()
		return true
	if command == &"left" or command == &"right":
		# The row has no adjustable value. A side-by-side menu still moves
		# sideways; a stacked one keeps the highlight exactly where it was.
		if horizontal:
			var step := -1 if command == &"left" else 1
			available[clampi(index + step, 0, available.size() - 1)].grab_focus()
		return true
	if command != &"accept":
		return false
	if focused is OptionButton:
		var option := focused as OptionButton
		option.show_popup()
		var selected := _option_step(option.get_popup(), option.selected, 0)
		if selected >= 0:
			option.get_popup().set_focused_item(selected)
		PadInput.quarantine()
	elif focused is BaseButton:
		var button := focused as BaseButton
		if button.toggle_mode:
			button.button_pressed = not button.button_pressed
		button.pressed.emit()
	return true


## A menu whose rows are stacked vertically: left/right belongs to the focused
## row (a slider or a dropdown), never to moving the highlight sideways.
static func _vertical_only(controls: Array) -> bool:
	if controls.size() < 2:
		return true
	var first := controls[0] as Control
	var second := controls[1] as Control
	if first == null or second == null:
		return true
	return absf(second.global_position.y - first.global_position.y) \
		>= absf(second.global_position.x - first.global_position.x)


static func _pad_popup(option: OptionButton, command: StringName) -> bool:
	var popup := option.get_popup()
	if command in [&"back", &"menu"]:
		popup.hide()
		option.grab_focus()
		PadInput.quarantine()
		return true
	if command in [&"up", &"down", &"left", &"right"]:
		var direction := -1 if command in [&"up", &"left"] else 1
		var current := popup.get_focused_item()
		if current < 0:
			current = option.selected
		var selected := _option_step(popup, current, direction)
		if selected >= 0:
			popup.set_focused_item(selected)
		return true
	if command == &"accept":
		var selected := _option_step(popup, popup.get_focused_item(), 0)
		popup.hide()
		if selected >= 0:
			option.select(selected)
			option.item_selected.emit(selected)
		option.grab_focus()
		PadInput.quarantine()
		return true
	return false


static func _option_step(popup: PopupMenu, current: int, direction: int) -> int:
	var count := popup.item_count
	if count == 0:
		return -1
	current = clampi(current, 0, count - 1)
	var candidate := clampi(current + direction, 0, count - 1)
	var step := -1 if direction < 0 else 1
	while candidate >= 0 and candidate < count:
		if not popup.is_item_disabled(candidate) and not popup.is_item_separator(candidate):
			return candidate
		candidate += step
	return current if not popup.is_item_disabled(current) \
		and not popup.is_item_separator(current) else -1


static func make_button(text: String, size := 20) -> Button:
	return _styled_button(text, size, 22, 16, 12)


## A button sized to sit INSIDE a settings row, next to the OptionButtons.
##
## WHY A SEPARATE SIZE: `make_button` pads its label by 16 px top and bottom, which
## is right for a standalone card action such as "返回标题" but makes a row button
## about twice the height of the 31 px controls beside it -- a row of OptionButtons
## with one 59 px slab in the middle reads as a different kind of control than it
## is. This keeps the same colours, radius, hover and focus ring with row padding.
##
## The height is pinned rather than left to the font: the 17 px status-query button
## would otherwise come out ~5 px shorter than the 19 px accessibility entry, so
## two row buttons of different font sizes would disagree. ROW_CONTROL_HEIGHT is
## the OptionButton/CheckBox row height these cards are already built around, and
## the padding is zero so the pinned height is what actually lands -- with padding,
## the label's own height wins and the button grows past the row again.
const ROW_CONTROL_HEIGHT := 32.0

## Row buttons are compact in BOTH axes. The width is a floor, not a fixed size:
## the button hugs its label but never gets narrower than this, so a one-character
## key name ("Q") still reads as a button. Callers must NOT give these
## `SIZE_EXPAND_FILL`, or they stretch back across the whole card and the row reads
## as a banner instead of a control -- which is exactly how wide these two were.
const ROW_BUTTON_WIDTH := 150.0

static func make_row_button(text: String, size := 19, width := ROW_BUTTON_WIDTH) -> Button:
	var b := _styled_button(text, size, 12, 0, 8)
	b.custom_minimum_size = Vector2(width, ROW_CONTROL_HEIGHT)
	return b


static func _styled_button(text: String, size: int, side_pad: int,
		vertical_pad: int, radius: int) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", size)
	var normal := _padded_style(Palette.UI_PANEL_SOFT, Palette.UI_BORDER, radius,
		side_pad, vertical_pad)
	var hover := _padded_style(Palette.UI_BORDER, Palette.UI_ACCENT, radius,
		side_pad, vertical_pad)
	var pressed := _padded_style(Palette.UI_PANEL, Palette.UI_BORDER, radius,
		side_pad, vertical_pad)
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", pressed)
	apply_focus_style(b)
	b.add_theme_color_override("font_color", Palette.UI_TEXT)
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	attach_button_motion(b)
	return b


## `panel_style` with the content padding overridden. A StyleBox's minimum size is
## its content margin, so these numbers are what set the button's height.
static func _padded_style(bg: Color, border: Color, radius: int, side_pad: int,
		vertical_pad: int) -> StyleBoxFlat:
	var sb := panel_style(bg, border, radius, 2)
	sb.content_margin_left = side_pad
	sb.content_margin_right = side_pad
	sb.content_margin_top = vertical_pad
	sb.content_margin_bottom = vertical_pad
	return sb


static func center(node: Control, size: Vector2) -> Control:
	node.set_anchors_preset(Control.PRESET_CENTER)
	node.custom_minimum_size = size
	node.size = size
	node.position = (Vector2(800, 600) - size) * 0.5
	return node


## Rounded bar used for the cow-danger meter.
static func make_bar(value_color: Color) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.show_percentage = false
	bar.min_value = 0.0
	bar.max_value = 1.0
	bar.value = 0.0
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.08, 0.12, 0.18, 0.65)
	bg.set_corner_radius_all(7)
	var fg := StyleBoxFlat.new()
	fg.bg_color = value_color
	fg.set_corner_radius_all(7)
	bar.add_theme_stylebox_override("background", bg)
	bar.add_theme_stylebox_override("fill", fg)
	return bar
