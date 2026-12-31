extends Node
## Colour-blind mode verification.
##
## What this suite CAN prove by machine:
##   - the shipped palette is restored byte-for-byte when the mode is OFF, so
##     disabling really does restore the original rendering;
##   - every preset separates the colour pairs that actually have to be told
##     apart, including under simulated protanopia/deuteranopia/tritanopia and
##     under full grayscale;
##   - the non-colour cue layer exists, draws real geometry, and its line style
##     (dashed vs solid) plus glyph follow the lane rather than the colour;
##   - the settings persist independently of the audio and progress files.
##
## What it CANNOT prove: that a real colour-blind player finds it usable. That
## requires human participants and is reported as unverified in ACCESSIBILITY.md.
##
## Run: godot --headless --path godot --script tests/colorblind_mode.gd

const DT := 1.0 / 60.0
## The logical canvas the lane constants are expressed in.
const CANVAS_WIDTH := 800.0
var main: Node
var title: Node
var checks := 0
var failures: Array[String] = []


func _check(ok: bool, label: String) -> void:
	checks += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])
	if not ok:
		failures.append(label)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_run.call_deferred()


func _isolate_paths() -> void:
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path("res://_verification"))
	SaveData.persistence_path = "res://_verification/cb_test_save.cfg"
	SaveData.audio_persistence_path = "res://_verification/cb_test_audio.cfg"
	SaveData.accessibility_persistence_path = \
		"res://_verification/cb_test_accessibility.cfg"
	# Records share the progress file with the save, so one isolation covers both.
	SaveData.audio_fallback_persistence_path = ""
	SaveData.records_fallback_persistence_path = ""
	SaveData.accessibility_fallback_persistence_path = ""


func _run() -> void:
	_isolate_paths()
	_check_palette_identity()
	_check_preset_separation()
	_check_grayscale()
	_check_shape_channels()
	_check_persistence_independence()
	await _check_real_rendering()
	if failures.is_empty():
		print("COLORBLIND_MODE: PASS (%d checks)" % checks)
	else:
		for failure in failures:
			push_error(failure)
		print("COLORBLIND_MODE: FAIL (%d/%d checks)" % [failures.size(), checks])
	get_tree().quit(0 if failures.is_empty() else 1)


# ---------------------------------------------------------------- palette
## OFF must be the shipped look, not merely close to it. A colour-blind preset
## that leaks into the disabled state would silently change the original game.
func _check_palette_identity() -> void:
	SaveData.set_colorblind_mode(SaveData.Colorblind.OFF)
	var mismatches: Array[String] = []
	for name in Palette.COLOR_NAMES:
		var base: Color = Palette.get(name + "_BASE")
		if Palette.get_color(name) != base:
			mismatches.append(name)
	_check(mismatches.is_empty(),
		"colour-blind OFF restores every shipped colour exactly (%s)"
			% ("ok" if mismatches.is_empty() else ", ".join(mismatches)))
	_check(Palette.is_default(),
		"OFF leaves the palette reporting itself as unmodified")


# ---------------------------------------------------------------- presets
## The pairs that must remain separable are the ones the player actually has to
## act on: the hazard from the player, and the two hazards from each other.
func _check_preset_separation() -> void:
	var fingerprints := {}
	for mode in SaveData.COLORBLIND_MENU_ORDER.slice(1):
		var label: String = SaveData.COLORBLIND_LABELS[mode]
		var worst := INF
		for pair in A11yPresets.REQUIRED_PAIRS:
			var a := A11yPresets.role_color(mode, pair[0])
			var b := A11yPresets.role_color(mode, pair[1])
			worst = minf(worst, A11yPresets.pair_distance(a, b, mode))
		_check(worst >= A11yPresets.MIN_PAIR_DISTANCE,
			"%s keeps the essential colors distinct under simulation (%.3f)" % [label, worst])
		var road := A11yPresets.simulate(
			A11yPresets.role_color(mode, A11yPresets.ROLE_ROAD), mode)
		var panel := A11yPresets.simulate(A11yPresets.role_color(mode, "UI_PANEL_SOFT"), mode)
		for role in [A11yPresets.ROLE_CACTUS, A11yPresets.ROLE_HORSE, A11yPresets.ROLE_COW]:
			var color := A11yPresets.simulate(A11yPresets.role_color(mode, role), mode)
			_check(A11yPresets.contrast_ratio(color, road) >= 3.0,
				"%s %s keeps at least 3:1 against the asphalt" % [label, role])
		for role in ["UI_TEXT", "UI_TEXT_DIM", "UI_ACCENT", "UI_DANGER"]:
			var color := A11yPresets.simulate(A11yPresets.role_color(mode, role), mode)
			_check(A11yPresets.contrast_ratio(color, panel) >= 4.5,
				"%s %s keeps at least 4.5:1 against the panel" % [label, role])
		SaveData.set_colorblind_mode(mode)
		fingerprints[[Palette.CACTUS, Palette.HORSE, Palette.COW]] = true
		_check(not Palette.is_default(), "%s switches the live palette" % label)
	_check(fingerprints.size() == SaveData.COLORBLIND_LABELS.size() - 1,
		"every active preset has its own combination of role colors")
	SaveData.set_colorblind_mode(SaveData.Colorblind.OFF)


func _check_grayscale() -> void:
	for mode in SaveData.COLORBLIND_MENU_ORDER.slice(1):
		var gaps: Array[String] = []
		for pair in A11yPresets.REQUIRED_PAIRS:
			var a := A11yPresets.role_color(mode, pair[0])
			var b := A11yPresets.role_color(mode, pair[1])
			var gap := absf(A11yPresets.relative_luminance(a)
				- A11yPresets.relative_luminance(b))
			if gap < A11yPresets.MIN_GRAY_GAP:
				gaps.append("%s/%s=%.3f" % [pair[0], pair[1], gap])
		_check(gaps.is_empty(),
			"%s: every required pair survives grayscale (%s)"
				% [SaveData.COLORBLIND_LABELS[mode], "ok" if gaps.is_empty() else ", ".join(gaps)])


# ---------------------------------------------------------------- non-colour cues
## The core requirement: the cue must carry information that is NOT colour. The
## lane drives a dashed/solid line style and a distinct glyph, so the same
## situation stays readable with all hue removed.
func _check_shape_channels() -> void:
	SaveData.set_colorblind_mode(SaveData.Colorblind.HIGH_CONTRAST)
	var overlay = A11y._overlay
	_check(overlay != null, "colour-blind overlay layer is constructed")
	if overlay == null:
		return
	# Crouch cue: upper lane, dashed line, downward glyph.
	A11y.cue_kind = "road_cow"
	A11y.cue_action = "crouch"
	A11y.cue_lane = 0
	A11y.cue_stage = "act"
	A11y.cue_lane_locked = true
	A11y.cue_eta = 0.3
	overlay.sync()
	_check(overlay.cue_action == "crouch" and overlay.cue_lane == 0,
		"crouch cue carries the upper lane to the overlay")
	_check(overlay.action_word() == "下蹲",
		"crouch cue carries a text label, not only a colour")
	# Jump cue: lower lane, solid line, upward glyph, different word.
	A11y.cue_action = "jump"
	A11y.cue_lane = 1
	A11y.cue_eta = 0.2
	overlay.sync()
	_check(overlay.cue_action == "jump" and overlay.cue_lane == 1,
		"jump cue carries the lower lane to the overlay")
	_check(overlay.action_word() == "跳跃",
		"jump cue carries a distinct text label")
	_check(overlay.action_word() != "下蹲",
		"the two actions are textually distinct")
	# The 反击机会 is the one cue where jumping is the ATTACK rather than the dodge,
	# so it must not read as an ordinary jump: it gets its own word and its own
	# double-stroked guide, both of which survive grayscale.
	A11y.cue_counter = true
	overlay.sync()
	_check(overlay.action_word() == "跳牛反击",
		"the counter-attack cue has its own label, distinct from a plain jump")
	_check(overlay.action_word() != "跳跃",
		"the counter is not textually confused with a dodge")
	_check(overlay.cue_counter, "the counter flag reaches the overlay")
	A11y.cue_counter = false
	overlay.sync()
	_check(overlay.action_word() == "跳跃",
		"clearing the counter restores the plain jump label")
	# The two lanes must differ in a non-colour channel: line style and position.
	_check(overlay.HIGH_LANE_Y != overlay.LOW_LANE_Y,
		"high and low lanes are at different screen heights")
	# Hearts are readable as text and as a segmented bar, not only as red fill.
	overlay.hearts = 3
	overlay.hearts_max = 5
	overlay.challenge = true
	_check(overlay.hearts_max == A11y.HUD_HEART_LIMIT,
		"overlay heart limit matches the HUD's own limit")
	# The damage ring is geometry, so it survives a colour-blind player's view.
	A11y._damage_flash = 0.8
	overlay.sync()
	_check(overlay.damage_flash > 0.0, "damage flash reaches the overlay")
	A11y._damage_flash = 0.0
	A11y._clear_cue()


# ---------------------------------------------------------------- persistence
## The brief requires the two modes to save independently. This proves that
## changing colour-blind mode does not touch the audio file or the progress file,
## and that it survives a reload on its own.
func _check_persistence_independence() -> void:
	SaveData.set_colorblind_mode(SaveData.Colorblind.TRITANOPIA)
	SaveData.set_screen_reader_enabled(true)
	var audio_before := FileAccess.get_file_as_string(
		SaveData.audio_persistence_path)
	var progress_before := FileAccess.get_file_as_string(SaveData.persistence_path)

	var cb_cfg := ConfigFile.new()
	_check(cb_cfg.load(SaveData.accessibility_persistence_path) == OK,
		"accessibility settings are written to their own file")
	_check(int(cb_cfg.get_value("accessibility", "colorblind_mode", -1))
			== SaveData.Colorblind.TRITANOPIA,
		"the colour-blind preset is persisted")
	_check(bool(cb_cfg.get_value("accessibility", "screen_reader_enabled", false)),
		"the screen-reader flag is persisted alongside it")
	_check(FileAccess.get_file_as_string(SaveData.audio_persistence_path)
			== audio_before,
		"enabling accessibility does not rewrite the audio settings file")
	_check(FileAccess.get_file_as_string(SaveData.persistence_path)
			== progress_before,
		"enabling accessibility does not rewrite the progress/records file")
	for mode in SaveData.COLORBLIND_MENU_ORDER:
		SaveData.set_colorblind_mode(mode)
		SaveData.colorblind_mode = SaveData.Colorblind.OFF
		SaveData.load_data()
		_check(SaveData.colorblind_mode == mode,
			"%s round-trips through accessibility settings" % SaveData.COLORBLIND_LABELS[mode])
	_check(SaveData.Colorblind.DEUTERANOPIA == 1 and SaveData.Colorblind.TRITANOPIA == 2
			and SaveData.Colorblind.HIGH_CONTRAST == 3,
		"the three previously saved values keep their meanings")
	# Both modes on at once is an explicit acceptance requirement.
	_check(SaveData.colorblind_mode != SaveData.Colorblind.OFF
			and SaveData.screen_reader_enabled,
		"colour-blind and screen-reader modes can be enabled simultaneously")
	# Turning one off leaves the other alone.
	SaveData.set_colorblind_mode(SaveData.Colorblind.OFF)
	_check(SaveData.screen_reader_enabled,
		"disabling colour-blind mode leaves screen-reader mode on")
	SaveData.set_screen_reader_enabled(false)
	_check(SaveData.colorblind_mode == SaveData.Colorblind.OFF,
		"disabling screen-reader mode leaves colour-blind mode off")
	_check(Palette.is_default(),
		"disabling both modes returns the palette to the shipped look")


# ---------------------------------------------------------------- real render
## A preset that only exists as a data structure is not a feature. This opens the
## real game with a real renderer and confirms the cue layer draws, and that a
## frame can be captured for the grayscale inspection in the report.
func _check_real_rendering() -> void:
	if DisplayServer.get_name() == "headless":
		print("[SKIP] real-rendering checks need a display server")
		return
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	title = main.title
	SaveData.set_colorblind_mode(SaveData.Colorblind.HIGH_CONTRAST)
	title.call("_open_settings")
	await get_tree().process_frame
	# The accessibility rows are reached through a second-level menu, so that is
	# where they must be found -- and the entry row has to be on the settings card.
	_check(title.a11y_button != null,
		"the settings card has an accessibility entry row")
	title.call("open_a11y_menu")
	await get_tree().process_frame
	_check(title.colorblind_option != null and title.screen_reader_check != null,
		"the accessibility menu exposes both accessibility rows")
	_check(title.colorblind_option.item_count == SaveData.COLORBLIND_LABELS.size(),
		"the accessibility menu offers every colour-blind preset")
	_check(title._a11y_menu_card.get_global_rect().has_point(
			title.colorblind_option.get_global_rect().get_center()),
		"the colour-blind row is inside the accessibility card, not clipped")
	_check(title._a11y_menu_card.get_global_rect().has_point(
			title.screen_reader_check.get_global_rect().get_center()),
		"the screen-reader row is inside the accessibility card, not clipped")
	for mode in SaveData.COLORBLIND_MENU_ORDER:
		var row: int = title.colorblind_option.get_item_index(mode)
		title._on_colorblind_selected(row)
		_check(SaveData.colorblind_mode == mode
				and title.colorblind_option.get_selected_id() == mode,
			"menu selects the saved id for %s" % SaveData.COLORBLIND_LABELS[mode])
	for i in 3:
		await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("res://_verification/color_profiles_settings.png")
	title.call("close_a11y_menu")
	title.call("_close_settings")
	# Drive a real hazard cue through the real overlay and force a draw.
	SaveData.set_screen_reader_enabled(false)
	main.choose_mode(main.RunMode.CHALLENGE)
	main._apply_state(main.State.RUNNING)
	await get_tree().process_frame
	# LOW lane: the guide must be a SOLID line. Nearly every sample along the lane
	# row has to be ink, which is what "solid" means to a player's eye.
	var solid := await _sample_lane(A11y.LOW_LANE_Y)
	var solid_image := get_viewport().get_texture().get_image()
	_check(solid["ratio"] >= 0.9,
		"the low-lane guide renders as a solid line (%.0f%% of samples lit)"
			% (solid["ratio"] * 100.0))
	# HIGH lane: the guide must be DASHED. The same scan must find real gaps, and
	# the gaps must be periodic -- that periodicity is the non-colour signal.
	var dashed := await _sample_lane(A11y.HIGH_LANE_Y)
	_check(dashed["ratio"] >= 0.4 and dashed["ratio"] <= 0.8,
		"the high-lane guide renders as a dashed line (%.0f%% lit)"
			% (dashed["ratio"] * 100.0))
	_check(dashed["runs"] >= 3,
		"the high-lane dashes repeat along the guide (%d runs)" % dashed["runs"])
	# The two must be measurably different, or the line style is not carrying
	# information: a solid line and a dashed line are not interchangeable.
	_check(solid["ratio"] - dashed["ratio"] >= 0.2,
		"solid and dashed guides are distinguishable in the real frame (%.2f gap)"
			% (solid["ratio"] - dashed["ratio"]))
	# Grayscale legibility of the REAL frame: the cue must survive total colour
	# removal, so the check is repeated on a desaturated copy of the same pixels.
	var image := get_viewport().get_texture().get_image()
	image.save_png("res://_verification/colorblind_cue_lane.png")
	var scale := float(image.get_width()) / CANVAS_WIDTH
	_check(_guide_ratio(solid_image, int(solid["row"]), true, scale) >= 0.9,
		"the low-lane guide survives grayscale conversion")
	# The counter cue adds a SECOND parallel guide above the lane line. That extra
	# stroke is the shape channel that separates "jump to attack" from "jump to
	# dodge" without relying on colour.
	#
	# The road surface behind the low lane is already dark, so a dark-ink threshold
	# reads ~100% there with or without a line -- that row cannot be used. What the
	# extra stroke actually adds is the guide's bright halo, so the measurement is
	# the band's mean luminance just above the lane, against a control band well
	# clear of any guide.
	#
	# The counter is a LOW-lane cue, so the lane state is pinned explicitly here
	# rather than inherited from whichever lane was sampled last.
	A11y.cue_kind = "boss_counter"
	A11y.cue_action = "jump"
	A11y.cue_lane = 1
	A11y.cue_stage = "act"
	A11y.cue_lane_locked = true
	A11y.cue_eta = 0.2
	A11y.cue_counter = false
	A11y._overlay.sync()
	for i in 3:
		await RenderingServer.frame_post_draw
	var plain_image := get_viewport().get_texture().get_image()
	var plain_guide := _mean_luma(plain_image,
		A11y.LOW_LANE_Y - 16.0, A11y.LOW_LANE_Y - 2.0, scale)
	var plain_clear := _mean_luma(plain_image,
		A11y.LOW_LANE_Y - 90.0, A11y.LOW_LANE_Y - 60.0, scale)
	A11y.cue_counter = true
	A11y._overlay.sync()
	for i in 3:
		await RenderingServer.frame_post_draw
	var counter_image := get_viewport().get_texture().get_image()
	counter_image.save_png("res://_verification/colorblind_counter_guide.png")
	var counter_guide := _mean_luma(counter_image,
		A11y.LOW_LANE_Y - 16.0, A11y.LOW_LANE_Y - 2.0, scale)
	var counter_clear := _mean_luma(counter_image,
		A11y.LOW_LANE_Y - 90.0, A11y.LOW_LANE_Y - 60.0, scale)
	_check(counter_guide > plain_guide + 0.05,
		"the counter cue draws a second guide above the lane (luma %.3f -> %.3f)"
			% [plain_guide, counter_guide])
	_check(absf(counter_clear - plain_clear) <= 0.05,
		"the counter's extra guide does not repaint the rest of the lane (%.3f vs %.3f)"
			% [plain_clear, counter_clear])
	A11y.cue_counter = false
	# The action glyph is the primary non-colour signal, so it must actually be on
	# screen -- not merely computed. Its box is where `a11y_overlay` draws it.
	A11y.cue_action = "jump"
	A11y.cue_lane = 1
	A11y.cue_stage = "act"
	A11y._overlay.sync()
	for i in 3:
		await RenderingServer.frame_post_draw
	var glyph_image := get_viewport().get_texture().get_image()
	glyph_image.save_png("res://_verification/colorblind_cue_glyph.png")
	_check(_box_ink(glyph_image, Rect2(556.0, 206.0, 42.0, 42.0), scale) > 0.05,
		"the action glyph is drawn into the real frame")
	# Hearts: the badge must render its text and segmented bar, so the value is
	# readable without colour. Only challenge mode shows hearts at all.
	A11y.cue_stage = "none"
	A11y._clear_cue()
	A11y._overlay.hearts = 3
	A11y._overlay.hearts_max = 5
	A11y._overlay.challenge = true
	A11y._overlay.sync()
	for i in 3:
		await RenderingServer.frame_post_draw
	var heart_image := get_viewport().get_texture().get_image()
	heart_image.save_png("res://_verification/colorblind_hearts_badge.png")
	_check(_box_ink(heart_image, Rect2(26.0, 512.0, 200.0, 34.0), scale) > 0.05,
		"the hearts badge renders text and a bar, not only a colour fill")
	A11y._overlay.challenge = false
	# The overlay's TEXT channel carries the words 下蹲 / 跳跃 / 连跳两次. If CJK does
	# not rasterise, the entire text channel silently disappears and the cue falls
	# back to shape alone -- so the glyphs are measured, not assumed.
	#
	# `Font.has_char()` is NOT a valid test here: it reports only the font file's own
	# coverage, and the shipped project has no bundled font at all
	# (`UiKit.FONT_PATH` does not exist), so `has_char("下")` is false even though
	# the engine's system-font fallback renders the character perfectly well. Only a
	# real frame can answer this.
	A11y.cue_kind = "boss_counter"
	A11y.cue_action = "jump"
	A11y.cue_lane = 1
	A11y.cue_stage = "act"
	A11y.cue_lane_locked = true
	A11y.cue_eta = 0.2
	A11y.cue_counter = true
	A11y._overlay.sync()
	for i in 3:
		await RenderingServer.frame_post_draw
	var text_image := get_viewport().get_texture().get_image()
	# The label is drawn above the glyph box at `origin + (0, -8)`.
	var label_ink := _box_ink(text_image, Rect2(556.0, 172.0, 110.0, 26.0), scale)
	_check(label_ink > 0.02,
		"the cue's Chinese label rasterises into the real frame (%.1f%% ink)"
			% (label_ink * 100.0))
	A11y.cue_counter = false
	A11y._clear_cue()
	await _capture_profiles()
	main.free()
	main = null


func _capture_profiles() -> void:
	main.world._spawn(Obstacle.Kind.CACTUS, 470.0, 0, 66.0)
	main.world._spawn(Obstacle.Kind.FLYING_COW, 626.0)
	var obstacles: Array = main.world.obstacles.get_children().filter(
		func(node: Node): return node is Obstacle and node.is_active())
	var art: Array = [main.player.sprite, main.world._cow, main.ground._strip]
	for obstacle in obstacles:
		obstacle.set_physics_process(false)
		art.append(obstacle.sprite)
	main.set_physics_process(false)
	main.set_process(false)
	main.world.set_physics_process(false)
	main.world.set_process(false)
	main.player.set_physics_process(false)
	main.player.set_process(false)
	for mode in SaveData.COLORBLIND_MENU_ORDER:
		SaveData.set_colorblind_mode(mode)
		var bound := art.all(func(node: CanvasItem):
			return (node.material != null) == (mode != SaveData.Colorblind.OFF))
		_check(bound and obstacles.size() >= 2,
			"%s updates sprites and the road already on screen" % SaveData.COLORBLIND_LABELS[mode])
		for i in 3:
			await RenderingServer.frame_post_draw
		var image := get_viewport().get_texture().get_image()
		image.save_png("res://_verification/color_profile_%02d.png" % mode)
		if mode == SaveData.Colorblind.ACHROMATOPSIA:
			var max_chroma := 0.0
			for y in range(8, image.get_height(), 23):
				for x in range(8, image.get_width(), 19):
					var pixel := image.get_pixel(x, y)
					max_chroma = maxf(max_chroma, maxf(absf(pixel.r - pixel.g), absf(pixel.g - pixel.b)))
			_check(max_chroma <= 1.0 / 255.0, "complete color blindness renders in grayscale")
	SaveData.set_colorblind_mode(SaveData.Colorblind.OFF)


## Fraction of pixels in a logical-canvas rectangle that carry dark ink. Used to
## prove a specific cue element reached the frame at its intended position.
func _box_ink(image: Image, logical: Rect2, scale: float) -> float:
	var x0 := int(logical.position.x * scale)
	var y0 := int(logical.position.y * scale)
	var x1 := mini(image.get_width(), int(logical.end.x * scale))
	var y1 := mini(image.get_height(), int(logical.end.y * scale))
	var inked := 0
	var total := 0
	for y in range(y0, y1):
		for x in range(x0, x1):
			total += 1
			var c := image.get_pixel(x, y)
			if c.r + c.g + c.b < 1.2:
				inked += 1
	return float(inked) / maxf(1.0, float(total))


## Sample the bright halo in the real frame. The active palettes darken the
## scenery enough that testing for dark ink alone also detects the background.
##
## The captured image is in WINDOW pixels while the lane constants are in the
## 800x600 logical canvas, so every coordinate is scaled by the real ratio. Without
## this the scan silently reads the wrong row whenever the window is not exactly
## 800x600 and reports "no ink" for a line that is plainly drawn.
func _sample_lane(lane_y: float) -> Dictionary:
	A11y.cue_kind = "road_cactus"
	A11y.cue_action = "crouch" if is_equal_approx(lane_y, A11y.HIGH_LANE_Y) else "jump"
	A11y.cue_lane = 0 if is_equal_approx(lane_y, A11y.HIGH_LANE_Y) else 1
	A11y.cue_stage = "act"
	A11y.cue_lane_locked = true
	A11y.cue_eta = 0.2
	A11y._overlay.sync()
	# The guide is queued for redraw, so the frame has to be allowed to land before
	# it is captured. Sampling immediately would measure the previous frame.
	for i in 3:
		await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	var scale := float(image.get_width()) / CANVAS_WIDTH
	var row := int(round(lane_y * scale))
	# Search a small band around the expected row: the line is 3 px thick plus a
	# halo, and rounding the scale can land one row off.
	var best := {"ratio": 0.0, "runs": 0, "row": row}
	var probe_span := ceili(4.0 * scale)
	for offset in range(-probe_span, probe_span + 1):
		var probe := row + offset
		if probe < 0 or probe >= image.get_height():
			continue
		var ratio := _guide_ratio(image, probe, false, scale)
		if ratio > float(best["ratio"]):
			best = {"ratio": ratio, "runs": _guide_runs(image, probe, scale),
				"row": probe}
	return best


## Mean luminance of a horizontal band. The guides are a bright halo with a dark
## core, and over the already-dark road the halo's contribution is a rise in average
## brightness rather than a saturated white pixel -- so the mean is the measurement
## that actually separates "a guide is drawn here" from "it is not".
func _mean_luma(image: Image, top: float, bottom: float, scale: float) -> float:
	var y0 := maxi(0, int(round(top * scale)))
	var y1 := mini(image.get_height() - 1, int(round(bottom * scale)))
	var x0 := maxi(0, int(round(180.0 * scale)))
	var x1 := mini(image.get_width() - 1, int(round(660.0 * scale)))
	var total := 0.0
	var sampled := 0
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1, maxi(1, int(scale))):
			var c := image.get_pixel(x, y)
			total += c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
			sampled += 1
	return total / maxf(1.0, float(sampled))


## Fraction of samples along a lane row that carry the guide's dark ink. With
## `gray` set, the pixel is desaturated first, which is how grayscale legibility is
## checked on a real captured frame instead of on the source colours.
func _guide_ratio(image: Image, row: int, gray: bool, scale := 1.0) -> float:
	var inked := 0
	var sampled := 0
	# Stay inside the guide's own span and away from the end marker.
	for x in range(int(180.0 * scale), int(660.0 * scale), maxi(1, int(scale))):
		if x >= image.get_width():
			break
		var c := image.get_pixel(x, row)
		if gray:
			var lum := c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
			c = Color(lum, lum, lum)
		sampled += 1
		if c.r + c.g + c.b > 2.2:
			inked += 1
	return float(inked) / maxf(1.0, float(sampled))


## Count contiguous halo segments along the sampled row.
func _guide_runs(image: Image, row: int, scale := 1.0) -> int:
	var runs := 0
	var was_inked := false
	for x in range(int(180.0 * scale), int(660.0 * scale), maxi(1, int(scale))):
		if x >= image.get_width():
			break
		var c := image.get_pixel(x, row)
		var inked := c.r + c.g + c.b > 2.2
		if inked and not was_inked:
			runs += 1
		was_inked = inked
	return runs
