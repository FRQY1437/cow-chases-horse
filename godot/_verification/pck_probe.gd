extends SceneTree


func _initialize() -> void:
	call_deferred("_probe")


func _method_map(script: Script) -> Dictionary:
	var methods: Dictionary = {}
	if script != null:
		for entry in script.get_script_method_list():
			methods[entry.get("name", "")] = true
	return methods


func _probe() -> void:
	var args := OS.get_cmdline_user_args()
	var mounted := true
	var source := "already mounted as the main pack"
	if not args.is_empty():
		source = args[0]
		mounted = ProjectSettings.load_resource_pack(source, true)
	print("PCK_MOUNTED=%s SOURCE=%s" % [mounted, source])
	var ok := mounted
	for resource_path in [
		"res://autoload/l10n.gd",
		"res://autoload/pad_input.gd",
		"res://scripts/ui_kit.gd",
		"res://scripts/road_modules.gd",
		"res://scripts/module_planner.gd",
		"res://scripts/module_solver.gd",
		"res://scripts/build_stamp.gd",
		"res://scripts/game.gd",
		"res://scripts/world_scroller.gd",
		"res://scripts/hud.gd",
		"res://scripts/title_screen.gd",
		"res://scripts/game_over.gd",
		"res://scripts/nomi_boss.gd",
		"res://autoload/audio.gd",
		"res://scripts/player_horse.gd",
		"res://scripts/obstacle.gd",
		"res://scripts/cow_cartoon_details.gd",
		"res://scripts/fake_cactus_planet.gd",
		"res://scripts/ascension_effect.gd",
		"res://autoload/a11y.gd",
		"res://scripts/a11y_overlay.gd",
		"res://scripts/a11y_presets.gd",
		"res://scripts/a11y_speech.gd",
		"res://scripts/a11y_earcons.gd",
	]:
		var raw_file := FileAccess.file_exists(resource_path)
		var loadable := ResourceLoader.exists(resource_path)
		var compiled_path: String = String(resource_path).trim_suffix(".gd") + ".gdc"
		var compiled_file := FileAccess.file_exists(compiled_path)
		print("PCK_RESOURCE %s file=%s loadable=%s" % [resource_path, raw_file, loadable])
		print("PCK_COMPILED_RESOURCE %s=%s" % [compiled_path, compiled_file])
		print("PCK_SCRIPT_MAPPING %s raw=%s remap=%s compiled=%s" % [resource_path,
			raw_file, FileAccess.file_exists(resource_path + ".remap"), compiled_file])
		ok = ok and loadable and compiled_file
	# Inspect the scripts actually mounted from this candidate, never source files.
	var game_script: Script = load("res://scripts/game.gd")
	var title_script: Script = load("res://scripts/title_screen.gd")
	var boss_script: Script = load("res://scripts/nomi_boss.gd")
	var ui_script: Script = load("res://scripts/ui_kit.gd") if ResourceLoader.exists("res://scripts/ui_kit.gd") else null
	var game_methods := _method_map(game_script)
	var title_methods := _method_map(title_script)
	var ui_methods := _method_map(ui_script)
	var pad_path := "res://autoload/pad_input.gd"
	var controller_methods: bool = title_methods.has("handle_pad") \
		and game_methods.has("_handle_pad") and ui_methods.has("pad_menu")
	var controller_included: bool = ResourceLoader.exists(pad_path) \
		and (FileAccess.file_exists(pad_path) or FileAccess.file_exists("res://autoload/pad_input.gdc")) \
		and String(ProjectSettings.get_setting("autoload/PadInput", "")).contains(pad_path) \
		and controller_methods
	print("PCK_CONTROLLER_METHODS title.handle_pad=%s game._handle_pad=%s UiKit.pad_menu=%s" % [
		title_methods.has("handle_pad"), game_methods.has("_handle_pad"), ui_methods.has("pad_menu")])
	print("PCK_CONTROLLER_INCLUDED=%s" % controller_included)
	ok = ok and controller_included
	var modes: Dictionary = game_script.get_script_constant_map().get("RunMode", {}) if game_script != null else {}
	var has_challenge: bool = modes.get("CHALLENGE", -1) == 1 and boss_script != null
	var has_selection := false
	if title_script != null:
		for entry in title_script.get_script_signal_list():
			if entry.get("name", "") == "mode_selected":
				has_selection = true
	print("PCK_CHALLENGE_INCLUDED=%s" % has_challenge)
	print("PCK_MODE_SELECTION_INCLUDED=%s" % has_selection)
	ok = ok and has_challenge and has_selection
	var rest_cows := boss_script != null
	var minimal_hints := false
	if boss_script != null:
		var nomi: Node = boss_script.new()
		for encounter_phase in [1, 2, 3]:
			nomi.call("reset")
			nomi.set("phase", encounter_phase)
			nomi.call("_enter_rest")
			rest_cows = rest_cows and nomi.get("cow_pending") == true \
				and nomi.get("cow_warning_left") == 1.5 and nomi.get("action_left") == 5.0 \
				and nomi.call("rest_warning_seconds") == 1.5
		rest_cows = rest_cows and not boss_script.get_script_constant_map().has("COW_PERIOD")
		nomi.set("active", true)
		nomi.call("_start_neck_attack", 1.2, 0.8)
		minimal_hints = nomi.call("charge_progress") == 0.0 \
			and nomi.call("heavy_warning_state") == "preparing" \
			and nomi.call("neck_warning_y") < 0.0 \
			and not nomi.has_method("_enter_cow_safety")
		nomi.call("_start_dive_attack", 0.0, 0.9)
		nomi.set("attack_lane", 0)
		minimal_hints = minimal_hints and nomi.call("charge_progress") == -1.0 \
			and nomi.call("dive_warning_y") == 380.0 \
			and nomi.call("heavy_warning_state") == "locked" \
			and nomi.has_method("_draw_locked_warning_lines") \
			and nomi.has_method("cow_travel_seconds") \
			and nomi.call("neck_flush") == 0.0 \
			and nomi.has_method("is_bump_stunned") and nomi.has_method("intro_horse_x") \
			and boss_script.get_script_constant_map().get("BUMP_STUN", 9.9) < 1.0 \
			and boss_script.get_script_constant_map().get("PHASE_TRANSITION", 9.9) <= 2.0 \
			and boss_script.get_script_constant_map().get("NECK_TRACK_FIRST", 0.0) \
				+ boss_script.get_script_constant_map().get("NECK_LOCK_FIRST", 0.0) >= 2.0 \
			and boss_script.get_script_constant_map().get("LOW_CONTACT_GAP", 0.0) >= 0.95 \
			and boss_script.get_script_constant_map().get("STANCE_CONTACT_GAP", 0.0) >= 1.30 \
			and boss_script.get_script_constant_map().get("RECOVERY_PHRASE_MAX", 0.0) <= 6.0 \
			and boss_script.get_script_constant_map().get("NECK_STRIKE", 9.9) < 0.16 \
			and boss_script.get_script_constant_map().get("NECK_RETRACT", 9.9) < 0.24 \
			and nomi.has_method("planned_contact_count") \
			and nomi.has_signal("strike_shake_requested") and nomi.has_signal("cow_impact_requested")
		nomi.free()
	var audio_script: Script = load("res://autoload/audio.gd")
	# The fight is rhythmic through authored combos and accents, NOT through a
	# note chart: prove the packaged build carries the accent contract and has no
	# chart/HUD/BPM machinery left in it.
	var audio_methods := _method_map(audio_script)
	var has_accent_signal := false
	for signal_info in boss_script.get_script_signal_list():
		if String(signal_info.get("name", "")) == "accent_requested":
			has_accent_signal = true
	var rhythm_included: bool = boss_script != null and has_accent_signal \
		and not ResourceLoader.exists("res://scripts/nomi_rhythm_chart.gd") \
		and not ResourceLoader.exists("res://scripts/nomi_rhythm_hud.gd") \
		and not audio_methods.has("play_boss_beat") \
		and not audio_methods.has("set_boss_rhythm") \
		and not audio_methods.has("_build_boss_rhythm")
	print("PCK_NOMI_ACCENT_RHYTHM=%s" % rhythm_included)
	ok = ok and rhythm_included
	# Check the imported music inside this compiled pack, not the YY source WAVs.
	var music_loops: bool = audio_methods.has("play_nomi_music") \
		and audio_methods.has("get_music_track")
	var expected_music_frames := {
		"res://assets/audio/music_normal.wav": 5730750,
		"res://assets/audio/music_nomi.wav": 13212956,
	}
	for music_path in expected_music_frames:
		var music_stream := load(String(music_path)) as AudioStreamWAV
		var loop_valid: bool = music_stream != null
		if music_stream != null:
			loop_valid = music_stream.loop_mode == AudioStreamWAV.LOOP_FORWARD \
				and music_stream.loop_begin == 0 \
				and music_stream.loop_end == int(expected_music_frames[music_path]) \
				and music_stream.format == AudioStreamWAV.FORMAT_QOA \
				and music_stream.mix_rate == 44100 and music_stream.stereo
		print("PCK_MUSIC_LOOP %s=%s" % [music_path, loop_valid])
		music_loops = music_loops and loop_valid
	var phase_signal := false
	for signal_info in boss_script.get_script_signal_list():
		if String(signal_info.get("name", "")) == "phase_changed":
			phase_signal = true
	music_loops = music_loops and phase_signal
	print("PCK_MUSIC_STAGE_LOOPS=%s" % music_loops)
	ok = ok and music_loops
	var staging_excluded := not ResourceLoader.exists("res://YY/常态BGM.wav") \
		and not ResourceLoader.exists("res://YY/首领战序曲.wav") \
		and not ResourceLoader.exists("res://YY/Boss战备选.wav") \
		and not FileAccess.file_exists("res://YY/备选 Staff-BGM.wav")
	print("PCK_MUSIC_STAGING_EXCLUDED=%s" % staging_excluded)
	ok = ok and staging_excluded
	# The 1900 m approach must ship its wind bed as a real looping stream, and the
	# pause screen must be able to halt playback outright. Both are asserted on the
	# COMPILED pack, because a missing audio asset or a stripped method would other-
	# wise only show up as silence in the shipped build.
	var wind_stream := load("res://assets/audio/wind_loop.wav") as AudioStreamWAV
	var encounter_audio: bool = wind_stream != null \
		and wind_stream.loop_mode == AudioStreamWAV.LOOP_FORWARD \
		and wind_stream.loop_begin == 0 and wind_stream.loop_end > 0
	print("PCK_ENCOUNTER_AUDIO=%s" % encounter_audio)
	ok = ok and encounter_audio
	# The goose shout was removed by request: the honk must no longer be shipped or
	# reachable from the audio table, so a stale asset cannot quietly come back.
	var honk_retired: bool = not ResourceLoader.exists("res://assets/audio/goose_honk.wav") \
		and not audio_script.source_code.contains("goose_honk")
	print("PCK_GOOSE_HONK_RETIRED=%s" % honk_retired)
	ok = ok and honk_retired
	var pause_silence: bool = audio_methods.has("set_menu_halt") \
		and audio_methods.has("is_menu_halted") \
		and audio_methods.has("start_wind") and audio_methods.has("stop_wind") \
		and audio_methods.has("set_wind_paused")
	print("PCK_PAUSE_FULL_SILENCE=%s" % pause_silence)
	ok = ok and pause_silence
	# The title screen must PLAY the normal track so the menu is not silent, and the
	# run must CONTINUE that same track rather than restarting it. Continuity itself
	# lives in `_select_music`'s idempotency, so what is checked HERE is only the API
	# surface: the title entry point has to survive export. The behavior is asserted
	# separately and properly by the packaged music regression that `verify_pack.py`
	# runs against this same PCK, which is what actually proves the menu song carries
	# into a run.
	#
	# Deliberately NOT checked by reading `game.gd`'s `source_code`: exported scripts
	# are compiled to `.gdc`, and `Script.source_code` is EMPTY for those, so a
	# `source_code.contains(...)` assertion here would silently pass (or fail) on
	# nothing rather than on the shipped wiring.
	var title_music: bool = audio_methods.has("play_title_music") \
		and audio_methods.has("play_music") and audio_methods.has("_select_music")
	print("PCK_TITLE_MUSIC=%s" % title_music)
	ok = ok and title_music
	# Keyboard menu control: the arrows must reach the menus, which is only true if
	# the invincibility cheat is scoped away from the menu states AND the pause screen
	# routes SPACE to the highlighted entry. `title_script`/`title_methods` are the
	# ones already loaded above.
	var keyboard_menus: bool = game_methods.has("_track_invincibility_cheat") \
		and audio_methods.has("set_wind_paused") \
		and title_methods.has("handle_pad") \
		and title_methods.has("_settings_controls") and title_methods.has("_a11y_controls")
	print("PCK_KEYBOARD_MENUS=%s" % keyboard_menus)
	ok = ok and keyboard_menus
	print("PCK_REST_COW_RULE=%s" % rest_cows)
	print("PCK_MINIMAL_TELEGRAPHS=%s" % minimal_hints)
	ok = ok and rest_cows and minimal_hints
	var words: Array = game_script.get_script_constant_map().get("BOSS_CHEAT_WORDS", [])
	var boss_cheat: bool = words.has("boss") and words.has("boos") \
		and game_methods.has("_track_boss_cheat") and game_methods.has("_jump_to_boss_approach") \
		and game_methods.has("_boss_command_letter")
	print("PCK_BOSS_CHEAT_INCLUDED=%s" % boss_cheat)
	var hud_script: Script = load("res://scripts/hud.gd")
	var hud: Node = hud_script.new()
	root.add_child(hud)
	hud.call("set_run_mode", 1, 99)
	var heart_row: Control = hud.get("heart_row")
	var icons: Array = hud.get("heart_icons")
	var red_hearts: bool = icons.size() == 5 and hud.call("visible_heart_count") == 5 \
		and heart_row.anchor_left == 0.0 and heart_row.anchor_bottom == 1.0 \
		and heart_row.offset_left == 26.0 and heart_row.offset_bottom == -28.0 \
		and hud_script.get_script_constant_map().get("HEART_LIMIT", 0) == 5 \
		and game_script.get_script_constant_map().get("CHALLENGE_HEART_LIMIT", 0) == 5
	hud.call("set_hearts", 2)
	red_hearts = red_hearts and hud.call("visible_heart_count") == 2
	hud.call("set_run_mode", 0, 5)
	red_hearts = red_hearts and hud.call("visible_heart_count") == 0
	hud.call("set_run_mode", 1, 5)
	hud.call("set_boss_status", "诺米", "3.2s")
	var cow_arrow: Control = hud.get("cow_arrow")
	var cow_label: Label = hud.get("cow_warning")
	var arrow_ok: bool = cow_arrow.visible and cow_arrow.offset_left == 8.0 \
		and cow_arrow.size == Vector2(80.0, 34.0) and cow_label.get_parent() == cow_arrow \
		and absf(float(hud.call("cow_arrow_seconds")) - 3.2) < 0.0001
	hud.call("set_boss_status", "诺米", "")
	arrow_ok = arrow_ok and not cow_arrow.visible
	print("PCK_COW_ARRIVAL_ARROW=%s" % arrow_ok)
	ok = ok and arrow_ok
	hud.free()
	print("PCK_BOTTOM_LEFT_HEARTS=%s" % red_hearts)
	ok = ok and red_hearts
	var road_script: Script = load("res://scripts/road_modules.gd")
	var solver_script: Script = load("res://scripts/module_solver.gd")
	var horse_scene: PackedScene = load("res://scenes/player.tscn")
	var timed_duck := false
	var stopped_horse := false
	if horse_scene != null:
		var horse: Node = horse_scene.instantiate()
		root.add_child(horse)
		horse.set_physics_process(false)
		horse.call("set_controls_enabled", true)
		Input.action_press("crouch")
		for frame in 89:
			horse.call("_physics_process", 1.0 / 60.0)
		timed_duck = horse.call("is_ducking") == true \
			and absf(float(horse.get("crouch_time_left")) - 1.0 / 60.0) < 0.00001
		horse.call("_physics_process", 1.0 / 60.0)
		timed_duck = timed_duck and horse.call("is_ducking") == false \
			and horse.get("crouch_time_left") == 0.0
		horse.call("_physics_process", 1.0 / 60.0)
		timed_duck = timed_duck and horse.call("is_ducking") == false
		Input.action_release("crouch")
		horse.call("_physics_process", 1.0 / 60.0)
		Input.action_press("crouch")
		horse.call("_physics_process", 1.0 / 60.0)
		timed_duck = timed_duck and horse.call("is_ducking") == true
		Input.action_release("crouch")
		horse.call("_physics_process", 1.0 / 60.0)
		horse.call("set_visual_stopped", true)
		var held_texture: Texture2D = horse.get("sprite").texture
		var held_phase: float = horse.get("_run_anim_phase")
		stopped_horse = horse.call("is_visual_stopped") == true \
			and held_texture.resource_path.ends_with("horse_idle_0.png")
		for frame in 120:
			horse.call("_physics_process", 1.0 / 60.0)
			stopped_horse = stopped_horse and horse.get("sprite").texture == held_texture \
				and horse.get("_run_anim_phase") == held_phase
		horse.call("revive")
		stopped_horse = stopped_horse and horse.call("is_visual_stopped") == false
		horse.free()
		timed_duck = timed_duck and road_script.get_script_constant_map().get("CROUCH_MAX_FRAMES", 0) == 90 \
			and solver_script.get_script_constant_map().get("HELD_CROUCH_BLOCKED", 0) == 4
	print("PCK_CROUCH_1_5S_RULE=%s" % timed_duck)
	print("PCK_CINEMATIC_HORSE_STOP=%s" % stopped_horse)
	var boss_constants: Dictionary = boss_script.get_script_constant_map()
	var head_lanes: bool = boss_constants.get("UPPER_Y", 0.0) == 380.0 \
		and boss_constants.get("GOOSE_SCALE", 0.0) == 1.5 \
		and boss_constants.get("COW_WARNING", 0.0) == 1.5 \
		and boss_constants.get("HORSE_X", 0.0) == 360.0 \
		and boss_constants.get("HOME", Vector2.ZERO).x == 710.0 \
		and road_script.get_script_constant_map().get("PLAYER_X", 0.0) == 360.0 \
		and road_script.get_script_constant_map().get("HEAD_LINE_CLEARANCE", 0.0) == 90.0
	print("PCK_HEAD_HEIGHT_HAZARDS=%s" % head_lanes)
	ok = ok and head_lanes
	# The high feather lane is now a SMALL deliberate shift below the head line (the
	# 2026-10 pass moved the upward volley down), while the Boss dive lane keeps the
	# untouched head line. Both halves are asserted so the two lanes stay distinct.
	var feather_shift: float = boss_constants.get("FEATHER_LOWER_SHIFT", 0.0)
	var feather_lane: bool = feather_shift > 0.0 and feather_shift <= 30.0 \
		and absf(boss_constants.get("FEATHER_UPPER_Y", 0.0)
			- (380.0 - feather_shift)) < 0.001
	print("PCK_FEATHER_LANE_LOWERED=%s" % feather_lane)
	ok = ok and feather_lane
	# The shipped flying cow must fly on its own LOWERED line, and its body must be
	# the ENLARGED one (art 50 -> 60) with the collider derived from it.
	var road_consts: Dictionary = road_script.get_script_constant_map()
	var cow_under: float = road_consts.get("COW_UNDER", 0.0)
	var cow_top: float = road_consts.get("COW_TOP", 0.0)
	var cow_drop: float = road_consts.get("FLYING_COW_DROP", 0.0)
	var cow_body_h: float = road_consts.get("COW_BODY_H", 0.0)
	var cow_altitude: bool = cow_drop == 25.0 and cow_under == 65.0 \
		and absf(cow_under - (road_consts.get("HEAD_LINE_CLEARANCE", 0.0) - cow_drop)) < 0.001 \
		and absf((cow_top - cow_under) - cow_body_h) < 0.001 \
		and absf(cow_body_h - 38.9053) < 0.001 \
		and absf(road_consts.get("COW_W", 0.0) - 90.4421) < 0.001
	print("PCK_FLYING_COW_LOWERED=%s" % cow_altitude)
	ok = ok and cow_altitude
	# Decoys are CHALLENGE-ONLY: endless must never spawn one, and challenge must.
	var ws_script: Script = load("res://scripts/world_scroller.gd")
	var ws: Node = ws_script.new()
	ws.set("challenge_mode", true)
	var challenge_saw_decoy := false
	for i in 400:
		if ws.call("_visual_kind_for_spawn", 0) == 2:
			challenge_saw_decoy = true
			break
	ws.set("challenge_mode", false)
	var endless_saw_decoy := false
	for i in 400:
		if ws.call("_visual_kind_for_spawn", 0) == 2:
			endless_saw_decoy = true
			break
	ws.free()
	var decoy_modes_ok: bool = challenge_saw_decoy and not endless_saw_decoy
	print("PCK_DECOYS_CHALLENGE_ONLY=%s" % decoy_modes_ok)
	ok = ok and decoy_modes_ok
	# The arena-latched wait must be able to CLEAR again, or the launched-goose
	# finale would leave the horse frozen in its standing pose.
	var horse_scene2: PackedScene = load("res://scenes/player.tscn")
	var pause_horse: Node = horse_scene2.instantiate()
	root.add_child(pause_horse)
	pause_horse.call("_physics_process", 1.0 / 60.0)
	pause_horse.call("set_arena_pause", true)
	pause_horse.call("_physics_process", 1.0 / 60.0)
	var latched_ok: bool = pause_horse.call("is_visual_stopped") == true \
		and pause_horse.call("is_arena_pause_latched") == true
	pause_horse.call("release_arena_pause")
	pause_horse.call("_physics_process", 1.0 / 60.0)
	latched_ok = latched_ok and pause_horse.call("is_visual_stopped") == false \
		and pause_horse.call("is_arena_pause_latched") == false
	pause_horse.free()
	print("PCK_ARENA_WAIT_RELEASABLE=%s" % latched_ok)
	ok = ok and boss_cheat and timed_duck and head_lanes and stopped_horse and latched_ok
	var planet_scene_path := "res://scenes/fake_cactus_planet.tscn"
	var planet_scene := load(planet_scene_path) as PackedScene
	var planet_scene_loadable := planet_scene != null
	print("PCK_PLANET_SCENE_LOADABLE=%s" % planet_scene_loadable)
	ok = ok and planet_scene_loadable
	# The exported Windows build must carry the native XInput fallback; without it
	# a machine whose SDL backend enumerates no joypads has no controller at all.
	# A GDExtension dependency must be a real file on disk, so the exported PCK
	# carries only the manifest and the DLL ships beside the executable.
	var native_gdext := FileAccess.file_exists("res://native/windows_xinput_bridge.gdextension")
	print("PCK_NATIVE_XINPUT_BRIDGE_GDEXTENSION=%s" % native_gdext)
	ok = ok and native_gdext
	# Accessibility must be proven present in the packed build, not just in source.
	# A shipped PCK once contained none of the a11y scripts while every other gate
	# passed, because this probe simply never looked for them: the game launched,
	# played normally, and silently had no 色盲模式 / 视盲模式 at all.
	var a11y_scripts := [
		"res://autoload/a11y.gd",
		"res://scripts/a11y_overlay.gd",
		"res://scripts/a11y_presets.gd",
		"res://scripts/a11y_speech.gd",
		"res://scripts/a11y_earcons.gd",
	]
	var a11y_present := true
	for a11y_path in a11y_scripts:
		var a11y_here := FileAccess.file_exists(a11y_path) \
			or FileAccess.file_exists(a11y_path + "c") \
			or ResourceLoader.exists(a11y_path)
		print("PCK_A11Y_SCRIPT %s=%s" % [a11y_path, a11y_here])
		a11y_present = a11y_present and a11y_here
	# The speech bridge is a PowerShell script, so it is a plain data file rather
	# than a resource. Blind mode is mute without it, which is exactly the silent
	# failure this check exists to prevent.
	var a11y_bridge := FileAccess.file_exists("res://native/tts_bridge.ps1")
	print("PCK_A11Y_SPEECH_BRIDGE=%s" % a11y_bridge)
	# The settings entry point itself: if the two-level accessibility menu is not
	# in title_screen, the modes exist but no player can ever reach them.
	var a11y_menu_wired := false
	if title_script != null:
		for method_name in title_script.get_script_method_list():
			if String(method_name.get("name", "")) == "open_a11y_menu":
				a11y_menu_wired = true
				break
	print("PCK_A11Y_MENU_WIRED=%s" % a11y_menu_wired)
	print("PCK_A11Y_INCLUDED=%s" % (a11y_present and a11y_bridge and a11y_menu_wired))
	ok = ok and a11y_present and a11y_bridge and a11y_menu_wired
	var verification_asset_included := FileAccess.file_exists(
		"res://_verification/root-exe-title-startup-5s.png")
	print("PCK_VERIFICATION_ARTIFACT_EXCLUDED=%s" % not verification_asset_included)
	ok = ok and not verification_asset_included
	if ok:
		var stamp: Script = load("res://scripts/build_stamp.gd")
		var constants := stamp.get_script_constant_map()
		print("PCK_BUILD_ID=%s" % constants.get("BUILD_ID", "missing"))
		print("PCK_SPAWN_VERSION=%s" % constants.get("SPAWN_VERSION", "missing"))
		# Exact compatibility is checked by verify_pack.py against the source stamp.
		# Keep the in-pack probe generation-family aware, not pinned to an old build.
		ok = String(constants.get("SPAWN_VERSION", "")).begins_with("modules-15.r")
	print("PCK_CONTENT_PROBE=%s" % ("PASS" if ok else "FAIL"))
	quit(0 if ok else 1)
