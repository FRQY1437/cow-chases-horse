extends Node2D
## Isolated real-Horse regression. This scene never instantiates Game/NOMI and
## drives the shipped Player scene's physics at a deterministic 60 Hz.
## Optional real OpenGL capture: -- --capture-stoppedhorse

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const DT := 1.0 / 60.0
const IDLE_0 := "res://assets/sprites/char/horse_idle_0.png"
const RUN_PREFIX := "res://assets/sprites/char/horse_run_"
const JUMP := "res://assets/sprites/char/horse_jump.png"
const FALL := "res://assets/sprites/char/horse_fall.png"
const DUCK := "res://assets/sprites/char/horse_duck.png"
const HIT := "res://assets/sprites/char/horse_hit.png"

var player: PlayerHorse
var control: PlayerHorse
var _passed := 0
var _failed := 0


func _ready() -> void:
	player = PLAYER_SCENE.instantiate() as PlayerHorse
	player.name = "StoppedHorse"
	add_child(player)
	control = PLAYER_SCENE.instantiate() as PlayerHorse
	control.name = "RunningControl"
	add_child(control)
	player.set_physics_process(false)
	control.set_physics_process(false)
	control.visible = false
	call_deferred("_run")


func _check(label: String, condition: bool, detail: String = "") -> void:
	if condition:
		_passed += 1
		print("  PASS  ", label, "  ", detail)
	else:
		_failed += 1
		push_error("  FAIL  %s  %s" % [label, detail])


func _texture(horse: PlayerHorse) -> String:
	return horse.sprite.texture.resource_path if horse.sprite.texture != null else ""


func _physics_snapshot(horse: PlayerHorse) -> Dictionary:
	return {
		"position": horse.position, "ground": horse.ground_y,
		"velocity": horse.velocity_y, "feet": horse._feet_y,
		"jumping": horse._jumping, "grounded": horse.is_on_ground(),
		"ducking": horse.is_ducking(), "duck_left": horse.crouch_time_left,
		"suppressed": horse._crouch_suppressed, "alive": horse.is_alive(),
		"controls": horse._controls_enabled, "state": horse.state,
		"height": horse.current_height(), "hitbox": horse.hitbox(),
		"logical_run_frame": horse._run_frame,
	}


func _visual_snapshot(horse: PlayerHorse) -> Dictionary:
	return {
		"physics": _physics_snapshot(horse), "texture": horse.sprite.texture,
		"offset": horse.sprite.offset, "sprite_position": horse.sprite.position,
		"sprite_scale": horse.sprite.scale, "centered": horse.sprite.centered,
		"rig_position": horse.rig.position, "rig_scale": horse.rig.scale,
		"scale_current": horse._scale_current, "scale_target": horse._scale_target,
		"phase": horse._run_anim_phase, "fps": horse._run_animation_fps,
		"stopped": horse.is_visual_stopped(),
	}


func _reset_pair() -> void:
	Input.action_release("crouch")
	Input.action_release("jump")
	for horse in [player, control]:
		horse.revive()
		horse.position.x = 400.0
		horse.set_controls_enabled(true)
		horse.set_world_speed(900.0)
		horse._physics_process(0.0)


func _step_pair(delta: float = DT) -> void:
	player._physics_process(delta)
	control._physics_process(delta)


func _run() -> void:
	print("=== cinematic Horse regression (real Player scene) ===")
	_test_run_cycle_and_explicit_flag()
	_test_stopped_240_frames_and_resume()
	_test_air_and_jump_physics()
	_test_duck_clock_and_hitbox()
	_test_dead_pose_and_physics()
	_test_revive_clears_stop()
	_test_zero_delta_freezes_all_poses()
	Input.action_release("crouch")
	Input.action_release("jump")
	# Allow a presentation frame after the synchronous manual simulation steps.
	await get_tree().process_frame
	print("=== cinematic Horse: %d passed, %d failed ===" % [_passed, _failed])
	if OS.get_cmdline_user_args().has("--capture-stoppedhorse"):
		await _capture_stopped_horse()
	print("CINEMATIC_HORSE_REGRESSION: %s" % ("PASS" if _failed == 0 else "FAIL"))
	get_tree().quit(0 if _failed == 0 else 1)


func _test_run_cycle_and_explicit_flag() -> void:
	_reset_pair()
	player.set_controls_enabled(false)
	player.set_world_speed(0.0)
	var seen: Dictionary = {}
	var baseline_offset := player.sprite.offset
	var stable_run_anchor := true
	for frame in 120:
		player._physics_process(DT)
		seen[_texture(player)] = true
		stable_run_anchor = stable_run_anchor and player.sprite.offset == baseline_offset
	_check("RUN uses all eight textures even with controls=false/world_speed=0",
		seen.size() == 8 and not player.is_visual_stopped(), "textures=%d" % seen.size())
	_check("RUN keeps its shared eight-frame anchor", stable_run_anchor)
	player.set_controls_enabled(true)
	var before := _physics_snapshot(player)
	player.set_visual_stopped(true)
	_check("set_visual_stopped(true) selects idle_0 before another physics tick",
		player.is_visual_stopped() and _texture(player) == IDLE_0)
	_check("stop setter changes no hitbox, velocity, controls or stance clock",
		_physics_snapshot(player) == before)


func _test_stopped_240_frames_and_resume() -> void:
	_reset_pair()
	for frame in 11:
		_step_pair()
	player._squash(Vector2(1.06, 0.94))
	var physics_before := _physics_snapshot(player)
	player.set_visual_stopped(true)
	var texture_before := player.sprite.texture
	var offset_before := player.sprite.offset
	var sprite_position_before := player.sprite.position
	var phase_before := player._run_anim_phase
	var fps_before := player._run_animation_fps
	var stable_texture := _texture(player) == IDLE_0
	var stable_offset := true
	var stable_cadence := true
	var same_physics := _physics_snapshot(player) == physics_before
	for frame in 240:
		# Speed changes still cannot turn a genuine cinematic stop into leg motion.
		var speed := 0.0 if frame < 80 else (900.0 if frame < 160 else 300.0)
		player.set_world_speed(speed)
		control.set_world_speed(speed)
		player.set_visual_stopped(true) # Caller may publish the same flag each step.
		_step_pair()
		stable_texture = stable_texture and player.sprite.texture == texture_before
		stable_offset = stable_offset and player.sprite.offset == offset_before \
			and player.sprite.position == sprite_position_before and player.rig.position == Vector2.ZERO
		stable_cadence = stable_cadence and player._run_anim_phase == phase_before \
			and player._run_animation_fps == fps_before
		same_physics = same_physics and _physics_snapshot(player) == _physics_snapshot(control)
	_check("STOP holds precisely idle_0 texture for all 240 frames", stable_texture)
	_check("STOP sprite offsets/positions never change for all 240 frames", stable_offset,
		"offset=%s" % offset_before)
	_check("STOP never advances run phase or eases run FPS", stable_cadence)
	_check("STOP keeps identical grounded physics and hitboxes to a running control", same_physics)
	var before_clear := _physics_snapshot(player)
	player.set_visual_stopped(false)
	var expected_run: Texture2D = player._frames["run"][int(floor(phase_before)) % 8]
	_check("clearing STOP restores the retained run frame immediately",
		not player.is_visual_stopped() and player.sprite.texture == expected_run
		and player._run_anim_phase == phase_before and player._run_animation_fps == fps_before)
	_check("clearing STOP changes no gameplay state", _physics_snapshot(player) == before_clear)
	var resumed: Dictionary = {}
	for frame in 96:
		_step_pair()
		resumed[_texture(player)] = true
	_check("clearstop resumes the complete run cycle and uninterrupted physics",
		resumed.size() == 8 and player._run_anim_phase > phase_before
		and _physics_snapshot(player) == _physics_snapshot(control), "textures=%d" % resumed.size())


func _test_air_and_jump_physics() -> void:
	_reset_pair()
	player.set_visual_stopped(true)
	player.jump()
	control.jump()
	# Toggle between the jump request and its first physics step: state can still
	# be RUN here, but the physical airborne flags must win over the idle pose.
	player.set_visual_stopped(false)
	player.set_visual_stopped(true)
	control._update_state()
	_check("STOP transition immediately after jump preserves AIR jump pose",
		player.state == PlayerHorse.State.AIR and _texture(player) == JUMP)
	var same_physics := true
	var saw_jump := false
	var saw_fall := false
	var poses_correct := true
	var lowest_feet := player.ground_y
	for frame in 90:
		_step_pair()
		same_physics = same_physics and _physics_snapshot(player) == _physics_snapshot(control)
		lowest_feet = minf(lowest_feet, player.position.y)
		if not player.is_on_ground():
			var expected := JUMP if player.velocity_y < 0.0 else FALL
			poses_correct = poses_correct and _texture(player) == expected
			saw_jump = saw_jump or expected == JUMP
			saw_fall = saw_fall or expected == FALL
	_check("stopped AIR preserves both jump and fall textures", poses_correct and saw_jump and saw_fall)
	_check("STOP does not alter jump impulse/gravity/arc/landing or airborne hitbox",
		same_physics and player.ground_y - lowest_feet > 140.0,
		"rise=%.3f px" % (player.ground_y - lowest_feet))
	_check("landing with STOP still set returns to idle_0", player.is_on_ground()
		and player.is_visual_stopped() and _texture(player) == IDLE_0)


func _test_duck_clock_and_hitbox() -> void:
	_reset_pair()
	player.set_visual_stopped(true)
	Input.action_press("crouch")
	_step_pair()
	var before := _physics_snapshot(player)
	player.set_visual_stopped(false)
	player.set_visual_stopped(true)
	_check("STOP transitions preserve grounded DUCK pose, hitbox and remaining timer",
		_texture(player) == DUCK and player.state == PlayerHorse.State.DUCK
		and _physics_snapshot(player) == before and player.hitbox().size == Vector2(20.0, 25.0))
	var same_physics := true
	var kept_duck_pose := true
	var duck_steps := 1
	for frame in 89:
		_step_pair()
		same_physics = same_physics and _physics_snapshot(player) == _physics_snapshot(control)
		if player.is_ducking():
			duck_steps += 1
			kept_duck_pose = kept_duck_pose and _texture(player) == DUCK
	_check("STOP never replaces DUCK texture while crouching", kept_duck_pose)
	_check("STOP does not freeze/refill the original 1.5-second crouch clock",
		same_physics and duck_steps == 89 and not player.is_ducking()
		and player.crouch_time_left == 0.0 and player._crouch_suppressed,
		"duck_steps=%d" % duck_steps)
	_check("expired held DUCK returns to idle_0 while STOP remains set", _texture(player) == IDLE_0)
	Input.action_release("crouch")
	_step_pair()
	Input.action_press("crouch")
	_step_pair()
	_check("STOP leaves release/repress crouch rearming intact", player.is_ducking()
		and _texture(player) == DUCK and _physics_snapshot(player) == _physics_snapshot(control))
	Input.action_release("crouch")
	_step_pair()


func _test_dead_pose_and_physics() -> void:
	_reset_pair()
	player.set_visual_stopped(true)
	player.die(&"cinematic_horse_regression")
	control.die(&"cinematic_horse_regression")
	var before := _physics_snapshot(player)
	player.set_visual_stopped(false)
	player.set_visual_stopped(true)
	_check("STOP transitions preserve DEAD hit pose and death physics",
		_texture(player) == HIT and player.state == PlayerHorse.State.DEAD
		and _physics_snapshot(player) == before)
	var same_physics := true
	var kept_hit_pose := true
	for frame in 60:
		_step_pair()
		same_physics = same_physics and _physics_snapshot(player) == _physics_snapshot(control)
		kept_hit_pose = kept_hit_pose and _texture(player) == HIT
	_check("STOP never replaces DEAD texture", kept_hit_pose)
	_check("STOP does not alter death gravity/drift/hitbox", same_physics)


func _test_revive_clears_stop() -> void:
	player.set_visual_stopped(true)
	player.revive()
	_check("revive clears a stale cinematic STOP and restores run_0 immediately",
		not player.is_visual_stopped() and player.state == PlayerHorse.State.RUN
		and _texture(player) == RUN_PREFIX + "0.png" and player._run_anim_phase == 0.0)
	var seen: Dictionary = {}
	for frame in 120:
		player._physics_process(DT)
		seen[_texture(player)] = true
	_check("revived horse resumes all eight RUN frames", seen.size() == 8)
	player.set_visual_stopped(true)
	player.revive() # A restart may revive an alive stopped horse, not only a corpse.
	_check("alive restart also clears STOP immediately", not player.is_visual_stopped()
		and _texture(player) == RUN_PREFIX + "0.png")


func _assert_zero_delta(label: String) -> void:
	var before := _visual_snapshot(player)
	var frozen := true
	for frame in 120:
		player._physics_process(0.0)
		frozen = frozen and _visual_snapshot(player) == before
	_check("zero-delta pause freezes " + label + " visuals and physics", frozen)


func _test_zero_delta_freezes_all_poses() -> void:
	_reset_pair()
	for frame in 7:
		player._physics_process(DT)
	_assert_zero_delta("RUN")
	player.set_visual_stopped(true)
	player._squash(Vector2(0.96, 1.04))
	player._physics_process(DT)
	_assert_zero_delta("STOP idle_0 including pending squash")
	player.jump()
	for frame in 7:
		player._physics_process(DT)
	_assert_zero_delta("AIR")
	Input.action_press("crouch")
	player._physics_process(DT)
	_assert_zero_delta("DUCK timer")
	Input.action_release("crouch")
	player.die(&"cinematic_horse_regression")
	player._physics_process(DT)
	_assert_zero_delta("DEAD")


func _capture_stopped_horse() -> void:
	_reset_pair()
	player.set_visual_stopped(true)
	for frame in 240:
		player._physics_process(DT)
	var title := Label.new()
	title.position = Vector2(40.0, 48.0)
	title.text = "STOPPED HORSE - idle_0, fixed legs / 240 frames"
	title.add_theme_font_size_override("font_size", 23)
	title.modulate = Color(0.14, 0.20, 0.29)
	add_child(title)
	queue_redraw()
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var path := "res://_verification/source-stoppedhorse.png"
	var error := get_viewport().get_texture().get_image().save_png(path)
	_check("source OpenGL stoppedhorse PNG capture", error == OK, path)


func _draw() -> void:
	draw_rect(Rect2(0.0, 470.0, 800.0, 130.0), Color(0.56, 0.66, 0.51))
	draw_line(Vector2(0.0, 470.0), Vector2(800.0, 470.0), Color(0.25, 0.34, 0.23), 2.0)
