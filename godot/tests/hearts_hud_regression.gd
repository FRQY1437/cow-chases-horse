extends Node
## Runs the real HUD without loading Game or changing shipped executables/packages.
## Headless: normal assertions. OpenGL + -- --capture-hearts: PNGs and pixel checks.
## Optional --test-main-hearts / --capture-main-hearts also run the real Main scene.

const VALUES: Array[int] = [-1, 0, 1, 3, 5, 6, 99]
var failures: Array[String] = []
var checks := 0
var hud: Hud


func _ready() -> void:
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	checks += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])
	if not ok:
		failures.append(label)


func _check_count(target: Hud, expected: int, label: String) -> void:
	var individual_count := 0
	var prefix_correct := true
	for index in target.heart_icons.size():
		var icon: Control = target.heart_icons[index]
		individual_count += int(icon.visible)
		prefix_correct = prefix_correct and icon.visible == (index < expected)
	_check(target.visible_heart_count() == expected and individual_count == expected
		and prefix_correct and target.heart_row.visible == (expected > 0), label)


func _check_no_heart_text(node: Node) -> bool:
	if node is Label:
		var text: String = (node as Label).text
		if text.contains("剩余心数") or text.contains("♥") or text.contains("❤") or text.contains("♡"):
			return false
	for child in node.get_children():
		if not _check_no_heart_text(child):
			return false
	return true


func _check_layout(target: Hud, viewport_size: Vector2i) -> void:
	var row := target.heart_row
	var rect := row.get_global_rect()
	var bottom_margin := float(viewport_size.y) - rect.end.y
	_check(is_equal_approx(row.anchor_left, 0.0) and is_equal_approx(row.anchor_right, 0.0)
		and is_equal_approx(row.anchor_top, 1.0) and is_equal_approx(row.anchor_bottom, 1.0),
		"%s bottom-left anchors remain (0,1,0,1)" % viewport_size)
	_check(is_equal_approx(rect.position.x, 26.0) and is_equal_approx(bottom_margin, 28.0)
		and rect.position.y > viewport_size.y * 0.5 and rect.size.is_equal_approx(Vector2(182, 30)),
		"%s row is at left=26, bottom=28, size=182x30 (never top)" % viewport_size)
	print("HEART_LAYOUT: viewport=%s row=%s bottom_margin=%.1f" % [viewport_size, rect, bottom_margin])
	var geometry_ok := true
	for index in target.heart_icons.size():
		var icon: Control = target.heart_icons[index]
		geometry_ok = geometry_ok and icon.position.is_equal_approx(Vector2(index * 38, 0)) \
			and icon.size.is_equal_approx(Vector2(30, 30))
	_check(geometry_ok, "%s individual hearts are 30x30, horizontal gap=8" % viewport_size)


func _test_counts() -> void:
	_check(Hud.HEART_LIMIT == 5 and hud.heart_icons.size() == 5
		and hud.heart_row.get_child_count() == 5, "real HUD exposes exactly five individual heart Controls")
	var vector_controls := true
	var ignores_mouse := hud.heart_row.mouse_filter == Control.MOUSE_FILTER_IGNORE
	for icon in hud.heart_icons:
		vector_controls = vector_controls and icon.get_class() == "Control" \
			and icon.get_signal_connection_list("draw").size() == 1
		ignores_mouse = ignores_mouse and icon.mouse_filter == Control.MOUSE_FILTER_IGNORE
	_check(vector_controls, "heart icons are vector draw Controls, not labels/font glyphs/textures")
	_check(ignores_mouse and (hud.heart_row.get_parent() as Control).mouse_filter == Control.MOUSE_FILTER_IGNORE,
		"root, row and every heart ignore mouse input")
	_check(not hud.follow_viewport_enabled and hud.layer == 10, "HUD stays in independent screen-space CanvasLayer")
	_check(Hud.HEART_FILL.r > 0.8 and Hud.HEART_FILL.g < 0.3 and Hud.HEART_FILL.b < 0.4,
		"filled heart color is clearly red")
	for mode in [0, 1]:
		for value in VALUES:
			var expected := clampi(value, 0, 5) if mode == 1 else 0
			hud.set_run_mode(mode, value)
			_check(hud._hearts == clampi(value, 0, 5), "set_run_mode(%d,%d) clamps stored hearts" % [mode, value])
			_check_count(hud, expected, "set_run_mode(%d,%d) immediately shows %d hearts" % [mode, value, expected])
			hud.set_hearts(value)
			_check(hud._hearts == clampi(value, 0, 5), "set_hearts(%d), mode=%d clamps stored hearts" % [value, mode])
			_check_count(hud, expected, "set_hearts(%d), mode=%d immediately shows %d hearts" % [value, mode, expected])
	_check(_check_no_heart_text(hud), "no remaining-hearts text, number label or Unicode heart glyph survives")
	hud.set_run_mode(1, 3)
	_check_count(hud, 3, "fresh challenge starts with three hearts")
	for remaining in [2, 1, 0]:
		hud.set_hearts(remaining)
		_check_count(hud, remaining, "damage to %d hearts removes icons without grey slots" % remaining)
	for remaining in [1, 3, 4, 5, 6]:
		hud.set_hearts(remaining)
		_check_count(hud, mini(remaining, 5), "reward/top-up to %d hearts never exceeds five" % remaining)
	hud.set_run_mode(1)
	_check_count(hud, 3, "challenge restart resets to default three hearts")
	hud.set_run_mode(0, 99)
	_check_count(hud, 0, "switching to endless hides row and all five icons")
	hud.set_hearts(5)
	_check_count(hud, 0, "heart updates cannot leak icons into endless mode")
	hud.set_run_mode(1, 5)
	_check_count(hud, 5, "returning to challenge restores only current hearts")
	hud.set_run_mode(42, 3)
	_check_count(hud, 0, "non-challenge mode also hides every heart")
	hud.set_run_mode(1, 3)
	hud.set_boss_status("诺米 · 阶段 1", "奶牛来袭")
	_check(hud.mode_label.visible and hud.mode_label.position.is_equal_approx(Vector2(26, 72))
		and hud.boss_label.visible and hud.boss_label.position.is_equal_approx(Vector2(26, 108))
		and hud.cow_warning.visible and hud.cow_warning.get_parent() == hud.cow_arrow
		and hud.cow_arrow.position.is_equal_approx(Vector2(8, 428)),
		"mode/Boss stay top-left and cow warning moves inside the far-left arrow")
	hud.set_run_mode(0)
	_check(hud.mode_label.visible and not hud.boss_label.visible and not hud.cow_warning.visible,
		"switching mode clears Boss/cow warnings but keeps mode label")


func _test_resize_and_camera() -> void:
	var viewport := SubViewport.new()
	viewport.name = "HudResizeViewport"
	viewport.disable_3d = true
	viewport.size = Vector2i(800, 600)
	add_child(viewport)
	var resize_hud := Hud.new()
	# Calls before _ready must retain their clamp/mode once the UI is built.
	resize_hud.set_run_mode(1, 99)
	viewport.add_child(resize_hud)
	await get_tree().process_frame
	_check_count(resize_hud, 5, "pre-ready challenge/99 remains clamped at five after build")
	for dimensions in [Vector2i(800, 600), Vector2i(1200, 900), Vector2i(640, 480), Vector2i(1024, 600)]:
		viewport.size = dimensions
		await get_tree().process_frame
		_check_layout(resize_hud, dimensions)
		_check_count(resize_hud, 5, "viewport %s resize preserves five visible hearts" % dimensions)
		var before := resize_hud.heart_icons[0].get_global_transform_with_canvas()
		viewport.canvas_transform = Transform2D(Vector2(1.6, 0), Vector2(0, 1.6), Vector2(-230, 110))
		await get_tree().process_frame
		_check(resize_hud.heart_icons[0].get_global_transform_with_canvas().is_equal_approx(before),
			"viewport %s world-camera translation/zoom never moves HUD hearts" % dimensions)
		viewport.canvas_transform = Transform2D.IDENTITY
	viewport.queue_free()
	await get_tree().process_frame


func _is_red(color: Color) -> bool:
	return color.r > 0.60 and color.r > color.g * 1.8 and color.r > color.b * 1.5


func _pixel_at(image: Image, icon: Control, local_point: Vector2) -> Color:
	var screen := icon.get_global_transform_with_canvas() * local_point
	var scale := Vector2(image.get_size()) / hud.get_viewport().get_visible_rect().size
	var point := Vector2i((screen * scale).floor())
	return image.get_pixelv(point)


func _verify_pixels(image: Image, expected: int, uniform_background: bool = true) -> void:
	for index in hud.heart_icons.size():
		var icon: Control = hud.heart_icons[index]
		var red_pixels := 0
		for y in range(30):
			for x in range(30):
				if _is_red(_pixel_at(image, icon, Vector2(x, y))):
					red_pixels += 1
		if index < expected:
			var shape_ok := _is_red(_pixel_at(image, icon, Vector2(8, 8))) \
				and _is_red(_pixel_at(image, icon, Vector2(22, 8))) \
				and _is_red(_pixel_at(image, icon, Vector2(15, 14))) \
				and _is_red(_pixel_at(image, icon, Vector2(15, 25))) \
				and not _is_red(_pixel_at(image, icon, Vector2(15, 3))) \
				and not _is_red(_pixel_at(image, icon, Vector2(2, 26)))
			_check(red_pixels > 320 and shape_ok,
				"render %d hearts: icon %d has solid red body, two lobes, notch and tapered tip (%d red pixels)" % [expected, index + 1, red_pixels])
		else:
			var empty := true
			if uniform_background:
				var background := _pixel_at(image, icon, Vector2(0, 0))
				for y in range(30):
					for x in range(30):
						empty = empty and _pixel_at(image, icon, Vector2(x, y)).is_equal_approx(background)
			_check(red_pixels == 0 and empty,
				"render %d hearts: hidden slot %d has no red icon%s" % [expected, index + 1,
					"/grey outline/number (background only)" if uniform_background else " over production ground"])


func _capture(label: String, mode: int, count: int) -> void:
	hud.set_run_mode(mode, count)
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	var path := "res://_verification/hearts_%s.png" % label
	var result := image.save_png(path)
	_check(result == OK, "OpenGL screenshot saved: %s" % path)
	if result == OK:
		print("CAPTURED %s (%s)" % [path, image.get_size()])
		_verify_pixels(image, count if mode == 1 else 0)


func _main_fixture_running(main: Node) -> void:
	main._apply_state(main.State.RUNNING)
	main.set_process(false)
	main.set_physics_process(false)
	main.world.set_physics_process(false)
	main.player.set_physics_process(false)
	main.player.set_controls_enabled(false)
	main.world._director.planning_enabled = false
	main.world._cow_next_at = 99999.0
	main.hud.set_countdown(0.0)
	main._process(0.0)


func _step_main(main: Node) -> void:
	const DT := 1.0 / 60.0
	main.world._physics_process(DT)
	main.player._physics_process(DT)
	main._physics_process(DT)
	main._process(DT)


func _capture_main(label: String, expected: int) -> void:
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	var path := "res://_verification/hearts_main_%s.png" % label
	_check(image.save_png(path) == OK, "real Main OpenGL screenshot saved: %s" % path)
	print("CAPTURED %s (%s)" % [path, image.get_size()])
	_verify_pixels(image, expected, false)


func _test_real_main(capture: bool) -> void:
	# Mileage placement accelerates the fixture only. All hearts come from the
	# production start/reward path; damage uses naturally emitted Boss feathers.
	SaveData.persistence_path = "res://_verification/hearts_hud_main_test_save.cfg"
	SaveData.audio_persistence_path = "res://_verification/hearts_hud_main_test_audio.cfg"
	SaveData.auto_pause_on_focus_loss = false
	var main: Node = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	main.choose_mode(1)
	_main_fixture_running(main)
	hud = main.get_node("HUD") as Hud
	_check(main.hearts == 3 and not main.invincible_mode,
		"real Main challenge starts with exactly three hearts, no invincibility")
	_check_count(hud, 3, "real Main challenge HUD has three icons")
	_check_layout(hud, Vector2i(get_viewport().get_visible_rect().size))
	if capture:
		await _capture_main("3", 3)
	main.world.distance = 1000.0 * WorldScroller.PIXELS_PER_METER
	_step_main(main)
	_check(main.hearts == 4 and main.rewarded_kilometers == 1
		and main.challenge_events == ["reward_1000"], "real Main 1000 m reward changes hearts 3 to 4 exactly once")
	_check_count(hud, 4, "real Main first reward immediately draws four icons")
	if capture:
		await _capture_main("4", 4)
	main.world.distance = 2000.0 * WorldScroller.PIXELS_PER_METER
	_step_main(main)
	_check(main.hearts == 5 and main.rewarded_kilometers == 2 and main.world.boss_arena
		and main.challenge_events == ["reward_1000", "reward_2000", "intro_2000"],
		"real Main 2000 m reward changes hearts 4 to 5 before natural Boss intro")
	_check_count(hud, 5, "real Main second reward immediately draws five icons")
	if capture:
		await _capture_main("5", 5)
	main.boss.rng.seed = 1701
	var damage_steps := 0
	for frame in range(360):
		_step_main(main)
		damage_steps += 1
		if main.hearts < 5:
			break
	_check(main.hearts == 4 and main.challenge_events[-1] == "hurt_boss_feather"
		and main.boss.intro_bumped and main.boss.phase == 1 and main.player.is_alive()
		and not main.invincible_mode and main.hurt_left > 0.0,
		"real Main natural intro and naturally fired feather collider deduct exactly one heart")
	_check_count(hud, 4, "real Main actual feather collision immediately removes one icon")
	print("MAIN_HEART_ROUTE: hearts=%d phase=%d collision_steps=%d events=%s" % [
		main.hearts, main.boss.phase, damage_steps, main.challenge_events])
	if capture:
		await _capture_main("damage_4", 4)
	main.start_run()
	_main_fixture_running(main)
	_check(main.hearts == 3 and main.rewarded_kilometers == 0 and not main.world.boss_arena,
		"real Main restart clears damage/rewards and returns challenge to three hearts")
	_check_count(hud, 3, "real Main restart immediately restores three icons")
	main.choose_mode(0)
	_main_fixture_running(main)
	_check_count(hud, 0, "real Main endless switch hides every challenge heart")
	if capture:
		await _capture_main("endless", 0)
	main._apply_state(main.State.TITLE)
	main.queue_free()
	hud = null
	await get_tree().process_frame
	await get_tree().process_frame


func _run() -> void:
	hud = Hud.new()
	add_child(hud)
	await get_tree().process_frame
	_test_counts()
	await _test_resize_and_camera()
	if "--capture-hearts" in OS.get_cmdline_user_args():
		_check(DisplayServer.get_name() != "headless", "capture uses a real OpenGL display, not dummy headless rendering")
		if DisplayServer.get_name() != "headless":
			var error := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://_verification"))
			_check(error == OK, "verification screenshot directory exists")
			await _capture("3", 1, 3)
			await _capture("5", 1, 5)
			await _capture("0", 1, 0)
			await _capture("endless", 0, 5)
	hud.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame
	var main_capture := "--capture-main-hearts" in OS.get_cmdline_user_args()
	if main_capture or "--test-main-hearts" in OS.get_cmdline_user_args():
		if main_capture:
			_check(DisplayServer.get_name() != "headless", "real Main capture uses a real OpenGL display")
		await _test_real_main(main_capture and DisplayServer.get_name() != "headless")
	if failures.is_empty():
		print("HEARTS_HUD_REGRESSION: PASS (%d checks)" % checks)
		get_tree().quit(0)
	else:
		for failure in failures:
			push_error(failure)
		print("HEARTS_HUD_REGRESSION: FAIL (%d/%d checks)" % [failures.size(), checks])
		get_tree().quit(1)
