extends Node
## Opt-in real renderer captures, NOT physical controller hardware acceptance.
var main: Node
var failures := 0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_run.call_deferred()

func _pad(button: int) -> void:
	for pressed in [true, false]:
		var event := InputEventJoypadButton.new()
		event.device = 0
		event.button_index = button
		event.pressed = pressed
		Input.parse_input_event(event)
		Input.flush_buffered_events()

func _axis(axis: int, value: float) -> void:
	var event := InputEventJoypadMotion.new()
	event.device = 0
	event.axis = axis
	event.axis_value = value
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func _mouse_motion() -> void:
	var event := InputEventMouseMotion.new()
	event.position = Vector2(6, 6)
	event.global_position = event.position
	# A real movement beyond the input layer's 2px jitter threshold. The former
	# (1, 1) event was intentionally ignored, so it did not test mouse ownership.
	event.relative = Vector2(4, 3)
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func _check(okay: bool, label: String) -> void:
	print("[controller-focus] %s %s" % ["PASS" if okay else "FAIL", label])
	if not okay: failures += 1

func _ring_shown(control: Control) -> bool:
	var ring := control.get_theme_stylebox("focus") as StyleBoxFlat
	return ring != null and ring.border_color.a > 0.0

func _focus_snapshot(control: Control, label: String) -> void:
	var ring := control.get_theme_stylebox("focus") as StyleBoxFlat
	var owner := control.get_viewport().gui_get_focus_owner()
	var owner_path := str(owner.get_path()) if owner != null else "<none>"
	var alpha := ring.border_color.a if ring != null else -1.0
	print("[controller-focus-state] %s visible=%s border_alpha=%.2f expected_has_focus=%s actual_focus=%s" % [
		label, PadInput.focus_visible(), alpha, control.has_focus(), owner_path])

func _capture(name: String) -> void:
	await get_tree().create_timer(0.4).timeout
	await RenderingServer.frame_post_draw
	var path := "res://_verification/controller-%s.png" % name
	var image := get_viewport().get_texture().get_image()
	var error := image.save_png(path)
	print("[controller-visual] %s error=%d" % [path, error])
	if error != OK: failures += 1

func _inside(control: Control, label: String) -> void:
	var rect := control.get_global_rect()
	var view := get_viewport().get_visible_rect()
	var okay := rect.position.x >= view.position.x - 4.0 and rect.position.y >= view.position.y - 4.0 \
		and rect.end.x <= view.end.x + 4.0 and rect.end.y <= view.end.y + 4.0
	print("[controller-layout] %s %s rect=%s" % ["PASS" if okay else "FAIL", label, rect])
	if not okay: failures += 1


## Step the title's own menu-intro beat until the mode card opens. The production
## Start button now plays an authored exit animation, so the card is not up on the
## frame the button is pressed. The camera pan is settled first: a Start during the
## pan is deliberately ignored.
func _run_menu_intro(title: Node) -> void:
	await get_tree().create_timer(0.4).timeout
	var settle := 0
	while title._intro == title.Intro.EMERGE and settle < 600:
		await get_tree().process_frame
	settle += 1
	var frames := 0
	while not title.mode_overlay.visible and frames < 300:
		title._process(1.0 / 60.0)
		frames += 1

func _run() -> void:
	SaveData.persistence_path = "res://_verification/controller_visual_save.cfg"
	SaveData.audio_persistence_path = "res://_verification/controller_visual_audio.cfg"
	SaveData.records_fallback_persistence_path = "res://_verification/controller_visual_records.cfg"
	SaveData.audio_fallback_persistence_path = "res://_verification/controller_visual_audio_fallback.cfg"
	SaveData.auto_pause_on_focus_loss = false
	SaveData.set_window_mode(false)
	SaveData.set_resolution(0)
	var focus_connections_before_scene := PadInput.focus_visibility_changed.get_connections().size()
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	var title = main.title
	_check(title.start_button.has_focus() and title.start_button.focus_mode == Control.FOCUS_ALL,
		"startup retains real Start focus and FOCUS_ALL")
	_check(not PadInput.focus_visible() and not _ring_shown(title.start_button),
		"startup does not show an always-on yellow box")
	_check(title.start_button.get_child_count() == 2, "text button keeps exactly its two artwork labels")
	var connections := PadInput.focus_visibility_changed.get_connections().size()
	UiKit.apply_focus_style(title.start_button)
	_check(PadInput.focus_visibility_changed.get_connections().size() == connections,
		"reapplying the focus theme does not duplicate singleton signal connections")
	await _capture("title-idle-startup")
	_pad(JOY_BUTTON_DPAD_DOWN)
	_check(title.settings_button.has_focus() and PadInput.focus_visible()
		and _ring_shown(title.settings_button), "real D-pad navigation reveals the selected Settings box")
	await _capture("title-focus-active")
	_mouse_motion()
	_focus_snapshot(title.settings_button, "after-title-mouse")
	_check(not PadInput.focus_visible() and not _ring_shown(title.settings_button)
		and title.settings_button.has_focus(), "mouse immediately hides the box without discarding focus")
	await _capture("title-mouse")
	_axis(JOY_AXIS_LEFT_Y, -0.9)
	_axis(JOY_AXIS_LEFT_Y, 0.0)
	_check(title.start_button.has_focus() and PadInput.focus_visible() and _ring_shown(title.start_button),
		"real left-stick Up restores the box and selects Start")
	await get_tree().create_timer(2.15).timeout
	_check(not PadInput.focus_visible() and not _ring_shown(title.start_button)
		and title.start_button.has_focus(), "two seconds of inactivity hide only the box, not focus")
	await _capture("title-idle-timeout")
	_axis(JOY_AXIS_LEFT_Y, 0.9)
	_axis(JOY_AXIS_LEFT_Y, 0.0)
	_check(title.settings_button.has_focus() and PadInput.focus_visible() and _ring_shown(title.settings_button),
		"real left-stick Down restores the box after inactivity")
	_pad(JOY_BUTTON_DPAD_UP)
	_pad(JOY_BUTTON_X) # Switch prompts without choosing a title button.
	await _capture("title")
	_pad(JOY_BUTTON_A)
	# The production Start now plays an authored exit beat: the mode card opens only
	# after the menu horse has cleared the frame.
	await _run_menu_intro(title)
	await _capture("modes")
	_inside(main.title.mode_back_button, "mode Back")
	_pad(JOY_BUTTON_B)
	_pad(JOY_BUTTON_DPAD_DOWN)
	_pad(JOY_BUTTON_A)
	await _capture("settings")
	_check(title.master_volume_slider.has_focus() and _ring_shown(title.master_volume_slider),
		"settings opens with the master slider focused")
	_pad(JOY_BUTTON_DPAD_DOWN)
	_check(title.master_mute_button.has_focus() and _ring_shown(title.master_mute_button),
		"one step reaches the mute button at the right of the slider")
	_pad(JOY_BUTTON_DPAD_UP)
	_mouse_motion()
	_focus_snapshot(title.master_volume_slider, "after-slider-mouse")
	_check(title.master_volume_slider.has_focus() and not _ring_shown(title.master_volume_slider),
		"mouse hides a focused slider indicator without changing focus")
	_pad(JOY_BUTTON_DPAD_RIGHT)
	_check(title.master_volume_slider.has_focus() and _ring_shown(title.master_volume_slider),
		"controller slider adjustment restores its indicator")
	_inside(main.title.settings_back_button, "settings Back")
	main.title.window_mode_option.grab_focus()
	_pad(JOY_BUTTON_A)
	_pad(JOY_BUTTON_DPAD_DOWN)
	_pad(JOY_BUTTON_A)
	_pad(JOY_BUTTON_B)
	main.title.start_button.grab_focus()
	_pad(JOY_BUTTON_A)
	_pad(JOY_BUTTON_DPAD_RIGHT)
	_pad(JOY_BUTTON_A)
	_pad(JOY_BUTTON_A)
	# Let real countdown elapse normally, then use existing Menu pause.
	await get_tree().create_timer(1.2).timeout
	_pad(JOY_BUTTON_START)
	await _capture("pause")
	_inside(main.pause_panel.return_button, "pause Return")
	main.pause_panel.restart_button.grab_focus()
	_pad(JOY_BUTTON_A)
	await _capture("restart-confirmation")
	_inside(main.pause_panel.confirm_restart_button, "restart confirmation")
	_pad(JOY_BUTTON_B)
	_pad(JOY_BUTTON_B)
	# Presentation-only result fixture, explicitly NOT a Boss route proof.
	main.world.distance = 2000.0 * WorldScroller.PIXELS_PER_METER
	main.hearts = 5
	main.hud.set_hearts(5)
	Events.distance_changed.emit(2000)
	main.boss.begin_rescue_cinematic(true)
	for _frame in 520:
		if main.state != main.State.RESCUE:
			break
		main._physics_process(1.0 / 60.0)
	await _capture("victory")
	_inside(main.gameover.mode_button, "results mode")
	_inside(main.gameover.return_to_title_button, "results title")
	main.free()
	main = null
	var planet = load("res://scenes/fake_cactus_planet.tscn").instantiate()
	add_child(planet)
	await get_tree().process_frame
	_pad(JOY_BUTTON_X)
	await _capture("planet")
	_pad(JOY_BUTTON_B)
	await _capture("planet-exit")
	_inside(planet._exit_buttons[1], "planet Cancel")
	planet.free()
	await get_tree().process_frame
	_check(PadInput.focus_visibility_changed.get_connections().size() == focus_connections_before_scene,
		"freeing both menu scenes removes their singleton focus signal connections")
	print("CONTROLLER_VISUAL: %s" % ("PASS" if failures == 0 else "FAIL"))
	get_tree().quit(0 if failures == 0 else 1)
