extends Node
## Real-render captures of a deterministic input-driven battle, not human play.
## Arena ENTRY ONLY uses the historical mileage/speed fixture, skipping road/countdown.
## Intro + all three battle stages + nine goose impacts + victory are production
## movement/collisions driven ONLY by original jump/crouch, never phase/hit/heart edits.
## Optional --capture-road-poses adds explicitly labelled post-victory art fixtures.
const DT := 1.0 / 60.0
const REQUIRED: Array[String] = ["stopped_horse_intro", "stopped_horse_intro_later",
	"big_goose", "neck_lock", "neck_strike", "dive_warning_line",
	"dive_warning_line_upper", "dive_warning_line_lower", "upper_dive_head",
	"upper_dive_duck", "cow_arrow_pending", "cow_arrow_live", "cow_arrow_passed",
	"difficulties_locked", "rescue_launch", "rescue_team", "rescue_ambulance"]
var main: Node
var capture_failed := false
var checks := 0
var captured: Dictionary = {}
var intro_idle_texture: Texture2D
var intro_idle_transform := Transform2D.IDENTITY
var cinematic_idle_texture: Texture2D
var cinematic_idle_transform := Transform2D.IDENTITY


func _ready() -> void:
	_capture.call_deferred()


func _check(ok: bool, label: String) -> void:
	checks += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])
	if not ok:
		capture_failed = true
		push_error(label)


func _freeze_callbacks() -> void:
	# Fixed-step playback must not sneak in live movement during screenshot awaits.
	main.set_process(false)
	main.set_physics_process(false)
	main.world.set_physics_process(false)
	main.player.set_physics_process(false)
	main.hud.set_process(false)
	main.fx.set_process(false)
	main.sky.set_process(false)
	main.scenery.set_process(false)
	main.ground.set_process(false)
	for child in main.world.obstacles.get_children():
		if child is Obstacle:
			child.set_physics_process(false)


func _shot(label: String, provenance: String = "input_driven_battle") -> void:
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	var path := "res://_verification/challenge_%s.png" % label
	_check(image.save_png(path) == OK, "OpenGL screenshot saved: %s" % path)
	var b: Node = main.boss
	var snapshot := {"provenance": provenance, "path": path,
		"phase": b.phase, "subphase": b.subphase, "action": b.action,
		"action_left": b.action_left, "lane": b.attack_lane,
		"battle_time": b.battle_time, "hearts": main.hearts,
		"cow_hits": b.cow_hits_total, "cow_x": main.world._cow_x,
		"cow_eta_text": main.hud.cow_warning.text,
		"cow_arrow_visible": main.hud.cow_arrow.visible,
		"charge_progress": b.charge_progress(), "dive_warning_y": b.dive_warning_y(),
		"dive_head": str(b.dive_head_position()), "attack_box": str(b.attack_box()),
		"goose_body_box": str(b.body_hitbox()), "goose_scale": b.GOOSE_SCALE,
		"horse_grounded": main.player.is_on_ground(), "horse_duck": main.player.is_ducking(),
		"horse_stopped": main.player.is_visual_stopped(),
		"horse_pose": main.player._state_name(),
		"horse_texture": main.player.sprite.texture.resource_path,
		"horse_transform": str(main.player.rig.transform), "image_size": str(image.get_size())}
	captured[label] = snapshot
	print("CAPTURED %s %s" % [path, JSON.stringify(snapshot)])


func _step() -> void:
	main.world._physics_process(DT)
	for child in main.world.obstacles.get_children():
		if child is Obstacle and child.is_active():
			child._physics_process(DT)
	main.player._physics_process(DT)
	var hearts_before: int = main.hearts
	main._physics_process(DT)
	main._process(DT)
	main.hud._process(DT)
	# Presentation uses the same fixed delta; freeze all callbacks again below.
	main.sky._process(DT)
	main.scenery._process(DT)
	main.ground._process(DT)
	if main.hearts < hearts_before:
		print("[visual-hurt] t=%.3f phase=%d-%d action=%s lane=%d left=%.3f horse=%s reason=%s" % [
			main.boss.battle_time, main.boss.phase, main.boss.subphase, main.boss.action,
			main.boss.attack_lane, main.boss.action_left, main.player.hitbox(), main.challenge_events[-1]])
	_freeze_callbacks()


func _capture_live_states() -> void:
	var b: Node = main.boss
	var p: PlayerHorse = main.player
	var labels: Array[String] = []
	# Story beat: the goose LIES at 2000 m and the HORSE runs in to bump it.
	if b.phase == 0 and b.action == "intro_approach" and b.action_left < 0.8:
		if not captured.has("stopped_horse_intro"):
			intro_idle_texture = p.sprite.texture
			intro_idle_transform = p.rig.transform
			_check(b.goose_position == b.HOME and b.intro_horse_running() and not p.is_visual_stopped(),
				"story intro keeps the goose lying at 2000 m while the horse runs in  [goose=%s home=%s running=%s stopped=%s x=%.1f]" % [
					b.goose_position, b.HOME, b.intro_horse_running(), p.is_visual_stopped(), p.position.x])
			labels.append("stopped_horse_intro")
		elif b.action_left < 0.35 and not captured.has("stopped_horse_intro_later"):
			_check(b.goose_position == b.HOME,
				"intro 0.5 seconds later still has the goose in the same spot, only the horse moved")
			labels.append("stopped_horse_intro_later")
	if b.phase == 1 and b.action == "feather_warning" and b.action_left > 0.30:
		labels.append("big_goose")
	if b.phase == 1 and b.feathers.size() > 0:
		labels.append("battle")
	# Window follows the real 1.5s warning: sample while it is still queued and
	# clearly counting down, never on the final frame before the cow spawns.
	if b.cow_pending and b.cow_warning_left < 1.2 and b.cow_warning_left > 0.6:
		if not captured.has("cow_arrow_pending"):
			_check(main.hud.cow_arrow.visible and main.hud.cow_warning.text == b.cow_warning_text()
				and main.hud.cow_warning.text.ends_with("s")
				and main.hud.cow_arrow_seconds() > b.cow_warning_left,
				"pending left-arrow time includes delayed spawn PLUS real AIM/SPRINT travel")
		labels.append("cow_arrow_pending")
	if b.cow_in_flight and not b.cow_crossed_horse and main.world._cow_x > 145.0 \
			and main.world._cow_x < 250.0 and main.hud.cow_arrow.visible:
		if not captured.has("cow_arrow_live"):
			_check(main.hud.cow_warning.text == b.cow_warning_text()
				and main.hud.cow_arrow_seconds() > 0.0 and not b.cow_pending,
				"regular cow is really live and left arrow still shows honest remaining arrival time")
		labels.append("cow_arrow_live")
	if b.cow_in_flight and b.cow_crossed_horse:
		if not captured.has("cow_arrow_passed"):
			_check(not main.hud.cow_arrow.visible and main.hud.cow_warning.text.is_empty()
				and main.world.cow_active(), "arrival arrow disappears after horse passage while cow continues to Nomi")
		labels.append("cow_arrow_passed")
	if b.phase == 2 and b.action == "neck_lock" and b.action_left < 0.45:
		if not captured.has("neck_lock"):
			_check(b.heavy_warning_state() == "locked" and b.charge_progress() > 0.55
				and b.neck_warning_y() == b._lane_y() and b.dive_warning_y() < 0.0,
				"neck lock shows its own real charge bar and locked route line, no dive bar")
		labels.append("neck_lock")
	if b.phase == 2 and b.action == "neck_strike" and b.neck_extension > 180.0:
		labels.append("neck_strike")
	if b.phase == 3 and b.subphase == 1 and b.action == "feather_warning" and b.action_left < 0.2:
		labels.append("phase3")
	if b.action == "dive_warning" and b.action_left < 0.65 and b.action_left > 0.35:
		var lane_label := "dive_warning_line_upper" if b.attack_lane == 0 else "dive_warning_line_lower"
		if not captured.has(lane_label):
			_check(b.charge_progress() < 0.0 and b.dive_warning_y() == (380.0 if b.attack_lane == 0 else 450.0),
				"%s selects the true 380/450 head lane and NEVER a dive charge bar" % lane_label)
		labels.append("dive_warning_line")
		labels.append(lane_label)
	if b.action == "dive" and b.attack_lane == 0:
		var head: Vector2 = b.dive_head_position()
		if head.x > 440.0 and head.x < 485.0:
			if not captured.has("upper_dive_head"):
				_check(is_equal_approx(head.y, 380.0) and b.attack_box().size.is_equal_approx(Vector2(93, 27)),
					"real scaled upper-dive head is y380 and exposes its 93x27 X-sweep collider")
			labels.append("upper_dive_head")
		if head.x > 350.0 and head.x < 390.0 and p.is_ducking() and p.is_on_ground():
			if not captured.has("upper_dive_duck"):
				_check(is_equal_approx(head.y, 380.0) and main.hearts == 5,
					"only actual grounded timed duck safely clears head-height upper dive without losing hearts")
			labels.append("upper_dive_duck")
	for feather in b.feathers:
		var point: Vector2 = feather["position"]
		if int(feather["lane"]) == 0 and point.x > 455.0 and point.x < 480.0 \
				and p.is_on_ground() and not p.is_ducking():
			labels.append("high_feather_head")
		if int(feather["lane"]) == 0 and point.x > 360.0 and point.x < 460.0 and p.is_ducking():
			labels.append("duck_pose")
	# The finale now remains in one fixed shot through launch, stretcher rescue and
	# ambulance departure. Capture each key visual beat from the real route.
	if b.is_cinematic():
		if b.action == "rescue_launch" and b.goose_position.y < b.GROUND_Y - 120.0 \
				and not captured.has("rescue_launch"):
			_check(not p.visible and main.state == main.State.RESCUE,
				"launch immediately locks and hides the gameplay horse")
			labels.append("rescue_launch")
		elif b.action == "rescue_load" and b.action_left < b.RESCUE_LOAD * 0.55 \
				and not captured.has("rescue_team"):
			labels.append("rescue_team")
		elif b.action == "rescue_depart" and b.action_left < b.RESCUE_DEPART * 0.72 \
				and not captured.has("rescue_ambulance"):
			labels.append("rescue_ambulance")
	for label in labels:
		if not captured.has(label):
			await _shot(label)


func _capture_road_pose(mode: int) -> void:
	# Explicit isolated ART fixture AFTER victory, never evidence for the battle.
	Input.action_release("crouch")
	main.choose_mode(mode)
	main._apply_state(main.State.RUNNING)
	main.hud.set_countdown(0)
	main.world._director.planning_enabled = false
	main.world._cow_next_at = 99999.0
	main.world._spawn(Obstacle.Kind.FLYING_COW, 500.0)
	_freeze_callbacks()
	_step()
	await _shot("focus_road_flying_cow_%s" % ("endless" if mode == 0 else "challenge"), "post_victory_art_fixture")
	Input.action_press("crouch")
	for frame in 2:
		_step()
	await _shot("focus_road_duck_pose_%s" % ("endless" if mode == 0 else "challenge"), "post_victory_art_fixture")
	Input.action_release("crouch")


func _capture() -> void:
	_check(DisplayServer.get_name() != "headless", "visual acceptance uses real OpenGL rendering")
	if DisplayServer.get_name() == "headless":
		get_tree().quit(1)
		return
	_check(DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://_verification")) == OK,
		"capture directory exists")
	SaveData.persistence_path = "res://_verification/challenge_visual_save.cfg"
	SaveData.audio_persistence_path = "res://_verification/challenge_visual_audio.cfg"
	SaveData.auto_pause_on_focus_loss = false
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	_freeze_callbacks()
	main.title._on_start_pressed()
	await get_tree().create_timer(0.3).timeout
	await _shot("modes", "title_mode_selection")
	SaveData.hardcore_unlocked = false
	main.title.select_mode(1)
	await get_tree().create_timer(0.2).timeout
	await _shot("difficulties_locked", "title_challenge_difficulty_selection")
	main.choose_mode(1)
	main._apply_state(main.State.RUNNING)
	main.hud.set_countdown(0)
	# Historical arena-entry fixture ONLY: mileage and initial speed placement.
	# Both natural kilometre rewards and begin_intro still come from real Main.
	main.world.distance = 2000.0 * WorldScroller.PIXELS_PER_METER
	main._physics_process(DT)
	main.boss.rng.seed = 1701
	main.world.speed = 900.0
	_freeze_callbacks()
	print("CHALLENGE_VISUAL_PROVENANCE: source Main; arena ENTRY fixture mileage=2000/start speed=900/countdown bypass; natural Intro, all 3 stages, 7 physical cow-goose hits; ONLY original jump/crouch inputs after entry, no phase edits/hit injection/heart top-up/immunity")
	_check(main.hearts == 5 and main.boss.phase == 0 and not main.invincible_mode
		and main.challenge_events == ["reward_1000", "reward_2000", "intro_2000"],
		"arena entry uses only natural kilometre rewards then the real introduction")
	_check(main.boss.GOOSE_SCALE == 1.5 and main.boss.body_hitbox().size.is_equal_approx(Vector2(132, 88.5))
		and not main.boss.show_hitboxes, "goose art/body are both enlarged 1.5x, no debug collision overlays")
	# Instantiate the parent's current input driver WITHOUT entering its test tree.
	var driver: Node = load("res://tests/challenge_regression.gd").new()
	driver.main = main
	var steps_taken := 0
	for frame in 36000:
		driver._drive_boss()
		_step()
		steps_taken += 1
		await _capture_live_states()
		if main.challenge_won or not main.player.is_alive():
			break
	var route_passed: bool = main.challenge_won and main.state == main.State.GAME_OVER \
		and main.hearts == 5 and main.boss.cow_hits_total == 7 and not main.invincible_mode
	_check(route_passed, "real three-stage Boss battle wins with seven physical goose hits, five hearts and no cheat")
	print("CHALLENGE_VISUAL_ROUTE: %s (arena-entry fixture; %.1fs fixed-step, hearts=%d, real goose hits=%d, gap releases=%d, events=%s)" % [
		"PASS" if route_passed else "FAIL", steps_taken * DT, main.hearts, main.boss.cow_hits_total,
		driver.driver_duck_gap_releases, main.challenge_events])
	if main.challenge_won:
		await get_tree().create_timer(0.5).timeout
		await _shot("result")
	else:
		await _shot("route_failed_no_victory", "failed_battle_not_victory")
	for required in REQUIRED:
		_check(captured.has(required), "input-driven battle includes required capture: %s" % required)
	if route_passed and "--capture-road-poses" in OS.get_cmdline_user_args():
		await _capture_road_pose(0)
		await _capture_road_pose(1)
	var manifest := FileAccess.open("res://_verification/challenge_visual_capture_manifest.json", FileAccess.WRITE)
	_check(manifest != null, "visual provenance/capture manifest opened")
	if manifest != null:
		manifest.store_string(JSON.stringify({"route_passed": route_passed, "entry": "mileage/speed arena fixture",
			"steps": steps_taken, "captures": captured}, "\t"))
		manifest.close()
	driver.free()
	Input.action_release("crouch")
	main._apply_state(main.State.TITLE)
	main.free()
	await get_tree().process_frame
	print("CHALLENGE_VISUAL: %s (%d checks; %d captures)" % ["FAIL" if capture_failed else "PASS", checks, captured.size()])
	get_tree().quit(1 if capture_failed else 0)
