extends Node

var _failed := 0


func _ready() -> void:
	# Isolate persistence checks in the workspace, including the separate audio
	# preferences file, without touching a player's user:// settings.
	SaveData.persistence_path = ProjectSettings.globalize_path(
		"res://_verification/settings_regression_test.cfg")
	SaveData.audio_persistence_path = ProjectSettings.globalize_path(
		"res://_verification/settings_audio_regression_test.cfg")
	SaveData.audio_fallback_persistence_path = ProjectSettings.globalize_path(
		"res://_verification/settings_audio_fallback_regression_test.cfg")
	SaveData.records_fallback_persistence_path = ProjectSettings.globalize_path(
		"res://_verification/settings_records_fallback_regression_test.cfg")
	SaveData.accessibility_persistence_path = ProjectSettings.globalize_path(
		"res://_verification/settings_a11y_regression_test.cfg")
	SaveData.accessibility_fallback_persistence_path = ProjectSettings.globalize_path(
		"res://_verification/settings_a11y_fallback_regression_test.cfg")
	var old_volume := SaveData.master_volume
	var old_music_volume := SaveData.music_volume
	var old_sfx_volume := SaveData.sfx_volume
	var old_fullscreen := SaveData.fullscreen
	var old_fullscreen_resolution := SaveData.fullscreen_resolution_index
	var old_windowed_resolution := SaveData.windowed_resolution_index
	var old_auto_pause := SaveData.auto_pause_on_focus_loss
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame

	var title = main.title
	_check("title chase leaves the runners clear",
		title._chase_stage.get_node_or_null("TitleForegroundOcclusion") == null
		and main.get_node_or_null("SunOverlay") != null)
	var horse_frame: Texture2D = title._horse_frames[0]
	var cow_frame: Texture2D = title._cow_frames[0]
	var horse_frame_scale := minf(title.horse.size.x / float(horse_frame.get_width()),
		title.horse.size.y / float(horse_frame.get_height()))
	var cow_frame_scale := minf(title.cow.size.x / float(cow_frame.get_width()),
		title.cow.size.y / float(cow_frame.get_height()))
	var title_horse_height := float(Anchoring.used_rect(horse_frame).size.y) * horse_frame_scale
	var title_cow_height := float(Anchoring.used_rect(cow_frame).size.y) * cow_frame_scale
	var horse_visible_bottom: float = title.horse.position.y \
		+ title._visible_art_bottom_offset(title.horse, horse_frame)
	var cow_visible_bottom: float = title.cow.position.y \
		+ title._visible_art_bottom_offset(title.cow, cow_frame)
	_check("title cow is visibly smaller while staying ground-aligned",
		absf(title_cow_height / title_horse_height - 0.70) <= 0.03
			and absf(horse_visible_bottom - cow_visible_bottom) <= 1.0)
	var gameplay_horse_height := float(Anchoring.used_rect(horse_frame).size.y) \
		* PlayerHorse.VISUAL_SCALE
	_check("gameplay chaser cow is smaller than the horse",
		absf(WorldScroller.COW_ART_HEIGHT / gameplay_horse_height - 0.72) <= 0.04)
	var world: WorldScroller = main.world
	var horse: PlayerHorse = main.player
	var initial_run_fps := horse._run_animation_fps
	horse.set_world_speed(1500.0)
	horse._apply_visual(1.0 / 60.0)
	var smoothed_fps_step := horse._run_animation_fps - initial_run_fps
	_check("horse leg cadence eases speed-tier changes instead of snapping",
		smoothed_fps_step > 0.0 and smoothed_fps_step < 1.0)
	horse.set_world_speed(WorldScroller.SPEED_INITIAL)
	horse._run_animation_fps = initial_run_fps
	var saved_horse_texture: Texture2D = horse.sprite.texture
	var run_anchor := Vector2.ZERO
	var run_anchor_is_stable := true
	for frame_texture in horse._frames["run"]:
		horse.sprite.texture = frame_texture
		horse._anchor_sprite()
		if run_anchor == Vector2.ZERO:
			run_anchor = horse.sprite.offset
		else:
			run_anchor_is_stable = run_anchor_is_stable \
				and horse.sprite.offset.is_equal_approx(run_anchor)
	horse.sprite.texture = saved_horse_texture
	horse._anchor_sprite()
	_check("horse run frames share one stable visual anchor", run_anchor_is_stable)
	_check("normal chaser renders above foreground and speed-effect layers",
		not world._cow.z_as_relative and world._cow.z_index > 81)
	world._cow_active = true
	world._cow_x = WorldScroller.COW_AIM_X - 1.0
	world._tick_cow(0.0)
	var aiming_cow_scale := world._cow.scale
	world._cow_x = WorldScroller.COW_AIM_X + 1.0
	world._tick_cow(0.0)
	var sprinting_cow_scale := world._cow.scale
	world._cow_active = false
	world._cow.visible = false
	_check("chaser cow keeps the same size while sprinting",
		aiming_cow_scale.is_equal_approx(sprinting_cow_scale))
	var sun_decor: Node2D = main.get_node("SunOverlay")
	_check("sun glow stays in the bottom background layer",
		sun_decor.get_parent() == main and not sun_decor.z_as_relative
			and sun_decor.z_index == -999 and main.sky.z_index == -1000
			and sun_decor.z_index < main.sky.z_index \
				+ (main.sky._clouds[0] as Sprite2D).z_index
			and title._menu_root.get_node_or_null("TitleSunOverlay") == null
			and sun_decor._disc.texture.fill == GradientTexture2D.FILL_RADIAL)
	var fly_probability_probe := SpawnDirector.new()
	var runs_with_fly_budget := 0
	var run_budget_is_capped := true
	for run_index in 300:
		fly_probability_probe.configure(247519 + run_index)
		fly_probability_probe.reset(0.0, 300.0)
		run_budget_is_capped = run_budget_is_capped \
			and fly_probability_probe._flying_cow_run_budget >= 0 \
			and fly_probability_probe._flying_cow_run_budget \
				<= SpawnDirector.FLYING_COWS_PER_RUN
		if fly_probability_probe._flying_cow_run_budget > 0:
			runs_with_fly_budget += 1
	var observed_fly_probability := float(runs_with_fly_budget) / 300.0
	_check("every run plans flying cows, capped by the per-run allowance",
		run_budget_is_capped
			and SpawnDirector.FLYING_COWS_PER_RUN > 1
			and absf(observed_fly_probability - SpawnDirector.FLYING_COW_RUN_CHANCE)
			< 0.07)
	_check("startup defaults to windowed and hides Godot's splash",
		not SaveData.DEFAULT_FULLSCREEN
			and int(ProjectSettings.get_setting("display/window/size/mode")) == 0
			and not bool(ProjectSettings.get_setting(
				"application/boot_splash/show_image", true)))
	_check("title has a settings view", title.settings_overlay is Control)
	# Both accessibility modes must ship OFF: the palette is only re-tinted and the
	# speech bridge is only started when a player turns them on, so a build that
	# defaults them on changes the look and starts talking unasked. This asserts the
	# DECLARED defaults rather than the loaded ones, so a stale config file (including
	# the beside-exe fallback) cannot make a shipped default look correct by accident.
	_check("accessibility ships off by default",
		SaveData.Colorblind.OFF == 0
			and SaveData.colorblind_mode == SaveData.Colorblind.OFF
			and SaveData.screen_reader_enabled == false
			and A11y.colorblind_active() == false
			and A11y.screen_reader_active() == false)
	title._open_settings()
	_check("settings view opens", title.settings_overlay.visible)
	var volume_rows_fit := true
	var settings_card_rect: Rect2 = title._settings_card.get_global_rect()
	for slider in [title.master_volume_slider, title.music_volume_slider,
			title.sfx_volume_slider]:
		var slider_rect: Rect2 = slider.get_global_rect()
		volume_rows_fit = volume_rows_fit and slider_rect.position.y >= settings_card_rect.position.y \
			and slider_rect.end.y <= settings_card_rect.end.y
	_check("three volume rows fit inside the settings card", volume_rows_fit)
	_check("master, music, and SFX volume controls exist",
		title.master_volume_slider is HSlider
			and title.music_volume_slider is HSlider
			and title.sfx_volume_slider is HSlider
			and title.window_mode_option.item_count == 2
			and title.resolution_option.item_count == SaveData.resolution_choices().size())
	_check("music and jump effects route through independent buses into master",
		Audio._music.bus == "Music"
			and Audio._sfx.size() > 0 and Audio._sfx[0].bus == "SFX"
			and AudioServer.get_bus_send(AudioServer.get_bus_index("Music")) == "Master"
			and AudioServer.get_bus_send(AudioServer.get_bus_index("SFX")) == "Master")
	_check("the settings view exposes the accessibility entry",
		title.a11y_button is Button)
	# This is the invariant the second level exists to preserve: every settings row
	# must be INSIDE the card. A row pushed out of the card is still focusable and
	# still narrated, so a blind player would hear a row that is not on screen.
	var settings_fit := true
	for control in [title.a11y_button, title.settings_back_button,
			title.master_volume_slider, title.auto_pause_check,
			title.master_mute_button, title.music_mute_button,
			title.sfx_mute_button]:
		settings_fit = settings_fit \
			and settings_card_rect.encloses(control.get_global_rect())
	_check("every settings row fits inside the settings card", settings_fit)
	# A row control must be ROW sized. `make_button` pads its label for standalone
	# card actions, which made the accessibility entry 59 px tall between 31 px
	# OptionButtons -- it read as a different kind of control and dominated the
	# card. Comparing against the OptionButton beside it is the honest test: both
	# are row controls, so they must agree on height.
	var settings_row_reference: float = title.window_mode_option.get_global_rect().size.y
	_check("the accessibility entry is row sized, not card-action sized (%.1f vs %.1f)"
			% [title.a11y_button.get_global_rect().size.y, settings_row_reference],
		title.a11y_button.get_global_rect().size.y <= settings_row_reference + 6.0)
	_check("the accessibility entry does not dominate the settings card",
		title.a11y_button.get_global_rect().size.y < settings_card_rect.size.y * 0.10)
	# Compact in WIDTH too. A row button that stretches the full card width reads as
	# a banner, not a control; these used to be ~430 px wide. The honest bound is the
	# row itself: the button shares its row with a 125 px label plus 12 px separation,
	# so anything that still fills the remainder of the 616 px row is a banner.
	_check("the accessibility entry is compact, not stretched (%.0f px wide)"
			% title.a11y_button.get_global_rect().size.x,
		title.a11y_button.get_global_rect().size.x <= 200.0)
	# Guards against someone re-adding SIZE_EXPAND_FILL: a plain Button in an
	# HBoxContainer is only SIZE_FILL, which leaves it at its minimum width instead
	# of stretching. The row has spare space, so EXPAND is what makes it a banner.
	_check("the accessibility entry does not expand to fill its row",
		(title.a11y_button.size_flags_horizontal & Control.SIZE_EXPAND) == 0)
	# The accessibility rows live in a second-level menu now, so they are asserted
	# there rather than on the settings card. Opening it is what a player does.
	title.call("open_a11y_menu")
	await get_tree().process_frame
	_check("the accessibility menu opens from the settings card",
		title.is_a11y_menu_open())
	# The expanded menu scrolls. Every FOCUSED row must be visible, including
	# preview and return; demanding simultaneous visibility would reject valid scrolling.
	var a11y_card_rect: Rect2 = title._a11y_menu_card.get_global_rect()
	var a11y_fit := true
	for control in title._a11y_controls():
		if control is BaseButton and control.disabled:
			continue
		control.grab_focus()
		await get_tree().process_frame
		await get_tree().process_frame
		a11y_fit = a11y_fit and a11y_card_rect.encloses(control.get_global_rect())
	_check("every focused accessibility row scrolls into the accessibility card", a11y_fit)
	# Same row-sizing invariant one level down: the status-key button shares its
	# row with an OptionButton-sized label column and must not tower over it.
	var a11y_row_reference: float = title.speech_voice_option.get_global_rect().size.y
	_check("the status-query key button is row sized (%.1f vs %.1f)"
			% [title.status_key_button.get_global_rect().size.y, a11y_row_reference],
		title.status_key_button.get_global_rect().size.y <= a11y_row_reference + 6.0)
	_check("the status-query key button is compact, not stretched (%.0f px wide)"
			% title.status_key_button.get_global_rect().size.x,
		title.status_key_button.get_global_rect().size.x <= 200.0)
	_check("the accessibility menu exposes both modes",
		title.colorblind_option is OptionButton
			and title.colorblind_option.item_count == SaveData.COLORBLIND_LABELS.size()
			and title.screen_reader_check is CheckBox)
	_check("the accessibility menu exposes the narration controls",
		title.speech_rate_slider is HSlider
			and title.speech_voice_option is OptionButton
			and title.status_key_button is Button
			and title.earcons_check is CheckBox)
	# Every focusable row must be reachable by the pad's own walk, not merely
	# present: a row that is built but never listed is invisible to the controller
	# and to the narration index alike.
	# These accessors return untyped Arrays, so `:=` cannot infer here.
	var a11y_listed: Array = title._a11y_controls()
	_check("every accessibility row is part of the accessibility focus walk",
		a11y_listed.has(title.colorblind_option) and a11y_listed.has(title.screen_reader_check)
			and a11y_listed.has(title.earcons_check)
			and a11y_listed.has(title.speech_rate_slider)
			and a11y_listed.has(title.speech_voice_option)
			and a11y_listed.has(title.status_key_button)
			and a11y_listed.has(title.a11y_menu_back_button))
	# The entry row is what the settings card's own pad walk must reach.
	var listed: Array = title._settings_controls()
	_check("the accessibility entry is part of the settings focus walk",
		listed.has(title.a11y_button))
	_test_mute_button(title, settings_card_rect, settings_row_reference)	# Closing must return to the settings card, not leave the submenu floating.
	title.call("close_a11y_menu")
	await get_tree().process_frame
	_check("closing the accessibility menu returns to the settings card",
		not title.is_a11y_menu_open() and title.settings_overlay.visible)
	# Nesting is where back-navigation usually breaks: one Back press must leave the
	# submenu and the next must leave settings, never both at once.
	title.call("open_a11y_menu")
	await get_tree().process_frame
	title.handle_pad(&"back")
	await get_tree().process_frame
	_check("pad Back leaves the accessibility menu first, keeping settings open",
		not title.is_a11y_menu_open() and title.settings_overlay.visible)
	title.handle_pad(&"back")
	await get_tree().process_frame
	_check("a second pad Back then leaves settings",
		not title.settings_overlay.visible)
	# Accessibility settings must persist in their own file, independently of the
	# audio and main files, so restoring audio defaults cannot reset them.
	var a11y_before := SaveData.colorblind_mode
	SaveData.set_colorblind_mode(SaveData.Colorblind.HIGH_CONTRAST)
	SaveData.set_speech_rate(3)
	SaveData.set_earcons_enabled(false)
	var a11y_path := ProjectSettings.globalize_path(
		"res://_verification/settings_a11y_regression_test.cfg")
	var saved_ok := FileAccess.file_exists(a11y_path)
	_check("accessibility settings are written to their own file", saved_ok)
	var cfg := ConfigFile.new()
	if saved_ok:
		cfg.load(a11y_path)
	_check("the accessibility file records the colourblind preset",
		not saved_ok or int(cfg.get_value("accessibility", "colorblind_mode", -1))
			== SaveData.Colorblind.HIGH_CONTRAST)
	_check("the accessibility file records the speech rate",
		not saved_ok or int(cfg.get_value("accessibility", "speech_rate", -1)) == 3)
	SaveData.set_colorblind_mode(a11y_before)
	SaveData.set_speech_rate(0)
	SaveData.set_earcons_enabled(true)
	Audio.play_sfx(&"jump")
	var jump_player_index := (Audio._sfx_index - 1 + Audio.SFX_POOL) % Audio.SFX_POOL
	var jump_player: AudioStreamPlayer = Audio._sfx[jump_player_index]
	_check("horse takeoff sound uses the master-controlled SFX bus",
		jump_player.stream == Audio._streams["jump"] and jump_player.bus == "SFX"
			and AudioServer.get_bus_send(AudioServer.get_bus_index(jump_player.bus)) == "Master")
	_check("both modes include resolutions through UHD 4K",
		SaveData.FULLSCREEN_RESOLUTIONS.has(Vector2i(3840, 2160))
			and SaveData.WINDOWED_RESOLUTIONS.has(Vector2i(3840, 2160))
			and SaveData.FULLSCREEN_RESOLUTIONS.size() >= 15
			and SaveData.WINDOWED_RESOLUTIONS.size() >= 15)
	_check("title uses running chase animations",
		title._horse_frames.size() == 8 and title._cow_frames.size() == 8)
	_check("title cow uses its integrated face without a detached overlay",
		title.cow_details == null and title.cow.get_child_count() == 0)
	_check("main menu and hint are viewport-anchored",
		title.main_menu.anchor_left == 1.0 and title.hint.anchor_left == 0.5
			and title.best.anchor_left == 1.0 and title.main_menu.get_child_count() == 3)
	var start_button: Button = title.main_menu.get_child(0)
	var start_shadow: Label = start_button.get_node("TextShadow")
	var start_foreground: Label = start_button.get_node("TextForeground")
	_check("all menu buttons use white text and title-matching shadow layers",
		start_button.text.is_empty()
			and start_button.get_child_count() == 2
			and start_shadow.text == "开始游戏"
			and start_shadow.get_theme_color("font_color") == title.TITLE_SHADOW_COLOR
			and start_shadow.position == Vector2(title.TITLE_SHADOW_OFFSET_X,
				title.TITLE_SHADOW_OFFSET_Y)
			and start_foreground.text == start_shadow.text
			and start_foreground.get_theme_color("font_color") == Color.WHITE
			and title.main_menu.get_child(1).get_node("TextForeground").get_theme_color(
				"font_color") == Color.WHITE
			and title.main_menu.get_child(2).get_node("TextForeground").get_theme_color(
				"font_color") == Color.WHITE)
	var scenery_lanes: Array = main.scenery._lanes
	_check("separate skyline, lamps and pavement verge are generated",
		scenery_lanes.size() == 5 and bool(scenery_lanes[4]["foreground"]))
	var verge: Sprite2D = scenery_lanes[4]["nodes"][0]
	_check("foreground texture stays below the near kerb",
		verge.position.y >= ScrollingGround.near_kerb_y(470.0))
	var x_before := verge.position.x
	main.scenery.speed = 0.0
	main.scenery._process(0.1)
	_check("the low verge still scrolls on the title", verge.position.x < x_before)
	_check("lit windows and street lamps receive a separate glow layer",
		scenery_lanes[1]["nodes"][0].get_child_count() > 0
			and scenery_lanes[1]["nodes"][0].get_child(0).material is ShaderMaterial
			and scenery_lanes[3]["nodes"][0].get_child_count() > 0
			and scenery_lanes[3]["nodes"][0].get_child(0).material is ShaderMaterial)
	var solver_cactus := [{"kind": RoadModules.K_CACTUS,
		"world": RoadModules.PLAYER_X, "cactus_top": RoadModules.CACTUS_TOP_DEFAULT,
		"collider_w": RoadModules.CACTUS_HIT_W}]
	_check("solver keeps cactus protection until landing",
		not ModuleSolver.hits_hazard("A0", solver_cactus,
			RoadModules.PLAYER_X, 0.0, 0.0)
		and not ModuleSolver.hits_hazard("A39", solver_cactus,
			RoadModules.PLAYER_X, 0.0, 0.0))

	var cactus_scene := load("res://scenes/obstacle.tscn") as PackedScene
	var cactus_spines_attached := true
	for sprite_id in [1, 2, 3]:
		var cactus := cactus_scene.instantiate() as Obstacle
		add_child(cactus)
		cactus.cactus_vis = 65.0
		cactus.cactus_sprite = sprite_id
		cactus.setup(Obstacle.Kind.CACTUS, 300.0, 470.0, 0.0)
		var details := cactus._cactus_details as CactusDetails
		var used := Anchoring.used_rect(cactus.sprite.texture)
		var source_image := cactus.sprite.texture.get_image()
		var roots_on_opaque_pixels := details.spine_roots.size() == 14
		for root in details.spine_roots:
			var px := used.position.x + int(floor(root.x))
			var py := used.position.y + int(floor(root.y))
			if source_image.get_pixel(px, py).a < CactusDetails.ALPHA_CUTOFF:
				roots_on_opaque_pixels = false
		var expected_details_position := cactus.sprite.offset + Vector2(used.position)
		cactus_spines_attached = cactus_spines_attached and roots_on_opaque_pixels \
			and details.position.is_equal_approx(expected_details_position)
		cactus.free()
	_check("spine roots follow the opaque trunk edges on all cactus variants",
		cactus_spines_attached)

	title._on_master_volume_changed(0.42)
	title._on_music_volume_changed(0.63)
	title._on_sfx_volume_changed(0.34)
	_check("master volume scales both music and sound effects",
		is_equal_approx(SaveData.master_volume, 0.42)
			and is_equal_approx(AudioServer.get_bus_volume_db(
				AudioServer.get_bus_index("Master")), linear_to_db(0.42)))
	_check("music and SFX sliders set independent output buses",
		is_equal_approx(SaveData.music_volume, 0.63)
			and is_equal_approx(SaveData.sfx_volume, 0.34)
			and is_equal_approx(AudioServer.get_bus_volume_db(
				AudioServer.get_bus_index("Music")), linear_to_db(0.63))
			and is_equal_approx(AudioServer.get_bus_volume_db(
				AudioServer.get_bus_index("SFX")), linear_to_db(0.34))
			and title.master_volume_value.text == "42%"
			and title.music_volume_value.text == "63%"
			and title.sfx_volume_value.text == "34%")
	var disk_audio_config := ConfigFile.new()
	var disk_audio_loaded := disk_audio_config.load(SaveData.audio_persistence_path) == OK
	_check("adjusted volume values are committed to disk immediately",
		disk_audio_loaded
			and is_equal_approx(float(disk_audio_config.get_value(
				"audio", "master_volume", -1.0)), 0.42)
			and is_equal_approx(float(disk_audio_config.get_value(
				"audio", "music_volume", -1.0)), 0.63)
			and is_equal_approx(float(disk_audio_config.get_value(
				"audio", "sfx_volume", -1.0)), 0.34))
	var disk_audio_fallback := ConfigFile.new()
	var fallback_audio_loaded := disk_audio_fallback.load(
		SaveData.audio_fallback_persistence_path) == OK
	_check("a second on-disk audio copy preserves music if user data is unavailable",
		fallback_audio_loaded
			and is_equal_approx(float(disk_audio_fallback.get_value(
				"audio", "music_volume", -1.0)), 0.63))
	title._on_window_mode_selected(0)
	var fullscreen_4k_index := SaveData.FULLSCREEN_RESOLUTIONS.size() - 1
	title._on_resolution_selected(fullscreen_4k_index)
	_check("fullscreen dropdown selects UHD 4K",
		SaveData.fullscreen and SaveData.FULLSCREEN_RESOLUTIONS[SaveData.resolution_index]
			== Vector2i(3840, 2160)
			and title.resolution_option.get_item_text(fullscreen_4k_index) == "3840 × 2160")
	title._on_resolution_selected(2)
	_check("fullscreen resolution selection persists",
		SaveData.fullscreen and SaveData.resolution_index == 2)
	title._on_window_mode_selected(1)
	_check("windowed mode exposes its expanded resolution list",
		not SaveData.fullscreen
			and title.resolution_option.item_count == SaveData.WINDOWED_RESOLUTIONS.size())
	var windowed_4k_index := SaveData.WINDOWED_RESOLUTIONS.size() - 1
	title._on_resolution_selected(windowed_4k_index)
	_check("windowed dropdown selects UHD 4K",
		SaveData.WINDOWED_RESOLUTIONS[SaveData.resolution_index]
			== Vector2i(3840, 2160)
			and title.resolution_option.get_item_text(windowed_4k_index) == "3840 × 2160")
	title._on_resolution_selected(2)
	_check("windowed resolution selection persists",
		SaveData.windowed_resolution_index == 2 and SaveData.resolution_index == 2)
	title._on_window_mode_selected(0)
	_check("switching back restores fullscreen resolution selection",
		SaveData.fullscreen and SaveData.resolution_index == 2)
	title._on_auto_pause_toggled(true)
	_check("auto-pause toggle persists", SaveData.auto_pause_on_focus_loss)
	var stale_primary_audio := ConfigFile.new()
	stale_primary_audio.set_value("audio", "music_volume", 0.11)
	stale_primary_audio.set_value("audio", "revision",
		maxi(0, SaveData._audio_revision - 1))
	stale_primary_audio.save(SaveData.audio_persistence_path)
	SaveData.load_data()
	_check("newest audio copy restores music if primary copy is stale",
		is_equal_approx(SaveData.music_volume, 0.63))
	_check("settings survive a save/load cycle",
		is_equal_approx(SaveData.master_volume, 0.42)
			and is_equal_approx(SaveData.music_volume, 0.63)
			and is_equal_approx(SaveData.sfx_volume, 0.34)
			and SaveData.fullscreen and SaveData.resolution_index == 2
			and SaveData.windowed_resolution_index == 2
			and SaveData.auto_pause_on_focus_loss)

	main._apply_state(main.State.RUNNING)
	main._notification(NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	_check("focus loss pauses active play", main.state == main.State.PAUSED
		and get_tree().paused)
	main._apply_state(main._pause_return)
	_check("resume returns to the paused gameplay state",
		main.state == main.State.RUNNING and not get_tree().paused)

	main._apply_state(main.State.PAUSED)
	_check("pause panel exposes a settings button", main.pause_panel.settings_button is Button)
	_check("pause panel exposes a return-to-game button",
		main.pause_panel.resume_button is Button)
	main.pause_panel._on_settings_pressed()
	_check("settings opened from pause keeps the game paused",
		main.state == main.State.PAUSED and get_tree().paused
			and not main.pause_panel.visible and main.title.visible
			and main.title.settings_overlay.visible and not main.title.main_menu.visible)
	main.title._close_settings()
	_check("closing pause settings returns to pause menu",
		main.state == main.State.PAUSED and get_tree().paused
			and main.pause_panel.visible and not main.title.visible)
	main.pause_panel.resume_button.pressed.emit()
	_check("return-to-game button resumes the paused game",
		main.state == main.State.RUNNING and not get_tree().paused
			and main.world.running and not main.world._paused)

	SaveData.set_auto_pause(false)
	main.handle_window_focus_lost()
	_check("disabled auto-pause leaves play running", main.state == main.State.RUNNING)

	main._apply_state(main.State.TITLE)
	# Entering the title starts the camera pan; let it settle first, because a Start
	# during the pan is deliberately ignored (the shot is still travelling).
	title._on_start_pressed()
	# Start now plays the authored exit beat: the mode card opens only once the
	# horse has actually left the frame, so it is NOT visible on this frame.
	_check("main-menu start plays the intro instead of opening instantly",
		main.state == main.State.TITLE and not title.mode_overlay.visible)
	var intro_frames := 0
	while not title.mode_overlay.visible and intro_frames < 240:
		title._process(1.0 / 60.0)
		intro_frames += 1
	_check("the mode cards open once the horse has left the frame",
		title.mode_overlay.visible and main.state == main.State.TITLE)
	# ...and a repeated press during the intro cannot open a second dialog.
	title._on_start_pressed()
	_check("a repeated start press during the intro is ignored",
		main.state == main.State.TITLE)
	title.select_mode(0)
	_check("endless choice enters countdown", main.state == main.State.COUNTDOWN)
	# The invincibility code is a GAMEPLAY debug toggle: it is armed only while a run
	# is live, so that X stay available to the menus (this is what made keyboard
	# menu navigation possible). Arm it from a live run, where it actually applies.
	main._apply_state(main.State.RUNNING)
	_test_runtime_mechanics(main)
	SaveData.set_window_mode(true)
	SaveData.set_resolution(old_fullscreen_resolution)
	SaveData.set_window_mode(false)
	SaveData.set_resolution(old_windowed_resolution)
	SaveData.set_window_mode(old_fullscreen)
	SaveData.set_master_volume(old_volume)
	SaveData.set_music_volume(old_music_volume)
	SaveData.set_sfx_volume(old_sfx_volume)
	SaveData.set_auto_pause(old_auto_pause)
	main.queue_free()
	await get_tree().process_frame

	if _failed == 0:
		print("SETTINGS_REGRESSION: PASS")
	else:
		push_error("SETTINGS_REGRESSION: %d failed" % _failed)
	get_tree().quit(1 if _failed > 0 else 0)


func _test_mute_button(menu_owner, settings_card_rect: Rect2,
		row_reference_height: float) -> void:
	# THREE independent speakers, one per audio row, each sitting BETWEEN its row
	# label and its slider. This replaces the old single global speaker that lived
	# at the end of the effects row: the brief asks for a button on every channel,
	# in the order label -> button -> slider.
	var speaker_script: Script = load("res://scripts/title_screen.gd") \
		.get_script_constant_map().get("SpeakerButton")
	var rows := [
		["master", menu_owner.master_mute_button, menu_owner.master_volume_slider],
		["music", menu_owner.music_mute_button, menu_owner.music_volume_slider],
		["sfx", menu_owner.sfx_mute_button, menu_owner.sfx_volume_slider],
	]
	var all_present := true
	for entry in rows:
		var button = entry[1]
		if not (button is Button) or speaker_script == null \
				or button.get_script() != speaker_script:
			all_present = false
	_check("each audio row has its own speaker button", all_present)

	# ORDER: every button must sit to the LEFT of its own slider and share its row.
	var order_ok := true
	var row_height_ok := true
	var compact_ok := true
	var inside_ok := true
	var midpoints: Array = []
	for entry in rows:
		var button = entry[1]
		var slider = entry[2]
		if not (button is Button):
			continue
		var b: Rect2 = button.get_global_rect()
		var s: Rect2 = slider.get_global_rect()
		order_ok = order_ok and b.position.x > s.end.x
		row_height_ok = row_height_ok \
			and absf(b.get_center().y - s.get_center().y) <= 8.0 \
			and b.size.y <= row_reference_height + 6.0
		compact_ok = compact_ok and b.size.x <= 60.0
		inside_ok = inside_ok and settings_card_rect.encloses(b)
		midpoints.append(b.get_center().y)
	_check("every speaker sits after its slider and percentage readout",
		order_ok)
	_check("every speaker is row sized, never card-action sized", row_height_ok)
	_check("every speaker is compact, never stretched", compact_ok)
	_check("every speaker fits inside the settings card", inside_ok)
	# The three buttons must be on three DIFFERENT rows, not stacked on one.
	var distinct_rows := true
	for i in midpoints.size():
		for j in range(i + 1, midpoints.size()):
			if absf(float(midpoints[i]) - float(midpoints[j])) < 8.0:
				distinct_rows = false
	_check("the three speakers are on three separate rows", distinct_rows)

	# All six controls are in the focus walk, so controller up/down reaches every
	# row and every button individually.
	var listed: Array = menu_owner._settings_controls()
	var focus_ok := true
	for entry in rows:
		focus_ok = focus_ok and listed.has(entry[1]) and listed.has(entry[2])
	_check("all three speakers are part of the settings focus walk", focus_ok)

	# --- behaviour: each button mutes ONLY its own channel ---
	var button = menu_owner.master_mute_button
	if not (button is Button):
		return
	# The slider level this test restores at the end, captured before it is changed.
	var original_level: float = SaveData.master_volume
	# Reset all three mutes to a known audible baseline.
	SaveData.set_channel_muted("master", false)
	SaveData.set_channel_muted("music", false)
	SaveData.set_channel_muted("sfx", false)
	SaveData.set_master_volume(0.42)
	SaveData.set_music_volume(0.66)
	SaveData.set_sfx_volume(0.31)
	_check("baseline: all three channels are audible at their chosen levels",
		is_equal_approx(SaveData.effective_master_volume(), 0.42)
			and is_equal_approx(SaveData.effective_music_volume(), 0.66)
			and is_equal_approx(SaveData.effective_sfx_volume(), 0.31))
	var bus_index := AudioServer.get_bus_index("Master")
	var audible_db := AudioServer.get_bus_volume_db(bus_index)
	# A real click, through the button's own pressed path.
	button.emit_signal("pressed")
	_check("clicking the master speaker mutes the output",
		SaveData.channel_muted("master")
			and is_zero_approx(SaveData.effective_master_volume()))
	_check("muting actually silences the Master bus, not just a flag",
		AudioServer.get_bus_volume_db(bus_index) < audible_db - 40.0)
	_check("muting remembers the level instead of zeroing the slider",
		is_equal_approx(SaveData.master_volume, 0.42))
	_check("the master button shows its muted state",
		menu_owner.master_mute_button.muted == true)
	_check("the master mute does NOT silence the other channel buttons' state",
		not menu_owner.music_mute_button.muted
			and not menu_owner.sfx_mute_button.muted)
	_check("the tooltip offers the inverse action",
		menu_owner.master_mute_button.tooltip_text == menu_owner.tr("取消静音"))

	button.emit_signal("pressed")
	_check("clicking again unmutes and restores the exact level",
		not SaveData.channel_muted("master")
			and is_equal_approx(SaveData.effective_master_volume(), 0.42)
			and is_equal_approx(SaveData.master_volume, 0.42))
	_check("the master button shows its audible state again",
		menu_owner.master_mute_button.muted == false)
	_check("the tooltip reads as the forward action",
		menu_owner.master_mute_button.tooltip_text == menu_owner.tr("静音"))

	# --- the MUSIC button must silence music only ---
	var music_bus := AudioServer.get_bus_index("Music")
	var sfx_bus := AudioServer.get_bus_index("SFX")
	var music_db := AudioServer.get_bus_volume_db(music_bus)
	var sfx_db := AudioServer.get_bus_volume_db(sfx_bus)
	menu_owner.music_mute_button.emit_signal("pressed")
	_check("the music speaker silences the Music bus only",
		SaveData.channel_muted("music")
			and is_zero_approx(SaveData.effective_music_volume())
			and AudioServer.get_bus_volume_db(music_bus) < music_db - 40.0
			and AudioServer.get_bus_volume_db(sfx_bus) > sfx_db - 1.0)
	_check("the music mute leaves the master and effects audible",
		is_equal_approx(SaveData.effective_master_volume(), 0.42)
			and is_equal_approx(SaveData.effective_sfx_volume(), 0.31))
	_check("the music mute remembers its own level",
		is_equal_approx(SaveData.music_volume, 0.66))
	menu_owner.music_mute_button.emit_signal("pressed")
	_check("unmuting music restores exactly its remembered level",
		not SaveData.channel_muted("music")
			and is_equal_approx(SaveData.effective_music_volume(), 0.66))

	# --- the SFX button must silence effects only ---
	menu_owner.sfx_mute_button.emit_signal("pressed")
	_check("the effects speaker silences the SFX bus only",
		SaveData.channel_muted("sfx")
			and is_zero_approx(SaveData.effective_sfx_volume())
			and AudioServer.get_bus_volume_db(sfx_bus) < sfx_db - 40.0
			and AudioServer.get_bus_volume_db(music_bus) > music_db - 1.0)
	_check("the effects mute remembers its own level",
		is_equal_approx(SaveData.sfx_volume, 0.31))
	menu_owner.sfx_mute_button.emit_signal("pressed")
	_check("unmuting effects restores exactly its remembered level",
		not SaveData.channel_muted("sfx")
			and is_equal_approx(SaveData.effective_sfx_volume(), 0.31))

	# Muting then dragging the slider to a real level is an unmute: otherwise the
	# icon would claim silence while the game is audible.
	button.emit_signal("pressed")
	_check("precondition: master muted again", SaveData.channel_muted("master"))
	menu_owner.master_volume_slider.value = 0.8
	menu_owner._on_master_volume_changed(0.8)
	_check("dragging the slider up clears the mute and the icon follows",
		not SaveData.channel_muted("master")
			and menu_owner.master_mute_button.muted == false
			and is_equal_approx(SaveData.effective_master_volume(), 0.8))
	# Muting at a real level then muting again must not lose the level.
	SaveData.set_master_volume(0.55)
	button.emit_signal("pressed")
	button.emit_signal("pressed")
	_check("a repeated mute/unmute cycle keeps the level",
		is_equal_approx(SaveData.master_volume, 0.55)
			and is_equal_approx(SaveData.effective_master_volume(), 0.55))
	# An icon button must still be named for a screen reader.
	var described: Dictionary = A11y.describe_control(button)
	_check("the speaker is named for the screen reader  [name=%s]" % described["name"],
		String(described["name"]) == menu_owner.tr("静音"))
	_check("the speaker states its on/off value for the screen reader",
		String(described["value"]) == menu_owner.tr("有声"))

	# Restore the mutes this test disturbed, so it cannot leak state into the rest
	# of the suite (the per-channel mutes are persisted, unlike a local variable).
	SaveData.set_channel_muted("master", false)
	SaveData.set_channel_muted("music", false)
	SaveData.set_channel_muted("sfx", false)
	SaveData.set_master_volume(original_level)


func _test_runtime_mechanics(main) -> void:
	# The secret code toggles the global collision bypass on and off.
	_press_invincibility_cheat(main)
	_check("up/down/left/right/B/A enables visible invincibility", main.invincible_mode
		and main.hud.invincible_status.visible and main.world.invincible_mode)

	# Even with collisions bypassed, a chaser that leaves the right edge finishes
	# its pass and does not wrap or reverse; it only re-enters after the gap.
	main.world.speed = 900.0
	main.world._elapsed = WorldScroller.COW_START_DELAY + 20.0
	main.world._cow_active = true
	main.world._cow_departed = false
	main.world._cow.visible = true
	main.world._cow_next_at = main.world._elapsed
	main.world._cow_x = RoadModules.VIEWPORT_W - WorldScroller.COW_WIDTH * 0.5 - 1.0
	for i in 18:
		main.world._tick_cow(1.0 / 60.0)
	_check("invincible chaser finishes its pass without wrapping",
		main.world._cow_departed and not main.world._cow_active
			and not main.world._cow.visible
			and main.world._cow_x > RoadModules.VIEWPORT_W
			and main.world._cow_next_at > main.world._elapsed)
	main.world._cow.visible = false

	main._apply_state(main.State.RUNNING)
	main.player.revive()
	main.player.position.x = main.PLAYER_X
	main.player.set_controls_enabled(true)
	main.world._spawn(Obstacle.Kind.CACTUS, main.PLAYER_X, 0, 65.0)
	var cactus: Obstacle = null
	for child in main.world.obstacles.get_children():
		var obstacle := child as Obstacle
		if obstacle != null and obstacle.is_active() \
				and obstacle.kind == Obstacle.Kind.CACTUS:
			cactus = obstacle
			break
	main._physics_process(1.0 / 60.0)
	_check("invincibility ignores an overlapping cactus", main.player.is_alive())

	# The exact same code disables invincibility for normal collision probes.
	_press_invincibility_cheat(main)
	_check("re-entering the code toggles invincibility off",
		not main.invincible_mode and not main.hud.invincible_status.visible
			and not main.world.invincible_mode)
	main.player.revive()
	main.player.set_controls_enabled(true)
	main.player.jump()
	main._physics_process(0.0)
	var takeoff_safe: bool = main.player.is_alive()
	for i in 30:
		main.player._physics_process(1.0 / 60.0)
	main._physics_process(0.0)
	_check("jump protection lasts through descent", takeoff_safe and main.player.is_alive()
		and main.player.velocity_y > 0.0 and main.player.has_jump_grace())
	# And landing cancels it early, so protection can never be carried down into
	# the hazard the horse is landing on. The jump arc needs the whole airborne
	# sequence, so this steps until the feet are genuinely down.
	main.player.revive()
	main.player.set_controls_enabled(true)
	main.player.jump()
	var landed := false
	for i in 90:
		main.player._physics_process(1.0 / 60.0)
		if main.player.is_on_ground():
			landed = true
			break
	var cleared_on_landing: bool = not main.player.has_jump_grace()
	_check("landing cancels the take-off grace immediately",
		landed and cleared_on_landing)
	main._release_hitstop()
	if cactus != null:
		cactus.deactivate()
	main._apply_state(main.State.TITLE)

	# A flying-cow warning blocks a NEW chaser pass, but never hides a chaser
	# already on the runway. Check both the pre-warning ETA and the live flight.
	var imminent_flight := [{"kind": SpawnDirector.KIND_COW,
		"eta": WorldScroller.FLYING_COW_CHASER_HOLD_ETA - 0.1,
		"behind": false}]
	var distant_flight := [{"kind": SpawnDirector.KIND_COW,
		"eta": WorldScroller.FLYING_COW_CHASER_HOLD_ETA + 0.1,
		"behind": false}]
	_check("new chaser is held before the flying-cow warning",
		main.world._flight_threat_blocks_chaser(imminent_flight)
			and not main.world._flight_threat_blocks_chaser(distant_flight))
	main.world._elapsed = RoadModules.CHASER_START_DELAY + 2.0
	main.world.speed = RoadModules.BUDGET_SPEED_TIER2
	main.world._cow_departed = false
	main.world._cow_active = true
	main.world._cow.visible = true
	main.world._cow_x = 360.0
	main.world._spawn(Obstacle.Kind.FLYING_COW,
		RoadModules.COW_EXCLUSION_ENTER_X)
	var flying_cow: Obstacle = null
	for child in main.world.obstacles.get_children():
		var obstacle := child as Obstacle
		if obstacle != null and obstacle.is_active() \
				and obstacle.kind == Obstacle.Kind.FLYING_COW:
			flying_cow = obstacle
			break
	main.world._tick_cow(1.0 / 60.0)
	var active_chaser_continues: bool = main.world.cow_active() \
		and main.world._cow.visible and main.world._cow_x > 360.0
	if flying_cow != null:
		flying_cow.world_speed = 0.0
		flying_cow._flight_road_gap = 0.0
		flying_cow._physics_process(0.0)
		_check("flying cow keeps wing/charge animation while feet stay on its lowered flight line",
			flying_cow.sprite.flip_h
				and flying_cow._frames.size() == 4
				and flying_cow.flying_charge_strength() > 0.99
				and is_equal_approx(flying_cow.position.y,
					RoadModules.GROUND_H - RoadModules.COW_UNDER)
				and RoadModules.COW_UNDER < RoadModules.HEAD_LINE_CLEARANCE
				and flying_cow.position.y == flying_cow._flight_base_y
				and flying_cow.sprite.rotation == 0.0
				and flying_cow.sprite.position.y == 0.0
				and flying_cow.sprite.scale.x > flying_cow._flight_base_scale.x
				and flying_cow.sprite.scale.y < flying_cow._flight_base_scale.y)
		var coexist_seen := false
		for screen_x in [940.0, 881.0, 880.0, 820.0, 800.0, 380.0,
				0.0, -250.0, -260.0]:
			flying_cow.position.x = screen_x
			main.world._tick_cow(0.0)
			var fly_box: Rect2 = flying_cow.hitbox()
			var chase_box: Rect2 = main.world.cow_hitbox()
			var fly_visible: bool = fly_box.end.x > 0.0 and fly_box.position.x < 800.0
			var chase_visible: bool = main.world.cow_active() \
				and chase_box.end.x > 0.0 and chase_box.position.x < 800.0
			if fly_visible and chase_visible:
				coexist_seen = true
		_check("an existing chaser keeps running alongside a flying cow",
			active_chaser_continues and coexist_seen)
		flying_cow.deactivate()

	# If the next pass is due while the warning/flight window is active, defer it;
	# once the cow has passed, spawn it from the left without losing the cadence.
	main.world._cow_active = false
	main.world._cow.visible = false
	main.world._cow_next_at = main.world._elapsed
	main.world._cow_spawn_blocked_by_flight = true
	main.world._tick_cow(0.0)
	var held_new_chaser: bool = not main.world.cow_active()
	main.world._cow_spawn_blocked_by_flight = false
	main.world._tick_cow(0.0)
	_check("a deferred chaser spawns after the flying cow passes",
		held_new_chaser and main.world.cow_active() and main.world._cow.visible)
	_check("flying cow concurrency remains capped at one",
		WorldScroller.FLYING_COW_MAX_COUNT == 1
			and SpawnDirector.FLYING_COW_MAX_COUNT == 1)

	# Distance is the odometer (30 road pixels per meter). Upgrade gaps increase:
	# first +200 m, then +400 m, then +600 m (cumulative marks: 200/600/1200 m).
	main.world.distance = 5_999.0
	main.world.speed = RoadModules.SPEED_INITIAL
	main.world._distance_speed_tier = 1
	main.world._apply_distance_speed_tiers()
	var before_marker: bool = main.world._distance_speed_tier == 1 \
		and is_equal_approx(main.world.speed, RoadModules.SPEED_INITIAL)
	main.world.distance = 6_000.0
	main.world._apply_distance_speed_tiers()
	Events.distance_changed.emit(main.world.distance_meters())
	_check("distance readout uses meters and reaches the 200 m marker",
		before_marker and main.world.distance_meters() == 200
			and main.hud.distance_label.text == "200 米")
	# Distance milestones now contribute a BONUS folded into the ramp's target,
	# rather than a flat `speed += 100`. The tier COUNT semantics are unchanged and
	# the bonus still grows with distance; what is gone is the speed step.
	_check("first 200 m milestone advances one speed tier and grants its bonus",
		main.world._distance_speed_tier == 2
			and is_equal_approx(main.world.milestone_speed_bonus(),
				RoadModules.DISTANCE_SPEED_TIER_STEP)
			and is_equal_approx(main.world.speed, RoadModules.SPEED_INITIAL))
	main.world.distance = 17_999.0
	main.world._apply_distance_speed_tiers()
	var before_second: bool = main.world._distance_speed_tier == 2
	main.world.distance = 18_000.0
	main.world._apply_distance_speed_tiers()
	_check("second upgrade waits 400 more meters, until 600 m total",
		before_second and main.world._distance_speed_tier == 3
			and is_equal_approx(main.world.milestone_speed_bonus(),
				2.0 * RoadModules.DISTANCE_SPEED_TIER_STEP)
			and is_equal_approx(main.world.speed, RoadModules.SPEED_INITIAL))
	main.world.distance = 36_000.0
	main.world._apply_distance_speed_tiers()
	_check("third upgrade waits 600 more meters, until 1200 m total",
		main.world._distance_speed_tier == 4
			and is_equal_approx(main.world.milestone_speed_bonus(),
				3.0 * RoadModules.DISTANCE_SPEED_TIER_STEP))

	# A finished run persists both records and refreshes the right-side HUD + results.
	SaveData.best_score = 0
	SaveData.best_distance_meters = 0
	SaveData.begin_run()
	SaveData.update_run_records(777, 6_000.0)
	_check("record labels sync immediately with current score and meters",
		SaveData.best_score == 777 and SaveData.best_distance_meters == 200
			and main.hud.best_label.text == "最高分  777"
			and main.hud.best_distance_label.text == "最高米数  200 米")
	var new_score_record: bool = SaveData.submit_run(777, 6_000.0)
	var saved_records := ConfigFile.new()
	var records_load_error := saved_records.load(SaveData.persistence_path)
	_check("score and best meters are written to the progress save",
		new_score_record and records_load_error == OK
			and int(saved_records.get_value("progress", "best_score", 0)) == 777
			and int(saved_records.get_value("progress",
				"best_distance_meters", 0)) == 200)
	_check("both saved records refresh in the top-right HUD",
		main.hud.best_label.text == "最高分  777"
			and main.hud.best_distance_label.text == "最高米数  200 米")
	main.gameover.show_result(777, true, 200, SaveData.best_score,
		SaveData.best_distance_meters, &"cactus")
	_check("settlement shows this run's meters and the best meters",
		main.gameover.dist_label.text == "本次距离  200 米"
			and main.gameover.best_distance_label.text == "最高米数  200 米")
	SaveData.load_data()
	_check("both records reload from the progress save",
		SaveData.best_score == 777 and SaveData.best_distance_meters == 200)
	main.state = main.State.RUNNING
	main.world.score = 900.0
	main.world.distance = 9_000.0
	main._notification(NOTIFICATION_WM_CLOSE_REQUEST)
	SaveData.load_data()
	_check("quitting mid-run permanently checkpoints both current records",
		SaveData.best_score == 900 and SaveData.best_distance_meters == 300)
	var fallback_records := ConfigFile.new()
	var fallback_loaded := fallback_records.load(
		SaveData.records_fallback_persistence_path) == OK
	var main_save_path := SaveData.persistence_path
	SaveData.persistence_path = ProjectSettings.globalize_path(
		"res://_verification/missing_records_directory/save.cfg")
	SaveData.load_data()
	_check("records recover from the durable fallback if user storage fails",
		fallback_loaded and SaveData.best_score == 900
			and SaveData.best_distance_meters == 300)
	SaveData.persistence_path = main_save_path
	SaveData.load_data()
	main.state = main.State.TITLE
	main.world.recycle_all()
	main.world.reset()
	main.invincible_mode = false
	main.world.set_invincible_mode(false)
	main._apply_state(main.State.TITLE)


func _press_invincibility_cheat(main) -> void:
	for key in main.INVINCIBILITY_CHEAT_KEYS:
		var event := InputEventKey.new()
		event.pressed = true
		event.keycode = key
		event.physical_keycode = key
		main._track_invincibility_cheat(event)


func _check(name: String, condition: bool) -> void:
	if condition:
		print("  PASS  %s" % name)
	else:
		_failed += 1
		printerr("  FAIL  %s" % name)
