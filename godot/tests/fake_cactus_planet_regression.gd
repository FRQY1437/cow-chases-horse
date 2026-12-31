extends Node
## Integration regression for the hidden contact episode, deferred death handoff,
## planet interaction, and return/restart paths. This test intentionally documents
## the secret condition; no such instructions are present in game UI or dialogue.

var _pass := 0
var _fail := 0
var _saved_data := {}
var _test_save_path := "res://_verification/fake_cactus_planet_regression.cfg"
var _test_audio_save_path := "res://_verification/fake_cactus_planet_audio.cfg"
var _test_audio_fallback_path := "res://_verification/fake_cactus_planet_audio_fallback.cfg"


func _ready() -> void:
	print("=== fake cactus planet regression ===")
	call_deferred("_run")


func _ok(name: String, condition: bool, detail := "") -> void:
	if condition:
		_pass += 1
		print("  PASS  ", name, ("  " + detail) if detail != "" else "")
	else:
		_fail += 1
		print("  FAIL  ", name, ("  " + detail) if detail != "" else "")


func _run() -> void:
	_saved_data = {
		"path": SaveData.persistence_path,
		"best": SaveData.best_score,
		"best_distance_meters": SaveData.best_distance_meters,
		"runs": SaveData.runs_played,
		"distance": SaveData.total_distance,
	}
	SaveData.persistence_path = ProjectSettings.globalize_path(_test_save_path)
	SaveData.audio_persistence_path = ProjectSettings.globalize_path(
		_test_audio_save_path)
	SaveData.audio_fallback_persistence_path = ProjectSettings.globalize_path(
		_test_audio_fallback_path)
	SaveData.records_fallback_persistence_path = ProjectSettings.globalize_path(
		"res://_verification/fake_cactus_planet_records.cfg")
	SaveData.best_score = 0
	SaveData.best_distance_meters = 0
	SaveData.runs_played = 0
	SaveData.total_distance = 0.0
	SaveData._planet_dialogue_orbits.clear()
	L10n.set_language("zh_CN", false)
	SaveData.unlock_planet_dialogue(CactusDialogue.FOLLOW_UP)
	_ok("the follow-up stays locked before the first line",
		SaveData.planet_dialogue_orbits().is_empty())

	var packed := load("res://scenes/main.tscn") as PackedScene
	if packed == null:
		_ok("main scene loads for the contact regression", false)
		_finish()
		return
	var main: Node = packed.instantiate()
	get_tree().root.add_child(main)
	# Keep the test node alive while the actual current scene is replaced at the
	# end of the hidden arrival sequence.
	get_tree().current_scene = main
	await get_tree().process_frame
	await get_tree().process_frame
	_ok("sky loads all drifting cloud layers", main.sky._clouds.size() >= 4,
		"clouds=%d" % main.sky._clouds.size())
	var sun_decor: Node = main.get_node("SunOverlay")
	var sun_glow_material := sun_decor._glow.material as CanvasItemMaterial
	var outer_glow_material := sun_decor._outer_glow.material as CanvasItemMaterial
	var sun_glow_texture := sun_decor._glow.texture as GradientTexture2D
	var sun_glow_image: Image = sun_glow_texture.get_image()
	var glow_center_alpha := sun_glow_image.get_pixel(98, 98).a
	var glow_edge_alpha := sun_glow_image.get_pixel(0, 98).a
	_ok("sun has a visible additive bloom behind clouds and scenery",
		main.get_node("SunOverlay") == sun_decor
			and sun_decor.get_parent() == main
			and sun_decor.get_child_count() >= 15
			and not sun_decor.z_as_relative and sun_decor.z_index == -999
			and main.sky.z_index == -1000
			and sun_decor.z_index < main.sky.z_index \
				+ (main.sky._clouds[0] as Sprite2D).z_index
			and sun_decor._disc.texture.fill == GradientTexture2D.FILL_RADIAL
			and sun_glow_texture.width >= 196
			and glow_center_alpha > 0.30 and glow_edge_alpha < 0.01
			and sun_glow_material != null
			and sun_glow_material.blend_mode == CanvasItemMaterial.BLEND_MODE_ADD
			and outer_glow_material != null
			and outer_glow_material.blend_mode == CanvasItemMaterial.BLEND_MODE_ADD)
	var tree_lane: Array = main.scenery._lanes[-1]["nodes"]
	_ok("foreground trees render in front of the player",
		not tree_lane.is_empty() and tree_lane[0].z_index > main.player.z_index)
	var expected_shadow_width: float = main.player._shadow_art_width \
		* PlayerHorse.SHADOW_WIDTH_FACTOR * absf(main.player._scale_current.x)
	var actual_shadow_width: float = main.player._shadow.scale.x \
		* float(main.player._shadow.texture.get_width())
	_ok("ground shadow follows the horse artwork width",
		absf(actual_shadow_width - expected_shadow_width) < 1.0,
		"shadow=%.1f art=%.1f" % [actual_shadow_width, expected_shadow_width])
	_ok("score and speed labels use a bold font variation",
		main.hud.score_label.get_theme_font("font") is FontVariation
			and main.hud.speed_label.get_theme_font("font") is FontVariation)
	_ok("title buttons have lightweight hover animation",
		main.title.main_menu.get_child(0).get_signal_connection_list("mouse_entered").size() > 0)
	_ok("pause UI continues processing while the world is paused",
		main.pause_panel.process_mode == Node.PROCESS_MODE_ALWAYS)
	_ok("chaser speed reduction is within the requested range",
		is_equal_approx(RoadModules.CHASER_AIM_SPEED_FACTOR, 0.70)
			and is_equal_approx(RoadModules.CHASER_SPRINT_SPEED_FACTOR, 1.40))
	main.set_physics_process(false)
	# The decoy easter egg is CHALLENGE-ONLY now (endless no longer spawns decoys at
	# all), so this section has to run in the mode that can actually reach it.
	main.choose_mode(1)
	main._apply_state(main.State.RUNNING)
	main.world.stop()
	main.player.set_physics_process(false)
	main.player.visible = true
	main.player.revive()
	main.player.position.x = main.PLAYER_X

	var fake: Obstacle = _spawn_obstacle(main, Obstacle.Kind.FAKE_CACTUS)
	if fake == null:
		_ok("fake cactus instance available", false)
		_finish()
		return
	fake.position.x = main.PLAYER_X
	main._physics_process(1.0 / 60.0)
	for i in 5:
		main._physics_process(1.0 / 60.0)
	_ok("continuous overlap counts as one contact episode",
		main._fake_cactus_touch_count == 1,
		"contacts=%d" % main._fake_cactus_touch_count)
	_ok("fake cactus remains harmless during contact",
		main.player.is_alive() and main.state == main.State.RUNNING)

	for i in 3:
		fake.position.x = main.PLAYER_X + 240.0
		main._physics_process(1.0 / 60.0)
		fake.position.x = main.PLAYER_X
		main._physics_process(1.0 / 60.0)
	_ok("separating and touching again creates a new episode",
		main._fake_cactus_touch_count == 4,
		"contacts=%d" % main._fake_cactus_touch_count)
	_ok("four episodes do not kill or otherwise change the run",
		main.player.is_alive() and main.state == main.State.RUNNING)

	# An ordinary cactus must still be dangerous: it has to cost a heart in
	# challenge, exactly like every other real hazard. The point of this check is
	# that the DECOY is harmless while the real one is not -- not which mode the
	# run is in.
	var hearts_before: int = main.hearts
	var real_cactus := _spawn_obstacle(main, Obstacle.Kind.CACTUS)
	if real_cactus == null:
		_ok("ordinary cactus available for the death-flow regression", false)
		_finish()
		return
	real_cactus.position.x = main.PLAYER_X
	main._physics_process(1.0 / 60.0)
	_ok("ordinary cactus still costs a heart, unlike the harmless decoy",
		main.hearts == hearts_before - 1 and main.player.is_alive())
	# Drain the remaining hearts so the ordinary death beat can be exercised.
	main.hurt_left = 0.0
	main.hearts = 1
	main._physics_process(1.0 / 60.0)
	_ok("running out of hearts still causes the original death",
		not main.player.is_alive() and main.state == main.State.DEATH_FREEZE)
	main._release_hitstop()
	main._finish_death_beat()
	_ok("death before the hidden condition still opens normal results",
		main.state == main.State.GAME_OVER)

	main.start_run()
	_ok("new run clears private contact progress",
		main._fake_cactus_touch_count == 0 and not main._fake_cactus_easter_egg_ready)
	main._apply_state(main.State.RUNNING)
	main.world.stop()
	main.set_physics_process(false)
	main.player.set_physics_process(false)
	main.player.visible = true
	main.player.revive()
	main.player.position.x = main.PLAYER_X

	fake = _spawn_obstacle(main, Obstacle.Kind.FAKE_CACTUS)
	if fake == null:
		_ok("fake cactus instance available on replay", false)
		_finish()
		return
	for i in 5:
		fake.position.x = main.PLAYER_X + 240.0
		main._physics_process(1.0 / 60.0)
		fake.position.x = main.PLAYER_X
		main._physics_process(1.0 / 60.0)
		if i == 0:
			for repeated in 3:
				main._physics_process(1.0 / 60.0)
	_ok("fifth independent contact only arms the hidden handoff",
		main._fake_cactus_touch_count == 5
			and main._fake_cactus_easter_egg_ready
			and main.player.is_alive()
			and main.state == main.State.RUNNING)

	real_cactus = _spawn_obstacle(main, Obstacle.Kind.CACTUS)
	if real_cactus == null:
		_ok("ordinary death hazard available after arming", false)
		_finish()
		return
	real_cactus.position.x = main.PLAYER_X
	# The armed chain must not fire on the hit that merely costs a heart: it waits
	# for the hit that actually ENDS the run.
	main.hurt_left = 0.0
	main.hearts = 2
	main._physics_process(1.0 / 60.0)
	_ok("the hidden route does not fire on a survivable hit",
		main.player.is_alive() and main.state == main.State.RUNNING
			and main.hearts == 1 and main._fake_cactus_easter_egg_ready)
	main.hurt_left = 0.0
	main.hearts = 1
	main._physics_process(1.0 / 60.0)
	_ok("the hidden route waits for an ordinary death",
		not main.player.is_alive() and main.state == main.State.DEATH_FREEZE)
	main._release_hitstop()
	main._finish_death_beat()
	_ok("ordinary death begins ascension rather than killing early",
		main.state == main.State.ASCENSION
			and not main.player.is_alive()
			and main._ascension_effect != null)
	main._tick_ascension(main._ascension_started_at + main.ASCENSION_DURATION * 0.12)
	_ok("ascension begins with a readable take-off pose",
		main.player.sprite.modulate.a > 0.8
			and main._ascension_effect._body.modulate.a < 0.1)
	main._tick_ascension(main._ascension_started_at + main.ASCENSION_DURATION * 0.55)
	var effect: Node = main._ascension_effect
	_ok("ascension crossfades to the replacement head and leg rotors",
		effect._body.modulate.a > 0.9
			and effect._head_to.modulate.a > 0.5
			and effect._front_rotor.modulate.a > 0.5)
	var rotor_angle: float = effect._front_rotor.rotation
	effect._process(0.25)
	_ok("horse-leg propellers spin up continuously",
		absf(effect._front_rotor.rotation - rotor_angle) > 0.5)
	# Give the renderer a frame with the composed replacement body/head/rotors.
	await get_tree().process_frame

	# A live cactus owns an independent physics callback and cached positive speed.
	# Do not zero its speed or disable it in this fixture: ASCENSION must hold it.
	var flight_cactus := _spawn_obstacle(main, Obstacle.Kind.CACTUS)
	_ok("a live cactus remains on the field during ascension", flight_cactus != null)
	if flight_cactus != null:
		flight_cactus.position.x = main.PLAYER_X + 260.0
		flight_cactus.world_speed = 300.0
		var cactus_start: Vector2 = flight_cactus.position
		for frame in 12:
			await get_tree().physics_frame
		_ok("ascension freezes a cactus despite its enabled physics and positive speed",
			flight_cactus.is_active() and flight_cactus.is_physics_processing()
				and flight_cactus.world_speed > 0.0
				and flight_cactus.position.is_equal_approx(cactus_start),
			"before=%s, after=%s" % [str(cactus_start), str(flight_cactus.position)])

	main._tick_ascension(main._ascension_started_at + main.ASCENSION_DURATION + 0.1)
	var transition_requested: bool = main._ascension_transition_requested
	for i in 8:
		if _is_planet_scene():
			break
		await get_tree().process_frame
	var planet: Node = get_tree().current_scene
	var arrived := _is_planet_scene()
	_ok("completed ascension loads the new planet scene", arrived,
		"current=%s, transition_requested=%s"
		% [planet.name if planet != null else "null",
			str(transition_requested)])
	if not arrived or planet == null:
		_finish()
		return
	planet.set_physics_process(false)
	_ok("destination displays 伪人掌仙人 as a named NPC",
		planet._npc_name.text == "伪人掌仙人"
			and planet._npc_root.get_child(0).get_child_count() >= 3)
	var start_x: float = planet._horse_x
	planet._step_player(0.5, 1.0, false)
	_ok("the arrived horse can move", planet._horse_x > start_x)
	planet._step_player(1.52381, 1.0, false)
	_ok("the cactus neighbor is within interaction range", planet._can_interact())
	var greeted: bool = bool(planet.call("_interact"))
	_ok("the neighbor interaction produces a response",
		greeted and planet._interaction_count == 1
			and CactusDialogue.LINES.has(planet._bubble.text))
	_ok("a second interaction on the same visit cannot reveal another line",
		not planet._interact() and planet._interaction_count == 1)
	var jump_start_y: float = planet._horse_feet_y
	planet._step_player(0.1, 0.0, true)
	_ok("jump input lifts the horse on the planet",
		not planet._on_ground and planet._horse_feet_y < jump_start_y)
	# Restart from the REAL Challenge -> ascension -> planet trip. A direct planet
	# fixture has no originating mode and used to hide the Endless downgrade.
	if planet._overheated:
		_press_r()
		_ok("the first R clears heat in place",
			get_tree().current_scene == planet and not planet._overheated)
	_press_r()
	for i in 90:
		var current: Node = get_tree().current_scene
		if current != null and current.name == "Main" \
				and current.state in [current.State.COUNTDOWN, current.State.RUNNING]:
			break
		await get_tree().process_frame
	var restarted_scene: Node = get_tree().current_scene
	var restarted := restarted_scene != null and restarted_scene.name == "Main"
	_ok("R leaves the planet and starts a fresh runway run",
		restarted and restarted_scene.state in [restarted_scene.State.COUNTDOWN,
			restarted_scene.State.RUNNING] and restarted_scene.player.is_alive())
	_ok("planet R keeps the originating Casual Challenge mode and rules",
		restarted and restarted_scene.run_mode == restarted_scene.RunMode.CHALLENGE
			and restarted_scene.challenge_difficulty == restarted_scene.ChallengeDifficulty.CASUAL
			and restarted_scene.world.challenge_mode and restarted_scene.hearts == 3,
		"mode=%s, difficulty=%s" % [str(restarted_scene.run_mode) if restarted else "n/a",
			str(restarted_scene.challenge_difficulty) if restarted else "n/a"])

	# Keep an origin-free planet fixture too: Enter is explicitly a title return,
	# never a delayed retry inherited from the prior scene handoff.
	var planet_scene := load("res://scenes/fake_cactus_planet.tscn") as PackedScene
	var reopen_error := get_tree().change_scene_to_packed(planet_scene)
	for i in 60:
		if _is_planet_scene():
			break
		await get_tree().process_frame
	var exit_planet: Node = get_tree().current_scene
	var exit_scene_ready := reopen_error == OK and _is_planet_scene()
	_ok("planet can be re-entered for the Enter title-return test", exit_scene_ready)
	if not exit_scene_ready or exit_planet == null:
		_finish()
		return
	exit_planet.set_physics_process(false)
	var enter_event := InputEventKey.new()
	enter_event.physical_keycode = KEY_ENTER
	enter_event.keycode = KEY_ENTER
	enter_event.pressed = true
	exit_planet._unhandled_input(enter_event)
	for i in 60:
		var current: Node = get_tree().current_scene
		if current != null and current.name == "Main":
			break
		await get_tree().process_frame
	var returned_scene: Node = get_tree().current_scene
	_ok("Enter returns to the runway title without starting a run",
		returned_scene != null and returned_scene.name == "Main"
			and returned_scene.state == returned_scene.State.TITLE
			and not Events.start_run_on_next_main_scene,
		"current=%s, state=%s" % [returned_scene.name if returned_scene != null else "null",
			str(returned_scene.state) if returned_scene != null else "n/a"])
	await _test_dialogue_collection(planet_scene)
	_finish()


func _test_dialogue_collection(planet_scene: PackedScene) -> void:
	var expected := CactusDialogue.LINES.size() - 1
	for i in expected:
		var before := SaveData.planet_dialogue_orbits()
		if before.size() == expected:
			break
		if get_tree().change_scene_to_packed(planet_scene) != OK:
			_ok("open a fresh planet visit", false)
			return
		await get_tree().scene_changed
		var planet := get_tree().current_scene as FakeCactusPlanet
		planet._step_player(2.0, 1.0, false)
		var opened: bool = planet._interact()
		var id := CactusDialogue.LINES.find(planet._bubble.text)
		_ok("a new visit discovers one eligible line (%s)" % id,
			opened and id > 0 and not before.has(id)
			and (id != CactusDialogue.FOLLOW_UP or before.has(CactusDialogue.STRANGER))
			and SaveData.planet_dialogue_orbits().size() == before.size() + 1)
		_ok("no second dialogue on that visit", not planet._interact())
	var unlocked := SaveData.planet_dialogue_orbits()
	SaveData.load_data()
	_ok("all ten orbit seeds survive loading the saved progress",
		unlocked.size() == expected and SaveData.planet_dialogue_orbits() == unlocked)

	var planet_scene_node := get_tree().current_scene as FakeCactusPlanet
	planet_scene_node._return_to_runway()
	await get_tree().scene_changed
	var main := get_tree().current_scene
	_ok("the title creates one star per saved line", main.title._orbit_stars.size() == expected)
	await _capture_dialogue_if_requested("title-stars")

	for id in [CactusDialogue.OVERHEAT, CactusDialogue.FOLLOW_UP]:
		var title: CanvasLayer = main.title
		title.set_process(false)
		var stars: Array = title._orbit_stars
		var star: Button = title._orbit_layer.get_node("DialogueStar_%02d" % id)
		var original := star.position
		star.update_position(9.0)
		_ok("the star moves along its own orbit", original.distance_to(star.position) > 10.0)
		# Use an unoccluded point on the moving button and send real GUI events.
		var center := Vector2.ZERO
		for frame in 200:
			for candidate in stars:
				candidate.update_position(float(frame) * 0.25)
			center = star.get_global_rect().get_center()
			var overlapped := false
			for other in stars:
				overlapped = overlapped or (other != star and other.get_global_rect().has_point(center))
			if not overlapped:
				break
		for pressed in [true, false]:
			var click := InputEventMouseButton.new()
			click.button_index = MOUSE_BUTTON_LEFT
			click.position = center
			click.global_position = center
			click.pressed = pressed
			get_tree().root.push_input(click, true)
		for frame in 20:
			if _is_planet_scene():
				break
			await get_tree().process_frame
		var replay := get_tree().current_scene as FakeCactusPlanet
		_ok("clicking the title star opens its line as soon as the planet loads",
			replay != null and replay._interaction_count == 1 and replay._bubble_panel.visible
			and replay._bubble.text == CactusDialogue.LINES[id])
		if replay == null:
			return
		_ok("replaying a star leaves the collection unchanged",
			SaveData.planet_dialogue_orbits() == unlocked)
		if id == CactusDialogue.OVERHEAT:
			_ok("the warm line reddens the actual horse sprite",
				replay._overheated and replay._horse_sprite.self_modulate.g < 0.5)
			await _capture_dialogue_if_requested("planet-overheated")
			_press_r()
			_ok("R cools the horse and keeps the selected dialogue open",
				get_tree().current_scene == replay and not replay._overheated
				and replay._horse_sprite.self_modulate == Color.WHITE
				and replay._bubble.text == CactusDialogue.LINES[id])
			await _capture_dialogue_if_requested("planet-cooled")
		replay._return_to_runway()
		await get_tree().scene_changed
		main = get_tree().current_scene


func _capture_dialogue_if_requested(label: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	for argument in OS.get_cmdline_user_args():
		if not argument.begins_with("--dialogue-shots="):
			continue
		var folder := argument.trim_prefix("--dialogue-shots=")
		DirAccess.make_dir_recursive_absolute(folder)
		await get_tree().create_timer(0.30).timeout
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(folder.path_join(label + ".png"))


func _press_r() -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.physical_keycode = KEY_R
		event.keycode = KEY_R
		event.pressed = pressed
		Input.parse_input_event(event)
		Input.flush_buffered_events()


func _is_planet_scene() -> bool:
	var current: Node = get_tree().current_scene
	return current != null \
		and current.scene_file_path == "res://scenes/fake_cactus_planet.tscn"


func _spawn_obstacle(main: Node, kind: int) -> Obstacle:
	main.world._spawn(kind, main.PLAYER_X)
	for child in main.world.obstacles.get_children():
		var obstacle := child as Obstacle
		if obstacle != null and obstacle.is_active() and obstacle.kind == kind:
			obstacle.world_speed = 0.0
			obstacle.position.x = main.PLAYER_X
			return obstacle
	return null


func _finish() -> void:
	if _saved_data.has("path"):
		# Keep shutdown writes isolated from the real user save file.
		SaveData.persistence_path = ProjectSettings.globalize_path(_test_save_path)
		SaveData.audio_persistence_path = ProjectSettings.globalize_path(
			_test_audio_save_path)
		SaveData.audio_fallback_persistence_path = ProjectSettings.globalize_path(
			_test_audio_fallback_path)
		SaveData.records_fallback_persistence_path = ProjectSettings.globalize_path(
			"res://_verification/fake_cactus_planet_records.cfg")
		SaveData.best_score = _saved_data["best"]
		SaveData.best_distance_meters = _saved_data["best_distance_meters"]
		SaveData.runs_played = _saved_data["runs"]
		SaveData.total_distance = _saved_data["distance"]
	print("RESULT: %d passed, %d failed" % [_pass, _fail])
	if _fail == 0:
		print("FAKE_CACTUS_EASTER_EGG_REGRESSION: PASS")
	else:
		print("FAKE_CACTUS_EASTER_EGG_REGRESSION: FAIL")
	get_tree().quit(0 if _fail == 0 else 1)
