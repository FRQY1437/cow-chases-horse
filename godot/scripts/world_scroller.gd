class_name WorldScroller
extends Node2D
## Owns the run: world speed, hazard spawning, the chasing cow, and scoring.
##
## Crouching during an active jump remains an intentional feature: it cancels the
## jump and drops the horse to the lane, as in the original gameplay.
##
## LAYOUT -- corrected against the original's bytecode AND the user's gameplay
## recording. `HORSE_X_POSITION` is `SCREEN_WIDTH // 2 - 20` = 380, so the horse
## runs on the LANE CENTRE, and the chasing cow enters from the left and sweeps
## across. Obstacles still charge in from the right edge because the world
## scrolls right-to-left.

signal obstacle_spawned(o: Obstacle)

enum ChaserPhase { AIMING, SPRINTING }

const OBSTACLE_SCENE := "res://scenes/obstacle.tscn"
const POOL_PREWARM := 10
## Chance that a spawned cactus is drawn as the harmless "伪人掌" decoy.
##
## CHALLENGE-ONLY, and raised 0.10 -> 0.20 with the mode swap: the decoy is now part
## of the challenge's read, so it needs to be common enough to matter.
## `_visual_kind_for_spawn` is the single gate, and endless returns before this is
## ever consulted.
const FAKE_CACTUS_CHANCE := 0.20

# ---------------------------------------------------------------- run constants
const SCORE_PER_SECOND := RoadModules.SCORE_PER_SECOND
const SPEED_INITIAL := RoadModules.SPEED_INITIAL
const SPEED_MAX := RoadModules.SPEED_MAX
const SPEED_INCREMENT := RoadModules.SPEED_INCREMENT
const PIXELS_PER_METER := RoadModules.PIXELS_PER_METER
const SPEED_TIER_DISTANCE_METERS := RoadModules.SPEED_TIER_DISTANCE_METERS
const DISTANCE_SPEED_TIER_STEP := RoadModules.DISTANCE_SPEED_TIER_STEP
## Concurrency caps: the director admits whole verified modules within these limits.
const CACTUS_MAX_COUNT := 3
const FLYING_COW_MAX_COUNT := 1
const FLYING_COW_SPAWN_DELAY := RoadModules.FLYING_COW_UNLOCK_DELAY
## Hold a NEW chaser pass slightly before the HUD's 1.6 s flying-cow warning.
const FLYING_COW_CHASER_HOLD_ETA := 1.8
## Quiet period at the very start of a run, before the first hazard can arrive.
const OPENING_GRACE := 4.0

## The chasing cow enters early in the run and RE-ENTERS after every completed
## pass, separated by `CHASER_REARM_DELAY` seconds of quiet road. A flying-cow
## warning blocks only a NEW pass; an already visible chaser is never hidden.
const COW_START_DELAY := RoadModules.CHASER_START_DELAY
## Quiet road between two chaser passes.
const CHASER_REARM_DELAY := RoadModules.CHASER_REARM_DELAY
## Chaser approach point and speeds are shared with the solver.
const COW_AIM_X := RoadModules.CHASER_AIM_X
# Cow run frames have ~102 opaque pixels. A 70 px target keeps the chaser visible
# but noticeably smaller than the horse, without inflating during its sprint.
const COW_ART_HEIGHT := 70.0

## Horizontal position of the player. The original used the constant 380
## (`HORSE_X_POSITION = SCREEN_WIDTH // 2 - 20`); it now follows the shared
## `RoadModules.PLAYER_X` (360), which moved the horse left for the Boss portrait
## where the goose sits further right. Obstacle timing derives from this value,
## so the whole runway shifts with it.
const PLAYER_X := RoadModules.PLAYER_X
## The game viewport width, i.e. the original's `SCREEN_WIDTH`.
const VIEWPORT_WIDTH := 800.0
## Where a hazard enters the frame.
const SPAWN_X := 940.0

@export var ground_y := 470.0

## Set by the game controller; used to size the flying-cow clearance from the
## player's real hitboxes so the two can never drift out of sync.
var player: PlayerHorse = null

## Mode flags are reset explicitly; the endless path below remains unchanged.
var challenge_mode := false
var boss_arena := false
var quiet_road := false
## Road BGM starts fading down at this mark and is fully silent by 1900 m, so the
## Boss entrance has a clean stage instead of the running music cutting out abruptly.
const CHALLENGE_MUSIC_FADE_START_METERS := 1800.0
const CHALLENGE_QUIET_METERS := 1900.0
const CHALLENGE_BOSS_METERS := 2000.0
var cow_previous_x := -50.0

var speed := 0.0
var score := 0.0
## Accumulated road distance in world pixels; UI meters use 30 px per meter.
var distance := 0.0
## Starts at tier 1; upgrade gaps grow by 200 m each tier until SPEED_MAX.
var _distance_speed_tier := 1
## Whether the world advances. Assigning this also enables/disables physics
## processing immediately, so a caller that sets the field directly (tests do)
## cannot end up with `running == true` while the world is still frozen.
##
## NOTE: the setter writes the backing field directly. Assigning to `running`
## inside its own setter would recurse; the previous version did that and left the
## property in a state where it read `true` while the world still never advanced.
var running := false:
	set(value):
		_running = value
		if is_inside_tree() and is_physics_processing() != value:
			set_physics_process(value)
	get:
		return _running

var _running := false
## WHY THIS FLAG IS SEPARATE FROM `running`.
##
## `running` is the WORLD's own "should I simulate" flag. `game.gd` pauses the
## game by setting `get_tree().paused = true`, and this node is
## PROCESS_MODE_ALWAYS precisely so that it can be resumed from a paused tree.
## PROCESS_MODE_ALWAYS means `_physics_process` is called even while the tree is
## paused -- so `running == true` alone used to keep the whole world advancing
## through a pause: the score climbed, the speed ramped, the spawn timer filled,
## the chaser swept on, and the pending queue kept emitting, while the PLAYER and
## every obstacle were frozen by their own PAUSABLE mode.
##
## Reproduced: a 13 s pause produced cactus net clearances of 53 px and 41 px
## against a 230 px floor, because the world kept issuing hazards onto a road
## whose visible hazards had not moved.
##
## So the world honours BOTH conditions: it simulates only while `running` is
## true AND the tree is not paused. Everything derived from time -- score, speed,
## distance, spawn timer, chaser phase -- then freezes together, which is what
## "resume continues from the original state" requires.
var _paused := false

var _pool: ObjectPool
var _cow: Sprite2D
var _cow_details: Node2D
## The cow's world x. It sweeps left -> right once, then disappears beyond the
## viewport; there is no separate "gap" quantity.
var _cow_x := 0.0
var _cow_active := false
var _cow_departed := false
## Run time at which the next pass may start. Set when a pass finishes, so the
## chaser recurs on a fixed cadence instead of appearing only once per run.
var _cow_next_at := 0.0
## True while an imminent queued flying cow (or active flying cow) should prevent
## the next chaser pass from entering. Existing passes are unaffected.
var _cow_spawn_blocked_by_flight := false
## Kept for solver/debug compatibility; new logic never suspends an active chaser.
var _chaser_suspended := false
var invincible_mode := false
var _cow_elapsed_ms := 0.0
var _elapsed := 0.0
var _cow_frames: Array = []
var _cow_anim := 0.0
## Constrained-random hazard planner. Owns all cactus / flying-cow placement.
var _director: SpawnDirector
## Independent seeded roll so decoy selection never perturbs the hazard planner.
var _decoy_rng := RandomNumberGenerator.new()
## Developer cheat: preserve normal planner geometry but render every future cactus
## as a harmless fake. This survives run restarts until the player toggles it off.
var force_fake_cacti := false
## Seconds until an imminent hazard reaches the player, for the warning UI.
var warn_eta := 999.0
var warn_kind := -1
## How close that hazard is, 0..1. Drives cue alpha only, never the wording.
var warn_urgency := 0.0
## "queued" (still planned) or "live" (already in the world and approaching).
var warn_source := ""
## Stable id of the threat the cue refers to, so the HUD keeps one cue per threat.
var warn_threat_id := 0

@onready var obstacles: Node2D = $Obstacles


func _ready() -> void:
	# The world is driven by `resume()`/`stop()` rather than by the pause state, so
	# it must not inherit PAUSABLE. Left inheriting (the default, PROCESS_MODE_PAUSABLE)
	# its physics callback could end up disabled while `running` read true and
	# `is_physics_processing()` reported true as well -- the world then silently
	# stopped advancing after a pause/death cycle. Reproduced: after a death and a
	# restart, `_elapsed` stayed 0.000 for every subsequent frame while every state
	# flag claimed the world was live.
	process_mode = Node.PROCESS_MODE_ALWAYS
	_pool = ObjectPool.new()
	add_child(_pool)
	_pool.warm(OBSTACLE_SCENE, POOL_PREWARM)

	# Hazard planning. Seeded so a run can be reproduced exactly for debugging.
	_director = SpawnDirector.new()
	set_seed(_make_seed())

	_cow = Sprite2D.new()
	Palette.bind_art(_cow, Palette.Art.COW)
	_cow.texture = load("res://assets/sprites/char/cow_run_0.png")
	_cow.visible = false
	# The chaser must not vanish under foreground scenery or the speed-effect layer
	# during its short first pass. Pin it above all world-space art/effects; HUD
	# CanvasLayers remain above it, while the moving sprite itself stays readable.
	_cow.z_as_relative = false
	_cow.z_index = 90
	add_child(_cow)
	# Anchor by the feet: the cow's node position then *is* its ground line, so it
	# stands on the same lane as the horse no matter which frame is showing.
	Anchoring.bottom_center(_cow)
	var cow_art := Anchoring.used_rect(_cow.texture)
	if cow_art.size.y > 0:
		_cow.scale = Vector2.ONE * (COW_ART_HEIGHT / float(cow_art.size.y))
	_cow_details = Node2D.new()
	_cow_details.set_script(load("res://scripts/cow_cartoon_details.gd"))
	_cow_details.call("set_flying_mode", false)
	_cow_details.call("set_chaser_aiming", true)
	_cow_details.position = _cow.offset
	_cow.add_child(_cow_details)
	_cow_frames = []
	for i in 8:
		_cow_frames.append(load("res://assets/sprites/char/cow_run_%d.png" % i))

	set_physics_process(false)


func resume() -> void:
	running = true
	_paused = false
	set_physics_process(true)


func stop() -> void:
	running = false
	_paused = false
	set_physics_process(false)


## Freeze / thaw the simulation WITHOUT touching `running`.
##
## `game.gd` pauses by setting `get_tree().paused = true`, and this node is
## PROCESS_MODE_ALWAYS so that the unpause command can still reach it. That mode
## means the engine keeps calling `_physics_process` while the tree is paused, so
## the pause has to be stated explicitly here rather than inferred from `running`
## -- otherwise the world advances through a pause while every PAUSABLE child
## (the player, all obstacles) is frozen, which is the stacked-obstacle defect.
##
## Nothing is recomputed and nothing is dropped: the caller's state is left
## exactly as it was, so a resume continues from the same instant.
## Freeze / thaw the simulation WITHOUT touching `running`.
##
## `running` stays the run's own INTENT ("this run is live"), and `_paused` is the
## separate hold the pause menu puts on it. Keeping them apart is what lets a
## resume restore exactly the state that was paused: a world that was live resumes
## live, and a world that had been stopped stays stopped.
##
## Nothing is recomputed and nothing is dropped, so a resume continues from the
## same instant -- no hazards are back-filled, the difficulty does not advance and
## the chaser keeps its phase.
func set_paused(paused: bool) -> void:
	_paused = paused


func set_invincible_mode(enabled: bool) -> void:
	invincible_mode = enabled


## True when world simulation is effectively frozen: either stopped outright or
## held by a paused tree. The pause branch in `_physics_process` uses this, and it
## is exposed so the acceptance tests can assert it rather than re-deriving it.
func is_frozen() -> bool:
	return not _running or _paused


## Keep physics processing in step with `running`.
##
## Callers (including tests) may set `running` directly. If processing is only
## toggled inside `resume()`/`stop()`, such a caller can end up with
## `running == true` while physics processing is still disabled -- the world then
## silently never advances. That is exactly what happened once the death path began
## calling `stop()`: the rules suite's chaser section set `running = true` by hand
## and `_elapsed` never moved.
func _sync_processing() -> void:
	if is_physics_processing() != running:
		set_physics_process(running)


func reset() -> void:
	boss_arena = false
	quiet_road = false
	cow_previous_x = -COW_WIDTH
	score = 0.0
	distance = 0.0
	speed = SPEED_INITIAL
	_distance_speed_tier = 1
	_elapsed = 0.0
	# A reset must never inherit a pause hold from the run it replaces.
	_paused = false
	_cow_x = -COW_WIDTH
	_cow_active = false
	_cow_departed = false
	_cow_next_at = COW_START_DELAY
	_cow_spawn_blocked_by_flight = false
	_chaser_suspended = false
	# The off-field wait and its clear ledger are per RUN: a restart must not carry
	# "already cleared" ids into a road that has not spawned those hazards yet.
	_cow_waiting = false
	_cow_wait_elapsed = 0.0
	_cleared_threats.clear()
	_recent_clears.clear()
	_cow_elapsed_ms = 0.0
	_cow.visible = false
	_cow_details.call("set_chaser_aiming", true)
	warn_eta = 999.0
	warn_kind = -1
	warn_urgency = 0.0
	warn_source = ""
	warn_threat_id = 0
	# Drop the previous run's cue immediately: a stale warning must never survive
	# into a new run (reproduced defect R4).
	Events.hazard_warning.emit(-1, 999.0, 0.0, "")
	if _director != null:
		_director.reset(distance, speed)
	recycle_all()
	Events.cow_distance_changed.emit(0.0)
	Events.distance_changed.emit(0)
	Events.distance_speed_tier_changed.emit(_distance_speed_tier)


## --- reproducibility ------------------------------------------------------
## The run seed is fixed for the session unless the caller overrides it, so a
## reported bad pattern can be replayed exactly.
var run_seed: int = 0


func set_seed(s: int) -> void:
	run_seed = s
	_decoy_rng.seed = s + 104729
	if _director != null:
		_director.configure(s)


func _make_seed() -> int:
	# `--seed N` on the command line forces a reproducible run; otherwise pick one
	# and print it so a player can quote it in a bug report.
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if args[i] == "--seed" and i + 1 < args.size():
			return int(args[i + 1])
	var s := int(Time.get_unix_time_from_system()) ^ (randi() & 0xFFFF)
	print("[spawn] run seed = %d" % s)
	return s


## The hazards the director has emitted so far, for a death post-mortem.
func spawn_log() -> Array:
	if _director == null:
		return []
	return _director.log_entries


## Named templates in play, for the docs and the audit.
func template_names() -> Array:
	var out := []
	for t in SpawnDirector.TEMPLATES:
		out.append(String(t["name"]))
	return out


func _physics_process(delta: float) -> void:
	# THE PAUSE GUARD. This node is PROCESS_MODE_ALWAYS, so the engine calls this
	# even while `get_tree().paused` is true. Without the `_paused` term the world
	# scored, accelerated, spawned and swept the chaser straight through a pause
	# while the player and every obstacle were frozen -- the stacked-obstacle
	# defect (measured: 53 px and 41 px cactus net clearance after a 13 s pause,
	# against a 230 px floor).
	#
	# `delta` under `time_scale == 0` (the death hitstop) is already 0, so no
	# separate guard is needed for that; it is covered by the same "advance by
	# delta" discipline used everywhere here.
	if not running or _paused:
		return
	# A zero or negative delta can only come from a frozen time scale. Advancing
	# by it would be a no-op anyway, but skipping explicitly keeps `_elapsed`
	# monotonic and makes a stray negative step impossible.
	if delta <= 0.0:
		return
	_elapsed += delta

	_update_speed(delta)
	if challenge_mode and boss_arena:
		# The challenge distance keeps counting while the encounter owns the field.
		distance += speed * delta
		Events.distance_changed.emit(distance_meters())
		_tick_cow(delta)
		score += SCORE_PER_SECOND * delta
		Events.score_changed.emit(int(score), SaveData.best_score)
		Events.speed_changed.emit(speed, _speed_tier())
		return
	if challenge_mode and not quiet_road \
			and distance + speed * delta >= CHALLENGE_QUIET_METERS * PIXELS_PER_METER:
		enter_quiet_road()
	if _director != null:
		_director.set_context(speed, score)
		# The run clock, so the validator models the chaser on the same timeline
		# the player faces rather than assuming it has not started yet.
		_director.set_elapsed(_elapsed)
		# Keep the validator's chaser model on the same sweep the player sees, so
		# "is this pattern survivable" includes the hazard that most often kills.
		_director.set_chaser_state(_cow_active, _cow_x, _cow_elapsed_ms,
			_chaser_suspension_remaining())
	for child in obstacles.get_children():
		var obstacle := child as Obstacle
		if obstacle != null and obstacle.is_active():
			obstacle.world_speed = speed
	if not quiet_road:
		_tick_spawner(delta)
	# Record hazards the horse has genuinely passed BEFORE the cow decides whether
	# the lane is clear enough to enter, so a clear made this very step counts.
	_track_cleared_threats()
	# The chaser is ticked even on the quiet road so a pass that is ALREADY running
	# finishes and leaves the screen instead of freezing in place. `_tick_cow()`
	# refuses to START a new pass while `quiet_road` is set, so this cannot admit a
	# new threat; it only lets the visible one complete its normal sweep.
	_tick_cow(delta)

	distance += speed * delta
	_apply_distance_speed_tiers()
	score += SCORE_PER_SECOND * delta
	# Update bests in memory on the same simulation tick as score/distance. Disk
	# checkpoints remain throttled separately in SaveData to avoid frame hitches.
	if not challenge_mode:
		SaveData.update_run_records(int(score), distance)
	Events.distance_changed.emit(distance_meters())
	Events.score_changed.emit(int(score), SaveData.best_score)
	Events.speed_changed.emit(speed, _speed_tier())
	if player != null:
		player.set_world_speed(speed)


func _update_speed(delta: float = 1.0 / 60.0) -> void:
	speed = RoadModules.advance_speed(speed, score, delta * (0.5 if boss_arena else 1.0))


## The 1900 m boundary is a SPAWNING boundary, not a cleanup.
##
## It stops new threats from being planned or admitted and cancels anything still
## queued, but hazards ALREADY on the road keep travelling and finish their own
## pass. Wiping them here used to make cacti that the player could still see vanish
## mid-approach, which reads as the game deleting a hazard it already showed them.
## The 1800->1900 m BGM fade is what makes the stretch read as a wind-down; the road
## itself empties naturally as those remaining hazards slide off the left edge.
func enter_quiet_road() -> void:
	quiet_road = true
	# Only the not-yet-spawned side of the ledger is cancelled.
	if _director != null:
		_director.cancel_pending("challenge_1900_clearance")
	_cow_spawn_blocked_by_flight = false
	_cow_waiting = false
	_clear_warning()


## Challenge-only developer shortcut. Preserve this run's score/hearts/clock,
## clear threats atomically and let the normal 1900->2000 approach play out.
func skip_to_boss_approach() -> bool:
	if not challenge_mode or boss_arena:
		return false
	distance = CHALLENGE_QUIET_METERS * PIXELS_PER_METER
	enter_quiet_road()
	_apply_distance_speed_tiers()
	Events.distance_changed.emit(distance_meters())
	Events.speed_changed.emit(speed, _speed_tier())
	if player != null:
		player.set_world_speed(speed)
	return true


## The 2000 m arena entry is the real "road is over" boundary, so THIS is where the
## field is cleared. It has to be, for two concrete reasons rather than tidiness:
##
##   * once `boss_arena` is set, `_physics_process()` returns early and never
##     advances obstacle positions again, so any surviving cactus would freeze
##     mid-screen for the whole fight;
##   * the encounter owns the single chaser slot (`spawn_boss_cow()` refuses while a
##     cow is active, and `_observe_cow()` would adopt a leftover road cow as its
##     weapon), so a road cow still in flight must be retired first.
##
## Clearing here rather than at 1900 m is what lets hazards the player can already
## see finish their pass on the approach instead of vanishing.
func enter_boss_arena() -> void:
	enter_quiet_road()
	boss_arena = true
	recycle_all()
	dismiss_cow()
	Events.distance_changed.emit(distance_meters())


## Reuse the existing sprite, AIM/Sprint model and collider; this is not a new
## cow type. Its only owner during the encounter is the Boss controller.
func spawn_boss_cow() -> void:
	if not boss_arena or _cow_active:
		return
	_cow_active = true
	_cow_departed = false
	_cow_elapsed_ms = 0.0
	_cow_x = -COW_WIDTH
	cow_previous_x = _cow_x
	_cow.flip_h = false
	_cow.visible = true
	_cow.position = Vector2(_cow_x, ground_y)
	_cow_details.call("set_chaser_aiming", true)
	Events.cow_spawned.emit()
	Audio.play_sfx(&"charge")


func dismiss_cow() -> void:
	_cow_active = false
	_cow_departed = true
	_cow.visible = false
	_cow_details.call("set_chaser_aiming", true)


func distance_meters() -> int:
	return int(floor(distance / PIXELS_PER_METER))


## Distance milestones no longer ADD speed; they raise the ceiling the continuous
## ramp is allowed to reach. Each step is still +100 px/s and the distance gaps
## still grow by one base interval per upgrade (+200 m, +400 m, +600 m, ...), so
## the run still gets faster over distance -- but the speed itself moves only
## through `RoadModules.advance_speed`, which is smooth and acceleration-bounded.
##
## The old form (`speed += DISTANCE_SPEED_TIER_STEP`) produced a real gear change:
## speed, leg cadence, warning lead and obstacle travel all jumped in one frame.
## The tier EVENT is still emitted on the same crossing, so the HUD popup and every
## existing assertion keyed to `distance_speed_tier_changed` behave unchanged.
func _apply_distance_speed_tiers() -> void:
	var reached := _milestone_tier_for_distance()
	if reached <= _distance_speed_tier:
		return
	_distance_speed_tier = reached
	Events.distance_speed_tier_changed.emit(_distance_speed_tier)


## How many distance milestones the run has passed. Kept separate from the speed
## step so the count and the ceiling can never disagree.
func _milestone_tier_for_distance() -> int:
	var meters := distance_meters()
	var tier := 1
	while tier < 64:
		var milestone := SPEED_TIER_DISTANCE_METERS * float(tier * (tier + 1)) * 0.5
		if float(meters) < milestone:
			break
		tier += 1
	return tier


## The speed ceiling this run is currently allowed to reach. With the additive
## milestone model this is simply the hard maximum; the distance contribution is a
## BONUS folded into the target, not a clamp. Kept as a named accessor because the
## arena and several tests speak in terms of "the ceiling".
func speed_ceiling() -> float:
	return RoadModules.speed_ceiling(distance_meters())


## The distance-milestone speed bonus this run has earned, in px/s.
func milestone_speed_bonus() -> float:
	return RoadModules.milestone_speed_bonus(distance_meters())


func _speed_tier() -> int:
	return RoadModules.speed_tier(speed)


# ---------------------------------------------------------------- spawning
## Spawning is delegated to `SpawnDirector`, which picks a valid challenge template
## and proves every resulting pattern solvable before it is allowed into the run.
## See `spawn_director.gd` for the constraints, templates and difficulty budget.
func _tick_spawner(delta: float) -> void:
	if challenge_mode and (quiet_road or boss_arena):
		_clear_warning()
		return
	if _director == null:
		_cow_spawn_blocked_by_flight = _count_active(Obstacle.Kind.FLYING_COW) > 0
		# No planner: nothing can be inbound, so the cue must not keep its last
		# value. Leaving it stale was reproduced as a visible ghost warning.
		if warn_kind >= 0:
			_clear_warning()
		return
	# No hazards during the opening grace, so a run always starts calmly.
	if _elapsed < OPENING_GRACE:
		_cow_spawn_blocked_by_flight = false
		_clear_warning()
		return

	# Keep the warning in sync with what is ACTUALLY coming.
	#
	# This used to read `upcoming()`, which only walks the pending queue, so a
	# hazard dropped out of the warning the instant it spawned -- even though it
	# was still 1.7 s from the player at 900 px/s. `live_threats()` tracks queued
	# AND spawned hazards on one timeline by id, so the cue survives the handover.
	var live := _live_threat_positions()
	var threats := _director.live_threats(distance, speed, live)
	_cow_spawn_blocked_by_flight = _flight_threat_blocks_chaser(threats)
	warn_eta = 999.0
	warn_kind = -1
	warn_urgency = 0.0
	warn_source = ""
	warn_threat_id = 0
	for t in threats:
		if bool(t.get("behind", false)):
			continue
		var eta := float(t["eta"])
		if eta < warn_eta:
			warn_eta = eta
			warn_kind = int(t["kind"])
			warn_urgency = float(t.get("urgency", 0.0))
			warn_source = String(t.get("source", ""))
			warn_threat_id = int(t.get("id", 0))
	Events.hazard_warning.emit(warn_kind, warn_eta, warn_urgency, warn_source)

	var spawn := _director.poll(distance, speed, score)
	if spawn.is_empty():
		return
	var kind := int(spawn["kind"])
	# NO POST-POLL DROPPING.
	#
	# The concurrency caps and the flying-cow unlock used to be enforced HERE,
	# after `poll()` had already consumed the hazard from the plan. That silently
	# TRIMMED a module mid-play: the director had accepted and verified a
	# three-hazard module as a unit, the world emitted two of its hazards, and the
	# player met a fragment whose spacing had never been validated -- which is one
	# of the ways the 230 px floor was violated in the real scene.
	#
	# Both constraints now live in `SpawnDirector._can_admit`, evaluated against
	# the module's COMPLETE hazard list before it is accepted, so a module that
	# cannot be delivered in full is deferred, re-picked, or replaced by the
	# verified connector instead of being trimmed.
	#
	# The assertions below are the guard that keeps the two in step: the director
	# must not hand out a hazard the world would have refused. They are cheap and
	# they turn a silent divergence into a loud one.
	if kind == SpawnDirector.KIND_CACTUS \
			and _count_active(Obstacle.Kind.CACTUS) >= CACTUS_MAX_COUNT:
		_caps_violated += 1
		push_warning("[spawn] director emitted a cactus over the concurrency cap "
			+ "(admission gate out of step with the world)")
	if kind == SpawnDirector.KIND_COW \
			and (_count_active(Obstacle.Kind.FLYING_COW) >= FLYING_COW_MAX_COUNT \
				or _elapsed < FLYING_COW_SPAWN_DELAY):
		_caps_violated += 1
		push_warning("[spawn] director emitted a flying cow the world cannot "
			+ "accept (admission gate out of step with the world)")
	# Keep the planner's cactus geometry and spacing guarantee. Normally only a
	# small share are harmless lookalikes; the developer cheat forces all future
	# planned cacti to use that visual kind without changing the plan itself.
	var visual_kind := _visual_kind_for_spawn(kind)
	# Place it so it arrives after exactly the lead time the director planned.
	_spawn(visual_kind, float(spawn.get("spawn_x", SPAWN_X)),
		int(spawn.get("id", 0)), float(spawn.get("cactus_vis", 0.0)))


## A crowded field holds the next cow until two distinct threats are dodged.
const COW_WAIT_THREAT_LIMIT := 2
var _cow_waiting := false
var _cow_wait_elapsed := 0.0
var _cleared_threats: Dictionary = {}
var _recent_clears: Array = []


## Live hazards still capable of reaching the horse.
func _live_danger_threats() -> Array:
	var out: Array = []
	for child in obstacles.get_children():
		var obstacle := child as Obstacle
		if obstacle == null or not obstacle.is_active():
			continue
		if obstacle.kind == Obstacle.Kind.FAKE_CACTUS:
			continue
		# Already behind the horse: it cannot force a decision any more.
		if obstacle.hitbox().end.x <= player_hitbox_left():
			continue
		out.append(obstacle)
	return out


func player_hitbox_left() -> float:
	if player != null:
		return player.position.x - PlayerHorse.BODY_WIDTH * 0.5
	return PLAYER_X - 20.0


## True while the crowd in the danger zone must keep a new cow off the field.
func _threat_crowd_blocks_cow() -> bool:
	return _live_danger_threats().size() >= COW_WAIT_THREAT_LIMIT


## Record that a hazard has been safely passed, keyed by its unique id so the same
## obstacle can never be counted twice.
func note_threat_cleared(threat_id: int, kind: int) -> void:
	if threat_id == 0 or _cleared_threats.has(threat_id):
		return
	_cleared_threats[threat_id] = kind
	_recent_clears.append({"id": threat_id, "kind": kind, "at": _elapsed})


## Has the player cleared a qualifying pair since `since`?
##
## A qualifying pair is either TWO cacti, or ONE cactus plus ONE flying cow.
## Two flying cows cannot coexist (`FLYING_COW_MAX_COUNT == 1`), so that case
## cannot arise and is deliberately not invented here.
func _cleared_pair_since(since: float) -> bool:
	var cacti := 0
	var cows := 0
	for entry in _recent_clears:
		if float(entry["at"]) < since:
			continue
		if int(entry["kind"]) == Obstacle.Kind.FLYING_COW:
			cows += 1
		else:
			cacti += 1
	if cacti >= 2:
		return true
	return cacti >= 1 and cows >= 1


func _track_cleared_threats() -> void:
	if not _cow_waiting or player == null or not player.is_alive():
		return
	var left := player_hitbox_left()
	for child in obstacles.get_children():
		var obstacle := child as Obstacle
		if obstacle == null or not obstacle.is_active() or obstacle.counted_clear:
			continue
		if obstacle.kind == Obstacle.Kind.FAKE_CACTUS or obstacle.hitbox().end.x > left:
			continue
		obstacle.counted_clear = true
		if not obstacle.made_contact and obstacle.previous_hitbox().end.x > left:
			note_threat_cleared(obstacle.threat_id, obstacle.kind)


func is_cow_waiting() -> bool:
	return _cow_waiting


func cow_wait_seconds() -> float:
	return _cow_wait_elapsed


## Allow a complete jump before the next road hazard needs a posture change.
func _cow_lane_end() -> float:
	var clear_x := PLAYER_X + PlayerHorse.BODY_WIDTH * 0.5
	var sweep := RoadModules.chaser_travel_px(-COW_WIDTH, clear_x)
	var recovery := RoadModules.travel_px(0.85, speed, score)
	return distance + sweep + recovery + RoadModules.COW_HALF_W + PlayerHorse.BODY_WIDTH


func _cow_entry_is_safe() -> bool:
	var reserved_span := _cow_lane_end() - distance
	var player_right := player_hitbox_left() + PlayerHorse.BODY_WIDTH
	for obstacle in _live_danger_threats():
		var edge: float = obstacle.hitbox().position.x
		var gap := edge - player_right
		if obstacle.kind == Obstacle.Kind.FLYING_COW:
			gap = RoadModules.flying_cow_gap(obstacle.position.x) \
				- RoadModules.flying_cow_gap(player_right + obstacle.hitbox().size.x * 0.5)
		if gap <= reserved_span:
			return false
	return _director == null or not _director.has_arrival_before(_cow_lane_end())


func set_force_fake_cacti(enabled: bool) -> void:
	force_fake_cacti = enabled


func _visual_kind_for_spawn(kind: int) -> int:
	if kind != SpawnDirector.KIND_CACTUS:
		return kind
	# DECOYS ARE CHALLENGE-ONLY, AND ENDLESS NEVER SPAWNS THEM.
	#
	# This is the inverse of the earlier rule. Endless is the relaxed, score-chasing
	# mode: a harmless lookalike there is only a source of confusion, so every cactus
	# an endless run meets is real. Challenge is the deliberate dodge test, where a
	# decoy is a genuine read -- you must identify the hazard, not just react to the
	# colour -- so it keeps them, at a higher rate than before.
	if not challenge_mode:
		return Obstacle.Kind.CACTUS
	if force_fake_cacti or _decoy_rng.randf() < FAKE_CACTUS_CHANCE:
		return Obstacle.Kind.FAKE_CACTUS
	return Obstacle.Kind.CACTUS


## How many times the director handed out a hazard the world's own limits would
## have refused. It must stay 0: a non-zero count means the admission gate and the
## world disagree, and a module is being trimmed again.
var _caps_violated := 0


## Live obstacle positions, keyed by threat id, for the warning tracker.
func _live_threat_positions() -> Array:
	var out := []
	for child in obstacles.get_children():
		var o := child as Obstacle
		if o != null and o.is_active() and o.threat_id != 0:
			out.append({"id": o.threat_id, "x": o.position.x})
	return out


## Drop the inbound cue and tell the HUD. One place, so no path can forget a field
## and leave a stale/dangling warning behind.
func _clear_warning() -> void:
	warn_eta = 999.0
	warn_kind = -1
	warn_urgency = 0.0
	warn_source = ""
	warn_threat_id = 0
	Events.hazard_warning.emit(-1, 999.0, 0.0, "")


## New chaser passes wait until a flying cow has actually cleared, with a small
## lead before the 1.6 s HUD warning. Do not use this gate to stop an active cow.
func _flight_threat_blocks_chaser(threats: Array) -> bool:
	for threat in threats:
		if bool(threat.get("behind", false)):
			continue
		if int(threat.get("kind", -1)) == SpawnDirector.KIND_COW \
				and float(threat.get("eta", INF)) <= FLYING_COW_CHASER_HOLD_ETA:
			return true
	return false


func _count_active(kind: int) -> int:
	var n := 0
	for child in obstacles.get_children():
		var o := child as Obstacle
		if o == null or not o.is_active():
			continue
		var matches_kind := o.kind == kind
		# The planner conservatively counts a fake as a planned cactus too, so keep
		# the world's admission-cap assertion on the same ground-obstacle category.
		if kind == Obstacle.Kind.CACTUS:
			matches_kind = o.kind in [Obstacle.Kind.CACTUS, Obstacle.Kind.FAKE_CACTUS]
		if matches_kind:
			n += 1
	return n


## Public visual clearance shared by BOTH modes and all replay harnesses.
## Cow feet sit on the cow's own flight line, which is deliberately a little BELOW
## the horse-head art line so the cow does not read as hovering over the horse.
## Collision is a crouch-only horizontal posture rule, not the old 60px body y.
func flying_cow_clearance() -> float:
	return RoadModules.COW_UNDER


## `spawn_x` defaults to the original fixed entry point so existing callers (and
## tests) that spawn without an explicit position keep their old behaviour; the
## director passes a speed-derived position to hold the warning lead constant.
##
## `cactus_vis` is the VISUAL height the road module pinned for this cactus. It is
## what makes the collider a known size, so the module's spacing arithmetic is
## about the cactus that is really there. 0 keeps the legacy random sizing that
## tests spawning obstacles directly rely on.
func _spawn(kind: int, spawn_x := SPAWN_X, threat_id := 0,
		cactus_vis := 0.0) -> void:
	if challenge_mode and (quiet_road or boss_arena):
		return
	if kind == Obstacle.Kind.FAKE_CACTUS and not challenge_mode:
		kind = Obstacle.Kind.CACTUS
	var o: Obstacle = _pool.acquire(OBSTACLE_SCENE)
	_pool.ensure_parent(o, obstacles)
	# Hazards enter from the right and travel left toward the horse. The director
	# computes the entry point from the speed so the time-to-arrival is constant.
	o.position.x = spawn_x
	o.threat_id = threat_id
	o.cactus_vis = cactus_vis

	o.setup(kind, speed, ground_y, flying_cow_clearance())
	if not o.recycled.is_connected(recycle):
		o.recycled.connect(recycle)

	# MODULE CONTRACT CHECK. A road module computed this cactus's spacing from a
	# BOUNDED collider envelope: it must stay inside `CACTUS_HIT_W` wide and
	# `top <= CACTUS_TOP_MAX`, whichever of the three sprites this cactus draws.
	#
	# The check asserts that ENVELOPE, not equality with one particular sprite's
	# width. Which sprite is drawn legitimately varies the width between roughly
	# 19 and 29 px, and comparing against a single figure produced a spurious
	# warning for every narrow cactus.
	#
	# If the envelope is ever exceeded, the module's spacing arithmetic no longer
	# describes the hazard the player meets -- which is exactly the defect the
	# pinned size exists to remove -- so it is reported rather than assumed away.
	if kind in [Obstacle.Kind.CACTUS, Obstacle.Kind.FAKE_CACTUS] \
			and cactus_vis > 0.0 and collider_checks:
		var worst_w: float = RoadModules.real_cactus_w(cactus_vis)
		var top_ok: bool = o.built_hit_top <= RoadModules.CACTUS_TOP_MAX + 0.01
		if o.built_hit_w > worst_w + 0.01 or not top_ok:
			collider_mismatches += 1
			if collider_mismatches <= 5:
				push_warning("[spawn] cactus collider w=%.2f top=%.2f exceeds the module envelope (w<=%.2f top<=%.2f)"
					% [o.built_hit_w, o.built_hit_top, worst_w,
						RoadModules.CACTUS_TOP_MAX])

	Events.obstacle_spawned.emit(o)
	if kind == Obstacle.Kind.FLYING_COW:
		Audio.play_sfx(&"charge")


## Set false to disable the module-contract collider check (tests that spawn with
## legacy random sizing do not make a promise to check).
var collider_checks := true
## How many times a spawned cactus disagreed with the size its module promised.
var collider_mismatches := 0


## Return an obstacle to the pool. Called by obstacles themselves.
func recycle(o: Obstacle) -> void:
	# Retire its threat so the warning cannot outlive the hazard it describes.
	if o != null and o.threat_id != 0 and _director != null:
		_director.note_threat_resolved(o.threat_id)
		o.threat_id = 0
	_pool.release(OBSTACLE_SCENE, o)


## Retire every active obstacle.
##
## FACTORED OUT OF `reset()` so there is one implementation: `reset()` used to
## inline this loop, and a second copy anywhere else would be free to drift from
## it (forgetting `note_threat_resolved`, say, and leaving the warning cue
## pointing at a hazard that no longer exists).
func recycle_all() -> void:
	for child in obstacles.get_children():
		var o := child as Obstacle
		if o != null and o.is_active():
			recycle(o)


## The original has no per-obstacle reward: passing a hazard changes nothing.
## It survives as a hook so the HUD can react, but it must not alter the chase.
func reward_passed_obstacle(kind: Obstacle.Kind) -> void:
	Events.obstacle_passed.emit("flying_cow" if kind == Obstacle.Kind.FLYING_COW else "cactus")


# ---------------------------------------------------------------- chaser
## A released chaser completes its pass at the shared road speed curve.
func _chaser_suspension_remaining() -> float:
	return 0.0


func _tick_cow(delta: float) -> void:
	cow_previous_x = _cow_x
	if not _cow_active and (boss_arena or quiet_road):
		return
	# Flying cows only gate a FUTURE chaser. Never hide, reset or teleport a cow
	# already on the runway; let that pass finish at its normal speed.
	_chaser_suspended = false
	if not _cow_active:
		if _elapsed < _cow_next_at:
			return
		if not _cow_waiting and _threat_crowd_blocks_cow():
			_cow_waiting = true
			_cleared_threats.clear()
			_recent_clears.clear()
		if _cow_waiting:
			_cow_wait_elapsed += delta
			if not _cleared_pair_since(0.0):
				return
		if _cow_spawn_blocked_by_flight or not _cow_entry_is_safe():
			return
		if _director != null:
			_director.reserve_chaser_lane(_cow_lane_end())
		_cow_waiting = false
		_cow_wait_elapsed = 0.0
		_cleared_threats.clear()
		_recent_clears.clear()
		_cow_active = true
		_cow_departed = false
		_cow_elapsed_ms = 0.0
		_cow_x = -COW_WIDTH
		cow_previous_x = _cow_x
		_cow.flip_h = false
		_cow.visible = true
		_cow.position = Vector2(_cow_x, ground_y)
		_cow_details.call("set_chaser_aiming", true)
		Events.cow_spawned.emit()
		Events.cow_distance_changed.emit(0.0)
		Audio.play_sfx(&"charge")
		return

	_cow_elapsed_ms += delta * 1000.0
	var was_aiming := _cow_x < COW_AIM_X
	# Each pass is one left-to-right sweep. Leaving the right edge finishes it and
	# schedules the next; the chaser never wraps or reverses mid-pass.
	_cow_x = RoadModules.chaser_step(_cow_x, speed, delta)
	_cow.flip_h = false
	var aiming := _cow_x < COW_AIM_X
	if was_aiming and not aiming:
		Audio.play_sfx(&"charge")
	if aiming != was_aiming:
		_cow_details.call("set_chaser_aiming", aiming)

	Events.cow_distance_changed.emit(maxf(0.0, PLAYER_X - _cow_x))

	_cow_anim += delta
	var f := int(_cow_anim * 13.0) % _cow_frames.size()
	if _cow.texture != _cow_frames[f]:
		_cow.texture = _cow_frames[f]
		Anchoring.bottom_center(_cow)
		_cow_details.position = _cow.offset

	# Keep the chaser's visual size stable: sprint changes its speed, not its scale.
	# Its gameplay hitbox remains unchanged and separate from this presentation.
	var used_h := 0.0
	var t: Texture2D = _cow.texture
	if t != null:
		var used := Anchoring.used_rect(t)
		used_h = float(used.size.y)
	if used_h > 0.0:
		_cow.scale = Vector2.ONE * (COW_ART_HEIGHT / used_h)
	_cow.position = Vector2(_cow_x, ground_y)
	# Only a slight warm tint at close range; the tint must not read as size.
	var closeness := clampf(1.0 - absf(PLAYER_X - _cow_x) / 420.0, 0.0, 1.0)
	_cow.modulate = Color(1, 1, 1, 1).lerp(Color(1.0, 0.78, 0.78, 1.0), closeness * 0.7)
	if not boss_arena and _cow_x - Anchoring.drawn_width(_cow) * 0.5 >= VIEWPORT_WIDTH:
		_cow_active = false
		_cow_departed = true
		_cow.visible = false
		_cow_details.call("set_chaser_aiming", true)
		# Schedule the next pass. Measuring the gap from NOW (not from the previous
		# spawn) keeps the quiet window honest as the world accelerates.
		_cow_next_at = _elapsed + CHASER_REARM_DELAY

	# Contact is a real hitbox test against the horse, done by the game controller
	# (`game.gd`), exactly like the original's `check_collisions`. The cow does not
	# end the run by reaching an abstract distance -- it has to actually overlap.


## Cow body box, matching the original's 50 x 40 entity (hitbox 40 x 30).
const COW_WIDTH := 50.0
const COW_HEIGHT := 40.0


## World-space hitbox of the cow, mirroring `Cow.get_rect()`:
## `Rect(x + 5, y + 5, width - 10, height - 10)`, bottom-anchored to the lane.
func cow_hitbox() -> Rect2:
	var top := ground_y - COW_HEIGHT + 5.0
	return Rect2(_cow_x + 5.0, top, COW_WIDTH - 10.0, COW_HEIGHT - 10.0)


## Current state of the two-phase chaser; x makes the state deterministic and replayable.
func chaser_phase() -> ChaserPhase:
	return ChaserPhase.AIMING if _cow_x < COW_AIM_X else ChaserPhase.SPRINTING


## True once the cow has appeared (the HUD uses this for its warning banner).
func cow_active() -> bool:
	return _cow_active


## How close the cow is to the horse, 0 (far) .. 1 (level). Drives the HUD meter.
func cow_gap_ratio() -> float:
	if not _cow_active:
		return 0.0
	return clampf(1.0 - absf(PLAYER_X - _cow_x) / 420.0, 0.0, 1.0)
