extends Node
## Real HUD regression, independent of Game/Nomi and old tests.
## Godot --headless --path godot res://tests/cow_arrow_regression.tscn
## OpenGL: add -- --capture-cow-arrow for fixture PNGs and rendered pixel checks.
## The road fixture uses original World/art, but is NOT a proof of Boss timing.

var failures: Array[String] = []
var checks := 0
var hud: Hud


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	checks += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])
	if not ok:
		failures.append(label)


func _hidden(target: Hud, label: String) -> void:
	_check(not target.cow_arrow.visible and not target.cow_warning.visible
		and target.cow_warning.text.is_empty() and target.cow_arrow_seconds() == -1.0, label)


func _layout(target: Hud, dimensions: Vector2i) -> void:
	var arrow := target.cow_arrow
	var rect := arrow.get_global_rect()
	_check(rect.position.is_equal_approx(Vector2(8, dimensions.y - 172))
		and rect.size.is_equal_approx(Vector2(80, 34)),
		"viewport %s: arrow is 80x34, x=8, bottom margin=138" % dimensions)
	_check(is_equal_approx(arrow.anchor_left, 0.0) and is_equal_approx(arrow.anchor_right, 0.0)
		and is_equal_approx(arrow.anchor_top, 1.0) and is_equal_approx(arrow.anchor_bottom, 1.0),
		"viewport %s: arrow uses screen-space bottom-left anchors" % dimensions)
	_check(rect.encloses(target.cow_warning.get_global_rect()),
		"viewport %s: countdown Label stays entirely inside arrow" % dimensions)
	if dimensions == Vector2i(800, 600):
		_check(is_equal_approx(rect.get_center().y, 445.0), "logical 800x600 arrow centre is y=445 near ground cow")
	print("COW_ARROW_LAYOUT: viewport=%s arrow=%s label=%s" % [dimensions, rect, target.cow_warning.get_global_rect()])


func _test_structure() -> void:
	_hidden(hud, "fresh endless HUD has neither arrow nor warning text")
	_check(hud.cow_arrow.get_class() == "Control" and hud.cow_arrow.name == "CowArrow"
		and hud.cow_arrow.get_signal_connection_list("draw").size() == 1,
		"public cow_arrow is a vector-drawn Control, not a panel/texture/font glyph")
	_check(hud.cow_warning is Label and hud.cow_warning.get_parent() == hud.cow_arrow
		and hud.cow_arrow.get_child_count() == 1, "compatible cow_warning Label is the arrow's only child")
	_check(not hud.cow_warning.has_theme_stylebox_override("normal")
		and hud.cow_warning.autowrap_mode == TextServer.AUTOWRAP_OFF,
		"old red panel StyleBox/content margins and warning wrapping are entirely absent")
	_check(hud.cow_warning.get_theme_font_size("font_size") == 16
		and hud.cow_warning.horizontal_alignment == HORIZONTAL_ALIGNMENT_CENTER
		and hud.cow_warning.vertical_alignment == VERTICAL_ALIGNMENT_CENTER,
		"countdown is font16, horizontally and vertically centred")
	var font_color := hud.cow_warning.get_theme_color("font_color")
	_check(font_color.r > 0.95 and font_color.g > 0.90 and font_color.b > 0.80
		and hud.cow_warning.get_theme_constant("outline_size") == 2,
		"light high-contrast countdown has its own dark 2px text outline")
	_check(hud.cow_arrow.mouse_filter == Control.MOUSE_FILTER_IGNORE
		and hud.cow_warning.mouse_filter == Control.MOUSE_FILTER_IGNORE,
		"arrow and internal countdown never intercept input")
	_check(hud.layer == 10 and not hud.follow_viewport_enabled,
		"arrow remains in independent screen-space HUD CanvasLayer")
	var expected := PackedVector2Array([
		Vector2(2, 6), Vector2(59, 6), Vector2(59, 2), Vector2(78, 17),
		Vector2(59, 32), Vector2(59, 28), Vector2(2, 28)])
	var points := hud.cow_arrow_points()
	_check(points == expected, "seven silhouette points have a single rightmost tip at (78,17), never a left arrow")
	var inside := true
	for point in points:
		inside = inside and Rect2(Vector2.ZERO, Vector2(80, 34)).has_point(point)
	_check(inside, "all vector outline points fit in the small 80x34 Control")
	_check(Hud.COW_ARROW_FILL.r > 0.85 and Hud.COW_ARROW_FILL.g > 0.30
		and Hud.COW_ARROW_FILL.g < 0.55 and Hud.COW_ARROW_FILL.b < 0.35
		and Hud.COW_ARROW_OUTLINE.get_luminance() < 0.20,
		"silhouette uses warm red/orange fill and a dark outline")
	_check(hud.score_label.position == Vector2(26, 18)
		and hud.distance_label.position == Vector2(340, 24)
		and hud.speed_label.position == Vector2(600, 18)
		and hud.mode_label.position == Vector2(26, 72)
		and hud.boss_label.position == Vector2(26, 108), "score/distance/speed/mode/Boss base HUD layouts are preserved")
	hud.set_run_mode(1, 99)
	_check(hud.heart_icons.size() == 5 and hud.visible_heart_count() == 5
		and hud.heart_row.get_global_rect() == Rect2(26, 542, 182, 30),
		"recent lower-left hearts remain five individual red vector hearts, never more")
	for count in [0, 1, 3, 5, 9]:
		hud.set_hearts(count)
		_check(hud.visible_heart_count() == mini(count, 5), "heart updates still clamp %d to at most five" % count)
	_layout(hud, Vector2i(800, 600))


func _test_updates() -> void:
	hud.set_run_mode(1, 5)
	for text in ["0", "0.0s", "3.6s", "0.1s", "9.9s"]:
		hud.set_boss_status("诺米 · 阶段 1", text)
		var expected: float = text.trim_suffix("s").to_float()
		_check(hud.cow_arrow.visible and hud.cow_warning.visible and hud.cow_warning.text == text
			and is_equal_approx(hud.cow_arrow_seconds(), expected),
			"set_boss_status keeps exact time-only '%s', including zero, with matching readable ETA" % text)
		_check(not hud.cow_warning.text.contains("奶牛") and not hud.boss_label.text.contains("奶牛")
			and hud.cow_warning.get_global_rect().position.y > 420,
			"'%s' is only inside the ground-height arrow, never a top warning or Boss-phase suffix" % text)
	hud.set_boss_status("诺米 · 阶段 2", "")
	_hidden(hud, "empty countdown hides arrow and its Label immediately")
	_check(hud.boss_label.text == "诺米 · 阶段 2" and hud.boss_label.visible,
		"Boss phase remains the exact caller text, with no extra warning")
	hud.set_boss_status("诺米 · 阶段 2", "3.6s")
	hud._on_hazard_warning(Obstacle.Kind.FLYING_COW, 1.0, 0.8, "live")
	_check(hud.inbound.visible and hud.inbound.text == "▶ 飞牛"
		and hud.inbound.position == Vector2(300, 352) and hud.cow_arrow.visible,
		"original right-hand flying-cow inbound cue can coexist unchanged with the Boss ground-cow arrow")
	hud._on_hazard_warning(Obstacle.Kind.CACTUS, 0.2, 1.0, "live")
	_check(not hud.inbound.visible and hud.cow_arrow.visible,
		"ordinary inbound cancellation does not hide the unrelated ground-cow arrow")
	hud.clear_warning()
	_hidden(hud, "clear_warning removes arrow AND countdown text, not just the flying-cow cue")
	_check(not hud.inbound.visible, "clear_warning still clears original flying-cow cue")
	hud.set_boss_status("诺米 · 阶段 3", "0.1s")
	hud.show_death_cause(&"hearts_empty", Vector2(380, 470))
	_hidden(hud, "death freezes the scene without stale arrow or text")
	hud.clear_death_cause()
	_hidden(hud, "death/restart cleanup cannot resurrect previous ETA")
	hud.set_boss_status("诺米 · 阶段 3", "3.6s")
	hud.clear_death_cause()
	_hidden(hud, "restart/death-cause clearing actively removes even an existing countdown")
	for mode in [0, 1, 42, 1]:
		hud.set_boss_status("诺米 · 阶段 1", "3.6s")
		hud.set_run_mode(mode, 5)
		_hidden(hud, "set_run_mode(%d) resets arrow/text for every transition or restart" % mode)
		if mode != 1:
			hud.set_boss_status("诺米 · 阶段 1", "0.1s")
			_hidden(hud, "Boss update cannot leak arrow into non-challenge mode %d" % mode)
	hud.set_run_mode(1, 5)
	hud.set_boss_status("", "3.6s")
	_check(not hud.boss_label.visible and hud.cow_arrow.visible,
		"arrow is independently string-driven even when Boss phase label is empty")


func _test_no_clock() -> void:
	hud.set_run_mode(1, 5)
	hud.set_boss_status("诺米 · 阶段 1", "3.6s")
	for frame in 120:
		hud._process(1.0 / 60.0)
	await get_tree().process_frame
	_check(hud.cow_warning.text == "3.6s" and hud.cow_arrow_seconds() == 3.6,
		"two seconds of HUD updates while RUNNING never decrement game-supplied ETA")
	get_tree().paused = true
	for frame in 120:
		hud._process(1.0 / 60.0)
	await get_tree().process_frame
	_check(hud.cow_warning.text == "3.6s" and hud.cow_arrow_seconds() == 3.6,
		"paused tree/PROCESS_MODE_ALWAYS HUD cannot run its own countdown")
	get_tree().paused = false
	hud.set_boss_status("诺米 · 阶段 1", "0.1s")
	_check(hud.cow_arrow_seconds() == 0.1 and hud.cow_warning.text == "0.1s",
		"only the next supplied status changes ETA after pause")
	hud.set_boss_status("诺米 · 阶段 1", "")
	_hidden(hud, "supplier disappearance hides near-zero countdown rather than running it negative")


func _test_viewport_and_camera() -> void:
	var viewport := SubViewport.new()
	viewport.disable_3d = true
	viewport.size = Vector2i(800, 600)
	add_child(viewport)
	var resize_hud := Hud.new()
	resize_hud.set_run_mode(1, 5)
	viewport.add_child(resize_hud)
	await get_tree().process_frame
	resize_hud.set_boss_status("诺米 · 阶段 1", "3.6s")
	for dimensions in [Vector2i(800, 600), Vector2i(1200, 900), Vector2i(640, 480), Vector2i(1024, 600)]:
		viewport.size = dimensions
		await get_tree().process_frame
		_layout(resize_hud, dimensions)
		var before := resize_hud.cow_arrow.get_global_transform_with_canvas()
		viewport.canvas_transform = Transform2D(Vector2(1.6, 0), Vector2(0, 1.6), Vector2(-230, 110))
		await get_tree().process_frame
		_check(resize_hud.cow_arrow.get_global_transform_with_canvas().is_equal_approx(before),
			"viewport %s world canvas translation/zoom cannot move arrow" % dimensions)
		_check(resize_hud.cow_warning.text == "3.6s" and resize_hud.visible_heart_count() == 5,
			"viewport %s resize/camera preserves string countdown and five hearts" % dimensions)
		viewport.canvas_transform = Transform2D.IDENTITY
	var before_camera := resize_hud.cow_arrow.get_global_transform_with_canvas()
	var camera := Camera2D.new()
	viewport.add_child(camera)
	camera.position = Vector2(910, -80)
	camera.zoom = Vector2(2.0, 1.5)
	camera.force_update_scroll()
	await get_tree().process_frame
	_check(not viewport.canvas_transform.is_equal_approx(Transform2D.IDENTITY),
		"Camera2D really changes the world canvas in the independent viewport")
	_check(resize_hud.cow_arrow.get_global_transform_with_canvas().is_equal_approx(before_camera),
		"real Camera2D translation and unequal-axis zoom never affect screen-space arrow")
	viewport.queue_free()
	await get_tree().process_frame


func _sample(image: Image, control: Control, local: Vector2) -> Color:
	var point := control.get_global_transform_with_canvas() * local
	var scale := Vector2(image.get_size()) / get_viewport().get_visible_rect().size
	return image.get_pixelv(Vector2i((point * scale).floor()))


func _warm(color: Color) -> bool:
	return color.r > 0.80 and color.g > 0.30 and color.g < 0.60 and color.b < 0.40


func _capture(label: String, verify_pixels: bool = true) -> Image:
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	var path := "res://_verification/cow_arrow_%s.png" % label
	_check(image.save_png(path) == OK, "OpenGL PNG saved: %s" % path)
	print("CAPTURED %s (%s)" % [path, image.get_size()])
	if verify_pixels:
		_check(_warm(_sample(image, hud.cow_arrow, Vector2(8, 12)))
			and _warm(_sample(image, hud.cow_arrow, Vector2(66, 17)))
			and not _warm(_sample(image, hud.cow_arrow, Vector2(75, 4)))
			and not _warm(_sample(image, hud.cow_arrow, Vector2(75, 30))),
			"rendered arrow has warm body/rightward tip but no rectangular-panel corners")
		_check(_sample(image, hud.cow_arrow, Vector2(3, 6)).get_luminance() < 0.20,
			"rendered vector arrow has dark contour")
		var bright := 0
		for y in range(10, 25):
			for x in range(14, 54):
				var color := _sample(image, hud.cow_arrow, Vector2(x, y))
				if color.r > 0.85 and color.g > 0.80 and color.b > 0.70:
					bright += 1
		_check(bright > 45, "rendered font16 countdown has visible high-contrast strokes (%d pixels)" % bright)
		for icon in hud.heart_icons:
			var red := _sample(image, icon, Vector2(15, 15))
			_check(red.r > 0.75 and red.g < 0.35 and red.b < 0.45,
				"rendered %s remains a filled red heart beside the arrow fixture" % icon.name)
	return image


func _capture_fixtures() -> void:
	_check(DisplayServer.get_name() != "headless", "PNGs use real OpenGL display rather than headless dummy textures")
	if DisplayServer.get_name() == "headless":
		return
	_check(DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://_verification")) == OK,
		"PNG verification directory exists")
	hud.set_run_mode(1, 5)
	hud.set_boss_status("诺米 · 阶段 1", "3.6s")
	await _capture("fixture_5hearts")
	# Original scenery, road, horse and regular chaser cow, posed only for height
	# comparison. Boss supplier/countdown integration is the parent's separate test.
	var fixture := Node2D.new()
	add_child(fixture)
	var sky := SkyBackdrop.new()
	sky.paused = true
	fixture.add_child(sky)
	var scenery := ParallaxScenery.new()
	scenery.paused = true
	fixture.add_child(scenery)
	fixture.add_child(ScrollingGround.new())
	var world: WorldScroller = load("res://scenes/world.tscn").instantiate()
	fixture.add_child(world)
	world.set_physics_process(false)
	var horse: PlayerHorse = world.get_node("Player")
	horse.position.x = RoadModules.PLAYER_X
	horse.set_physics_process(false)
	horse.set_process(false)
	world._cow_x = 128.0
	world._cow_active = true
	world._cow.position = Vector2(world._cow_x, world.ground_y)
	world._cow.visible = true
	world._cow_details.call("set_chaser_aiming", true)
	_check(absf(hud.cow_arrow.get_global_rect().get_center().y - (world.ground_y - 25.0)) < 1.0,
		"arrow centre aligns with original regular cow body at road ground_y=470")
	var image := await _capture("road_cow_height")
	var closeup := image.get_region(Rect2i(0, 398, 220, 90))
	_check(closeup.save_png("res://_verification/cow_arrow_cow_height_detail.png") == OK,
		"unscaled close-up PNG preserves actual 80x34 arrow and real cow height")
	print("CAPTURED res://_verification/cow_arrow_cow_height_detail.png (%s)" % closeup.get_size())
	fixture.queue_free()
	await get_tree().process_frame


func _run() -> void:
	hud = Hud.new()
	add_child(hud)
	await get_tree().process_frame
	_test_structure()
	_test_updates()
	await _test_no_clock()
	await _test_viewport_and_camera()
	if "--capture-cow-arrow" in OS.get_cmdline_user_args():
		await _capture_fixtures()
	if failures.is_empty():
		print("COW_ARROW_REGRESSION: PASS (%d checks)" % checks)
		get_tree().quit(0)
	else:
		for failure in failures:
			push_error(failure)
		print("COW_ARROW_REGRESSION: FAIL (%d/%d checks)" % [failures.size(), checks])
		get_tree().quit(1)
