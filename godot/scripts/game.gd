extends Node2D
## Root controller: owns the game-state transitions and the fixed-step rule loop.
##
## Gameplay nodes are PAUSABLE. This node stays ALWAYS so it can receive the
## unpause command, but it never advances world simulation while the tree pauses.

enum State { TITLE, COUNTDOWN, RUNNING, PAUSED, DEATH_FREEZE, RESCUE, GAME_OVER, ASCENSION }
enum RunMode { ENDLESS, CHALLENGE }
enum ChallengeDifficulty { CASUAL, HARDCORE }

const HURT_INVULNERABILITY := 1.2
const CHALLENGE_HEART_LIMIT := 5
const HARDCORE_HEART_LIMIT := 1
var run_mode: RunMode = RunMode.ENDLESS
var challenge_difficulty: ChallengeDifficulty = ChallengeDifficulty.CASUAL
var hearts := 3
var hurt_left := 0.0
var rewarded_kilometers := 0
var challenge_won := false
var hardcore_unlocked_this_run := false
## Challenge music staging. The road BGM fades progressively from 1800 m and is
## fully silent by 1900 m; it then stays silent through the quiet approach, the
## arena run-in and the sleeping-goose beat. It only comes back as the Boss track,
## on the frame the horse actually rams the goose awake
## (`_on_boss_goose_awakened`).
##
## `_road_music_fade` is the authored 1 -> 0 ramp, applied as an independent gain on
## the music player so it composes with (rather than cancels) the pause duck and any
## track switch. `_road_music_silenced` is the latch that records "the ramp has
## reached zero and the track was actually stopped". Both are per run and reset by
## `start_run()`.
var _road_music_fade := 1.0
var _road_music_silenced := false
var _goose_awakened := false
## How long the Boss track waits behind the goose-impact beat before it starts. The
## goose's shout was removed, so nothing now plays in this gap, but the delay is kept
## so the impact still reads as its own beat instead of the music slamming in on it.
const GOOSE_SHOUT_LEAD := 0.55
var _boss_music_pending := false
var _boss_music_at := 0.0
## Bumped on every run start so a shout timer from an earlier run cannot start a
## track inside a later one.
var _boss_music_serial := 0
## Ordered trace of the challenge music staging, kept SEPARATE from
## `challenge_events`: that array is a gameplay/reward ordering trace asserted
## verbatim by several regressions, and folding presentation into it would make
## every one of those assertions depend on audio.
var challenge_music_events: Array[String] = []
var boss: Node2D
## Useful ordering trace: rewards must precede the 2000 m story collision.
var challenge_events: Array[String] = []

const GROUND_Y := 470.0
## The original's `HORSE_X_POSITION = SCREEN_WIDTH // 2 - 20`, so the horse runs
## on the lane centre. Confirmed against the user's gameplay recording.
const PLAYER_X := RoadModules.PLAYER_X  ## 360: the horse moved left for the arena portrait.
const INVINCIBILITY_CHEAT_KEYS := [KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT, KEY_B, KEY_A]
const FAKE_CACTUS_CHEAT_KEY := KEY_KP_5
const BOSS_CHEAT_WORD := "boss"
const BOSS_CHEAT_WORDS := [BOSS_CHEAT_WORD, "boos"]

## The pre-run countdown, in seconds.
const COUNTDOWN_TIME := 1.0
## Wall-clock stamp for the countdown start.
var _countdown_started_at := -1.0
## Wall-clock stamp for the moment a pause began, or -1 when not paused.
##
## The countdown is timed off the wall clock (a delta-driven countdown never
## elapses under `--headless`, where the render delta is effectively zero). Wall
## time does not stop for a pause, so without this the countdown would keep
## running while the pause menu is up and would hand the run straight into
## RUNNING *behind* the pause overlay. Resuming shifts the start stamp by the
## time actually spent paused, which is the same "paused time is not game time"
## rule the world now follows.
var _paused_at := -1.0
## The state to return to when a pause is released.
##
## Pause used to be reachable only from RUNNING and always resumed into RUNNING.
## That silently UPGRADES a countdown or a death beat into a live run, which is a
## state-consistency hole the brief asks to close: resuming must continue the
## state that was paused, not a different one.
var _pause_return: State = State.RUNNING

## How long the death beat holds before the results panel appears.
##
## The panel used to appear on the same frame the horse died, which covered the
## contact that caused it -- the player could not see what hit them. This is a
## short beat that shows WHERE and WHAT killed them, and it can be skipped
## instantly with R, space or a click, so it never becomes a forced animation.
const DEATH_FREEZE_TIME := 0.85
## How long input is ignored on the results panel, so the jump presses from the
## last second of play cannot skip past the results by accident.
const RESTART_GUARD := 0.35
## Hidden progress is per run and never surfaced in the HUD or results.
## Raised threshold lowered 8 -> 5 with the decoy mode swap: decoys now only appear
## in challenge runs, so the number of them a player can meet before dying is
## smaller and the easter egg has to be reachable within it.
const FAKE_CACTUS_EASTER_EGG_TOUCHES := 5
const ASCENSION_DURATION := 2.4
const FAKE_CACTUS_PLANET_SCENE := preload("res://scenes/fake_cactus_planet.tscn")

var state: State = State.TITLE
var invincible_mode := false
var fake_cactus_cheat_mode := false
var _cheat_progress := 0
var _boss_cheat_buffer := ""
var _countdown := 0.0
var _freeze_left := 0.0
## Death location + cause, recorded so the freeze and the panel can mark them.
var _death_pos := Vector2.ZERO
var _death_reason := &""
## Time since the results panel opened; gates the accidental-restart guard.
var _over_time := 0.0
## Wall-clock stamp for the results screen opening (-1 = not started).
var _over_started_at := -1.0
## True once a restart is allowed (i.e. the guard window has passed).
var _restart_armed := false
## Private per-run edge counter: one count per continuous contact episode with any
## active fake cactus, independent of whether ordinary collision immunity applies.
var _fake_cactus_touch_count := 0
var _touching_fake_cactus := false
var _fake_cactus_easter_egg_ready := false
var _ascension_started_at := -1.0
var _ascension_origin := Vector2.ZERO
var _ascension_transition_requested := false
var _ascension_effect: Node2D
## ASCENSION owns a held field, not just a stopped World callback. Remember exact
## node modes so interrupting the flight cannot leave the next run frozen.
var _ascension_field_frozen := false
var _ascension_process_modes: Dictionary = {}
var _ascension_tree_was_paused := false
var _ascension_a11y_was_frozen := false
var _ascension_freeze_serial := 0

@onready var world: WorldScroller = $World
@onready var player: PlayerHorse = $World/Player
@onready var sky: SkyBackdrop = $Sky
@onready var scenery: ParallaxScenery = $Scenery
@onready var ground: ScrollingGround = $Ground
@onready var fx: FxLayer = $Fx
@onready var hud: CanvasLayer = $HUD
@onready var title: CanvasLayer = $Title
@onready var pause_panel: CanvasLayer = $PausePanel
@onready var gameover: CanvasLayer = $GameOver

## Set from the command line by the capture harness.
var auto_play := false
var _auto_time := 0.0
var _auto_jump_cooldown := 0.0
var _auto_jump_release := 0.0
## `--build-info` makes the SHIPPED executable report which build it is.
##
## Verifying the sources proves nothing about the exe the player actually runs --
## that was the whole failure mode here. This flag is what lets the packaged
## executable be interrogated directly.
var _dump_build := false
## `--pad-probe` logs the live controller input layer beside the executable so the
## shipped program can report what it actually receives from a real gamepad.
var _pad_probe := false
var _pad_probe_file: FileAccess = null
## Temporary diagnostics for the packaged chaser audit. Enabled only with
## `--cow-probe`; writes the live exported-runtime state beside the executable.
var _cow_probe_file: FileAccess = null
var _cow_probe_marker: ColorRect = null
var _cow_probe_clock := 0.0


func _ready() -> void:
	randomize()
	# Run after PAUSABLE gameplay children in each physics tick. Collisions then
	# see their final fixed-step positions rather than render-frame snapshots.
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_physics_priority = 100

	world.ground_y = GROUND_Y
	world.player = player
	ground.ground_y = GROUND_Y
	ground.viewport_width = 800.0
	fx.ground_y = GROUND_Y
	player.ground_y = GROUND_Y

	Events.player_died.connect(_on_player_died)
	Events.cow_caught_player.connect(_on_cow_caught)
	title.connect("start_requested", start_run)
	title.connect("mode_selected", choose_mode)
	title.connect("challenge_difficulty_selected", choose_challenge_difficulty)
	title.connect("settings_closed", _on_title_settings_closed)
	title.connect("planet_star_requested", _on_planet_star_requested)
	boss = load("res://scripts/nomi_boss.gd").new()
	boss.name = "Nomi"
	world.add_child(boss)
	boss.connect("damage_requested", _challenge_damage)
	boss.connect("rescue_started", _on_rescue_started)
	boss.connect("rescue_finished", _on_rescue_finished)
	boss.connect("status_changed", _on_boss_status)
	boss.connect("phase_changed", _on_boss_phase_changed)
	boss.connect("strike_shake_requested", _on_boss_strike_shake)
	boss.connect("goose_awakened", _on_boss_goose_awakened)
	boss.connect("roar_started", _on_boss_roar_started)
	boss.connect("accent_requested", _on_boss_accent)
	boss.connect("cow_impact_requested", _on_boss_cow_impact)
	PadInput.bind(self, _handle_pad)
	PadInput.controller_disconnected.connect(_on_controller_disconnected)
	# Hand the accessibility layer this run's read-only view. `A11y` narrates and
	# draws from it and never writes back into the simulation.
	A11y.bind_run(self)
	gameover.connect("retry_requested", _on_result_retry)
	gameover.connect("mode_selection_requested", _open_mode_selection)
	pause_panel.connect("restart_requested", start_run)
	# ONE navigation action for "go back to the main menu", shared by the pause
	# panel and the results screen. They used to be two different lambdas, which is
	# how the results screen could land somewhere other than the real main menu
	# while the pause path did not.
	gameover.connect("return_to_title_requested", _return_to_main_menu)
	pause_panel.return_to_title_requested.connect(_on_pause_return_to_title)
	pause_panel.settings_requested.connect(_on_pause_settings_requested)
	pause_panel.resume_requested.connect(_on_pause_resume_requested)

	# A planet trip replaces Main, so restore the originating session configuration
	# BEFORE start_run derives world rules/hearts/HUD. choose_mode(CHALLENGE) is not
	# a retry API: it deliberately selects Casual and would downgrade Hardcore.
	var scene_context := Events.take_scene_run_context()
	if not scene_context.is_empty():
		run_mode = RunMode.CHALLENGE \
			if int(scene_context.get("run_mode", RunMode.ENDLESS)) == RunMode.CHALLENGE \
			else RunMode.ENDLESS
		challenge_difficulty = ChallengeDifficulty.HARDCORE \
			if int(scene_context.get("challenge_difficulty", ChallengeDifficulty.CASUAL)) \
				== ChallengeDifficulty.HARDCORE else ChallengeDifficulty.CASUAL
	var restart_on_entry: bool = Events.start_run_on_next_main_scene
	Events.start_run_on_next_main_scene = false
	_read_cli()
	_apply_state(State.TITLE)
	if restart_on_entry:
		start_run()

	# Reported at startup so a packaged build can be identified from its own
	# stdout rather than from the source tree next to it.
	if _dump_build:
		var lines := BuildInfo.detail()
		lines.append("label    : %s" % BuildInfo.label())
		lines.append("packaged : %s" % BuildInfo.packaged)
		lines.append("modules  : %d" % RoadModules.count())
		lines.append("catalog  : %s" % str(RoadModules.modes()))
		# Written to a FILE as well as printed. The packaged Windows build wraps the
		# console, so its stdout is not always capturable by a caller -- and a
		# check that cannot see the answer is not a check. Writing the file makes
		# the shipped executable self-identifying under any host.
		var f := FileAccess.open("user://build_info.txt", FileAccess.WRITE)
		if f != null:
			for line in lines:
				f.store_line("[build] %s" % line)
			f.close()
		for line in lines:
			print("[build] %s" % line)
		get_tree().quit(0)
		return


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		if run_mode == RunMode.ENDLESS and state in [State.COUNTDOWN, State.RUNNING, State.PAUSED,
				State.DEATH_FREEZE, State.RESCUE, State.GAME_OVER, State.ASCENSION]:
			SaveData.update_run_records(int(world.score), world.distance, true)
		else:
			SaveData.save_data()
		return
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT \
			or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		handle_window_focus_lost()


func handle_window_focus_lost() -> void:
	if _cutscene_locked or not SaveData.auto_pause_on_focus_loss:
		return
	if state in [State.COUNTDOWN, State.RUNNING]:
		# Keep the pause latched after focus returns. This avoids surprising
		# auto-resume while the player is still interacting with another window.
		_apply_state(State.PAUSED)


func _read_cli() -> void:
	for a in OS.get_cmdline_user_args():
		if a == "--auto":
			auto_play = true
		if a == "--build-info":
			_dump_build = true
		if a == "--pad-probe":
			_pad_probe = true
			var pad_path := OS.get_executable_path().get_base_dir().path_join(
				"pad_probe.log")
			_pad_probe_file = FileAccess.open(pad_path, FileAccess.WRITE)
			if _pad_probe_file != null:
				_pad_probe_file.store_line("build=%s / %s / os=%s" % [
					BuildInfo.build_id, BuildInfo.spawn_version, OS.get_name()])
				_pad_probe_file.store_line("godot_joypads=%s" % str(Input.get_connected_joypads()))
				_pad_probe_file.store_line("native_fallback=%s" % PadInput.native_status())
				_pad_probe_file.flush()
		if a == "--cow-probe":
			var probe_path := OS.get_executable_path().get_base_dir().path_join(
				"cow_probe.log")
			_cow_probe_file = FileAccess.open(probe_path, FileAccess.WRITE)
			if _cow_probe_file != null:
				_cow_probe_file.store_line("build=%s / %s" % [
					BuildInfo.build_id, BuildInfo.spawn_version])
				_cow_probe_file.flush()
			var probe_layer := CanvasLayer.new()
			probe_layer.layer = 100
			add_child(probe_layer)
			_cow_probe_marker = ColorRect.new()
			_cow_probe_marker.size = Vector2(50.0, 50.0)
			_cow_probe_marker.color = Color.MAGENTA
			_cow_probe_marker.visible = false
			probe_layer.add_child(_cow_probe_marker)


## True on the challenge's hazard-free final stretch (1900 m and beyond, incl. the
## arena). The world already recycles threats here; the road must read as bare.
func _challenge_quiet_stretch() -> bool:
	return run_mode == RunMode.CHALLENGE and world.quiet_road


func _process(delta: float) -> void:
	# The root is PROCESS_MODE_ALWAYS so pause controls stay responsive. Explicitly
	# freeze presentation layers too; otherwise their inherited processing mode
	# keeps the road, parallax and clouds moving beneath the pause overlay.
	var arena_holding: bool = world.boss_arena and not bool(boss.call("intro_scrolls_road"))
	var presentation_paused := state in [State.PAUSED, State.RESCUE, State.ASCENSION] \
		or arena_holding
	var presentation_speed := 0.0 if presentation_paused else world.speed
	sky.paused = presentation_paused
	scenery.paused = presentation_paused
	sky.speed = presentation_speed
	scenery.speed = presentation_speed
	# Challenge's final stretch (1900 m -> the arena) is a bare road: no trees or
	# grass in front, so the approach reads clean and nothing occludes the goose.
	scenery.set_foreground_visible(not _challenge_quiet_stretch())
	ground.speed = presentation_speed
	fx.speed = presentation_speed
	player.set_world_speed(world.speed)

	if _pad_probe and _pad_probe_file != null and state == State.TITLE:
		_pad_probe_file.store_line("joypads=%s state=%s pad=%s" % [
			str(Input.get_connected_joypads()), State.keys()[state], PadInput.native_status()])
		_pad_probe_file.flush()
	if state == State.COUNTDOWN:
		# Timed off the wall clock, like the death beat. A delta-driven countdown
		# depends on the frame rate, and under `--headless` the render delta is
		# effectively zero, so the countdown could exceed any reasonable frame
		# budget -- which is exactly how the chaser checks in the rules suite began
		# failing after the death-flow change.
		if _countdown_started_at < 0.0:
			_countdown_started_at = Time.get_ticks_msec() / 1000.0
		_countdown = COUNTDOWN_TIME \
			- (Time.get_ticks_msec() / 1000.0 - _countdown_started_at)
		hud.set_countdown(_countdown)
		if _countdown <= 0.0:
			hud.set_countdown(0.0)
			_apply_state(State.RUNNING)

	# The death beat holds the fatal frame, then hands over to results or the
	# hidden arrival sequence, depending only on the existing death outcome.
	if state == State.DEATH_FREEZE:
		_tick_death_freeze(delta)
	elif state == State.ASCENSION:
		_tick_ascension()
	# The goose's shout owns its brief lead before the Boss track starts.
	_tick_boss_music_start()

	# Arm the restart confirmation shortly after the results open, so a mashed jump
	# key cannot dismiss them but the player is never made to wait long. Timed off
	# the wall clock for the same reason as the death beat.
	if state == State.GAME_OVER:
		if _over_started_at < 0.0:
			_over_started_at = Time.get_ticks_msec() / 1000.0
		_over_time = Time.get_ticks_msec() / 1000.0 - _over_started_at
		if not _restart_armed and _over_time >= RESTART_GUARD:
			_restart_armed = true
			gameover.call("set_actions_enabled", true)

	_tick_auto(delta)
	_tick_cow_probe(delta)


func _tick_cow_probe(delta: float) -> void:
	if _cow_probe_marker != null:
		# Trace viewport marker only; the probe never moves or repaints the real
		# chaser, so what it reports is what the shipped build renders.
		_cow_probe_marker.visible = world._cow_active and world._cow.visible
		if world._cow_active:
			_cow_probe_marker.position = \
				world._cow.get_global_transform_with_canvas().origin \
				- _cow_probe_marker.size * 0.5
	if _cow_probe_file == null:
		return
	_cow_probe_clock += delta
	if _cow_probe_clock < 0.25:
		return
	_cow_probe_clock = 0.0
	var texture_path := "none"
	if world._cow.texture != null:
		texture_path = world._cow.texture.resource_path
	var canvas_origin := world._cow.get_global_transform_with_canvas().origin
	var probe_format := "state=%s score=%.1f elapsed=%.3f speed=%.1f active=%s departed=%s " \
		+ "suspended=%s visible=%s pos=%s canvas=%s scale=%s mod=%s " \
		+ "z=%d relative=%s texture=%s frames=%d"
	var probe_line := probe_format % [State.keys()[state], world.score,
		world._elapsed, world.speed, world._cow_active, world._cow_departed,
		world._chaser_suspended, world._cow.visible, world._cow.position,
		canvas_origin, world._cow.scale, world._cow.modulate, world._cow.z_index,
		world._cow.z_as_relative, texture_path, world._cow_frames.size()]
	_cow_probe_file.store_line(probe_line)
	_cow_probe_file.flush()


## All player/obstacle motion happens in PAUSABLE child physics processes. The
## high priority on this root deliberately runs this resolver after those steps.
func _physics_process(_delta: float) -> void:
	if state == State.RESCUE:
		boss.call("step_rescue", _delta)
		return
	if state != State.RUNNING or not player.is_alive():
		return
	if run_mode == RunMode.CHALLENGE:
		hurt_left = maxf(0.0, hurt_left - _delta)
		player.modulate.a = (0.45 if int(hurt_left * 12.0) % 2 == 0 else 1.0) \
			if hurt_left > 0.0 else 1.0
		_tick_challenge_music()
		# Backstop for the 1900 m story lock, before the progress tick can re-arm it.
		_tick_cutscene_lock()
		_tick_challenge_progress()
		if world.boss_arena:
			boss.call("step", _delta, player, world, invincible_mode or hurt_left > 0.0)
			# The story beat is the goose lying at 2000 m and the HORSE running in.
			# The encounter owns that x, so apply it right after its step.
			player.position.x = boss.call("intro_horse_x")
			player.rig.position.y = boss.call("intro_horse_lift")
			return
	if world.quiet_road:
		return
	var player_box := player.hitbox()
	if run_mode == RunMode.CHALLENGE:
		_track_fake_cactus_contact(player_box)
	# Secret progress is orthogonal to the invincibility cheat; it never changes
	# whether the cheat suppresses ordinary deaths below.
	if invincible_mode:
		return
	for child in world.obstacles.get_children():
		var obstacle := child as Obstacle
		if obstacle == null or not obstacle.is_active():
			continue
		# The fake cactus is scenery only: overlap never affects the horse.
		if obstacle.kind == Obstacle.Kind.FAKE_CACTUS:
			continue
		# Flying cows are high posture hazards in BOTH modes. Only a grounded
		# duck is safe; a jump/apex cannot bypass their actual horizontal sweep.
		if obstacle.kind == Obstacle.Kind.FLYING_COW \
				and player.is_ducking() and player.is_on_ground():
			continue
		if obstacle.kind == Obstacle.Kind.CACTUS and player.has_jump_grace():
			continue
		var contact: bool = RoadModules.horizontal_swept_intersects(
			obstacle.previous_hitbox(), obstacle.hitbox(), player_box, player_box) \
			if obstacle.kind == Obstacle.Kind.FLYING_COW else player_box.intersects(obstacle.hitbox())
		if contact:
			obstacle.made_contact = true
			if run_mode == RunMode.CHALLENGE:
				# The hazard is deliberately NOT removed on contact. The horse pays a
				# heart and then rides out `HURT_INVULNERABILITY` inside the hazard,
				# passing straight through it while it completes its normal sweep and
				# recycles itself off the left edge like any other obstacle.
				_challenge_damage(obstacle.death_reason())
			else:
				player.die(obstacle.death_reason())
			return

	# The chasing cow is a real hitbox test too, not a distance threshold: it has
	# to actually overlap the horse. The recording shows it sweeping through the
	# horse's x repeatedly without ending the run, because the horse is normally
	# airborne or the sweep is momentary.
	if world.cow_active() and RoadModules.horizontal_swept_intersects(
			ModuleSolver.chaser_box(world.cow_previous_x), world.cow_hitbox(), player_box, player_box) \
			and not player.has_jump_grace():
		if run_mode == RunMode.CHALLENGE:
			# Same rule as the obstacles: the cow keeps running its pass and the
			# horse passes through it during the invulnerability window. The kick is
			# emitted only by the frame that actually costs a heart, so an overlap
			# that spans several frames cannot stack shakes.
			if _challenge_damage(&"chaser"):
				Events.request_shake.emit(0.8, 0.32)
		else:
			Events.request_shake.emit(0.8, 0.32)
			player.die(&"chaser")


## The quiet approach owns gameplay input from 1900 m until the intro roar.
var _cutscene_locked := false
var _cutscene_used := false
var _roar_released := false

## True while the character input lock is applied.
func is_cutscene_locked() -> bool:
	return _cutscene_locked


## Enter the 1900 m story lock. Idempotent, and one-shot per run.
func begin_cutscene_lock() -> void:
	if _cutscene_used or state not in [State.COUNTDOWN, State.RUNNING]:
		return
	_cutscene_used = true
	_cutscene_locked = true
	_roar_released = false
	player.set_controls_enabled(false)
	# A key held down before the cutscene must not be read as a fresh press the
	# moment control returns; clear the stance and the pad edge state.
	if player.is_ducking():
		player.call("_end_crouch")
	_cheat_progress = 0
	_boss_cheat_buffer = ""
	PadInput.quarantine()
	hud.call("_refresh_controls_hint")


## The goose's roar is the authored release point. Called from the boss signal and
## from the state machine's safety net; safe to call more than once.
func release_cutscene_lock() -> void:
	if _roar_released:
		return
	_roar_released = true
	_cutscene_locked = false
	if player != null and player.is_alive():
		player.set_controls_enabled(true, true)
	# Residual input is dropped here: a button held through the whole cutscene is
	# consumed by the quarantine and cannot fire an accidental jump or duck.
	PadInput.quarantine()
	hud.call("_refresh_controls_hint")


## Backstop for the lock. The roar signal is the authoritative release, but a
## challenge run that reaches the arena through a path that never plays the intro
## (a resumed save, a cheat, an authored test) must not leave the horse mute for
## the rest of the fight. Phase 0 is the only locked stretch, so once the boss has
## genuinely started fighting the lock is released unconditionally.
func _tick_cutscene_lock() -> void:
	if not _cutscene_locked:
		return
	if state != State.RUNNING or not player.is_alive():
		clear_cutscene_lock()
		return
	if boss != null and int(boss.get("phase")) > 0:
		release_cutscene_lock()


## Every path that leaves a run must be able to drop the lock, or a dead horse
## would hold a disabled control flag into the next run.
func clear_cutscene_lock() -> void:
	_cutscene_locked = false
	_roar_released = true


func choose_mode(mode: int) -> void:
	run_mode = RunMode.CHALLENGE if mode == RunMode.CHALLENGE else RunMode.ENDLESS
	# Direct/legacy challenge callers keep the established casual rules. The title
	# uses choose_challenge_difficulty() after its second-level selector.
	if run_mode == RunMode.CHALLENGE:
		challenge_difficulty = ChallengeDifficulty.CASUAL
	start_run()


func choose_challenge_difficulty(difficulty: int) -> void:
	if difficulty == ChallengeDifficulty.HARDCORE and not SaveData.hardcore_unlocked:
		return
	run_mode = RunMode.CHALLENGE
	challenge_difficulty = ChallengeDifficulty.HARDCORE \
		if difficulty == ChallengeDifficulty.HARDCORE else ChallengeDifficulty.CASUAL
	start_run()


func is_hardcore_challenge() -> bool:
	return run_mode == RunMode.CHALLENGE \
		and challenge_difficulty == ChallengeDifficulty.HARDCORE


func challenge_heart_limit() -> int:
	return HARDCORE_HEART_LIMIT if is_hardcore_challenge() else CHALLENGE_HEART_LIMIT


## The mileage milestones that grant a heart, in metres. Only these two heal; the
## brief asks for exactly one heart at 1000 m and one at 2000 m, each ONCE per run.
##
## `rewarded_kilometers` is a monotonic counter, never an equality test on the
## distance, so the reward cannot be missed by a step that jumps over the mark
## (the arena hand-off and the boss cheat both teleport the distance) and cannot be
## claimed twice when the horse is knocked back across it. It is only reset by
## `start_run()`, which is what makes "once per run" true.
const HEAL_MILESTONES := [1000, 2000]


func _tick_challenge_progress() -> void:
	var heart_limit := challenge_heart_limit()
	if hearts < 0 or hearts > heart_limit:
		hearts = clampi(hearts, 0, heart_limit)
		hud.call("set_hearts", hearts)
	# Resolve EVERY crossed milestone, in order, in a single update. Casual heals
	# +1 heart per milestone up to the mode's cap; Hardcore consumes the milestone
	# without healing, so its one-heart rule cannot be bypassed by distance.
	while rewarded_kilometers < HEAL_MILESTONES.size():
		var milestone: int = HEAL_MILESTONES[rewarded_kilometers]
		if world.distance_meters() < milestone:
			break
		# The counter advances even at full health and even in Hardcore: the node
		# has been passed, and "already claimed" must be recorded independently of
		# whether it actually granted anything.
		rewarded_kilometers += 1
		if not is_hardcore_challenge():
			hearts = mini(CHALLENGE_HEART_LIMIT, hearts + 1)
		challenge_events.append("reward_%d" % milestone)
		hud.call("set_hearts", hearts)

	# 1900 m: the story lock begins. Entering here (rather than polling the boss)
	# keeps the lock owned by the run's own progress, so it is applied on the same
	# step the bare road starts and can never be skipped by a paused or restarted
	# frame. The road from 1900 m is already hazard-free (`quiet_road`), so a
	# locked player is never exposed to an unavoidable ordinary obstacle.
	if world.quiet_road and not world.boss_arena:
		begin_cutscene_lock()

	if world.distance_meters() >= 2000 and not world.boss_arena:
		challenge_events.append("intro_2000")
		world.enter_boss_arena()
		hud.clear_warning()
		player.set_arena_pause(true)
		boss.call("begin_intro", world.speed)
		# Announce the encounter once, at the story beat that starts it.
		A11y.on_boss_begun()
		# MUSIC IS DELIBERATELY NOT STARTED HERE. Phase 0 is the sleeping-goose
		# story run-in, and the road BGM was already silenced at 1800 m. The Boss
		# track begins when the horse actually wakes the goose
		# (`_on_boss_goose_awakened`), so the fight opens on its own theme.


## Charge one heart for a genuine new hit and open the invulnerability window.
## Returns whether this call actually processed a hit, so callers can attach
## one-shot feedback (camera kick) to the hit frame instead of every frame the
## horse spends overlapping a hazard it is now allowed to pass through.
func _challenge_damage(reason: StringName) -> bool:
	if run_mode != RunMode.CHALLENGE or state != State.RUNNING \
			or not player.is_alive() or invincible_mode or hurt_left > 0.0:
		return false
	var heart_limit := challenge_heart_limit()
	# Hardcore does not trust a mutable heart value: even if another system tried to
	# grant health, a valid hit always resolves to zero in this mode.
	hearts = 0 if is_hardcore_challenge() \
		else maxi(0, mini(hearts, heart_limit) - 1)
	hud.call("set_hearts", hearts)
	challenge_events.append("hurt_%s" % reason)
	if hearts == 0:
		# End the fight WITHOUT deleting the goose from the frame. The DEATH_FREEZE
		# beat below still shows the frame the horse died on, with Nomi standing in
		# it, so she is left painted in her last pose until the results panel hides
		# the encounter. See `end_encounter_display()`.
		boss.call("end_encounter_display")
		player.die(reason)
		return true
	hurt_left = HURT_INVULNERABILITY
	Events.player_hurt.emit(hearts)
	fx.emit_impact(player.position + Vector2(0, -30))
	Events.request_shake.emit(0.55, 0.20)
	Audio.play_sfx(&"hit")
	return true


## Select from encounter state, never from elapsed time or from the render loop.
## RUNNING entry also uses this path so a pause resume cannot overwrite a Boss song.
##
## CHALLENGE STAGING. The road BGM fades out across 1800->1900 m, is stopped by
## 1900 m, and stays silent through the quiet approach, the arena run-in and the
## sleeping-goose beat. It only returns as the Boss track, on the frame the horse
## rams the goose awake (`_on_boss_goose_awakened`). Until then this deliberately
## selects NOTHING: resuming a pause, or re-entering RUNNING, must not restart the
## road BGM behind the fade.
func _play_run_music() -> void:
	if run_mode == RunMode.CHALLENGE:
		if _goose_awakened and world.boss_arena and boss != null:
			Audio.play_nomi_music(clampi(int(boss.get("phase")), 1, 3))
			return
		# Stay silent across the whole staged stretch. `quiet_road` and `boss_arena`
		# are checked alongside the latch so the invariant "past 1800 m, before the
		# goose is awake, the road BGM does not restart" also holds on paths that
		# reach the stretch without the per-step tick ever having run (the Boss cheat
		# jumps straight to 1900 m).
		if _road_music_silenced or _road_music_fade < 1.0 \
				or world.quiet_road or world.boss_arena:
			return
	Audio.play_music()


## Road BGM fades progressively from 1800 m and is gone by 1900 m, so the Boss
## entrance has a clean stage. Called every fixed step.
##
## Progressive by construction: the gain is a pure function of distance across the
## 1800->1900 m window, so it is correct on any entry path (normal running, the Boss
## cheat jumping straight to 1900 m, a resume after a pause) without needing to have
## observed every intermediate step. The track is only actually STOPPED once the
## ramp reaches zero, and only once.
func _tick_challenge_music() -> void:
	if run_mode != RunMode.CHALLENGE or _goose_awakened or _road_music_silenced:
		return
	var start := world.CHALLENGE_MUSIC_FADE_START_METERS
	var end := world.CHALLENGE_QUIET_METERS
	var meters := float(world.distance_meters())
	# 1.0 at/below the start, 0.0 at/above the end.
	var progress := clampf((meters - start) / maxf(1.0, end - start), 0.0, 1.0)
	_road_music_fade = 1.0 - progress
	Audio.set_road_fade(_road_music_fade)
	if _road_music_fade > 0.0:
		return
	# Fully faded: stop the track so "silent" is a real stopped state, not a
	# near-zero player. This is the single point that flips the latch.
	_road_music_silenced = true
	challenge_music_events.append("wind_1900")
	Audio.stop_music()
	# The approach is scored with wind instead of music: the road BGM is gone, and
	# the ambience carries the stretch until the goose-impact beat takes over.
	Audio.start_wind()


## The horse rams the sleeping goose: this is the authored start of the Boss track.
## The goose no longer shouts (the honk was removed by request), so there is no shout
## to lead in behind and the track starts on this beat. The delayed-start path is kept
## intact because it is still the mechanism a paused start has to go through.
func _on_boss_goose_awakened() -> void:
	if run_mode != RunMode.CHALLENGE or _goose_awakened:
		return
	_goose_awakened = true
	challenge_music_events.append("goose_awakened")
	# The approach ambience ends the moment the goose is struck.
	Audio.stop_wind()
	# The authored road fade already reached zero, but re-assert full gain so the
	# Boss theme can never inherit a partially faded music player.
	Audio.set_road_fade(1.0)
	_road_music_fade = 1.0
	if state not in [State.RUNNING, State.COUNTDOWN]:
		return
	_boss_music_pending = true
	# A SceneTree timer, NOT the frame loop: the start must still happen even when the
	# game node's own `_process` is off (tests freeze it deliberately, and the pause
	# path also stops the world). `process_always` keeps it alive while paused, and
	# `_tick_boss_music_start` still refuses to start music for a non-running state,
	# so a pause here delays the track instead of leaking it out.
	var serial := _boss_music_serial
	get_tree().create_timer(GOOSE_SHOUT_LEAD, true, false, true).timeout.connect(
		func(): _start_boss_music_after_shout(serial))


func _on_boss_roar_started(kind: String) -> void:
	if kind != "intro_roar":
		return
	release_cutscene_lock()
	if run_mode == RunMode.CHALLENGE and state == State.RUNNING:
		Audio.play_sfx(&"honk", -3.0)


func _start_boss_music_after_shout(serial: int) -> void:
	# A later run (or a re-entry) invalidates this timer, so a stale shout can never
	# start a track in a game it no longer belongs to.
	if serial != _boss_music_serial or not _boss_music_pending:
		return
	_boss_music_pending = false
	if run_mode != RunMode.CHALLENGE or boss == null:
		return
	if state not in [State.RUNNING, State.COUNTDOWN]:
		return
	Audio.play_nomi_music(clampi(int(boss.get("phase")), 1, 3))


## Called every frame as a backstop: if the timer was invalidated (e.g. by a pause
## that outlasted the lead), the track still starts as soon as play resumes.
func _tick_boss_music_start() -> void:
	if not _boss_music_pending or state not in [State.RUNNING, State.COUNTDOWN]:
		return
	if Time.get_ticks_msec() / 1000.0 < _boss_music_at:
		return
	_start_boss_music_after_shout(_boss_music_serial)


func _on_boss_phase_changed(new_phase: int) -> void:
	# Stage changes only re-select a track once the fight has actually started AND the
	# shout has finished; a signal arriving during the approach must not break the
	# wind, and one arriving mid-shout must not cut the shout short.
	if run_mode == RunMode.CHALLENGE and world.boss_arena and state == State.RUNNING \
			and _goose_awakened and not _boss_music_pending:
		Audio.play_nomi_music(new_phase)


## Ending a Boss fight clears its song immediately, while ordinary road deaths
## keep their existing normal-music behaviour. Do not test boss.active: fatal
## damage/victory may already have cleared that flag before the state transition.
func _stop_boss_music() -> void:
	# The approach ambience belongs to the same stretch as the fight, so every path
	# that ends the encounter also ends the wind (death, rescue, results, title).
	Audio.stop_wind()
	if run_mode == RunMode.CHALLENGE and world.boss_arena:
		Audio.stop_music()


func _on_boss_status(text: String, cow_text: String) -> void:
	if run_mode == RunMode.CHALLENGE:
		hud.call("set_boss_status", text, cow_text)


## The goose's head lunge lands as a camera kick. Routed through FxLayer's existing
## shake, so it obeys the same decay/pause rules as every other impact.
func _on_boss_strike_shake(strength: float, duration: float) -> void:
	if run_mode == RunMode.CHALLENGE and state in [State.RUNNING, State.RESCUE]:
		fx.shake(strength, duration)


## One attack per Boss sentence is the accented one. It gets a single short sound on
## top of its own bigger flap and camera kick, so the phrase has an audible heavy
## beat. This is presentation only: it never gates damage, spacing or the clock, and
## the fight is fully readable with the sound off.
func _on_boss_accent(kind: String) -> void:
	if run_mode != RunMode.CHALLENGE or state != State.RUNNING:
		return
	match kind:
		"feather":
			Audio.play_sfx(&"land", -4.0)
		"neck":
			Audio.play_sfx(&"hit", -6.0)
		"dive":
			Audio.play_sfx(&"land", -2.0)


## A real cow hitting the goose is the player's payoff, not a sentence accent, so it
## gets its own short sound and never competes with the encounter's accented beat.
func _on_boss_cow_impact() -> void:
	if run_mode != RunMode.CHALLENGE or state not in [State.RUNNING, State.RESCUE]:
		return
	Audio.play_sfx(&"score", -7.0)
	if state == State.RESCUE:
		A11y.on_cow_hit_goose()


func _on_rescue_started(_won: bool) -> void:
	if run_mode != RunMode.CHALLENGE or state in [State.RESCUE, State.GAME_OVER]:
		return
	world.dismiss_cow()
	if player.is_arena_pause_latched():
		boss.call("exit_encounter", player)
	player.set_controls_enabled(false)
	player.set_physics_process(false)
	player.visible = false
	_release_hitstop()
	_apply_state(State.RESCUE)
	# The rescue cow immediately charges in and rams Nomi; a blind player needs the
	# cue the instant the beat starts, not after the impact lands.
	A11y.on_rescue_cow_charge()


## The rescue owns the outcome: the boss only reports which ending to show once the
## complete, non-graphic rescue story has finished.
func _on_rescue_finished(won: bool) -> void:
	if state != State.RESCUE:
		return
	if won:
		_on_challenge_victory()
	else:
		_open_results()


func _on_challenge_victory() -> void:
	if run_mode != RunMode.CHALLENGE or state != State.RESCUE:
		return
	challenge_won = true
	if not challenge_events.has("victory"):
		challenge_events.append("victory")
	# Only a full Casual clear unlocks Hardcore. The save happens immediately.
	hardcore_unlocked_this_run = challenge_difficulty == ChallengeDifficulty.CASUAL \
		and SaveData.unlock_hardcore()
	# The fight is over here: release the encounter's standing pose so a later run
	# resumes normally after the results screen.
	if player.is_arena_pause_latched():
		boss.call("exit_encounter", player)
	player.modulate = Color.WHITE
	hud.call("set_boss_status", tr("诺米已获救！挑战成功"), "")
	_open_results()


func _track_fake_cactus_contact(player_box: Rect2) -> void:
	var touching := false
	for child in world.obstacles.get_children():
		var obstacle := child as Obstacle
		if obstacle != null and obstacle.is_active() \
				and obstacle.kind == Obstacle.Kind.FAKE_CACTUS \
				and player_box.intersects(obstacle.hitbox()):
			touching = true
			break
	if touching and not _touching_fake_cactus:
		_fake_cactus_touch_count += 1
		if _fake_cactus_touch_count >= FAKE_CACTUS_EASTER_EGG_TOUCHES:
			_fake_cactus_easter_egg_ready = true
	_touching_fake_cactus = touching


## Headless/hands-free driver for capture and smoke tests. It uses the same
## hitboxes as gameplay and holds crouch until a flying cow is fully clear.
func _tick_auto(delta: float) -> void:
	if not auto_play:
		return
	_auto_time += delta
	if state == State.TITLE and _auto_time > 0.4:
		start_run()
		return
	if state != State.RUNNING or _cutscene_locked or world.boss_arena:
		return

	_auto_jump_cooldown = maxf(0.0, _auto_jump_cooldown - delta)
	var player_left := player.position.x - PlayerHorse.BODY_WIDTH * 0.5
	var nearest: Obstacle = null
	for child in world.obstacles.get_children():
		var obstacle := child as Obstacle
		if obstacle == null or not obstacle.is_active() \
				or obstacle.kind == Obstacle.Kind.FAKE_CACTUS:
			continue
		# A crouched horse widens immediately when it stands.
		if obstacle.hitbox().end.x <= player_left:
			continue
		if nearest == null or obstacle.position.x < nearest.position.x:
			nearest = obstacle

	# Duck only for the close flyby, well inside the 1.5s cap, then release.
	#
	# NOTE: crouch is now an EDGE-armed stance -- a jump suppresses a held crouch
	# until the key is released and pressed again. The driver must therefore publish
	# a real release between crouches, or it would request a posture the player
	# model will not grant.
	var want_duck := false
	if nearest != null and nearest.kind == Obstacle.Kind.FLYING_COW:
		var touch_x := PLAYER_X + PlayerHorse.BODY_WIDTH * 0.5 + nearest.hitbox().size.x * 0.5
		var gap := RoadModules.flying_cow_gap(nearest.position.x) - RoadModules.flying_cow_gap(touch_x)
		var lead := gap / maxf(nearest.world_speed, 1.0)
		want_duck = lead < 0.35
	if want_duck:
		Input.action_press("crouch")
	else:
		Input.action_release("crouch")
	# The chasing cow sweeps through the horse on every pass. Predict contact from
	# the actual collider edges and shared sprint factor, not sprite centres; the
	# horse then clears the cow's top early in its jump. This remains independent
	# of the cactus cooldown so one hazard cannot suppress the other response.
	var want_cow_jump := false
	if world.cow_active() and world._cow_x <= PLAYER_X:
		var cow_box := world.cow_hitbox()
		var cow_lead := player_left - cow_box.end.x
		var eta := RoadModules.chaser_travel_px(world._cow_x, world._cow_x + cow_lead) \
			/ maxf(world.speed, 1.0)
		want_cow_jump = eta <= 0.24

	if want_cow_jump and player.is_on_ground():
		player.jump()
	elif not want_duck and nearest != null and nearest.kind == Obstacle.Kind.CACTUS:
		# Time the jump from the obstacle's LEADING EDGE to the player's box, not
		# centre-to-centre. Measuring from the centre made the driver jump too
		# late for wide sprites and too early for narrow ones, and the flat 0.5 s
		# cooldown then blocked the correction -- which is why the hands-free
		# driver used to die airborne to cacti it should have cleared.
		#
		# The horse clears a cactus once its feet are above the cactus top, which
		# `PlayerHorse` reaches about 0.08 s into the arc and holds for ~0.52 s, so
		# aiming the contact at ~0.25 s into the jump lands it mid-window.
		var hazard_box := nearest.hitbox()
		var gap := hazard_box.position.x - (player.position.x + PlayerHorse.BODY_WIDTH * 0.5)
		var eta := gap / maxf(nearest.world_speed, 1.0)
		var clear_time := 0.18
		if eta <= clear_time and _auto_jump_cooldown <= 0.0 and player.is_on_ground():
			_auto_jump_cooldown = 0.30
			player.jump()


# ---------------------------------------------------------------- state machine
func _apply_state(next: State) -> void:
	# Captured BEFORE `state` is overwritten: the PAUSED branch needs to know
	# which state it was entered from.
	var prev_state := state
	if prev_state == State.ASCENSION and next != State.ASCENSION:
		_restore_ascension_field()
	# Release-to-rearm at every context boundary, including resume/countdown.
	# No shared action_press/release: keyboard and gamepad can coexist.
	PadInput.quarantine()
	# The 1900 m story lock is a RUN-scoped state, never a `state`-scoped one, so
	# any transition that leaves live play drops it. Without this a death or a
	# return to the title during the cutscene would leave the next run's horse
	# holding `_controls_enabled == false`.
	if next in [State.TITLE, State.GAME_OVER, State.RESCUE, State.DEATH_FREEZE, State.ASCENSION]:
		clear_cutscene_lock()
	state = next
	if prev_state == State.GAME_OVER and next != State.GAME_OVER:
		gameover.call("set_actions_enabled", false)
	if prev_state == State.PAUSED and next != State.PAUSED:
		pause_panel.call("close")
	if next not in [State.COUNTDOWN, State.RUNNING]:
		_boss_cheat_buffer = ""
	title.visible = next == State.TITLE
	pause_panel.visible = next == State.PAUSED
	gameover.visible = next == State.GAME_OVER
	hud.visible = next not in [State.TITLE, State.RESCUE, State.ASCENSION]
	if next == State.TITLE:
		title.call("play_open")
	elif next == State.PAUSED and prev_state != State.PAUSED:
		pause_panel.call("play_open")

	match next:
		State.TITLE:
			get_tree().paused = false
			if boss != null:
				boss.call("reset")
			_clear_ascension_effect()
			_ascension_started_at = -1.0
			# A run that ended while a hitstop was pending leaves
			# `Engine.time_scale == 0`, which is GLOBAL state: every later physics
			# step in the whole engine becomes zero, including a world that is not
			# part of this scene. `start_run()` already clears it, but the title
			# screen can be reached without starting a run (ESC from the results
			# screen), and then nothing clears it. Reproduced: after a section that
			# let the horse die and then returned to the title, every subsequent
			# standalone world advanced by exactly zero and produced no hazards.
			_release_hitstop()
			world.set_paused(false)
			world.stop()
			world.reset()
			player.revive()
			# The encounter latch must not survive a return to the title, or the
			# next run would start frozen with an invisible horse waiting to fight.
			if player.is_arena_pause_latched():
				boss.call("exit_encounter", player)
			player.set_controls_enabled(false)
			player.set_physics_process(true)
			# The title screen has its own animated chase; hide the gameplay horse
			# so a duplicate idle horse does not sit at the far-left road edge.
			player.visible = false
			# The menu plays the normal track, and `start_run()` selects the very same
			# track again. `_select_music` is idempotent, so the song simply keeps
			# playing across the title -> game boundary instead of restarting: the
			# player hears one continuous piece from the menu into the run. We use
			# `play_music()` (not `play_title_music()`) so the run is flagged as in-game
			# music and blind mode's forced silence applies here, not on the title.
			Audio.play_music()
			Audio.stop_wind()
		State.COUNTDOWN:
			get_tree().paused = false
			world.set_paused(false)
			world.stop()
			player.set_controls_enabled(false)
			player.set_physics_process(true)
			player.visible = true
			Audio.unduck_music()
		State.RUNNING:
			get_tree().paused = false
			# `Engine.time_scale` is GLOBAL and the death hitstop sets it to 0. A
			# run that is (re)entered while a hitstop is still pending would
			# otherwise inherit a frozen engine: every physics delta becomes zero,
			# so the world reads as live by every flag while nothing moves.
			# Reproduced -- it zeroed the physics clock for a whole scene after a
			# death, and every later measurement reported "nothing happened".
			#
			# Entering RUNNING must therefore GUARANTEE a live clock, not assume one.
			_release_hitstop()
			# Order matters: the tree must be unpaused BEFORE the world's hold is
			# released, or the world would spend a frame believing the tree is
			# still paused. That is harmless here but makes the invariant
			# ("world advances iff RUNNING") impossible to state, and the pause
			# regression test asserts exactly that.
			world.set_paused(false)
			world.resume()
			# Give back the countdown time the pause consumed.
			if _paused_at >= 0.0 and _countdown_started_at >= 0.0:
				_countdown_started_at += Time.get_ticks_msec() / 1000.0 - _paused_at
			_paused_at = -1.0
			player.set_controls_enabled(not _cutscene_locked)
			player.set_physics_process(true)
			Audio.unduck_music()
			_play_run_music()
		State.PAUSED:
			# Remember where we came from so a resume continues THAT state.
			# (Only recorded for a fresh pause entry, not for a re-apply.)
			if prev_state != State.PAUSED:
				_pause_return = prev_state
			# Pausing during the pre-run countdown must not consume countdown
			# time: the countdown is wall-clock driven precisely so it does not
			# depend on the frame rate.
			if _countdown_started_at >= 0.0:
				_paused_at = Time.get_ticks_msec() / 1000.0
			# THE PAUSE CONTRACT.
			#
			# `world` is PROCESS_MODE_ALWAYS, so pausing the tree does NOT stop it:
			# without the explicit hold below the world scored, accelerated, ran
			# its spawn timer and swept the chaser through the pause while the
			# player and every obstacle froze. Reproduced as 53 px / 41 px cactus
			# net clearances after a 13 s pause, against a 230 px floor.
			#
			# The hold freezes game time, score, speed, distance, the spawn timer,
			# obstacle positions and the chaser phase together, so a resume
			# continues from the same instant: no obstacles are back-filled, the
			# difficulty does not advance, and the chaser keeps its phase.
			world.set_paused(true)
			player.set_controls_enabled(false)
			# The player asked for the music to STOP while paused, not merely duck.
			# `set_menu_halt` halts the stream outright; the duck below is kept so a
			# resume still returns to the normal level rather than a stale one. The
			# approach ambience is halted the same way, so a pause is truly silent.
			Audio.duck_music()
			Audio.set_menu_halt(true)
			Audio.set_wind_paused(true)
			get_tree().paused = true
		State.DEATH_FREEZE:
			# The world is held so the fatal contact stays readable. The tree stays
			# unpaused so the freeze timer and the skip input both run.
			get_tree().paused = false
			# A death during a pause must not leave the hold set for the next run.
			world.set_paused(false)
			world.stop()
			player.set_controls_enabled(false)
			player.set_physics_process(true)
			Audio.unduck_music()
			_stop_boss_music()
		State.RESCUE:
			# Rescue owns the whole frame. No gameplay actor, hazard or player input
			# advances until the ambulance has left and the result panel is ready.
			get_tree().paused = false
			world.set_paused(false)
			world.stop()
			player.set_controls_enabled(false)
			player.set_physics_process(false)
			player.visible = false
			_release_hitstop()
			Audio.stop_music()
			Audio.stop_wind()
		State.GAME_OVER:
			get_tree().paused = false
			world.set_paused(false)
			world.stop()
			player.set_controls_enabled(false)
			player.set_physics_process(true)
			# The run is over: whatever ended it (victory or death), the encounter
			# stops owning the horse's standing pose before the results screen.
			if player.is_arena_pause_latched():
				boss.call("exit_encounter", player)
			Engine.time_scale = 1.0
			Audio.unduck_music()
			_stop_boss_music()
		State.ASCENSION:
			world.set_paused(false)
			world.stop()
			player.set_controls_enabled(false)
			player.set_physics_process(false)
			player.visible = true
			_freeze_ascension_field()
			Audio.unduck_music()
	Events.game_paused.emit(next == State.PAUSED)


func _on_pause_return_to_title() -> void:
	_return_to_main_menu()


## THE single "back to the main menu" action, shared by keyboard, mouse and
## controller, and by the pause panel and the results screen.
##
## It always lands on the REAL main menu, never on the mode-selection sub-screen:
## the title's own `play_open()` closes every sub-overlay it may still be holding,
## and the encounter latch is released here so a run abandoned mid-fight cannot
## leave the horse waiting in an arena pose on the menu.
func _return_to_main_menu() -> void:
	if state not in [State.PAUSED, State.GAME_OVER, State.DEATH_FREEZE, State.ASCENSION]:
		return
	A11y.announce_back(tr("返回主菜单"))
	_apply_state(State.TITLE)


func _on_pause_resume_requested() -> void:
	if state == State.PAUSED:
		_apply_state(_pause_return)


func _on_pause_settings_requested() -> void:
	if state == State.PAUSED:
		pause_panel.visible = false
		title.call("open_pause_settings")


func _on_title_settings_closed() -> void:
	if state == State.PAUSED:
		title.visible = false
		title.layer = 20
		pause_panel.visible = true
		pause_panel.call("restore_pause_focus")
		PadInput.quarantine()


func start_run() -> void:
	# Thaw BEFORE reset/revive/UI callbacks, including an R pressed mid-flight.
	_restore_ascension_field()
	if bool(title.call("is_pause_settings_open")):
		title.call("cancel_pause_settings")
	# This is the sole new-run path. Resuming a pause must never call it.
	# Cancel any pending death beat first: the beat is timed off the wall clock, so
	# without this it could still fire mid-run and yank the game into the results
	# screen. (Reproduced: the original-rules chaser section restarted right after a
	# death and the world froze because a stale beat opened the results.)
	_freeze_started_at = -1.0
	_freeze_left = 0.0
	_boss_cheat_buffer = ""
	_fake_cactus_touch_count = 0
	_touching_fake_cactus = false
	_fake_cactus_easter_egg_ready = false
	_ascension_started_at = -1.0
	_clear_ascension_effect()
	_over_started_at = -1.0
	_over_time = 0.0
	_restart_armed = true
	# A restart must not carry a stale hazard announcement into the new run.
	A11y.reset_run_cues()
	# A restart during a pause must not leave the pause bookkeeping behind, or the
	# next pause would try to resume into this run's state.
	_paused_at = -1.0
	_pause_return = State.RUNNING
	hud.clear_death_cause()
	# Never leave the engine frozen from a previous death's hitstop.
	_release_hitstop()
	get_tree().paused = false
	# Drop any pause hold before the new run's state is applied: `R` is a legal
	# restart FROM the pause menu, and the hold must not survive into the run.
	world.set_paused(false)
	world.stop()
	world.challenge_mode = run_mode == RunMode.CHALLENGE
	world.reset()
	world.set_force_fake_cacti(fake_cactus_cheat_mode and world.challenge_mode)
	hud.set_fake_cactus_cheat_active(fake_cactus_cheat_mode and world.challenge_mode)
	boss.call("reset")
	# A finished encounter must not leave its standing-wait pose latched; a new
	# run's opening rush animates normally.
	if player.is_arena_pause_latched():
		boss.call("exit_encounter", player)
	hardcore_unlocked_this_run = false
	_road_music_fade = 1.0
	_road_music_silenced = false
	_goose_awakened = false
	_boss_music_pending = false
	_boss_music_at = 0.0
	_boss_music_serial += 1
	challenge_music_events.clear()
	# A new run owns its own cutscene: the one-shot latch and the applied lock are
	# both cleared, so the story beat can play again next run and a restart during
	# the previous cutscene cannot leave the horse without control.
	_cutscene_locked = false
	_cutscene_used = false
	_roar_released = false
	hud.call("_refresh_controls_hint")
	Audio.set_road_fade(1.0)
	# A new run must not inherit the approach ambience from the previous one.
	Audio.stop_wind()
	hearts = HARDCORE_HEART_LIMIT if is_hardcore_challenge() else 3
	hurt_left = 0.0
	rewarded_kilometers = 0
	challenge_won = false
	challenge_events.clear()
	hud.call("set_run_mode", int(run_mode), hearts, int(challenge_difficulty))
	SaveData.begin_run()
	# A finished run must not leave its last warning on screen.
	hud.clear_warning()
	player.revive()
	player.set_controls_enabled(false)
	player.position.x = PLAYER_X
	_countdown = COUNTDOWN_TIME
	_countdown_started_at = -1.0
	_auto_time = 0.0
	_auto_jump_cooldown = 0.0
	_auto_jump_release = 0.0
	Events.game_started.emit()
	_apply_state(State.COUNTDOWN)
	# A new run owns the normal track immediately, even when restarting directly
	# from a paused Boss fight. No old Boss target may survive the countdown.
	Audio.play_music()


func _exit_tree() -> void:
	# SceneTree removes Main before adding the planet: never export its pause hold.
	_restore_ascension_field()
	PadInput.unbind(self)
	# Audio is an autoload: removing this scene must cancel any pending switch too.
	# A destination scene (e.g. the fake cactus planet) chooses its own music in ready.
	Audio.stop_music()
	Audio.stop_wind()


func _on_controller_disconnected() -> void:
	if _cutscene_locked:
		return
	# Losing the active controller never resumes a run; use the existing pause.
	if state in [State.RUNNING, State.COUNTDOWN]:
		_apply_state(State.PAUSED)


func _on_result_retry() -> void:
	if state == State.GAME_OVER and _restart_armed:
		A11y.announce_confirm(tr("再来一次"))
		start_run()


func _open_mode_selection() -> void:
	if state != State.GAME_OVER or not _restart_armed:
		return
	A11y.announce_confirm(tr("选择玩法"))
	_apply_state(State.TITLE)
	title.call("show_mode_selection")


func _handle_pad(command: StringName) -> void:
	if auto_play or _cutscene_locked:
		return
	match state:
		State.TITLE:
			title.call("handle_pad", command)
		State.PAUSED:
			if bool(title.call("is_pause_settings_open")):
				if command in [&"menu", &"extra"]:
					title.call("_close_settings")
				else:
					title.call("handle_pad", command)
			else:
				pause_panel.call("handle_pad", command)
		State.COUNTDOWN, State.RUNNING:
			# X/□ joins Menu/Options as a pause command; both only pause here, and
			# neither ever doubles as a jump or a crouch.
			if command in [&"menu", &"extra"]:
				_apply_state(State.PAUSED)
			elif command == &"accept" and state == State.RUNNING:
				# Same grounded/alive/controls gate as keyboard. Boss presentation
				# states do not introduce a separate jump rule or a skip command.
				player.jump()
			# B and D-pad down are ONLY held crouch here. Never back/pause.
		State.GAME_OVER:
			if not _restart_armed:
				return
			gameover.call("handle_pad", &"back" if command == &"menu" else command)
		# No controller input skips death/rescue/ascension or starts a run behind them.
		State.DEATH_FREEZE, State.RESCUE, State.ASCENSION:
			pass


func _input(event: InputEvent) -> void:
	if _cutscene_locked:
		# PadInput still reads releases, including native XInput.
		if not (event is InputEventJoypadButton or event is InputEventJoypadMotion):
			get_viewport().set_input_as_handled()
		return
	PadInput.observe_event(event)
	if auto_play:
		return
	if state == State.PAUSED and pause_panel.visible \
			and bool(pause_panel.get("confirmation_overlay").visible) \
			and not (event is InputEventJoypadButton or event is InputEventJoypadMotion):
		if event.is_action_pressed("pause") or event.is_action_pressed("back"):
			pause_panel.call("handle_pad", &"back")
			get_viewport().set_input_as_handled()
		elif event.is_action_pressed("ui_accept"):
			pause_panel.call("handle_pad", &"accept")
			get_viewport().set_input_as_handled()
		return
	# While the pause menu is up, SPACE (and Enter) confirms the highlighted entry
	# rather than blindly resuming. The highlight starts on "返回游戏", so SPACE from
	# the default focus still resumes, while arrowing down to 设置/重新开始/返回主菜单
	# and pressing SPACE does what the player selected. Godot's own button handling is
	# bypassed here because this branch consumes the event first, so the command is
	# routed explicitly.
	#
	# ONLY `ui_accept` confirms. The `jump` action also binds ↑ and W, so routing
	# `jump` here made plain navigation open the highlighted row: pressing ↑ on 设置
	# opened the settings card. `ui_accept` is exactly Space/Enter/KP-Enter, and the
	# joypad is excluded because PadInput routes it through `_handle_pad`.
	if state == State.PAUSED and not bool(title.call("is_pause_settings_open")) \
			and event.is_action_pressed("ui_accept") \
			and not (event is InputEventJoypadButton or event is InputEventJoypadMotion):
		pause_panel.call("handle_pad", &"accept")
		get_viewport().set_input_as_handled()
		return
	if state == State.PAUSED and bool(title.call("is_pause_settings_open")) \
			and (event.is_action_pressed("pause") or event.is_action_pressed("back")):
		title.call("_close_settings")
		get_viewport().set_input_as_handled()
		return
	if _track_boss_cheat(event):
		get_viewport().set_input_as_handled()
		return
	if _track_fake_cactus_cheat(event):
		get_viewport().set_input_as_handled()
		return
	if _track_invincibility_cheat(event):
		get_viewport().set_input_as_handled()
		return
	# Gameplay Up is handled before GUI focus navigation.
	if state == State.RUNNING and event.is_action_pressed("jump"):
		player.jump()
		get_viewport().set_input_as_handled()


func _track_boss_cheat(event: InputEvent) -> bool:
	if run_mode != RunMode.CHALLENGE or state not in [State.COUNTDOWN, State.RUNNING] \
			or world.boss_arena or not player.is_alive():
		_boss_cheat_buffer = ""
		return false
	if not (event is InputEventKey):
		return false
	var key_event := event as InputEventKey
	if not key_event.pressed or key_event.echo:
		return false
	if key_event.ctrl_pressed or key_event.alt_pressed or key_event.meta_pressed:
		_boss_cheat_buffer = ""
		return false
	# Shift/CapsLock may occur BETWEEN letters. They change case, not the word.
	if int(key_event.physical_keycode) in [KEY_SHIFT, KEY_CAPSLOCK] \
			or int(key_event.keycode) in [KEY_SHIFT, KEY_CAPSLOCK]:
		return false
	var letter := _boss_command_letter(key_event)
	if letter.is_empty():
		_boss_cheat_buffer = ""
		return false
	_boss_cheat_buffer = (_boss_cheat_buffer + letter).right(4)
	if _boss_cheat_buffer not in BOSS_CHEAT_WORDS:
		# Observe, do not swallow prefix keys: S still crouches and Konami
		# still receives its B/A. Wrong alphabetic keys are NOT silently skipped.
		return false
	var matched_command := _boss_cheat_buffer
	_boss_cheat_buffer = ""
	var jumped := _jump_to_boss_approach()
	if jumped:
		print("[cheat] command accepted: %s" % matched_command)
	return jumped


func _boss_command_letter(event: InputEventKey) -> String:
	# Prefer the actual letter keys. Unicode can be non-ASCII under an IME,
	# while the physical B/O/S keys are still meaningful for this shortcut.
	for raw_code in [event.physical_keycode, event.keycode]:
		var key := int(raw_code)
		if key >= 97 and key <= 122:
			key -= 32
		if key >= KEY_A and key <= KEY_Z:
			return String.chr(key).to_lower()
	var code := int(event.unicode)
	if (code >= 65 and code <= 90) or (code >= 97 and code <= 122):
		return String.chr(code).to_lower()
	return ""


func _jump_to_boss_approach() -> bool:
	if run_mode != RunMode.CHALLENGE or state not in [State.COUNTDOWN, State.RUNNING] \
			or not player.is_alive() or world.boss_arena:
		return false
	if not world.skip_to_boss_approach():
		return false
	challenge_events.append("boss_cheat_1900")
	_tick_challenge_progress() # Award crossed 1000m once, not an arbitrary heal.
	print("[cheat] boss approach: 1900 m")
	return true


func _track_fake_cactus_cheat(event: InputEvent) -> bool:
	if run_mode != RunMode.CHALLENGE or state not in [State.RUNNING, State.COUNTDOWN] \
			or not (event is InputEventKey):
		return false
	var key_event := event as InputEventKey
	if not key_event.pressed or key_event.echo:
		return false
	# physical_keycode catches numpad 5 even when Num Lock changes its symbol;
	# keycode is retained as a fallback for synthetic events and some layouts.
	if int(key_event.physical_keycode) != FAKE_CACTUS_CHEAT_KEY \
			and int(key_event.keycode) != FAKE_CACTUS_CHEAT_KEY:
		return false
	fake_cactus_cheat_mode = not fake_cactus_cheat_mode
	if world != null:
		world.set_force_fake_cacti(fake_cactus_cheat_mode)
	if hud != null:
		hud.set_fake_cactus_cheat_active(fake_cactus_cheat_mode)
	print("[cheat] fake cactus replacement %s" \
		% ("enabled" if fake_cactus_cheat_mode else "disabled"))
	return true


func _track_invincibility_cheat(event: InputEvent) -> bool:
	if not (event is InputEventKey):
		return false
	# THE ARROW KEYS BELONG TO THE MENUS.
	#
	# The cheat is ↑↓←→BA and, once its first key matched, it swallowed EVERY later
	# key press -- including the space that confirms a menu item. Reproduced: after
	# pressing DOWN twice and UP once, a following SPACE was consumed here and never
	# reached the focused button, and no amount of focus wiring could move the
	# highlight. The cheat is a gameplay debug toggle, so it is armed only where
	# gameplay input is live. PAUSED is excluded deliberately: the documented rule is
	# that a paused game must be resumed with P first, and the pause menu needs its
	# own arrow keys.
	# The jump action binds ↑ and W, and the cheat starts with ↑. Consuming those
	# keys here is what silently killed arrow-key jumping: the press never reached
	# the jump handler below. The cheat is a gameplay debug toggle, so it is armed
	# only where gameplay input is live, and it now only claims the key it actually
	# advanced on -- a wrong key is left alone for the real input handlers.
	if state not in [State.RUNNING, State.COUNTDOWN]:
		_cheat_progress = 0
		return false
	var key_event := event as InputEventKey
	if not key_event.pressed or key_event.echo:
		return false
	var key := int(key_event.physical_keycode)
	if key == KEY_NONE:
		key = int(key_event.keycode)
	if _cheat_progress == 0 and key not in INVINCIBILITY_CHEAT_KEYS:
		return false
	var expected := int(INVINCIBILITY_CHEAT_KEYS[_cheat_progress])
	var restart := int(INVINCIBILITY_CHEAT_KEYS[0])
	if key != expected and key != restart:
		_cheat_progress = 0
		return false
	# A jump key (↑ / W) is never consumed mid-sequence: ↑ is the cheat's own first
	# key but it must keep jumping, so it is observed and passed through.
	if key in _jump_keycodes():
		_cheat_progress = 1 if key == restart else _cheat_progress + 1
		if _cheat_progress >= INVINCIBILITY_CHEAT_KEYS.size():
			_finish_cheat()
		return false
	# Any other matched key belongs to the cheat alone.
	_cheat_progress = 1 if key == restart else _cheat_progress + 1
	if _cheat_progress >= INVINCIBILITY_CHEAT_KEYS.size():
		_finish_cheat()
	return true


## Physical keycodes bound to the `jump` action. Kept in one place so the cheat
## can never start swallowing a jump key again if the binding changes.
func _jump_keycodes() -> Array:
	var codes: Array = []
	for raw in InputMap.action_get_events("jump"):
		var key_event := raw as InputEventKey
		if key_event == null:
			continue
		var code := int(key_event.physical_keycode)
		if code == KEY_NONE:
			code = int(key_event.keycode)
		if code != KEY_NONE and not codes.has(code):
			codes.append(code)
	return codes


func _finish_cheat() -> void:
	invincible_mode = not invincible_mode
	_cheat_progress = 0
	if world != null:
		world.set_invincible_mode(invincible_mode)
	if hud != null:
		hud.set_invincible_active(invincible_mode)
	print("[cheat] invincibility %s" % ("enabled" if invincible_mode else "disabled"))


func _unhandled_input(event: InputEvent) -> void:
	if auto_play or _cutscene_locked or event is InputEventJoypadButton or event is InputEventJoypadMotion:
		return

	var pressed_confirm := event.is_action_pressed("ui_accept") \
		or event.is_action_pressed("jump")
	if event is InputEventMouseButton:
		pressed_confirm = event.pressed and event.button_index == MOUSE_BUTTON_LEFT

	# R retains its explicit fast path outside pause; pause restarts now require
	# the same confirmation as the menu button. Results R bypasses its short guard.
	if event.is_action_pressed("restart") \
			and state in [State.RUNNING, State.PAUSED, State.COUNTDOWN,
				State.DEATH_FREEZE, State.GAME_OVER, State.ASCENSION]:
		if state == State.PAUSED:
			pause_panel.call("request_restart")
		else:
			start_run()
		get_viewport().set_input_as_handled()
		return

	# The death beat can be skipped with the same confirm key or a click, so it
	# informs without ever becoming a forced animation.
	if state == State.DEATH_FREEZE:
		if pressed_confirm:
			_finish_death_beat()
			get_viewport().set_input_as_handled()
		return

	if pressed_confirm and state == State.GAME_OVER:
		# Guard the very start of the results screen so the tail of a jump-mash
		# cannot skip it by accident. The title screen itself starts only from its
		# explicit Start button signal.
		if not _restart_armed:
			return
		start_run()
		get_viewport().set_input_as_handled()
		return

	if event.is_action_pressed("pause"):
		if state == State.PAUSED:
			# Resume into the state that was paused, not unconditionally into
			# RUNNING. Resuming into RUNNING from a paused countdown would start
			# the run while the player is looking at a menu, and resuming from a
			# paused death beat would drop the player into live play holding a
			# dead horse.
			_apply_state(_pause_return)
			return
		if state in [State.RUNNING, State.COUNTDOWN]:
			_apply_state(State.PAUSED)
		return

	if event.is_action_pressed("back"):
		if state == State.PAUSED:
			# ESC closes the pause overlay and resumes the exact state it paused.
			_apply_state(_pause_return)
			get_viewport().set_input_as_handled()
			return
		if state in [State.RUNNING, State.COUNTDOWN]:
			# During a run, ESC opens the pause screen; it never replaces it with
			# the title menu.
			_apply_state(State.PAUSED)
			get_viewport().set_input_as_handled()
			return
		if state in [State.DEATH_FREEZE, State.GAME_OVER, State.ASCENSION]:
			_return_to_main_menu()
			get_viewport().set_input_as_handled()


# ---------------------------------------------------------------- outcomes
func _on_player_died(reason: StringName) -> void:
	# Ignore a repeat death while the death flow is already running.
	#
	# Without this guard, a player that dies again before the run is formally over
	# re-enters here and re-arms the hitstop. Since the hitstop sets
	# `Engine.time_scale = 0`, repeated deaths pin the whole engine at zero and the
	# game freezes for good -- reproduced in the rules suite, where the chaser
	# section kept reviving the horse into the same hazard and `time_scale` stayed
	# 0.00 with the world frozen mid-sweep.
	if state in [State.DEATH_FREEZE, State.RESCUE, State.GAME_OVER, State.ASCENSION]:
		return
	# A fatal hit must never leave the story lock standing for the next run.
	clear_cutscene_lock()
	# The decoy easter egg follows the decoys themselves: ENDLESS NO LONGER SPAWNS
	# THEM, so an endless run can never legitimately accumulate touches. The chain
	# is therefore gated to CHALLENGE, the only mode where a 伪人掌 can be met.
	_fake_cactus_easter_egg_ready = run_mode == RunMode.CHALLENGE \
		and _fake_cactus_touch_count >= FAKE_CACTUS_EASTER_EGG_TOUCHES
	fx.emit_impact(player.position + Vector2(0, -30))
	Events.request_hitstop.emit(0.09)
	Events.request_shake.emit(1.0, 0.42)
	Audio.play_sfx(&"hit")

	# Record the real gameplay cause before any presentation state takes over.
	_death_pos = player.position
	_death_reason = reason
	_freeze_started_at = -1.0
	_freeze_left = DEATH_FREEZE_TIME
	player.set_controls_enabled(false)

	# Both modes use the horse's own readable contact beat. The Nomi rescue
	# cinematic belongs to the Boss FINALE -- the seventh cow impact that ends the
	# fight -- and is deliberately NOT borrowed by a fatal hit. It tells the
	# goose's story (a cow knocks Nomi out, an ambulance carries her away), so
	# playing it for a dead horse showed the wrong character's defeat, and on the
	# road it forced a goose who had never appeared into an animation about her.
	# A challenge loss now ends exactly like an endless loss; only the result
	# panel differs. Victory still runs the full rescue via the seventh impact.
	hud.show_death_cause(reason, _death_pos)
	if player.is_arena_pause_latched():
		boss.call("exit_encounter", player)
	_apply_state(State.DEATH_FREEZE)


## Hold the death beat, then open the results. Any of R / space / click skips it.
##
## Timed off the wall clock rather than the frame delta. The beat must last the
## same 0.85 s whatever the frame rate does -- and under `--headless` the render
## delta is effectively zero, so a delta-driven timer would never elapse at all,
## which would silently hang any automation that waits for the results screen.
func _tick_death_freeze(_delta: float) -> void:
	var now := Time.get_ticks_msec() / 1000.0
	if _freeze_started_at < 0.0:
		_freeze_started_at = now
	if now - _freeze_started_at >= DEATH_FREEZE_TIME:
		_finish_death_beat()


func _finish_death_beat() -> void:
	if run_mode == RunMode.CHALLENGE and _fake_cactus_easter_egg_ready:
		_begin_ascension()
	else:
		_open_results()


func _freeze_ascension_field() -> void:
	if _ascension_field_frozen:
		return
	_ascension_field_frozen = true
	_ascension_freeze_serial += 1
	_ascension_tree_was_paused = get_tree().paused
	_ascension_a11y_was_frozen = A11y.scene_visuals_frozen
	A11y.scene_visuals_frozen = true
	# Root Main stays ALWAYS for the wall-clock flight and R/Esc input. Every
	# descendant must be PAUSABLE: World/UI explicit ALWAYS overrides, independent
	# obstacle physics, SunOverlay, floating spines and old dust all need the hold.
	for child in get_children():
		_hold_ascension_node(child)
	get_tree().node_added.connect(_on_ascension_node_added)
	# This also pauses current visual bound/default tweens without pausing Audio's
	# explicitly always-processing fades or the input/speech autoload services.
	get_tree().paused = true


func _hold_ascension_node(node: Node) -> void:
	if is_instance_valid(_ascension_effect) \
			and (node == _ascension_effect or _ascension_effect.is_ancestor_of(node)):
		return
	if not _ascension_process_modes.has(node):
		_ascension_process_modes[node] = node.process_mode
	node.process_mode = Node.PROCESS_MODE_PAUSABLE
	for child in node.get_children():
		_hold_ascension_node(child)


func _on_ascension_node_added(node: Node) -> void:
	if not _ascension_field_frozen or not is_ancestor_of(node):
		return
	if node.is_node_ready():
		_hold_new_ascension_node(node, _ascension_freeze_serial)
	else:
		# Runtime nodes (including the deferred sun) may assign their mode in ready.
		# Record their actual post-ready mode and hold before their first callback.
		node.ready.connect(_hold_new_ascension_node.bind(node, _ascension_freeze_serial),
			CONNECT_ONE_SHOT)


func _hold_new_ascension_node(node: Node, serial: int) -> void:
	# A queued ready callback from an interrupted flight must not freeze a new run.
	if not _ascension_field_frozen or serial != _ascension_freeze_serial \
			or not is_instance_valid(node) or not is_ancestor_of(node):
		return
	_hold_ascension_node(node)


func _restore_ascension_field() -> void:
	if not _ascension_field_frozen:
		return
	_ascension_field_frozen = false
	_ascension_freeze_serial += 1
	var scene_tree := get_tree()
	if scene_tree != null and scene_tree.node_added.is_connected(_on_ascension_node_added):
		scene_tree.node_added.disconnect(_on_ascension_node_added)
	for node in _ascension_process_modes:
		if is_instance_valid(node):
			node.process_mode = _ascension_process_modes[node]
	_ascension_process_modes.clear()
	A11y.scene_visuals_frozen = _ascension_a11y_was_frozen
	if scene_tree != null:
		scene_tree.paused = _ascension_tree_was_paused


func _begin_ascension() -> void:
	if run_mode != RunMode.CHALLENGE:
		return
	if state != State.DEATH_FREEZE or not _fake_cactus_easter_egg_ready:
		return
	_release_hitstop()
	hud.clear_death_cause()
	_ascension_origin = player.position
	_ascension_started_at = Time.get_ticks_msec() / 1000.0
	_ascension_transition_requested = false
	_apply_state(State.ASCENSION)
	player.rig.rotation = 0.0
	player.rig.scale = Vector2.ONE
	player.modulate = Color.WHITE
	player.sprite.visible = true
	player.sprite.modulate = Color.WHITE
	player.sprite.texture = load("res://assets/sprites/char/horse_jump.png")
	player._anchor_sprite()
	_ascension_effect = Node2D.new()
	# Only the horse's transformation/propellers keep ticking in the held field.
	_ascension_effect.process_mode = Node.PROCESS_MODE_ALWAYS
	_ascension_effect.set_script(load("res://scripts/ascension_effect.gd"))
	player.add_child(_ascension_effect)
	_ascension_effect.call("setup", player.sprite)
	Audio.duck_music(-25.0)
	Audio.play_sfx(&"score", -12.0)


## Optional time override keeps the wall-clock transition deterministic in the regression.
func _tick_ascension(now_override: float = -1.0) -> void:
	if _ascension_transition_requested:
		return
	var now := now_override if now_override >= 0.0 \
		else Time.get_ticks_msec() / 1000.0
	if _ascension_started_at < 0.0:
		_ascension_started_at = now
	var progress := clampf((now - _ascension_started_at) / ASCENSION_DURATION,
		0.0, 1.0)
	var eased := 1.0 - pow(1.0 - progress, 3.0)
	player.position = _ascension_origin + Vector2(0.0, -320.0 * eased)
	player.rig.rotation = sin(eased * TAU * 0.45) * 0.12
	var stretch := sin(progress * PI)
	player.rig.scale = Vector2(1.0 + 0.08 * stretch, 1.0 - 0.05 * stretch)
	var flight_texture := load("res://assets/sprites/char/horse_jump.png" \
		if progress < 0.24 else "res://assets/sprites/char/horse_fall.png")
	if player.sprite.texture != flight_texture:
		player.sprite.texture = flight_texture
		player._anchor_sprite()
	if is_instance_valid(_ascension_effect):
		_ascension_effect.call("set_progress", progress)
		_ascension_effect.rotation = sin(eased * TAU * 0.45) * 0.035
	player.modulate = Color(1.08, 1.0, 0.72,
		1.0 - smoothstep(0.72, 1.0, progress))
	if progress >= 1.0:
		_ascension_transition_requested = true
		if _enter_fake_cactus_planet() == OK:
			SaveData.submit_run(int(world.score), world.distance)
		else:
			_fake_cactus_easter_egg_ready = false
			_clear_ascension_effect()
			_open_results()


func _on_planet_star_requested(id: int) -> void:
	if state == State.TITLE and SaveData.has_planet_dialogue(id):
		_enter_fake_cactus_planet(id)


func _enter_fake_cactus_planet(replay_id := 0) -> Error:
	Events.next_scene_run_context = {
		"run_mode": int(run_mode),
		"challenge_difficulty": int(challenge_difficulty),
	}
	if replay_id != 0:
		Events.next_scene_run_context["planet_dialogue"] = replay_id
	Events.start_run_on_next_main_scene = false
	var err := get_tree().change_scene_to_packed(FAKE_CACTUS_PLANET_SCENE)
	if err != OK:
		Events.next_scene_run_context = {}
		push_error("Could not enter the fake cactus planet: %s" % error_string(err))
	return err


func _clear_ascension_effect() -> void:
	if is_instance_valid(_ascension_effect):
		_ascension_effect.queue_free()
	_ascension_effect = null
	_ascension_transition_requested = false
	if is_instance_valid(player):
		player.sprite.visible = true
		player.sprite.modulate = Color.WHITE
		player.rig.rotation = 0.0
		player.rig.scale = Vector2.ONE
		player.modulate = Color.WHITE


## Wall-clock stamp for the start of the death beat (-1 = not started).
var _freeze_started_at := -1.0


func _open_results() -> void:
	var score := int(world.score)
	var run_distance_meters := world.distance_meters()
	hud.clear_death_cause()
	if boss != null:
		boss.visible = false
	if run_mode == RunMode.CHALLENGE:
		gameover.call("show_challenge_result", challenge_won, score, run_distance_meters,
			hearts, _death_reason, int(challenge_difficulty), hardcore_unlocked_this_run)
	else:
		var is_best := SaveData.submit_run(score, world.distance)
		gameover.show_result(score, is_best, run_distance_meters,
			SaveData.best_score, SaveData.best_distance_meters, _death_reason)
	_over_time = 0.0
	_over_started_at = -1.0
	# The guard exists so the tail of a frantic jump-mash cannot skip the results
	# screen. R stays available throughout -- it is deliberate, not accidental.
	_restart_armed = false
	gameover.call("set_actions_enabled", false)
	# The world is already stopped; make sure the tree is not paused either, so the
	# results screen and the guard timer can run.
	get_tree().paused = false
	_apply_state(State.GAME_OVER)


func _on_cow_caught() -> void:
	if state == State.RUNNING and player.is_alive():
		if run_mode == RunMode.CHALLENGE:
			# Consistent with the road rule: the cow is never retired by horse
			# contact, so it finishes its pass and departs on its own.
			if _challenge_damage(&"chaser"):
				Events.request_shake.emit(0.8, 0.32)
		else:
			Events.request_shake.emit(0.8, 0.32)
			player.die(&"chaser")


## Force the hitstop to release and normalise time.
##
## `Engine.time_scale` is global state, and the hitstop deliberately sets it to 0.
## Anything that resumes play must therefore be able to clear it, or a lost restore
## freezes every future run. Called from `start_run()` and from the death flow so no
## path can leave the engine asleep.
func _release_hitstop() -> void:
	Engine.time_scale = 1.0
	if fx != null and fx.has_method("cancel_hitstop"):
		fx.cancel_hitstop()
