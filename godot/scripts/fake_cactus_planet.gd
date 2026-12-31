class_name FakeCactusPlanet
extends Node2D
## A small hand-drawn side trip built from the game's horse/cactus sprites and
## palette. It is intentionally a playful destination, not another survival mode.

class PlanetFace extends Node2D:
	var wink := false

	func _draw() -> void:
		var ink := Color("#293043")
		if wink:
			draw_line(Vector2(-9.0, 0.0), Vector2(-2.0, 0.0), ink, 2.0, true)
		else:
			draw_circle(Vector2(-6.0, 0.0), 1.7, ink)
		draw_circle(Vector2(5.0, -1.0), 1.7, ink)
		draw_arc(Vector2(0.0, 4.0), 5.5, 0.15, PI - 0.15, 16, ink, 1.4, true)


class SaintRegalia extends Node2D:
	func _draw() -> void:
		var ink := Color("#302d4b")
		var robe := Color("#b9a5dc")
		var gold := Color("#f1cf83")
		# A little floating halo and pointed travelling hat make the cactus a
		# distinct celestial guide, while its base silhouette stays the existing art.
		draw_arc(Vector2(35.0, 26.0), 25.0, PI + 0.18, TAU - 0.18,
			24, Color(gold, 0.72), 2.0, true)
		draw_colored_polygon(PackedVector2Array([
			Vector2(13.0, 36.0), Vector2(27.0, 11.0), Vector2(45.0, 36.0),
		]), robe)
		draw_polyline(PackedVector2Array([
			Vector2(13.0, 36.0), Vector2(27.0, 11.0), Vector2(45.0, 36.0),
		]), ink, 2.0, true)
		draw_line(Vector2(11.0, 36.0), Vector2(48.0, 36.0), gold, 4.0, true)
		draw_line(Vector2(19.0, 29.0), Vector2(37.0, 29.0), gold, 2.0, true)
		# A tiny star at the hat tip ties the character into the planet's night sky.
		var star := Vector2(27.0, 8.0)
		draw_line(star + Vector2(-3.0, 0.0), star + Vector2(3.0, 0.0), gold, 1.8, true)
		draw_line(star + Vector2(0.0, -3.0), star + Vector2(0.0, 3.0), gold, 1.8, true)


const VIEW_SIZE := Vector2(800.0, 600.0)
const HORSE_START_X := 165.0
const HORSE_MOVE_SPEED := 210.0
const HORSE_JUMP_SPEED := -420.0
const GRAVITY := 900.0
const CACTUS_X := 590.0
var _clock := 0.0
var _stars: Array[Vector3] = []
var _background: GradientTexture2D
var _horse_root: Node2D
var _horse_sprite: Sprite2D
var _horse_x := HORSE_START_X
var _horse_feet_y := 0.0
var _horse_vy := 0.0
var _on_ground := true
var _moving := false
var _last_direction := 1.0
var _npc_root: Node2D
var _npc_face: Node2D
var _satellite_cow: Sprite2D
var _interaction_count := 0
var _interaction_flash := 0.0
var _overheated := false
var _planet_title: Label
var _bubble_panel: PanelContainer
var _bubble: Label
var _npc_name: Label
var _interact_prompt: Label
var _controls: Label
var _exit_overlay: Control
var _exit_buttons: Array = []
var _pad_jump_pending := false
## Keep the actual originating run separate from any queued return request.
var _origin_run_context: Dictionary = {}
var _return_transition_requested := false


func _ready() -> void:
	_origin_run_context = Events.take_scene_run_context()
	var replay_id := int(_origin_run_context.get("planet_dialogue", 0))
	_origin_run_context.erase("planet_dialogue")
	_build_background()
	_build_stars()
	_build_world_sprites()
	_build_ui()
	PadInput.bind(self, _handle_pad)
	PadInput.prompts_changed.connect(_refresh_hints)
	PadInput.controller_disconnected.connect(_on_controller_disconnected)
	_refresh_hints()
	_horse_feet_y = _surface_y(_horse_x)
	_sync_horse()
	Audio.unduck_music()
	Audio.play_music()
	if SaveData.has_planet_dialogue(replay_id):
		_show_dialogue(replay_id)
	queue_redraw()


func _build_background() -> void:
	var gradient := Gradient.new()
	gradient.set_color(0, Color("#171c37"))
	gradient.add_point(0.55, Color("#333456"))
	gradient.set_color(1, Color("#594767"))
	_background = GradientTexture2D.new()
	_background.gradient = gradient
	_background.width = 8
	_background.height = int(VIEW_SIZE.y)
	_background.fill_from = Vector2(0.0, 0.0)
	_background.fill_to = Vector2(0.0, 1.0)


func _build_stars() -> void:
	randomize()
	for i in 74:
		_stars.append(Vector3(randf_range(12.0, 788.0),
			randf_range(20.0, 350.0), randf_range(0.0, TAU)))


func _build_world_sprites() -> void:
	_horse_root = Node2D.new()
	_horse_root.z_index = 5
	add_child(_horse_root)
	_horse_sprite = Sprite2D.new()
	_horse_sprite.texture = load("res://assets/sprites/char/horse_idle_0.png")
	_horse_sprite.scale = Vector2.ONE * PlayerHorse.VISUAL_SCALE
	Anchoring.bottom_center(_horse_sprite)
	_horse_root.add_child(_horse_sprite)
	Palette.bind_art(_horse_sprite, Palette.Art.HORSE)

	_npc_root = Node2D.new()
	_npc_root.z_index = 4
	_npc_root.position = Vector2(CACTUS_X, _surface_y(CACTUS_X))
	add_child(_npc_root)
	var cactus_sprite := Sprite2D.new()
	cactus_sprite.texture = load("res://assets/sprites/cactus2.png")
	cactus_sprite.scale = Vector2.ONE * 0.72
	Anchoring.bottom_center(cactus_sprite)
	_npc_root.add_child(cactus_sprite)
	Palette.bind_art(cactus_sprite, Palette.Art.CACTUS)

	var used := Anchoring.used_rect(cactus_sprite.texture)
	var details := CactusDetails.new()
	cactus_sprite.add_child(details)
	details.position = cactus_sprite.offset + Vector2(used.position)
	details.configure(cactus_sprite.texture, used, true)

	var face := PlanetFace.new()
	_npc_face = face
	cactus_sprite.add_child(face)
	face.position = cactus_sprite.offset + Vector2(
		used.position.x + used.size.x * 0.52,
		used.position.y + used.size.y * 0.37)

	var regalia := SaintRegalia.new()
	regalia.position = cactus_sprite.offset + Vector2(used.position)
	regalia.z_index = 2
	cactus_sprite.add_child(regalia)

	_satellite_cow = Sprite2D.new()
	_satellite_cow.texture = load("res://assets/sprites/char/cow_fly_0.png")
	_satellite_cow.scale = Vector2.ONE * 0.40
	_satellite_cow.z_index = 2
	add_child(_satellite_cow)
	Palette.bind_art(_satellite_cow, Palette.Art.COW)


func _build_ui() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 20
	add_child(layer)
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(root)

	var title := UiKit.make_label("伪人掌星球", 34, Palette.UI_ACCENT)
	_planet_title = title
	title.position = Vector2(28.0, 20.0)
	title.size = Vector2(340.0, 48.0)
	title.clip_text = true
	root.add_child(title)
	var subtitle := UiKit.make_label("重力：偶尔下班　　空气：大概有", 16, Palette.UI_TEXT_DIM)
	subtitle.position = Vector2(31.0, 65.0)
	subtitle.size = Vector2(340.0, 44.0)
	subtitle.add_theme_font_size_override("font_size", 14)
	subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(subtitle)

	_bubble_panel = UiKit.make_panel(Color("#252b46"), Palette.UI_BORDER)
	_bubble_panel.position = Vector2(385.0, 55.0)
	_bubble_panel.size = Vector2(390.0, 88.0)
	_bubble_panel.custom_minimum_size = _bubble_panel.size
	_bubble_panel.hide()
	root.add_child(_bubble_panel)
	_bubble = UiKit.make_label("", 18, Palette.UI_TEXT)
	_bubble.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_bubble.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_bubble.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_bubble_panel.add_child(_bubble)

	_npc_name = UiKit.make_outlined_label("伪人掌仙人", 17, Palette.UI_ACCENT)
	_npc_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_npc_name.position = Vector2(CACTUS_X - 122.0, 343.0)
	_npc_name.size = Vector2(244.0, 26.0)
	_npc_name.clip_text = true
	UiKit.apply_bold(_npc_name)
	root.add_child(_npc_name)

	_interact_prompt = UiKit.make_label("E  打个招呼", 17, Palette.UI_ACCENT)
	_interact_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_interact_prompt.position = Vector2(CACTUS_X - 110.0, 314.0)
	_interact_prompt.size = Vector2(220.0, 30.0)
	_interact_prompt.clip_text = true
	_interact_prompt.visible = false
	root.add_child(_interact_prompt)

	var footer := UiKit.make_panel(Color("#202640"), Palette.UI_BORDER)
	var footer_style := UiKit.panel_style(Color("#202640"), Palette.UI_BORDER)
	footer_style.content_margin_left = 10.0
	footer_style.content_margin_right = 10.0
	footer_style.content_margin_top = 4.0
	footer_style.content_margin_bottom = 4.0
	footer.add_theme_stylebox_override("panel", footer_style)
	footer.position = Vector2(74.0, 516.0)
	footer.size = Vector2(652.0, 64.0)
	footer.custom_minimum_size = footer.size
	root.add_child(footer)
	var controls := UiKit.make_label(
		"← → / A D 移动　·　空格跳跃　·　E 打招呼　·　R 重新开始游戏　·　Enter / Esc 回跑道",
		15, Palette.UI_TEXT)
	controls.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	controls.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	controls.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	footer.add_child(controls)
	_controls = controls
	_build_exit_confirmation(root)


func _build_exit_confirmation(root: Control) -> void:
	_exit_overlay = Control.new()
	_exit_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_exit_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	root.add_child(_exit_overlay)
	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.03, 0.08, 0.7)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_exit_overlay.add_child(dim)
	var card := UiKit.make_panel(Color("#252b46"), Palette.UI_ACCENT)
	_exit_overlay.add_child(card)
	card.set_anchors_preset(Control.PRESET_CENTER)
	card.offset_left = -220.0
	card.offset_right = 220.0
	card.offset_top = -140.0
	card.offset_bottom = 140.0
	var col := VBoxContainer.new()
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_theme_constant_override("separation", 16)
	card.add_child(col)
	var label := UiKit.make_label("离开伪人掌星球？", 26, Palette.UI_ACCENT)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(label)
	var leave := UiKit.make_button("离开并返回标题", 20)
	leave.pressed.connect(func(): _return_to_runway())
	col.add_child(leave)
	var cancel := UiKit.make_button("留在星球", 20)
	cancel.pressed.connect(_close_exit_confirmation)
	col.add_child(cancel)
	_exit_buttons = [leave, cancel]
	UiKit.configure_focus(_exit_buttons)
	_exit_overlay.visible = false


func _refresh_hints() -> void:
	if _controls != null:
		_controls.text = tr("R  解除红温") if _overheated else PadInput.hint("planet")
	if _interact_prompt != null:
		L10n.bind_text(_interact_prompt, "%s  打个招呼", [
			PadInput.button_label("extra") if PadInput.is_gamepad() else "E"])
	if _planet_title != null:
		var font_size := 34
		while font_size > 20 and L10n.font.get_string_size(tr("伪人掌星球"),
				HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > 338.0:
			font_size -= 1
		_planet_title.add_theme_font_size_override("font_size", font_size)


func _exit_tree() -> void:
	PadInput.unbind(self)


func _on_controller_disconnected() -> void:
	_pad_jump_pending = false
	_open_exit_confirmation()


func _open_exit_confirmation() -> void:
	_pad_jump_pending = false
	PadInput.quarantine()
	_exit_overlay.visible = true
	_moving = false
	_sync_horse()
	_exit_buttons[1].grab_focus()
	# The overlay takes focus, so its buttons narrate themselves; this names the
	# question they are answering, which the buttons alone do not say.
	A11y.speak(tr("要离开这颗星球吗"), A11y.Priority.HIGH, "exit_prompt", 0.0, false)


func _close_exit_confirmation() -> void:
	_exit_overlay.visible = false
	_pad_jump_pending = false
	PadInput.quarantine()
	A11y.announce_back(tr("继续留在这里"))
	var focused := get_viewport().gui_get_focus_owner()
	if focused != null:
		focused.release_focus()


func _handle_pad(command: StringName) -> void:
	if _exit_overlay.visible:
		if command in [&"back", &"menu"]:
			_close_exit_confirmation()
		else:
			UiKit.pad_menu(_exit_buttons, command)
		return
	match command:
		&"accept": _pad_jump_pending = true
		&"extra": _interact()
		&"back": _open_exit_confirmation()


func _process(delta: float) -> void:
	_clock += delta
	_interaction_flash = maxf(0.0, _interaction_flash - delta)
	if _npc_root != null:
		_npc_root.position.y = _surface_y(CACTUS_X) + sin(_clock * 1.8) * 1.4
		_npc_root.rotation = sin(_clock * 0.7) * 0.012
	if _satellite_cow != null:
		_satellite_cow.position = Vector2(676.0 + sin(_clock * 0.45) * 28.0,
			151.0 + cos(_clock * 0.75) * 15.0)
		_satellite_cow.rotation = sin(_clock * 0.45) * 0.12
	if _interact_prompt != null:
		_interact_prompt.visible = _can_interact()
	queue_redraw()


func _physics_process(delta: float) -> void:
	if _exit_overlay.visible:
		_pad_jump_pending = false
		return
	# Read actual keyboard keys, not built-in ui_left/right (which also include
	# joy axes and would bypass the controller release-to-rearm quarantine).
	var direction := PadInput.movement_x()
	if Input.is_key_pressed(KEY_LEFT) or Input.is_key_pressed(KEY_A):
		direction -= 1.0
	if Input.is_key_pressed(KEY_RIGHT) or Input.is_key_pressed(KEY_D):
		direction += 1.0
	var jump_pressed := Input.is_action_just_pressed("jump") or _pad_jump_pending
	_pad_jump_pending = false
	_step_player(delta, direction, jump_pressed)


## Kept as a small deterministic step so the developer regression can verify
## movement without synthesizing platform-specific keyboard events.
func _step_player(delta: float, direction: float, jump_pressed: bool) -> void:
	var input_dir := clampf(direction, -1.0, 1.0)
	_moving = input_dir != 0.0
	if _moving:
		_last_direction = input_dir
		_horse_x = clampf(_horse_x + input_dir * HORSE_MOVE_SPEED * delta, 44.0, 756.0)
	if jump_pressed and _on_ground:
		_horse_vy = HORSE_JUMP_SPEED
		_on_ground = false
	if not _on_ground:
		_horse_vy += GRAVITY * delta
		_horse_feet_y += _horse_vy * delta
		var floor_y := _surface_y(_horse_x)
		if _horse_feet_y >= floor_y:
			_horse_feet_y = floor_y
			_horse_vy = 0.0
			_on_ground = true
	else:
		_horse_feet_y = _surface_y(_horse_x)
	_sync_horse()


func _sync_horse() -> void:
	if _horse_root == null:
		return
	_horse_root.position = Vector2(_horse_x, _horse_feet_y)
	_horse_sprite.flip_h = _last_direction < 0.0
	if not _on_ground:
		_horse_sprite.texture = load("res://assets/sprites/char/horse_jump.png" \
			if _horse_vy < 0.0 else "res://assets/sprites/char/horse_fall.png")
	elif _moving:
		var frame := int(_clock * 11.0) % 8
		_horse_sprite.texture = load("res://assets/sprites/char/horse_run_%d.png" % frame)
	else:
		_horse_sprite.texture = load("res://assets/sprites/char/horse_idle_0.png")
	_horse_sprite.scale = Vector2.ONE * PlayerHorse.VISUAL_SCALE
	Anchoring.bottom_center(_horse_sprite)


func _can_interact() -> bool:
	return _interaction_count == 0 and not _exit_overlay.visible \
		and absf(_horse_x - CACTUS_X) <= 118.0 \
		and absf(_horse_feet_y - _surface_y(_horse_x)) <= 55.0


func _interact() -> bool:
	if not _can_interact():
		return false
	var id := CactusDialogue.pick(SaveData.planet_dialogue_orbits())
	SaveData.unlock_planet_dialogue(id)
	_show_dialogue(id)
	return true


func _show_dialogue(id: int) -> void:
	_interaction_count += 1
	_npc_face.set("wink", true)
	_npc_face.queue_redraw()
	_interaction_flash = 1.1
	L10n.bind_text(_bubble, CactusDialogue.LINES[id])
	_bubble_panel.show()
	if id == CactusDialogue.OVERHEAT:
		_set_overheated(true)
	A11y.speak(_bubble.text, A11y.Priority.NORMAL, "", 0.0, false)
	Audio.play_sfx(&"button", -9.0)
	var bounce := create_tween()
	bounce.tween_property(_npc_root, "scale", Vector2(1.12, 0.88), 0.12)
	bounce.tween_property(_npc_root, "scale", Vector2.ONE, 0.22) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _set_overheated(enabled: bool) -> void:
	_overheated = enabled
	_horse_sprite.self_modulate = Color(1.45, 0.38, 0.40) if enabled else Color.WHITE
	_refresh_hints()
	queue_redraw()


func _input(event: InputEvent) -> void:
	if not _overheated or _exit_overlay.visible or not event.is_action_pressed("restart"):
		return
	get_viewport().set_input_as_handled()
	_set_overheated(false)


func _unhandled_input(event: InputEvent) -> void:
	if _exit_overlay.visible:
		if event.is_action_pressed("back"):
			_close_exit_confirmation()
			get_viewport().set_input_as_handled()
		return
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var viewport := get_viewport()
	if viewport == null:
		return
	var key := (event as InputEventKey).physical_keycode
	if key == KEY_NONE:
		key = (event as InputEventKey).keycode
	if key == KEY_E:
		viewport.set_input_as_handled()
		_interact()
		return
	if key == KEY_R:
		viewport.set_input_as_handled()
		_return_to_runway(true)
		return
	if key in [KEY_ENTER, KEY_KP_ENTER, KEY_ESCAPE]:
		# SceneTree removes the current scene immediately. Consume the event while
		# the viewport is still available, then do not access this scene again.
		viewport.set_input_as_handled()
		_return_to_runway()
		return


func _return_to_runway(start_new_run := false) -> void:
	if _return_transition_requested:
		return
	_return_transition_requested = true
	_pad_jump_pending = false
	PadInput.quarantine()
	# R restarts the SAME mode/difficulty. Enter/Esc/title
	# return transfers the configuration without arming an automatic new run.
	Events.next_scene_run_context = _origin_run_context.duplicate()
	Events.start_run_on_next_main_scene = start_new_run
	var err := get_tree().change_scene_to_file("res://scenes/main.tscn")
	if err != OK:
		_return_transition_requested = false
		Events.next_scene_run_context = {}
		Events.start_run_on_next_main_scene = false
		push_error("Could not load the main game: %s" % error_string(err))


func _surface_y(x: float) -> float:
	var edge := absf(x - VIEW_SIZE.x * 0.5) / (VIEW_SIZE.x * 0.5)
	return 452.0 + 68.0 * edge * edge + sin(x * 0.025) * 3.0


func _draw() -> void:
	if _background != null:
		draw_texture_rect(_background, Rect2(Vector2.ZERO, VIEW_SIZE), false)
	else:
		draw_rect(Rect2(Vector2.ZERO, VIEW_SIZE), Color("#171c37"))

	for i in _stars.size():
		var star := _stars[i]
		var twinkle := 0.45 + 0.45 * sin(_clock * (1.4 + float(i % 4) * 0.25) + star.z)
		var point := Vector2(star.x, star.y)
		draw_circle(point, 0.7 + twinkle * 0.7,
			Palette.fade(Palette.UI_TEXT, twinkle))
		if i % 9 == 0:
			draw_line(point - Vector2(3.0, 0.0), point + Vector2(3.0, 0.0),
				Palette.fade(Palette.UI_ACCENT, twinkle * 0.7), 1.0, true)

	_draw_planet_ring()
	_draw_surface()
	_draw_interaction_sparkles()
	if _overheated:
		_draw_heat()


func _draw_heat() -> void:
	for i in 5:
		var lift := fposmod(_clock * 0.85 + float(i) / 5.0, 1.0)
		var origin := _horse_root.position + Vector2(-44.0 + 22.0 * i, -36.0 - lift * 64.0)
		var wisp := PackedVector2Array()
		for j in 7:
			wisp.append(origin + Vector2(sin(float(j) * 0.78 + _clock * 5.0 + i) * 3.0,
				-float(j) * 3.0))
		draw_polyline(wisp, Color(1.0, 0.38, 0.22, 0.65 * (1.0 - lift)), 1.8, true)


func _draw_planet_ring() -> void:
	var ring := PackedVector2Array()
	for i in 101:
		var angle := TAU * float(i) / 100.0
		ring.append(Vector2(400.0 + cos(angle) * 395.0,
			408.0 + sin(angle) * 83.0))
	draw_polyline(ring, Palette.fade(Color("#b9a4b8"), 0.48), 8.0, true)
	draw_polyline(ring, Palette.fade(Color("#e5c68e"), 0.7), 1.7, true)


func _draw_surface() -> void:
	var ridge := PackedVector2Array()
	for i in 81:
		var x := float(i) * 10.0
		ridge.append(Vector2(x, _surface_y(x)))
	var body := ridge.duplicate()
	body.append(Vector2(VIEW_SIZE.x, VIEW_SIZE.y))
	body.append(Vector2(0.0, VIEW_SIZE.y))
	draw_colored_polygon(body, Color("#494565"))
	draw_polyline(ridge, Color("#c0a58e"), 3.0, true)

	for i in 6:
		var x := 83.0 + float(i) * 127.0
		var y := _surface_y(x) + 37.0 + float(i % 2) * 12.0
		draw_arc(Vector2(x, y), 17.0 + float(i % 3) * 4.0,
			0.12, PI - 0.12, 20, Palette.fade(Color("#302f4b"), 0.72), 2.0, true)
		if i % 2 == 0:
			draw_circle(Vector2(x + 4.0, y + 5.0), 2.0,
				Palette.fade(Palette.UI_ACCENT, 0.65))

	# A few grass-like marks keep the new place in the same hand-doodled world.
	for i in 17:
		var x := 18.0 + float(i) * 47.0
		var y := _surface_y(x) + 4.0
		draw_line(Vector2(x, y), Vector2(x - 3.0, y - 8.0),
			Color("#71906e"), 1.6, true)
		draw_line(Vector2(x, y), Vector2(x + 4.0, y - 6.0),
			Color("#71906e"), 1.6, true)


func _draw_interaction_sparkles() -> void:
	if _interaction_flash <= 0.0:
		return
	for i in 7:
		var phase := _clock * 4.0 + float(i) * TAU / 7.0
		var radius := 34.0 + (1.1 - _interaction_flash) * 26.0
		var point := Vector2(CACTUS_X, _surface_y(CACTUS_X) - 57.0) \
			+ Vector2(cos(phase), sin(phase)) * radius
		draw_line(point - Vector2(2.0, 2.0), point + Vector2(2.0, 2.0),
			Palette.fade(Palette.UI_ACCENT, _interaction_flash), 1.5, true)
		draw_line(point + Vector2(2.0, -2.0), point + Vector2(-2.0, 2.0),
			Palette.fade(Palette.UI_TEXT, _interaction_flash * 0.85), 1.1, true)
