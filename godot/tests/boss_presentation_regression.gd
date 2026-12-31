extends Node
## Focused production-collision/ETA/intro assertions, not an injected full route.
const DT := 1.0 / 60.0
var main: Node
var checks := 0
var failures: Array[String] = []

func _ready() -> void:
	_run.call_deferred()

func _check(ok: bool, text: String) -> void:
	checks += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", text])
	if not ok:
		failures.append(text)

func _fresh() -> void:
	Input.action_release("crouch")
	main.choose_mode(1)
	main._apply_state(main.State.RUNNING)
	main.set_process(false)
	main.set_physics_process(false)
	main.world.set_physics_process(false)
	main.player.set_physics_process(false)
	main.world.distance = 2000.0 * WorldScroller.PIXELS_PER_METER
	main._tick_challenge_progress()

func _arena() -> void:
	_fresh()
	main.boss._enter_phase(1)
	main.boss._set_action("rest", 20.0)
	main.world.dismiss_cow()

func _posture(name: String) -> void:
	var p: PlayerHorse = main.player
	Input.action_release("crouch")
	p._crouch_suppressed = false
	p._crouching = name == "duck"
	p.crouch_time_left = 1.0 if p._crouching else 0.0
	p._jumping = name in ["ascent", "apex", "descent", "duck_jump"]
	p._on_ground = not p._jumping
	p._feet_y = 470.0 if p._on_ground else (460.0 if name == "duck_jump" else 270.0)
	p.velocity_y = -300.0 if name in ["ascent", "duck_jump"] else (300.0 if name == "descent" else 0.0)
	p._sync_position()
	p._update_state()
	p._apply_visual(0.0)

func _dive(lane: int, x: float, delta: float = DT) -> void:
	var b: Node = main.boss
	b.attack_lane = lane
	b._set_action("dive", b.DIVE_SECONDS)
	b.action_left = b.DIVE_SECONDS * (x - 160.0) / 600.0
	b.goose_position = Vector2(x, b._dive_base_y())
	b.step(delta, main.player, main.world)

func _run() -> void:
	SaveData.persistence_path = "res://_verification/boss_presentation_save.cfg"
	SaveData.audio_persistence_path = "res://_verification/boss_presentation_audio.cfg"
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	_arena()
	var b: Node = main.boss
	_check(b.GOOSE_SCALE == 1.5 and b.body_hitbox().size.is_equal_approx(Vector2(132, 88.5)),
		"goose art and actual moving torso scale up fifty percent together")
	_check(main.player.position.x == b.HORSE_X and b.HORSE_X == RoadModules.PLAYER_X \
		and RoadModules.PLAYER_X == 360.0 and b.HOME.x == 710.0,
		"goose moved right and the horse moved left by the requested offset  [horse=%.1f home=%.1f]" % [main.player.position.x, b.HOME.x])
	_check(b.planned_contact_count() >= 2 and b.rest_warning_seconds() == 1.5
		and b.NECK_TRACK_FIRST + b.NECK_LOCK_FIRST > b.NECK_TRACK_FAMILIAR + b.NECK_LOCK_FAMILIAR
		and b.BUMP_STUN < 1.0 and b.PHASE_TRANSITION <= 2.0,
		"the encounter keeps short authored sentences with longer first-time heavy reads")
	_check(b.COW_WARNING == 1.5 and b.rest_warning_seconds() == 1.5,
		"the rest cow warning is the requested 1.5 seconds")
	for lane in [0, 1]:
		b.attack_lane = lane
		b._start_dive_attack(0.0, 0.9)
		_check(b.charge_progress() < 0.0 and b.heavy_warning_state() == "locked"
			and b.dive_warning_y() == (380.0 if lane == 0 else 450.0),
			"lane%d has only a real future head-height warning line" % lane)
		b._tick_action(0.45, main.player.hitbox(), main.player.hitbox(), true)
		_check(b.charge_progress() < 0.0 and b.dive_warning_y() == b._lane_y(),
			"warning line stays selected at half-windup, no dive bar")
		b._tick_action(0.5, main.player.hitbox(), main.player.hitbox(), true)
		_check(b.dive_warning_y() < 0.0 and absf(b.dive_head_position().y - b._lane_y()) < 0.0001,
			"warning ends exactly when scaled flying head lands on its attack lane")
	b.attack_lane = 0
	b._start_neck_attack(b.NECK_TRACK_FIRST, b.NECK_LOCK_FIRST)
	_check(b.charge_progress() == 0.0 and b.heavy_warning_state() == "preparing"
		and b.dive_warning_y() < 0.0 and b.neck_warning_y() < 0.0,
		"neck preparation shows its own charge bar and hides the locked route")
	_check(b.neck_flush() == 0.0, "neck head starts unflushed while it is only preparing")
	b._tick_action(b.NECK_TRACK_FIRST, main.player.hitbox(), main.player.hitbox(), true)
	# The locked tell must span the WHOLE play area: it marks a dangerous HEIGHT, so
	# shortening it to start at the goose (x710) left only a ~74 px corner stub and
	# destroyed the read. Assert the geometry the renderer actually uses.
	_check(b.WARNING_LINE_LEFT <= 16.001 and b.WARNING_LINE_RIGHT >= 783.999
		and b.WARNING_LINE_RIGHT - b.WARNING_LINE_LEFT >= 700.0,
		"the locked lane tell spans the full play width, not a corner stub  [%.0f..%.0f = %.0f px]" % [
			b.WARNING_LINE_LEFT, b.WARNING_LINE_RIGHT,
			b.WARNING_LINE_RIGHT - b.WARNING_LINE_LEFT])
	_check(b.WARNING_LINE_RIGHT > b.HOME.x + 60.0,
		"the tell extends well past the goose's own position toward the player")
	_check(b.action == "neck_lock" and b.heavy_warning_state() == "locked"
		and b.neck_warning_y() == b.UPPER_Y,
		"neck lock publishes the real selected lane as a world-space warning line")
	var mid_flush: float = b.neck_flush()
	b._tick_action(b.NECK_LOCK_FIRST * 0.9, main.player.hitbox(), main.player.hitbox(), true)
	var late_flush: float = b.neck_flush()
	_check(mid_flush > 0.1 and late_flush > mid_flush and late_flush <= 1.0,
		"neck head reddens progressively across track and lock  [mid=%.3f late=%.3f]" % [mid_flush, late_flush])
	b._set_action("rest", 1.0)
	_check(b.neck_flush() == 0.0 and b.heavy_warning_state().is_empty(),
		"leaving the wind-up clears the flush and the warning state completely")
	_check(absf((b.NECK_TRACK_FIRST + b.NECK_LOCK_FIRST) - 2.0) < 0.0001,
		"first-time neck read keeps the original two-second total wind-up")
	_check(b.NECK_STRIKE < 0.16 and b.NECK_STRIKE > 0.0
		and b.NECK_RETRACT < 0.24 and b.NECK_RETRACT > 0.0,
		"post-charge strike and recovery are faster than before  [strike=%ss retract=%ss]" % [
			b.NECK_STRIKE, b.NECK_RETRACT])
	_check(absf(b.NECK_STRIKE_TOTAL - (b.NECK_STRIKE + b.NECK_RETRACT)) < 0.00001,
		"strike total is the real out-and-back time")
	var shakes: Array = []
	b.strike_shake_requested.connect(func(strength: float, duration: float):
		shakes.append([strength, duration]))
	var accents: Array[String] = []
	b.accent_requested.connect(func(kind: String): accents.append(kind))
	var cow_impacts := 0
	b.cow_impact_requested.connect(func(): cow_impacts += 1)
	# The accent belongs to the LAST attack of a real sentence, so install one.
	b._enter_phase(2)
	# This is a synthetic plan swap: drop the previous passage's predicted contact so
	# the focused probe measures the strike, not the spacing gate (asserted elsewhere).
	b._last_danger_contact_at = -1000.0
	b._last_danger_lane = -1
	b.set_plan([{"accent_last": true, "attacks": [
		{"kind": "neck", "lane": 1, "track": b.NECK_TRACK_FIRST,
			"lock": b.NECK_LOCK_FIRST, "shake": b.NECK_ACCENT_SHAKE,
			"following_gap": 0.12}]}])
	_check(b.action == "neck_track" and shakes.is_empty(),
		"the preparation itself never shakes the camera  [action=%s]" % b.action)
	# Drive the real clocks frame by frame: track and lock are separate fixed reads.
	var strike_guard := 0
	while b.action in ["neck_track", "neck_lock"] and strike_guard < 400:
		b._tick_action(DT, main.player.hitbox(), main.player.hitbox(), true)
		strike_guard += 1
	_check(b.action == "neck_strike" and shakes.size() == 1 and shakes[0][0] > 0.0
		and shakes[0][1] > 0.0 and accents == ["neck"],
		"the head lunge fires exactly one restrained accent camera kick, at the strike  [action=%s frames=%d shakes=%d accents=%s]" % [
			b.action, strike_guard, shakes.size(), str(accents)])
	b._tick_action(b.NECK_STRIKE, main.player.hitbox(), main.player.hitbox(), true)
	_check(shakes.size() == 1, "the recovery does not shake again")
	_check(cow_impacts == 0, "sentence accents never consume the separate cow payoff signal")
	for posture in ["stand", "ascent", "apex", "descent", "duck_jump", "duck"]:
		_arena()
		_posture(posture)
		_dive(0, 550.0)
		_check(main.hearts == (5 if posture == "duck" else 4), "upper dive actual X contact: %s" % posture)
		_check(absf(b.dive_head_position().y - 380.0) < 0.0001, "scaled upper goose head is level with horse head y380")
	for x in [760.0, 240.0]:
		_arena()
		_posture("apex")
		_dive(0, x)
		_check(main.hearts == 5, "upper dive cannot hurt distant X=%.0f just because player jumped" % x)
	_arena()
	_posture("stand")
	_dive(0, 760.0, 0.65)
	_check(main.hearts == 4, "upper dive still catches a one-step fast pass across the horse")
	for posture in ["stand", "duck", "apex"]:
		_arena()
		_posture(posture)
		_dive(1, 550.0)
		_check(main.hearts == (5 if posture == "apex" else 4), "lower dive retains real 2D jump-dodge: %s" % posture)
	# Every real bump plays a short comedy knock-back and then closes the round.
	for stage in [[1, 0], [2, 0], [3, 1], [3, 2]]:
		_arena()
		b._enter_phase(stage[0])
		if stage[0] == 3:
			b.subphase = stage[1]
			b._start_cycle()
		var origin: Vector2 = b.goose_position
		var phase_before: int = b.phase
		var sub_before: int = b.subphase
		b._finish_cow(true)
		_check(b.is_bump_stunned() and absf(b.action_left - b.BUMP_STUN) < 0.0001 \
			and b.BUMP_STUN < 1.0 and b.goose_position == origin \
			and b.phase == phase_before and b.subphase == sub_before,
			"stage %d-%d bump starts a short stagger without advancing the stage" % [stage[0], stage[1]])
		var knocked := false
		var stagger_frames := 0
		while b.is_bump_stunned() and stagger_frames < 200:
			var before_x: float = b.goose_position.x
			b.step(DT, main.player, main.world)
			knocked = knocked or b.goose_position.x > before_x + 6.0
			stagger_frames += 1
		_check(knocked, "stage %d-%d bump visibly knocks the goose back" % [stage[0], stage[1]])
		for frame in 30:
			if not b.is_bump_stunned() and b.action != "bump_recover":
				break
			b.step(DT, main.player, main.world)
		_check(b.goose_position == origin, "stage %d-%d goose returns to exactly its own spot" % [stage[0], stage[1]])
	# The seventh hit (phase 3-3) is the launch, not an ordinary stagger.
	_arena()
	b._enter_phase(3)
	b.subphase = 3
	b._start_cycle()
	b._finish_cow(true)
	_check(b.is_cinematic() and not b.is_bump_stunned(),
		"the final blow is the cow launch itself, never an ordinary stagger")
	# Exact production chaser motion, constant speeds: timer covers pending+AIM+SPRINT.
	for speed in [300.0, 900.0, 1500.0]:
		_arena()
		main.world.speed = speed
		b._update_cow_approach(main.world)
		b._enter_rest()
		b._update_cow_approach(main.world)
		var forecast: float = b.cow_approach_left
		_check(absf(forecast - b.COW_WARNING - b.cow_travel_seconds(-WorldScroller.COW_WIDTH, speed)) < 0.0001,
			"arrow%.0f includes the full rest warning and true approach travel" % speed)
		var elapsed := 0.0
		var seen_live := false
		var last_eta: float = forecast
		var monotone := true
		for frame in 400:
			main.world._tick_cow(DT)
			main.player._physics_process(DT)
			b.step(DT, main.player, main.world)
			elapsed += DT
			if b.cow_approach_left >= 0.0:
				monotone = monotone and b.cow_approach_left <= last_eta + 0.00001
				last_eta = b.cow_approach_left
			if main.world.cow_active():
				seen_live = seen_live or (b.cow_warning_text().ends_with("s") and main.hud.cow_arrow.visible)
			if main.hearts < 5:
				break
		_check(seen_live and monotone, "arrival arrow continues and decreases honestly after actual spawn")
		_check(absf(elapsed - forecast) <= DT * 2.1 and main.hearts == 4,
			"arrival forecast matches real horse contact within two fixed steps (%.3f / %.3f)" % [forecast, elapsed])
		_check(b.cow_warning_text().is_empty() and not main.hud.cow_arrow.visible,
			"arrow disappears when the cow actually reaches the horse")
	_arena()
	b._enter_rest()
	b._update_cow_approach(main.world)
	b._publish_status()
	var saved_eta: float = b.cow_approach_left
	var saved_warning: float = b.cow_warning_left
	main._apply_state(main.State.PAUSED)
	for frame in 90:
		b.step(DT, main.player, main.world)
	_check(b.cow_approach_left == saved_eta and b.cow_warning_left == saved_warning
		and saved_warning == b.COW_WARNING and b.COW_WARNING == 1.5,
		"pause freezes both arrival countdown and the rest's 1.5s spawn schedule")
	main._apply_state(main.State.RUNNING)
	_fresh()
	# Story beat: the goose SCROLLS IN from off-screen right to her spot at 2000 m,
	# and the horse runs the last stretch in to ram her.
	#
	# This replaces the old "the goose never moves at all" assertion. The brief asks
	# for a scroll-in entrance instead of a sprite that pops into place already
	# standing there, so the goose now travels on the approach -- and her travel must
	# be one-way, ending exactly on HOME, with the HORSE still the actor that closes
	# the final gap. Both halves are asserted, so "she moves" cannot quietly become
	# "she walks at the horse".
	var goose_home: Vector2 = b.HOME
	var goose_start_x: float = b.goose_position.x
	var goose_monotonic := true
	var goose_prev_x: float = goose_start_x
	var goose_settled := false
	var horse_travelled := false
	var horse_start: float = main.player.position.x
	var intro_frames := 0
	while b.phase == 0 and intro_frames < 300:
		main.player._physics_process(DT)
		b.step(DT, main.player, main.world)
		main.player.position.x = b.intro_horse_x()
		if b.action == "intro_approach":
			# Monotonicity is a property of the ENTRANCE only. The ram that follows
			# deliberately shoves her, so it must not be folded into this check.
			if b.goose_position.x > goose_prev_x + 0.001:
				goose_monotonic = false
		goose_prev_x = b.goose_position.x
		if b.action == "intro_approach" and is_equal_approx(b.goose_position.x, goose_home.x):
			goose_settled = true
		horse_travelled = horse_travelled or main.player.position.x > horse_start + 20.0
		intro_frames += 1
	_check(goose_start_x > WorldScroller.VIEWPORT_WIDTH,
		"the goose starts off-screen right (x=%.1f)" % goose_start_x)
	_check(goose_monotonic,
		"the goose scrolls one-way inward, never backwards (%.1f -> %.1f)" % [
			goose_start_x, goose_prev_x])
	_check(goose_settled,
		"the goose settles exactly on her HOME spot before the ram")
	_check(horse_travelled and b.phase == 1,
		"the horse still runs in to her, never the reverse  [horse_travelled=%s phase=%d]" % [
			horse_travelled, b.phase])
	_check(main.player.position.x == b.HORSE_X, "the horse returns to its own lane once the fight starts")
	var battle_texture: Texture2D = main.player.sprite.texture
	var battle_fixed: bool = true
	for frame in 180:
		main.player._physics_process(DT)
		b.step(DT, main.player, main.world)
		battle_fixed = battle_fixed and main.player.sprite.texture == battle_texture \
			and main.player.is_visual_stopped()
	_check(battle_fixed and main.player.sprite.texture.resource_path.ends_with("horse_idle_0.png"),
		"whole Boss battle waits on the spot instead of cycling the run")
	# A real duck: the key is genuinely held only from here on.
	Input.action_press("crouch")
	main.player._physics_process(DT)
	main.player._physics_process(DT)
	_check(main.player.sprite.texture.resource_path.ends_with("horse_duck.png"),
		"standing wait still shows the real duck pose the player asked for  [%s crouching=%s]" % [main.player.sprite.texture.resource_path, main.player.is_ducking()])
	Input.action_release("crouch")
	main.player._physics_process(DT)
	main.player._physics_process(DT)
	_posture("stand")
	b._begin_cinematic()
	var expected_stages := ["rescue_cow_charge", "rescue_launch", "rescue_landed",
		"rescue_run_in", "rescue_load", "rescue_carry",
		"rescue_ambulance_load", "rescue_depart"]
	var seen_stages: Array[String] = []
	var launch_min_y: float = float(b.goose_position.y)
	var frames := 0
	while not b.finished and frames < 600:
		if b.action not in seen_stages:
			seen_stages.append(b.action)
		b.step_rescue(DT)
		if b.action == "rescue_launch":
			launch_min_y = minf(launch_min_y, b.goose_position.y)
		frames += 1
	_check(launch_min_y < b.GROUND_Y - 250.0,
		"the cow's hit launches Nomi through a broad visible arc  [apex=%.0f]" % launch_min_y)
	_check(seen_stages == expected_stages,
		"rescue proceeds in order from cow impact through ambulance departure  %s" % str(seen_stages))
	_check(get_viewport().canvas_transform == Transform2D.IDENTITY,
		"the fixed rescue shot leaves the result camera at identity")
	_check(b.finished and b._rescue_finished_sent and main.state == main.State.GAME_OVER
		and not main.player.is_visual_stopped() and not main.player.is_arena_pause_latched(),
		"complete rescue opens results once and releases the waiting pose")
	main.start_run()
	_check(not main.player.is_visual_stopped() and not main.player.is_arena_pause_latched(),
		"new run clears both the cinematic stop and the arena wait  [%s/%s]" % [main.player.is_visual_stopped(), main.player.is_arena_pause_latched()])
	main._apply_state(main.State.TITLE)
	main.free()
	await get_tree().process_frame
	await get_tree().process_frame
	print("BOSS_PRESENTATION_REGRESSION: %s (%d checks)" % ["PASS" if failures.is_empty() else "FAIL", checks])
	for message in failures:
		push_error(message)
	get_tree().quit(0 if failures.is_empty() else 1)
