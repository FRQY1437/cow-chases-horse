extends Node2D
## Independent NOMI 诺米 encounter. The game calls step() AFTER horse/world movement.
## No _process/_physics_process, scene dependencies, assets or Engine.time_scale.
## Coordinates and public hitboxes use the 800 x 600 logical gameplay canvas.
## World contract: cow_active(), cow_hitbox(), _cow_x, speed, is_frozen(),
## spawn_boss_cow(), dismiss_cow(); boss_arena motion belongs to the world.

signal damage_requested(reason: StringName)
## Kept for older probes; the root now waits for rescue_finished instead.
signal victory_requested
signal rescue_started(won: bool)
signal rescue_finished(won: bool)
signal status_changed(text: String, cow_text: String)
## Combat-stage edge only: reset/intro phase 0 and phase-three subphases are not
## new combat stages. The game owns presentation (including music) via this signal.
signal phase_changed(new_phase: int)
## Emitted when the neck lunge actually drives out, so the game can add camera
## shake without this controller depending on Events/FxLayer.
signal strike_shake_requested(strength: float, duration: float)
## Emitted for the physical cow payoff, kept separate from sentence accents.
signal cow_impact_requested
## Emitted on the accented attack of a sentence so the game can add a short impact
## sound. Kept as a signal so this controller still never touches Audio directly.
signal accent_requested(kind: String)
## The story beat where the horse actually rams the sleeping goose awake. The game
## uses this to start the Boss music: the road BGM is deliberately silent from the
## 1800 m mark until this moment, so the fight opens on its own track.
signal goose_awakened
## The goose's roar actually begins. This is the EXPLICIT event point the 1900 m
## cutscene's input lock waits for: the player is released on this beat rather than
## on an invented timer, and the same beat carries the audible shout so it can be
## heard as well as asserted.
signal roar_started

const GROUND_Y := 470.0
const HORSE_X := WorldScroller.PLAYER_X
const HOME := Vector2(710.0, GROUND_Y)
const UPPER_Y := GROUND_Y - RoadModules.HEAD_LINE_CLEARANCE
const GOOSE_SCALE := 1.5
const DIVE_HEAD_LOCAL := Vector2(-75.0, -30.0)
const LOWER_Y := 450.0
const FEATHER_LOWER_SHIFT := 12.0
const FEATHER_UPPER_Y := GROUND_Y - RoadModules.HEAD_LINE_CLEARANCE - FEATHER_LOWER_SHIFT
const FEATHER_SPEED := 620.0
const FEATHER_SIZE := Vector2(36.0, 14.0)
## The locked-route tell is a FULL-WIDTH lane band: it marks the whole dangerous
## height, so it must never be shortened to start at the goose (x710) -- that left
## only a ~74 px stub in the corner and broke the read.
const WARNING_LINE_LEFT := 16.0
const WARNING_LINE_RIGHT := 784.0

## Attack plans use real passage times, not only warning starts. A low-lane contact
## is a jump; a lane change requires landing, releasing and entering the other pose.
const LOW_CONTACT_GAP := 0.95
const STANCE_CONTACT_GAP := 1.30
const HIGH_CONTACT_GAP := 0.70
const FEATHER_WARNING_HIGH := 0.82
const FEATHER_WARNING_LOW := 0.98
const ACCENT_READ_BONUS := 0.16
## Gap between the two feathers of a paired volley.
##
## The pair must stay two clearly separate dodges, and the player's read is a
## TIME, not a distance: the second feather has to arrive about a second after the
## first. This is therefore derived from `FEATHER_SPEED` rather than pinned as a
## pixel count -- raising the speed without raising this would silently collapse a
## paired volley into one double-width feather, which is exactly the kind of
## unverified density increase the brief warns against.
const DOUBLE_FEATHER_SECONDS := 1.00
const DOUBLE_FEATHER_GAP := FEATHER_SPEED * DOUBLE_FEATHER_SECONDS
const DEFAULT_FOLLOWING_GAP := 0.12
## Pause BETWEEN the two authored sentences of a round. Still a real breather,
## but it is not repeated at the end of the round any more.
const SENTENCE_RECOVERY := 0.72
## ONE combined round-tail beat, replacing the old sentence pause followed by a
## second whole-round pause. The goose folds its wings and settles instead of
## standing still for no visible reason, and the beat is still long enough for
## the last feather to genuinely cross the horse (see _enter_round_recovery).
const ROUND_RECOVERY := 0.75
const ROUND_RECOVERY_FLAP := 0.34
const PROJECTILE_CLEAR_PAD := 0.16

## Heavy attacks have two visibly different, fixed-duration reads. Selection/track
## is harmless; only the locked route is shown as imminent. Accents add read time.
const NECK_TRACK_FIRST := 1.20
const NECK_TRACK_FAMILIAR := 0.95
const NECK_LOCK_FIRST := 0.80
const NECK_LOCK_FAMILIAR := 0.70
const DIVE_SELECT_FIRST := 0.50
const DIVE_SELECT_FAMILIAR := 0.35
const DIVE_WARNING_FIRST := 0.90
const DIVE_WARNING_FAMILIAR := 0.72
const DIVE_SECONDS := 0.65
const DIVE_RETURN := 0.38

const COW_WARNING := 1.5
const COW_EXIT_X := 880.0 # Finish a genuine miss off-screen, not at a moving goose's x.
## This clock is only a presentation hold. A round cannot restart until the real cow
## has hit the horse, hit the goose or genuinely left the arena.
const REST_SECONDS := 5.0
const RECOVERY_PHRASE_MIN := 4.0
const RECOVERY_PHRASE_MAX := 6.0

## Cow impacts are their own payoff beat and are deliberately NOT sentence accents.
const COW_IMPACT_SHAKE := 0.48
const COW_IMPACT_SHAKE_TIME := 0.16
## The strike stays short after its complete track + lock telegraph.
const NECK_STRIKE := 0.10
const NECK_RETRACT := 0.15
const NECK_STRIKE_TOTAL := NECK_STRIKE + NECK_RETRACT
const NECK_ACCENT_SHAKE := 0.52
const NECK_ACCENT_SHAKE_TIME := 0.16
const FEATHER_ACCENT_FLAP := 0.46
const FEATHER_ACCENT_SHAKE := 0.28
const FEATHER_ACCENT_SHAKE_TIME := 0.12
const DIVE_ACCENT_SHAKE := 0.34
const DIVE_ACCENT_SHAKE_TIME := 0.14

## Every ordinary cow impact gets a concise comedy knock-back, then a short,
## explicit closure. Stage changes no longer add a five-second inert stun.
const BUMP_STUN := 0.90
const BUMP_KNOCKBACK := 54.0
const BUMP_RECOIL_SECONDS := 0.22
const BUMP_RECOVER := 0.15
## The stage change is a short shake-off that carries the goose back into its own
## spot, not a second inert hold. Knock-back, return and roar now read as ONE
## continuous recovery instead of three separate pauses.
const PHASE_TRANSITION := 0.30
const SUBPHASE_ROAR := 0.90
## Story-beat durations, lifted out of the tick so the whole entrance can be read
## as one authored timeline rather than as magic numbers in a match arm.
const INTRO_RAM_RECOIL := 0.42
const INTRO_RISE_SECONDS := 0.55
const INTRO_ROAR_SECONDS := 0.70
## How far the ram shoves the sleeping goose along the road, in px. Presentation
## only: it is a draw-space offset that springs back to HOME, so it cannot move a
## hitbox, change the world distance, or re-trigger a mileage milestone.
const INTRO_RAM_SHOVE := 26.0
## Full non-graphic rescue story. The game controller advances these beats one fixed
## step at a time and the results panel cannot open until RESCUE_DEPART completes.
##
## Everything is staged as ONE continuous side-on shot inside the 800x600 canvas, so
## no camera work is needed and nothing leaves frame:
##   1. a cow charges in from the right and rams Nomi off the arena spot,
##   2. she arcs left and lands on the open road,
##   3. four responders run in from the left with a stretcher while the ambulance
##      reverses in from the right,
##   4. the team lifts her onto the stretcher,
##   5. they carry her to the ambulance and slide her inside,
##   6. the ambulance drives away, and only then do the results appear.
const RESCUE_COW_CHARGE := 0.72
const CINEMATIC_LAUNCH_SECONDS := 1.35
const RESCUE_LAND_HOLD := 0.58
const RESCUE_RUN_IN := 1.35
const RESCUE_LOAD := 1.05
const RESCUE_CARRY := 1.45
const RESCUE_AMBULANCE_LOAD := 0.82
const RESCUE_DEPART := 1.25

## Nomi is launched from her arena spot to a clear landing point on the left.
const RESCUE_GOOSE_START := HOME
const RESCUE_GOOSE_LAND := Vector2(250.0, GROUND_Y)

## Stretcher travel: in from off-screen left, to Nomi, then into the ambulance door.
const RESCUE_STRETCHER_START := Vector2(-190.0, GROUND_Y - 42.0)
const RESCUE_STRETCHER_PICKUP := Vector2(250.0, GROUND_Y - 42.0)
## The stretcher's final spot before the lift. The ambulance parks at
## RESCUE_AMBULANCE_PARK_X and its rear opening starts just right of it, so the
## responders carrying the stretcher are never drawn inside the vehicle; the
## ambulance_load beat then slides the stretcher through that opening.
const RESCUE_STRETCHER_DOOR := Vector2(452.0, GROUND_Y - 46.0)
## How far the stretcher slides through the rear doors while loading Nomi.
const RESCUE_LOAD_SLIDE := 104.0

## The ambulance arrives from the right and parks with its rear doors on the LEFT,
## facing the rescue team. It later drives away to the right.
const RESCUE_AMBULANCE_PARK_X := 548.0
const RESCUE_AMBULANCE_ARRIVE_X := 960.0
const RESCUE_AMBULANCE_DEPART_X := 1180.0
## Body width in the fixed side-on view (2D drawing only; no physics involved).
const RESCUE_AMBULANCE_BODY_WIDTH := 250.0

## The charging cow enters from the right edge, rams Nomi on the arena spot and
## stops. Its nose sits left of its feet because it is drawn facing left, so the
## nose x is what the impact check uses.
const RESCUE_COW_NOSE_OFFSET := 62.0
const RESCUE_COW_START_X := 960.0
const RESCUE_COW_HIT_X := 790.0
const RESCUE_COW_STOP_X := 880.0

## Caption strip geometry, exposed so tests can prove every localized line fits
## inside it instead of overflowing the box in one of the six languages.
const RESCUE_CAPTION_BOX := Rect2(150.0, 34.0, 500.0, 52.0)
const RESCUE_CAPTION_FONT_SIZE := 22


## The caption source string (a translation key) for the current rescue beat.
func rescue_caption_source() -> String:
	match action:
		"rescue_cow_charge":
			return "小心——奶牛来了！"
		"rescue_launch":
			return "诺米起飞了！"
		"rescue_landed":
			return "救援队，出动！"
		"rescue_run_in":
			return "担架来了！"
		"rescue_load":
			return "一、二、三——抬！"
		"rescue_carry":
			return "大家一起送诺米上车！"
		"rescue_ambulance_load":
			return "稳稳送上救护车"
		"rescue_depart":
			return "诺米已安全送医"
	return "紧急救援！"


## World-space x of the charging cow's nose for a given feet position.
func rescue_cow_nose_x() -> float:
	return _rescue_cow_x - RESCUE_COW_NOSE_OFFSET


## World-space x of the stretcher's leading (right-hand) end.
func rescue_stretcher_head_x() -> float:
	return _stretcher_position.x + 86.0
const INK := Color(0.14, 0.20, 0.29)
const WHITE := Color(1.0, 0.995, 0.94)
const SHADE := Color(0.79, 0.87, 0.92)
const ORANGE := Color(1.0, 0.51, 0.12)

# Required interface; additional public state makes fixed-step probes inspectable.
var active: bool = false
var phase: int = 0
var subphase: int = 0
var action: String = "idle"
var phase_hits: int = 0
var feathers: Array[Dictionary] = []
var action_left: float = 0.0
var battle_time: float = 0.0
var finished: bool = false
# Keeps the goose PAINTED, frozen in her last pose, after the encounter has already
# ended. A fatal challenge hit clears `active` (the fight is over, the HUD must go
# quiet) while the DEATH_FREEZE beat still holds the fatal frame on screen; without
# this latch `_draw()` would drop the goose that same frame and she would pop out of
# existence instead of staying readable. Never set on the road, where she was never
# on screen to begin with.
var _display_hold: bool = false
var phase_time: float = 0.0
var goose_position: Vector2 = HOME
var attack_lane: int = 0 # 0: upper / crouch; 1: lower / jump.
var target_low: bool:
	get:
		return attack_lane == 1
var attack_hitbox: Rect2 = Rect2()
var attack_live: bool = false
var neck_extension: float = 0.0
var attacks_done: int = 0
var cow_warning_left: float = -1.0
var cow_pending: bool = false
var cow_in_flight: bool = false
var cow_crossed_horse: bool = false
var cow_hits_total: int = 0
var cow_failures: int = 0
## Counts genuine rest entries so a resumed rest after a bump stagger is not
## mistaken for a new one by tests or probes.
var rests_entered: int = 0
var cow_previous_box: Rect2 = Rect2()
var player_previous_box: Rect2 = Rect2()
var show_hitboxes: bool = false
var intro_bumped: bool = false # Story contact only; NEVER requests damage.
var _intro_horse_x := HORSE_X
var _intro_impact_x := HORSE_X
var rng := RandomNumberGenerator.new()
var _cycle: String = "feather"
var _action_duration: float = 0.0
var _pose_clock: float = 0.0
var _flap_left: float = 0.0
var _attack_consumed: bool = false
var _player_previous_valid: bool = false
var _cow_previous_valid: bool = false
var _damage_sent_this_step: bool = false
var _last_status: String = ""
var _last_cow_status: String = ""
var _status_dirty: bool = true
var _warned_missing_contract: bool = false
var _cinematic_time: float = 0.0
var _launch_spin: float = 0.0
var _rescue_won := true
var _rescue_cow_x := RESCUE_COW_START_X
var _stretcher_position := RESCUE_STRETCHER_START
var _ambulance_x := RESCUE_AMBULANCE_ARRIVE_X
var _rescue_loaded := false
var _rescue_finished_sent := false
var _camera_owned: bool = false
var _camera_viewport: Viewport = null
var cow_approach_left: float = -1.0
var _cow_forecast_speed: float = 300.0
## Position before the current stagger, so the goose returns to its exact impact pose.
var _bump_origin: Vector2 = HOME
## Outcome after the comedy knock-back: next round, phase change or subphase roar.
var _bump_next: String = ""
var _pending_phase := 0
## Last actors seen by step(); used to release the horse's waiting pose on victory.
var world_owner: WorldScroller = null
var victory_player: PlayerHorse = null

## Each round owns exactly two authored sentences. Every attack entry carries its
## lane, pair/single choice, fixed telegraph and the gap FOLLOWING that attack.
var _plan: Array[Dictionary] = []
var _plan_index := 0
var _group_shot := 0 # Attack index inside the current sentence.
var _group_shots := 0
var _group_accent := false # Frozen when the warning is armed; reused on release.
var _current_attack: Dictionary = {}
var _cycle_is_recovery := false
var _recovery_started_at := -1.0
## Two equal-length retry phrases per stage so a missed cow never replays the
## identical short combo. Toggled by the real retry entry, not by a dice roll.
var _recovery_variant := 0
var _stalled_rest_left := 0.0
var _was_cow_opportunity := false
var _feather_pair_armed := false
var _released_feather_pair := false
var _neck_track_seconds := 0.0
var _neck_lock_seconds := 0.0
var _neck_read_elapsed := 0.0
var _neck_observe_y := UPPER_Y
var _dive_warning_seconds := DIVE_WARNING_FAMILIAR
var _attack_contact_logged := false
## Predicted from the real collider path. This gates the next attack by contact time,
## so warning overlap can be safe without pretending a projectile has disappeared.
var _last_danger_contact_at := -1000.0
var _last_danger_lane := -1
var _last_measured_contact_at := -1000.0
var _last_measured_contact_lane := -1
## Runtime evidence: actual attack passages, cow outcomes and stage edges.
var encounter_log: Array[Dictionary] = []


func _ready() -> void:
	set_process(false)
	set_physics_process(false)
	z_index = 95
	if not active:
		visible = false


func reset() -> void:
	_restore_camera()
	active = false
	visible = false
	phase = 0
	subphase = 0
	action = "idle"
	phase_hits = 0
	feathers.clear()
	action_left = 0.0
	battle_time = 0.0
	phase_time = 0.0
	finished = false
	_display_hold = false
	goose_position = HOME
	attack_lane = 0
	attack_hitbox = Rect2()
	attack_live = false
	neck_extension = 0.0
	attacks_done = 0
	cow_warning_left = -1.0
	cow_approach_left = -1.0
	cow_pending = false
	cow_in_flight = false
	cow_crossed_horse = false
	cow_hits_total = 0
	cow_failures = 0
	rests_entered = 0
	cow_previous_box = Rect2()
	player_previous_box = Rect2()
	intro_bumped = false
	_intro_horse_x = HORSE_X
	_intro_impact_x = HORSE_X
	_bump_origin = HOME
	_bump_next = ""
	_pending_phase = 0
	_cycle = "feather"
	_action_duration = 0.0
	_pose_clock = 0.0
	_flap_left = 0.0
	_attack_consumed = false
	_attack_contact_logged = false
	_player_previous_valid = false
	_cow_previous_valid = false
	_damage_sent_this_step = false
	_warned_missing_contract = false
	_cinematic_time = 0.0
	_launch_spin = 0.0
	_rescue_won = true
	_rescue_cow_x = RESCUE_COW_START_X
	_stretcher_position = RESCUE_STRETCHER_START
	_ambulance_x = RESCUE_AMBULANCE_ARRIVE_X
	_rescue_loaded = false
	_rescue_finished_sent = false
	_last_status = ""
	_last_cow_status = ""
	_status_dirty = true
	_plan.clear()
	_plan_index = 0
	_group_shot = 0
	_group_shots = 0
	_group_accent = false
	_current_attack.clear()
	_cycle_is_recovery = false
	_recovery_started_at = -1.0
	_stalled_rest_left = 0.0
	_was_cow_opportunity = false
	_feather_pair_armed = false
	_released_feather_pair = false
	_neck_track_seconds = 0.0
	_neck_lock_seconds = 0.0
	_neck_read_elapsed = 0.0
	_neck_observe_y = UPPER_Y
	_dive_warning_seconds = DIVE_WARNING_FAMILIAR
	_last_danger_contact_at = -1000.0
	_last_danger_lane = -1
	_last_measured_contact_at = -1000.0
	_last_measured_contact_lane = -1
	encounter_log.clear()
	_publish_status()
	queue_redraw()


const GOOSE_ENTRANCE_X := 950.0


func is_intro_ramming() -> bool:
	return phase == 0 and action == "intro_ram"


func intro_scrolls_road() -> bool:
	return active and phase == 0 and action == "intro_approach"


func begin_intro(road_speed: float = RoadModules.SPEED_INITIAL) -> void:
	reset()
	active = true
	visible = true
	rng.randomize()
	goose_position = Vector2(GOOSE_ENTRANCE_X, GROUND_Y)
	_set_action("intro_approach", (_intro_bump_x() - HORSE_X) / maxf(road_speed, 1.0))
	_publish_status()
	queue_redraw()


func intro_horse_running() -> bool:
	return intro_scrolls_road()


func intro_horse_x() -> float:
	return _intro_horse_x if phase == 0 else HORSE_X


func intro_horse_lift() -> float:
	return -30.0 * sin(_action_progress() * PI) if is_intro_ramming() else 0.0


## Where the horse's nose can actually reach the lying goose's body box.
func _intro_bump_x() -> float:
	return goose_position.x - 44.0 * GOOSE_SCALE - PlayerHorse.BODY_WIDTH * 0.5


func status_text() -> String:
	# Identification/progression only; lane reads stay in world-space telegraphs.
	if finished:
		return tr("诺米 · 已击败")
	if not active:
		return ""
	if phase == 0 or is_cinematic():
		return tr("诺米")
	if phase < 3:
		return tr("诺米 · 阶段 %d · 牛撞 %d/2 · 总计 %d/7") % [phase, phase_hits, cow_hits_total]
	return tr("诺米 · 阶段 3-%d · 总计 %d/7") % [subphase, cow_hits_total]


func cow_warning_text() -> String:
	if not active or finished or phase == 0 or is_cinematic() or cow_approach_left < 0.0 \
			or (not cow_pending and (not cow_in_flight or cow_crossed_horse)):
		return ""
	# Arrow time means arrival at the horse, not just the delayed spawn.
	return tr("%.1fs") % (ceilf(cow_approach_left * 10.0) / 10.0)


func charge_progress() -> float:
	if action not in ["neck_track", "neck_lock"]:
		return -1.0
	var total := maxf(0.0001, _neck_track_seconds + _neck_lock_seconds)
	return clampf(_neck_read_elapsed / total, 0.0, 1.0)


## Public, silent-readable warning contract used by rendering and acceptance tests.
func heavy_warning_state() -> String:
	if action in ["neck_track", "dive_select"]:
		return "preparing"
	if action in ["neck_lock", "dive_warning"]:
		return "locked"
	return ""


## Read-only: is the current feather volley a pair? A pair is two contacts, so it
## needs two jumps, and anything narrating the encounter has to know that. Exposed
## as a getter rather than read as a private field so a rename here fails loudly at
## the call site instead of silently mistiming the cue.
func feather_pair_armed() -> bool:
	return _feather_pair_armed


func neck_warning_y() -> float:
	return _lane_y() if active and action == "neck_lock" else -1.0


func dive_warning_y() -> float:
	return _lane_y() if active and action == "dive_warning" else -1.0


func dive_head_position() -> Vector2:
	return goose_position + DIVE_HEAD_LOCAL * GOOSE_SCALE


func _dive_base_y() -> float:
	return _lane_y() - DIVE_HEAD_LOCAL.y * GOOSE_SCALE


func _dive_box_at(x: float) -> Rect2:
	return Rect2(Vector2(x - 122.0 * GOOSE_SCALE, _lane_y() - 9.0 * GOOSE_SCALE),
		Vector2(62.0, 18.0) * GOOSE_SCALE)


func _update_cow_approach(world: WorldScroller) -> void:
	_cow_forecast_speed = maxf(1.0, world.speed)
	cow_approach_left = -1.0
	if not cow_pending and (not cow_in_flight or not world.cow_active()):
		return
	var cow_x: float = -WorldScroller.COW_WIDTH if cow_pending else world._cow_x
	var touch_x: float = HORSE_X - PlayerHorse.BODY_WIDTH * 0.5 - (WorldScroller.COW_WIDTH - 5.0)
	if cow_x >= touch_x:
		return
	cow_approach_left = cow_travel_seconds(cow_x, _cow_forecast_speed) \
		+ (maxf(0.0, cow_warning_left) if cow_pending else 0.0)


func cow_travel_seconds(cow_x: float, speed: float) -> float:
	var touch_x := HORSE_X - PlayerHorse.BODY_WIDTH * 0.5 - (WorldScroller.COW_WIDTH - 5.0)
	var eta := RoadModules.chaser_travel_px(cow_x, touch_x) / maxf(1.0, speed)
	return ceilf(eta / RoadModules.DT) * RoadModules.DT


func is_cinematic() -> bool:
	return active and not finished and action.begins_with("rescue_")


## The target is the actual moving torso, not the long neck/wings. Cow spawning
## never grounds the goose or changes its pose; flight can produce a genuine miss.
func body_hitbox() -> Rect2:
	return Rect2(goose_position + Vector2(-44.0, -61.0) * GOOSE_SCALE,
		Vector2(88.0, 59.0) * GOOSE_SCALE)


func attack_box() -> Rect2:
	return attack_hitbox if attack_live else Rect2()


func step(delta: float, player: PlayerHorse, world: WorldScroller, immune: bool = false) -> void:
	if not is_instance_valid(player) or not is_instance_valid(world):
		return
	# Remember the actors BEFORE the finished/active guard: a standalone probe may
	# finish the encounter on the very step that stops it, and the arena then still
	# has to hand the horse back its own pose.
	victory_player = player
	world_owner = world
	if not active or finished or delta <= 0.0 or not is_finite(delta):
		if finished and is_instance_valid(player):
			player.release_arena_pause()
		return
	if world.is_frozen() or (is_inside_tree() and get_tree().paused):
		return
	_damage_sent_this_step = false
	var horse_box: Rect2 = player.hitbox()
	if not _player_previous_valid:
		player_previous_box = horse_box
		_player_previous_valid = true
	# Stance changes apply immediately. Preserve the prior feet position, not the
	# previous standing height (otherwise a correctly timed duck becomes a hit).
	var horse_before := Rect2(Vector2(player_previous_box.position.x,
		horse_box.position.y + player_previous_box.end.y - horse_box.end.y), horse_box.size)
	_pose_clock += delta
	if phase == 0:
		_tick_intro(delta, world.speed)
	elif is_cinematic():
		_tick_cinematic(delta)
	else:
		battle_time += delta
		phase_time += delta
		var goose_before: Rect2 = body_hitbox()
		_tick_cow_schedule(delta, world)
		# Cow warnings/spawns/outcomes never hold these clocks or clear projectiles.
		# Resolve a real cow impact after motion so a newly entered stun stays 5s.
		_tick_feathers(delta, horse_before, horse_box, immune,
			player.is_ducking() and player.is_on_ground())
		_flap_left = maxf(0.0, _flap_left - delta)
		_tick_action(delta, horse_before, horse_box, immune,
			player.is_ducking() and player.is_on_ground())
		if active:
			_observe_cow(horse_before, horse_box, world, immune, goose_before, player.has_jump_grace())
	# The whole encounter is a standing wait: legs keep still, only the pose the
	# player actually chose (air/duck/death) may replace the idle frame. The one
	# exception is the story run-in, where the horse really is travelling.
	# Once the fight is over it must not be re-latched, so victory releases for good.
	if not finished:
		var standing_room: bool = horse_box.end.x < goose_position.x - 41.0 * GOOSE_SCALE
		player.set_arena_pause(not intro_horse_running(), standing_room)
	player_previous_box = horse_box
	_update_cow_approach(world)
	_publish_status()
	queue_redraw()


## Rescue is advanced by game.gd while the gameplay state is locked. Keeping this
## separate from step() guarantees there are no player hitboxes or cow outcomes in
## the rescue timeline.
func step_rescue(delta: float) -> void:
	if _rescue_finished_sent or not is_cinematic() or delta <= 0.0 or not is_finite(delta):
		return
	_pose_clock += delta
	_tick_cinematic(delta)
	_publish_status()
	queue_redraw()


## Release the horse's standing wait for a real rush. The arena latch is left in
## place, so the next arena step stops it again by itself.
func exit_encounter(player: PlayerHorse) -> void:
	if is_instance_valid(player):
		player.release_arena_pause()


## End the encounter for a FATAL hit without erasing the goose from the frame.
##
## A challenge loss is not the Boss finale: the fight simply stops. `active` must
## go false so the fight HUD stops advertising an encounter that is over, but the
## DEATH_FREEZE beat still shows the exact frame the horse died on, and Nomi is
## standing in it. Clearing `active` alone made `_draw()` drop her on that very
## frame, so she vanished mid-beat. This keeps her painted in place, frozen in her
## last pose, until the results panel hides the whole encounter.
##
## The hold is keyed to `visible`: a fatal hit on the ROAD is the same call, but
## the goose was never on screen there and must not be conjured onto it.
func end_encounter_display() -> void:
	active = false
	finished = false
	_display_hold = visible
	_publish_status()
	queue_redraw()


func _set_action(next_action: String, seconds: float) -> void:
	# The roar is the authored end of the story lock, so announce it on the beat it
	# actually starts rather than leaving the owner to poll `action`.
	if next_action != action and next_action in ["intro_roar", "phase_roar"]:
		roar_started.emit(next_action)
	action = next_action
	action_left = seconds
	_action_duration = seconds
	attack_live = false
	attack_hitbox = Rect2()
	_attack_consumed = false
	_attack_contact_logged = false
	_status_dirty = true


func _tick_intro(delta: float, road_speed: float) -> void:
	action_left = maxf(0.0, action_left - delta)
	match action:
		"intro_approach":
			var travel := road_speed * delta
			goose_position.x = maxf(HOME.x, goose_position.x - travel)
			_intro_horse_x = minf(_intro_horse_x + travel, _intro_bump_x())
			if _intro_horse_x >= _intro_bump_x():
				_intro_impact_x = _intro_horse_x
				intro_bumped = true
				goose_awakened.emit()
				_set_action("intro_ram", INTRO_RAM_RECOIL)
		"intro_ram":
			var t := _action_progress()
			var recoil := 1.0 - pow(1.0 - t, 3.0)
			_intro_horse_x = lerpf(_intro_impact_x, HORSE_X, recoil)
			goose_position.x = HOME.x + INTRO_RAM_SHOVE * sin(t * PI)
			if action_left <= 0.0:
				goose_position = HOME
				_set_action("intro_rise", INTRO_RISE_SECONDS)
		"intro_rise", "intro_bump":
			if action_left <= 0.0:
				_set_action("intro_roar", INTRO_ROAR_SECONDS)
		"intro_roar":
			if action_left <= 0.0:
				_enter_phase(1)


func _enter_phase(next_phase: int) -> void:
	var previous_phase := phase
	phase = next_phase
	subphase = 1 if phase == 3 else 0
	phase_hits = 0
	phase_time = 0.0
	feathers.clear()
	goose_position = HOME
	neck_extension = 0.0
	cow_pending = false
	cow_warning_left = -1.0
	_bump_origin = HOME
	_bump_next = ""
	_pending_phase = 0
	_cycle_is_recovery = false
	_current_attack.clear()
	_last_danger_contact_at = -1000.0
	_last_danger_lane = -1
	_last_measured_contact_at = -1000.0
	_last_measured_contact_lane = -1
	# The story beat just teleported the horse back to its lane. Drop the recorded
	# previous box so that snap cannot be read as a 260 px sweep through a hazard.
	_player_previous_valid = false
	encounter_log.append({"event": "phase", "phase": phase, "subphase": subphase,
		"time": battle_time})
	if phase == 3:
		_set_action("phase_roar", 1.0)
	else:
		_start_cycle()
	if phase != previous_phase:
		phase_changed.emit(phase)


## One round: two authored short sentences, a visible release, then one real cow.
func _start_cycle(recovery: bool = false) -> void:
	# A live counter cow owns its round: a miss/resolution may start recovery, but
	# an inbound cow must never have its opportunity overwritten.
	if recovery and (cow_in_flight or cow_pending):
		recovery = false
	goose_position = HOME
	neck_extension = 0.0
	attacks_done = 0
	if recovery:
		_recovery_variant = 1 - _recovery_variant
	_cycle_is_recovery = recovery
	_recovery_started_at = battle_time if recovery else -1.0
	_build_plan()
	if recovery:
		_scale_recovery_phrase()
	_plan_index = 0
	_group_shot = 0
	_current_attack.clear()
	_begin_sentence()


## Pin the recovery phrase to the authored 4-6 s window by distributing the
## remaining time over each attack's fixed read. Reads are only extended, never cut.
func _scale_recovery_phrase() -> void:
	var total := 0.0
	var reads: Array = []
	for sentence in _plan:
		for entry in (sentence as Dictionary).get("attacks", []):
			var read := float(entry.get("read", 0.0))
			if String(entry.get("kind", "")) == "neck":
				read = float(entry.get("track", 0.0)) + float(entry.get("lock", 0.0))
			elif String(entry.get("kind", "")) == "dive":
				read = float(entry.get("select", 0.0)) + float(entry.get("warning", 0.0))
			reads.append(read)
			total += read
	var overhead := SENTENCE_RECOVERY + ROUND_RECOVERY
	var inner := 0.0
	for entry in _plan:
		for attack in (entry as Dictionary).get("attacks", []):
			inner += float(attack.get("following_gap", DEFAULT_FOLLOWING_GAP))
	var missing := RECOVERY_PHRASE_MIN - (total + overhead + inner)
	if missing <= 0.0:
		return
	var share := missing / maxf(0.0001, total)
	var index := 0
	for sentence in _plan:
		for entry in (sentence as Dictionary).get("attacks", []):
			var kind := String(entry.get("kind", ""))
			# `reads` is an untyped Array, so this element is a Variant and `:=`
			# cannot infer a type here. The cast is explicit to keep this file
			# parsing; it does not change the value.
			var extra: float = float(reads[index]) * share
			index += 1
			if kind == "neck":
				entry["track"] = float(entry.get("track", 0.0)) + extra
			elif kind == "dive":
				entry["warning"] = float(entry.get("warning", 0.0)) + extra
			else:
				entry["read"] = float(entry.get("read", 0.0)) + extra


## Focused-probe entry: install one authored sentence through the real sequencer.
func set_plan(sentences: Array) -> void:
	_plan.clear()
	for sentence in sentences:
		_plan.append(sentence as Dictionary)
	_plan_index = 0
	_group_shot = 0
	_current_attack.clear()
	_begin_sentence()


# ------------------------------------------------------- authored combo sequencer
## Every entry is an attack the player actually meets. `pair` belongs to that one
## feather attack (never to an entire phase), and `following_gap` belongs to the
## attack that just ended. Every sentence accents only its final attack.
func _build_plan() -> void:
	_plan.clear()
	if _cycle_is_recovery:
		var alt: bool = _recovery_variant == 1
		if phase == 1:
			if not alt:
				_plan = [{"accent_last": true, "attacks": [
					{"kind": "feather", "lane": 0, "pair": false, "read": 1.05,
						"following_gap": 0.16},
					{"kind": "feather", "lane": 1, "pair": false, "read": 1.00,
						"following_gap": 0.12}]}]
			else:
				# Same length, same two dodges, mirrored order: the retry after a
				# miss must not be the identical phrase every time.
				_plan = [{"accent_last": true, "attacks": [
					{"kind": "feather", "lane": 1, "pair": false, "read": 1.00,
						"following_gap": 0.16},
					{"kind": "dive", "lane": 0, "select": DIVE_SELECT_FAMILIAR,
						"warning": 0.78, "following_gap": 0.12}]}]
		elif phase == 2:
			if not alt:
				_plan = [{"accent_last": true, "attacks": [
					{"kind": "feather", "lane": 0, "pair": false, "read": 0.90,
						"following_gap": 0.12},
					{"kind": "neck", "lane": 1, "track": 1.05, "lock": 0.75,
						"shake": 0.34, "following_gap": 0.12}]}]
			else:
				_plan = [{"accent_last": true, "attacks": [
					{"kind": "dive", "lane": 1, "select": DIVE_SELECT_FAMILIAR,
						"warning": 0.76, "following_gap": 0.12},
					{"kind": "neck", "lane": 0, "track": 1.05, "lock": 0.75,
						"shake": 0.34, "following_gap": 0.12}]}]
		else:
			if not alt:
				_plan = [{"accent_last": true, "attacks": [
					{"kind": "dive", "lane": 0, "select": 0.35, "warning": 0.75,
						"following_gap": 0.12},
					{"kind": "feather", "lane": 1, "pair": false, "read": 0.98,
						"following_gap": 0.12}]}]
			else:
				_plan = [{"accent_last": true, "attacks": [
					{"kind": "feather", "lane": 0, "pair": false, "read": 0.88,
						"following_gap": 0.12},
					{"kind": "dive", "lane": 1, "select": 0.35, "warning": 0.75,
						"following_gap": 0.12}]}]
		return

	if phase == 1:
		if phase_hits == 0:
			_plan = [
				{"accent_last": true, "attacks": [
					{"kind": "feather", "lane": 0, "pair": false, "read": 1.05,
						"following_gap": 0.16},
					{"kind": "feather", "lane": 1, "pair": false, "read": 1.00,
						"following_gap": 0.12}]},
				{"accent_last": true, "attacks": [
					{"kind": "dive", "lane": 0, "select": DIVE_SELECT_FIRST,
						"warning": DIVE_WARNING_FIRST, "following_gap": 0.12},
					{"kind": "dive", "lane": 1, "select": DIVE_SELECT_FAMILIAR,
						"warning": DIVE_WARNING_FAMILIAR, "following_gap": 0.12}]}]
		elif phase_hits == 1:
			# Same high/low grammar, varied by reversing both phrases instead of replaying.
			_plan = [
				{"accent_last": true, "attacks": [
					{"kind": "feather", "lane": 1, "pair": false, "read": 1.00,
						"following_gap": 0.16},
					{"kind": "feather", "lane": 0, "pair": false, "read": 0.86,
						"following_gap": 0.12}]},
				{"accent_last": true, "attacks": [
					{"kind": "dive", "lane": 1, "select": DIVE_SELECT_FAMILIAR,
						"warning": 0.78, "following_gap": 0.12},
					{"kind": "dive", "lane": 0, "select": DIVE_SELECT_FAMILIAR,
						"warning": 0.78, "following_gap": 0.12}]}]
		else:
			# Stage one ends on the second hit, so this is the last shape it needs:
			# two learnable variants per stage, not a growing list.
			_plan = [
				{"accent_last": true, "attacks": [
					{"kind": "feather", "lane": 1, "pair": false, "read": 1.02,
						"following_gap": 0.16},
					{"kind": "dive", "lane": 0, "select": DIVE_SELECT_FAMILIAR,
						"warning": 0.78, "following_gap": 0.12}]},
				{"accent_last": true, "attacks": [
					{"kind": "feather", "lane": 0, "pair": false, "read": 0.86,
						"following_gap": 0.12},
					{"kind": "dive", "lane": 1, "select": DIVE_SELECT_FAMILIAR,
						"warning": 0.78, "following_gap": 0.12}]}]
		return

	if phase == 2:
		var varied_pair := phase_hits == 1
		# Stage two links the two dodges the player already learned. The first
		# phrase of each round alternates between the plain feather opening and a
		# neck opening that runs neck -> feather -> dive, so neither the phrase
		# shape nor the stance order is a fixed "feather then dive then neck".
		_plan = [
			{"accent_last": true, "attacks": [
				{"kind": "neck" if varied_pair else "feather", "lane": 0,
					"pair": false, "read": 0.88,
					"track": NECK_TRACK_FIRST if phase_hits == 0 else NECK_TRACK_FAMILIAR,
					"lock": NECK_LOCK_FIRST if phase_hits == 0 else NECK_LOCK_FAMILIAR,
					"shake": 0.36, "following_gap": 0.12},
				{"kind": "feather", "lane": 1, "pair": false, "read": 0.98,
					"following_gap": 0.12},
				{"kind": "dive", "lane": 0, "select": DIVE_SELECT_FAMILIAR,
					"warning": 0.76, "following_gap": 0.12}]},
			{"accent_last": true, "attacks": [
				{"kind": "feather", "lane": 1, "pair": varied_pair, "read": 1.00,
					"following_gap": 0.12},
				{"kind": "dive", "lane": 0, "select": DIVE_SELECT_FAMILIAR,
					"warning": 0.76, "following_gap": 0.12},
				{"kind": "neck", "lane": 1, "track": NECK_TRACK_FAMILIAR,
					"lock": NECK_LOCK_FAMILIAR, "shake": 0.34,
					"following_gap": 0.12}]}]
		return

	# Stage three重组已学招式。每个小阶段是一张自己的、固定可学的表，而不是把
	# 第二阶段加速重播，也不是 5/5/10 的耐力清单。三者的区别是"怎么组合"：
	# 3-1 复习三种单招并引入成对羽毛；3-2 全程换姿势（伸头开场 / 高低交替）；
	# 3-3 先同姿势连做两次再换（俯冲接羽毛同路，伸头收尾）。
	match subphase:
		1:
			# Review. One clean read of each move, then the paired feather the
			# player has to release and re-press for.
			_plan = [
				{"accent_last": true, "attacks": [
					{"kind": "feather", "lane": 0, "pair": false, "read": 0.84,
						"following_gap": 0.12},
					{"kind": "dive", "lane": 1, "select": 0.35, "warning": 0.74,
						"following_gap": 0.12},
					{"kind": "neck", "lane": 0, "track": 0.95, "lock": 0.70,
						"shake": 0.40, "following_gap": 0.12}]},
				{"accent_last": true, "attacks": [
					{"kind": "feather", "lane": 1, "pair": true, "read": 1.00,
						"following_gap": 0.12},
					{"kind": "dive", "lane": 0, "select": 0.35, "warning": 0.74,
						"following_gap": 0.12},
					{"kind": "neck", "lane": 1, "track": 0.95, "lock": 0.70,
						"shake": 0.32, "following_gap": 0.12}]}]
		2:
			# Recombination: the neck opens both phrases instead of always ending
			# them, and every phrase changes stance between all three attacks.
			_plan = [
				{"accent_last": true, "attacks": [
					{"kind": "neck", "lane": 1, "track": 0.95, "lock": 0.70,
						"shake": 0.38, "following_gap": 0.12},
					{"kind": "feather", "lane": 0, "pair": false, "read": 0.98,
						"following_gap": 0.12},
					{"kind": "dive", "lane": 1, "select": 0.35, "warning": 0.74,
						"following_gap": 0.12}]},
				{"accent_last": true, "attacks": [
					{"kind": "feather", "lane": 0, "pair": true, "read": 0.88,
						"following_gap": 0.12},
					{"kind": "dive", "lane": 1, "select": 0.35, "warning": 0.74,
						"following_gap": 0.12},
					{"kind": "neck", "lane": 0, "track": 0.95, "lock": 0.70,
						"shake": 0.32, "following_gap": 0.12}]}]
		_:
			# Finale: two same-stance attacks back to back (dive then feather on
			# ONE lane), then the neck closes on the other stance. Denser than 3-2
			# because the repeated stance is the POINT, not a shorter timer.
			_plan = [
				{"accent_last": true, "attacks": [
					{"kind": "dive", "lane": 1, "select": 0.35, "warning": 0.72,
						"following_gap": 0.12},
					{"kind": "feather", "lane": 1, "pair": false, "read": 0.98,
						"following_gap": 0.12},
					{"kind": "neck", "lane": 0, "track": 0.95, "lock": 0.70,
						"shake": 0.36, "following_gap": 0.12}]},
				{"accent_last": true, "attacks": [
					{"kind": "feather", "lane": 0, "pair": false, "read": 0.86,
						"following_gap": 0.12},
					{"kind": "dive", "lane": 0, "select": 0.35, "warning": 0.72,
						"following_gap": 0.12},
					{"kind": "neck", "lane": 1, "track": 0.95, "lock": 0.70,
						"shake": 0.42, "following_gap": 0.12}]}]


## Start the sentence the plan is pointing at.
func _begin_sentence() -> void:
	var sentence := _sentence()
	if sentence.is_empty():
		_enter_round_recovery()
		return
	var attacks: Array = sentence.get("attacks", [])
	_group_shot = 0
	_group_shots = attacks.size()
	_group_accent = false
	_current_attack.clear()
	if _group_shots == 0:
		_end_sentence()
		return
	_begin_planned_attack()


func _sentence() -> Dictionary:
	if _plan_index < 0 or _plan_index >= _plan.size():
		return {}
	return _plan[_plan_index]


func _begin_planned_attack() -> void:
	var attacks: Array = _sentence().get("attacks", [])
	if _group_shot >= attacks.size():
		_end_sentence()
		return
	_current_attack = (attacks[_group_shot] as Dictionary).duplicate(true)
	attack_lane = int(_current_attack.get("lane", 0))
	_refresh_accent()
	var spacing_wait := _required_contact_spacing(_current_attack)
	if spacing_wait > 0.0001:
		_set_action("contact_spacing", spacing_wait)
		return
	_arm_current_attack()


## Recomputed immediately before EACH warning is armed, then frozen until release.
func _refresh_accent() -> void:
	_group_accent = bool(_sentence().get("accent_last", true)) \
		and _group_shot + 1 == _group_shots


func _attack_contact_offsets(entry: Dictionary) -> Vector2:
	var kind := String(entry.get("kind", ""))
	var read_bonus := ACCENT_READ_BONUS if _group_accent else 0.0
	match kind:
		"feather":
			var read := float(entry.get("read",
				FEATHER_WARNING_LOW if int(entry.get("lane", 0)) == 1 else FEATHER_WARNING_HIGH))
			var first := read + read_bonus + (HOME.x - (HORSE_X + PlayerHorse.BODY_WIDTH * 0.5
				+ FEATHER_SIZE.x * 0.5)) / FEATHER_SPEED
			var last := first + (DOUBLE_FEATHER_GAP / FEATHER_SPEED \
				if bool(entry.get("pair", false)) else 0.0)
			return Vector2(first, last)
		"neck":
			var first := float(entry.get("track", NECK_TRACK_FAMILIAR)) + read_bonus \
				+ float(entry.get("lock", NECK_LOCK_FAMILIAR)) + 0.08
			return Vector2(first, first)
		"dive":
			var first := float(entry.get("select", DIVE_SELECT_FAMILIAR)) \
				+ float(entry.get("warning", DIVE_WARNING_FAMILIAR)) + read_bonus + 0.22
			return Vector2(first, first)
	return Vector2.ZERO


## The authored floors are guarantees about REAL contact time, and a predicted
## contact can land a fixed tick later than the model. The gate therefore adds one
## fixed step of slack so the measured passage always clears the floor it promises.
const CONTACT_GATE_SLACK := RoadModules.DT

func _required_contact_spacing(entry: Dictionary) -> float:
	# The reference is the LATER of the predicted and the measured danger. A paired
	# feather's trailing contact is predicted before it happens, so using the
	# measured value alone let the next attack arm while the pair's second feather
	# was still inbound (live acceptance measured a 0.333 s stance change).
	var reference_at := maxf(_last_danger_contact_at, _last_measured_contact_at)
	var reference_lane := _last_danger_lane
	if _last_measured_contact_at >= _last_danger_contact_at:
		reference_lane = _last_measured_contact_lane
	if reference_lane < 0 or reference_at < -100.0:
		return 0.0
	var offsets := _attack_contact_offsets(entry)
	var next_lane := int(entry.get("lane", 0))
	var minimum := STANCE_CONTACT_GAP + CONTACT_GATE_SLACK if next_lane != reference_lane \
		else (LOW_CONTACT_GAP + CONTACT_GATE_SLACK if next_lane == 1 \
			else HIGH_CONTACT_GAP + CONTACT_GATE_SLACK)
	return maxf(0.0, reference_at + minimum - (battle_time + offsets.x))


func _arm_current_attack() -> void:
	attack_lane = int(_current_attack.get("lane", 0))
	_feather_pair_armed = false
	_schedule_current_contacts()
	match String(_current_attack.get("kind", "")):
		"feather":
			_cycle = "feather"
			_feather_pair_armed = bool(_current_attack.get("pair", false))
			var read := float(_current_attack.get("read",
				FEATHER_WARNING_LOW if attack_lane == 1 else FEATHER_WARNING_HIGH))
			if _group_accent:
				read += ACCENT_READ_BONUS
			_start_feather_warning(read)
		"neck":
			_cycle = "neck"
			var track := float(_current_attack.get("track", NECK_TRACK_FAMILIAR))
			if _group_accent:
				track += ACCENT_READ_BONUS
			_start_neck_attack(track, float(_current_attack.get("lock", NECK_LOCK_FAMILIAR)))
		_:
			_cycle = "dive"
			var warning := float(_current_attack.get("warning", DIVE_WARNING_FAMILIAR))
			if _group_accent:
				warning += ACCENT_READ_BONUS
			_start_dive_attack(float(_current_attack.get("select", DIVE_SELECT_FAMILIAR)), warning)


func _schedule_current_contacts() -> void:
	var offsets := _attack_contact_offsets(_current_attack)
	_last_danger_contact_at = battle_time + offsets.y
	_last_danger_lane = attack_lane


## Capture `following_gap` BEFORE advancing the attack index. This is especially
## important for dives: indexing after increment reads the next attack's gap.
func _finish_current_attack() -> void:
	var following_gap := float(_current_attack.get("following_gap", DEFAULT_FOLLOWING_GAP))
	_current_attack.clear()
	_group_shot += 1
	if _group_shot < _group_shots:
		_set_action("attack_gap", following_gap)
	elif _plan_index + 1 < _plan.size():
		# Still a sentence to go: an ordinary inter-sentence pause.
		_set_action("sentence_recovery", maxf(SENTENCE_RECOVERY, following_gap))
	else:
		_enter_round_recovery()


func _end_sentence() -> void:
	if _plan_index + 1 < _plan.size():
		_set_action("sentence_recovery", SENTENCE_RECOVERY)
	else:
		_enter_round_recovery()


## Seconds until the rearmost live feather has genuinely travelled PAST the horse.
## A paired feather's trailing half is what matters, so the tail beat is measured
## from the tail feather's own crossing and never from a screen-clear or from
## forcing the player back onto the ground.
func _remaining_feather_clear_seconds() -> float:
	var safe_center_x := HORSE_X - PlayerHorse.BODY_WIDTH * 0.5 - FEATHER_SIZE.x * 0.5
	var remaining := 0.0
	for feather in feathers:
		var point: Vector2 = feather["position"]
		var speed := maxf(1.0, absf((feather["velocity"] as Vector2).x))
		remaining = maxf(remaining, (point.x - safe_center_x) / speed)
	return maxf(0.0, remaining)


## ONE authored closing beat per round. The goose folds its wings and settles
## instead of standing inert, and the beat is at least as long as the last real
## feather still needs to pass the horse plus a safety pad.
func _enter_round_recovery() -> void:
	var seconds := maxf(ROUND_RECOVERY, _remaining_feather_clear_seconds() + PROJECTILE_CLEAR_PAD)
	_flap_left = ROUND_RECOVERY_FLAP
	_set_action("round_recovery", seconds)


func planned_contact_count() -> int:
	var count := 0
	for sentence in _plan:
		for entry in (sentence as Dictionary).get("attacks", []):
			count += 2 if String(entry.get("kind", "")) == "feather" \
				and bool(entry.get("pair", false)) else 1
	return count


func rest_warning_seconds() -> float:
	return COW_WARNING


func _start_feather_warning(seconds: float) -> void:
	_set_action("feather_warning", seconds)


func _emit_feather() -> void:
	var lane_y: float = FEATHER_UPPER_Y if attack_lane == 0 else LOWER_Y
	var count := 2 if _feather_pair_armed else 1
	_released_feather_pair = _feather_pair_armed
	for i in count:
		var point := Vector2(HOME.x + DOUBLE_FEATHER_GAP * i, lane_y)
		feathers.append({"position": point, "pos": point, "x": point.x, "y": point.y,
			"previous_position": point, "velocity": Vector2(-FEATHER_SPEED, 0.0),
			"speed": FEATHER_SPEED, "lane": attack_lane, "consumed": false,
			"contact_logged": false, "pair": _feather_pair_armed, "pair_index": i})
	attacks_done += count
	_flap_left = FEATHER_ACCENT_FLAP if _group_accent else 0.30
	if _group_accent:
		strike_shake_requested.emit(FEATHER_ACCENT_SHAKE, FEATHER_ACCENT_SHAKE_TIME)
		accent_requested.emit("feather")
	_finish_current_attack()


func _start_neck_attack(track_seconds: float, lock_seconds: float) -> void:
	goose_position = HOME
	neck_extension = 0.0
	_neck_track_seconds = track_seconds
	_neck_lock_seconds = lock_seconds
	_neck_read_elapsed = 0.0
	_neck_observe_y = _lane_y()
	_set_action("neck_track", track_seconds)


func _start_dive_attack(select_seconds: float, warning_seconds: float) -> void:
	goose_position = HOME
	_dive_warning_seconds = warning_seconds
	if select_seconds <= 0.0:
		_start_dive_warning(warning_seconds)
	else:
		_set_action("dive_select", select_seconds)


func _start_dive_warning(seconds: float = DIVE_WARNING_FAMILIAR) -> void:
	goose_position = HOME
	_set_action("dive_warning", seconds)


## The counter window is result-driven: this hold never starts another attack while
## the cow is pending or travelling. A miss starts a 4-6 s recovery phrase; a hit
## immediately owns the old rest and starts knock-back feedback.
func _enter_rest() -> void:
	goose_position = HOME
	neck_extension = 0.0
	_current_attack.clear()
	_feather_pair_armed = false
	if _cycle_is_recovery:
		var recovery_seconds := battle_time - _recovery_started_at
		encounter_log.append({"event": "recovery_complete", "phase": phase,
			"subphase": subphase, "time": battle_time, "duration": recovery_seconds})
	_cycle_is_recovery = false
	_recovery_started_at = -1.0
	_set_action("rest", REST_SECONDS)
	_stalled_rest_left = REST_SECONDS + 6.0
	rests_entered += 1
	encounter_log.append({"event": "cow_opportunity", "phase": phase,
		"subphase": subphase, "time": battle_time, "rest": rests_entered})
	_queue_cow(COW_WARNING)


func rests_started() -> int:
	return rests_entered


func _tick_action(delta: float, horse_before: Rect2, horse_box: Rect2, immune: bool,
		grounded_duck: bool = false) -> void:
	if action == "bump_stun":
		_tick_bump(delta)
		return
	var old_progress: float = _action_progress()
	action_left = maxf(0.0, action_left - delta)
	var progress: float = _action_progress()
	match action:
		"bump_recover":
			if action_left <= 0.0:
				_after_bump_recover()
		"contact_spacing", "attack_gap":
			if action_left <= 0.0:
				_begin_planned_attack()
		"sentence_recovery":
			if action_left <= 0.0:
				_plan_index += 1
				if _plan_index < _plan.size():
					_begin_sentence()
				else:
					_enter_round_recovery()
		"round_recovery":
			# Wing-fold and settle: the pause has a visible reason instead of the
			# goose standing inert. It ends on its own clock, which was already
			# sized to the real feather passage.
			var settle: float = 1.0 - progress
			goose_position = HOME + Vector2(0.0, -sin(progress * PI * 2.0) * 6.0 * settle)
			if action_left <= 0.0:
				goose_position = HOME
				_enter_rest()
		"feather_warning":
			if action_left <= 0.0:
				_emit_feather()
		"neck_track":
			_neck_read_elapsed = minf(_neck_track_seconds + _neck_lock_seconds,
				_neck_read_elapsed + delta)
			# WATCHING: the head only observes and drifts while it charges. It is
			# never a route and never a demand to duck yet.
			var target_y := clampf(horse_box.position.y, UPPER_Y - 44.0, LOWER_Y + 4.0)
			_neck_observe_y = lerpf(_neck_observe_y, target_y, minf(1.0, delta * 16.0))
			neck_extension = lerpf(10.0, 31.0, charge_progress())
			if action_left <= 0.0:
				_neck_observe_y = _lane_y() # Route is now fixed and never follows again.
				_set_action("neck_lock", _neck_lock_seconds)
		"neck_lock":
			_neck_read_elapsed = minf(_neck_track_seconds + _neck_lock_seconds,
				_neck_read_elapsed + delta)
			# LOCKED: dead still and pulled back taut on the one fixed line. No
			# tracking and no late height swap from here to the strike.
			_neck_observe_y = _lane_y()
			neck_extension = -(2.0 + 6.0 * progress)
			if action_left <= 0.0:
				neck_extension = 0.0
				_set_action("neck_strike", NECK_STRIKE)
				if _group_accent:
					var strength := float(_current_attack.get("shake", NECK_ACCENT_SHAKE))
					strike_shake_requested.emit(strength, NECK_ACCENT_SHAKE_TIME)
					accent_requested.emit("neck")
		"neck_strike":
			var lane_y := _lane_y()
			var head_before := Rect2(Vector2(HOME.x - 85.0 - 290.0 * old_progress - 22.0,
				lane_y - 9.0), Vector2(44.0, 18.0))
			neck_extension = 290.0 * progress
			attack_hitbox = Rect2(Vector2(HOME.x - 85.0 - neck_extension - 22.0,
				lane_y - 9.0), Vector2(44.0, 18.0))
			attack_live = true
			_record_attack_passage("neck", head_before, attack_hitbox, horse_box)
			var contact := RoadModules.horizontal_swept_intersects(head_before, attack_hitbox,
				horse_before, horse_box) if attack_lane == 0 \
				else _swept_intersects(head_before, attack_hitbox, horse_before, horse_box)
			if not _attack_consumed and contact and not (attack_lane == 0 and grounded_duck):
				_attack_consumed = true
				_request_damage(&"boss_head", immune)
			if action_left <= 0.0:
				attacks_done += 1
				_set_action("neck_retract", NECK_RETRACT)
		"neck_retract":
			neck_extension = 290.0 * (1.0 - progress)
			if action_left <= 0.0:
				neck_extension = 0.0
				_finish_current_attack()
		"dive_select":
			# Harmless high/low search. The authored lane is hidden until lock.
			var sweep_y := lerpf(_dive_base_y_for_lane(0), _dive_base_y_for_lane(1),
				0.5 + 0.5 * sin(progress * TAU))
			goose_position = Vector2(lerpf(HOME.x, 735.0, progress), sweep_y)
			if action_left <= 0.0:
				_start_dive_warning(_dive_warning_seconds)
		"dive_warning":
			goose_position = Vector2(lerpf(HOME.x, 760.0, progress),
				lerpf(GROUND_Y, _dive_base_y(), progress) - sin(progress * PI) * 35.0)
			if action_left <= 0.0:
				goose_position = Vector2(760.0, _dive_base_y())
				_set_action("dive", DIVE_SECONDS)
				if _group_accent:
					strike_shake_requested.emit(DIVE_ACCENT_SHAKE, DIVE_ACCENT_SHAKE_TIME)
					accent_requested.emit("dive")
		"dive":
			var old_x: float = lerpf(760.0, 160.0, old_progress)
			goose_position = Vector2(lerpf(760.0, 160.0, progress), _dive_base_y())
			var dive_before := _dive_box_at(old_x)
			attack_hitbox = _dive_box_at(goose_position.x)
			attack_live = true
			_record_attack_passage("dive", dive_before, attack_hitbox, horse_box)
			var contact: bool = RoadModules.horizontal_swept_intersects(dive_before,
				attack_hitbox, horse_before, horse_box) if attack_lane == 0 \
				else _swept_intersects(dive_before, attack_hitbox, horse_before, horse_box)
			if not _attack_consumed and contact and not (attack_lane == 0 and grounded_duck):
				_attack_consumed = true
				_request_damage(&"boss_dive", immune)
			if action_left <= 0.0:
				attacks_done += 1
				_set_action("dive_return", DIVE_RETURN)
		"dive_return":
			goose_position = Vector2(lerpf(160.0, HOME.x, progress),
				lerpf(_dive_base_y(), GROUND_Y, progress) - sin(progress * PI) * 155.0)
			if action_left <= 0.0:
				goose_position = HOME
				_finish_current_attack()
		"rest":
			# Result-driven hold, not a timer that restarts the attack cycle. Only a
			# real cow outcome leaves it. The fallback below exists purely so a world
			# that never produced an outcome cannot freeze the fight forever.
			_stalled_rest_left = maxf(0.0, _stalled_rest_left - delta)
			if _stalled_rest_left <= 0.0 and not cow_pending and not cow_in_flight:
				_start_cycle(_cycle_is_recovery)
		"round_transition":
			goose_position = HOME
			if action_left <= 0.0:
				_start_cycle()
		"phase_transition":
			# A short shake-off on the spot, so the knock-back, the return and the
			# roar read as one continuous recovery instead of two inert holds. The
			# goose is already back at HOME here; this only sells the transition.
			goose_position = HOME + Vector2(sin(progress * PI * 5.0) * 3.4 * (1.0 - progress),
				-sin(progress * PI) * 7.0)
			if action_left <= 0.0:
				goose_position = HOME
				_enter_phase(_pending_phase)
		"phase_roar":
			goose_position = HOME + Vector2(0.0, -sin(progress * PI) * 110.0)
			if action_left <= 0.0:
				goose_position = HOME
				_start_cycle()


func _dive_base_y_for_lane(lane: int) -> float:
	var lane_y := UPPER_Y if lane == 0 else LOWER_Y
	return lane_y - DIVE_HEAD_LOCAL.y * GOOSE_SCALE


func _record_attack_passage(kind: String, before: Rect2, after: Rect2,
		horse_box: Rect2) -> void:
	var contact_x := horse_box.end.x
	if before.position.x > contact_x and after.position.x <= contact_x:
		# A paired feather is ONE attack with two real danger moments, so both are
		# measured; the fairness gate then spaces the NEXT attack from the pair's
		# own trailing contact rather than from its leading one.
		_last_measured_contact_at = battle_time
		_last_measured_contact_lane = attack_lane
		if _attack_contact_logged and not _feather_pair_armed:
			return
		_attack_contact_logged = true
		encounter_log.append({"event": "attack_contact", "kind": kind,
			"lane": attack_lane, "phase": phase, "subphase": subphase,
			"time": battle_time, "accent": _group_accent,
			"pair": _feather_pair_armed})


func _tick_feathers(delta: float, horse_before: Rect2, horse_box: Rect2, immune: bool,
		grounded_duck: bool = false) -> void:
	for i in range(feathers.size() - 1, -1, -1):
		var feather: Dictionary = feathers[i]
		var before: Vector2 = feather["position"]
		var velocity: Vector2 = feather["velocity"]
		var after: Vector2 = before + velocity * delta
		feather["previous_position"] = before
		feather["position"] = after
		feather["pos"] = after
		feather["x"] = after.x
		feather["y"] = after.y
		var before_box := Rect2(before - FEATHER_SIZE * 0.5, FEATHER_SIZE)
		var after_box := Rect2(after - FEATHER_SIZE * 0.5, FEATHER_SIZE)
		if not bool(feather.get("contact_logged", false)) \
				and before_box.position.x > horse_box.end.x \
				and after_box.position.x <= horse_box.end.x:
			feather["contact_logged"] = true
			_last_measured_contact_at = battle_time
			_last_measured_contact_lane = int(feather.get("lane", 0))
			encounter_log.append({"event": "attack_contact", "kind": "feather",
				"lane": int(feather.get("lane", 0)), "phase": phase,
				"subphase": subphase, "time": battle_time,
				"pair": bool(feather.get("pair", false))})
		var hit: bool
		if int(feather.get("lane", 1)) == 0:
			# Head-height feathers are crouch-only, even at jump apex. Use actual
			# horizontal swept contact, not the horse's airborne y or a warning.
			var high_before := Rect2(Vector2(horse_before.get_center().x - 20.0, 0.0), Vector2(40.0, 1.0))
			var high_after := Rect2(Vector2(horse_box.get_center().x - 20.0, 0.0), Vector2(40.0, 1.0))
			hit = not grounded_duck and RoadModules.horizontal_swept_intersects(
				before_box, after_box, high_before, high_after)
		else:
			hit = _swept_intersects(before_box, after_box, horse_before, horse_box)
		if hit:
			feather["consumed"] = true
			feathers.remove_at(i) # Also consumed during immunity: never hit later.
			_request_damage(&"boss_feather", immune)
		elif after.x < -60.0:
			feathers.remove_at(i)


func _request_damage(reason: StringName, immune: bool) -> void:
	if immune or _damage_sent_this_step:
		return
	_damage_sent_this_step = true
	damage_requested.emit(reason)


func _queue_cow(warning_seconds: float) -> void:
	if cow_pending or cow_in_flight:
		return
	cow_pending = true
	_was_cow_opportunity = true
	cow_warning_left = warning_seconds
	cow_approach_left = warning_seconds + cow_travel_seconds(-WorldScroller.COW_WIDTH, _cow_forecast_speed)
	_status_dirty = true


func _tick_cow_schedule(delta: float, world: WorldScroller) -> void:
	if not cow_pending:
		return
	cow_warning_left = maxf(0.0, cow_warning_left - delta)
	if cow_warning_left > 0.000001:
		return
	cow_pending = false
	cow_warning_left = -1.0
	if not world.has_method("spawn_boss_cow"):
		if not _warned_missing_contract:
			push_warning("NOMI 诺米: WorldScroller must implement spawn_boss_cow() and dismiss_cow().")
			_warned_missing_contract = true
		_finish_cow(false)
		return
	world.call("spawn_boss_cow")
	if not world.cow_active():
		_finish_cow(false)
		return
	cow_in_flight = true
	cow_crossed_horse = false
	cow_previous_box = world.cow_hitbox()
	_cow_previous_valid = true
	_status_dirty = true


func _observe_cow(horse_before: Rect2, horse_box: Rect2, world: WorldScroller, immune: bool,
		goose_before: Rect2 = Rect2(), jump_grace := false) -> void:
	# Recognise a preplaced/replayed cow without mutating the attack timeline.
	if world.cow_active() and not cow_in_flight:
		cow_in_flight = true
		cow_pending = false
		cow_warning_left = -1.0
		cow_crossed_horse = false
		cow_previous_box = world.cow_hitbox()
		_cow_previous_valid = true
	if not cow_in_flight:
		return
	if not world.cow_active():
		_finish_cow(false)
		return
	var current: Rect2 = world.cow_hitbox()
	var before: Rect2 = cow_previous_box if _cow_previous_valid else current
	# World records its true pre-motion x, including a cow's first observed step.
	# This avoids estimating sprint distance (the AIM->SPRINT boundary clamps).
	var world_previous_x: Variant = world.get("cow_previous_x")
	if world_previous_x != null:
		before = Rect2(current.position + Vector2(float(world_previous_x) - world._cow_x, 0.0), current.size)
	# Horse gets strict priority, even if one very fast step crosses both actors.
	# Immunity consumes the cow too; it is not an automatic free hit on NOMI 诺米.
	if not jump_grace and not cow_crossed_horse \
			and _swept_intersects(before, current, horse_before, horse_box):
		_dismiss_world_cow(world)
		_request_damage(&"chaser", immune)
		_finish_cow(false)
		return
	if current.position.x > maxf(horse_before.end.x, horse_box.end.x):
		cow_crossed_horse = true
	var target: Rect2 = body_hitbox()
	var target_before: Rect2 = goose_before if goose_before.has_area() else target
	if cow_crossed_horse and _swept_intersects(before, current, target_before, target):
		_dismiss_world_cow(world)
		_finish_cow(true)
		return
	# A genuine geometrical miss / departure is a failed opportunity, not a hit.
	if current.position.x > COW_EXIT_X or not world.cow_active():
		_dismiss_world_cow(world)
		_finish_cow(false)
		return
	cow_previous_box = current
	_cow_previous_valid = true


func _dismiss_world_cow(world: WorldScroller) -> void:
	if world.has_method("dismiss_cow"):
		world.call("dismiss_cow")
	elif not _warned_missing_contract:
		push_warning("NOMI 诺米: missing WorldScroller.dismiss_cow(); arena integration is incomplete.")
		_warned_missing_contract = true


func _finish_cow(hit_goose: bool) -> void:
	cow_pending = false
	cow_warning_left = -1.0
	cow_in_flight = false
	cow_crossed_horse = false
	_cow_previous_valid = false
	var was_opportunity := _was_cow_opportunity
	_was_cow_opportunity = false
	_status_dirty = true
	if not hit_goose:
		cow_failures += 1
		encounter_log.append({"event": "cow_failure", "phase": phase,
			"subphase": subphase, "time": battle_time, "hits": cow_hits_total})
		# Keep all earned progress. The retry is earned through a short same-stage
		# phrase, then a fresh warning and another physical cow. Only a cow that was
		# really this round's opportunity starts that phrase.
		if active and phase > 0 and not is_cinematic() and was_opportunity:
			_start_cycle(true)
		return
	# Every genuine goose collision fires its own complete payoff on THIS frame:
	# the cow sound, the knock-back and a single restrained camera kick. The old
	# code deferred the sound to the NEXT hit, so the first and the final cow
	# impact were silent at the exact moment they landed.
	cow_impact_requested.emit()
	cow_hits_total += 1
	phase_hits += 1
	encounter_log.append({"event": "cow_hit", "phase": phase, "subphase": subphase,
		"time": battle_time, "total": cow_hits_total})
	strike_shake_requested.emit(COW_IMPACT_SHAKE, COW_IMPACT_SHAKE_TIME)
	if phase in [1, 2]:
		if phase_hits >= 2:
			_bump_next = "phase"
			_pending_phase = phase + 1
		else:
			_bump_next = "round"
	elif phase == 3:
		if subphase >= 3:
			# Seventh physical hit owns the existing launch ending immediately. The
			# launch does not play an ordinary stagger, so this impact needs its own
			# immediate camera kick right here -- the cinematic's later shake is the
			# follow-through, not the hit itself.
			strike_shake_requested.emit(COW_IMPACT_SHAKE, COW_IMPACT_SHAKE_TIME)
			_begin_cinematic()
			return
		_bump_next = "subphase"
	_begin_bump()


func _begin_bump() -> void:
	_bump_origin = goose_position
	neck_extension = 0.0
	attack_live = false
	attack_hitbox = Rect2()
	_set_action("bump_stun", BUMP_STUN)


func _tick_bump(delta: float) -> void:
	action_left = maxf(0.0, action_left - delta)
	var progress: float = _action_progress()
	var offset: float
	if progress < BUMP_RECOIL_SECONDS:
		var t: float = progress / BUMP_RECOIL_SECONDS
		offset = BUMP_KNOCKBACK * ease(t, 0.4)
	else:
		var t: float = (progress - BUMP_RECOIL_SECONDS) / maxf(0.0001, 1.0 - BUMP_RECOIL_SECONDS)
		offset = BUMP_KNOCKBACK * (1.0 - t * t)
	var wobble: float = sin(progress * PI * 6.0) * 2.6 * (1.0 - progress)
	goose_position = Vector2(_bump_origin.x + offset + wobble, _bump_origin.y)
	if action_left <= 0.0:
		goose_position = _bump_origin
		_set_action("bump_recover", BUMP_RECOVER)


func _after_bump_recover() -> void:
	goose_position = HOME
	var next := _bump_next
	_bump_next = ""
	match next:
		"phase":
			_set_action("phase_transition", PHASE_TRANSITION)
		"subphase":
			subphase += 1
			phase_hits = 0
			encounter_log.append({"event": "subphase", "phase": phase,
				"subphase": subphase, "time": battle_time})
			_set_action("phase_roar", SUBPHASE_ROAR)
		_:
			_set_action("round_transition", BUMP_RECOVER)


## True while the goose is visibly recoiling from a physical cow hit.
func is_bump_stunned() -> bool:
	return action == "bump_stun"


func _begin_cinematic() -> void:
	begin_rescue_cinematic(true)


## Public entry used both by the seventh cow impact and by a fatal challenge hit.
## The outcome changes only the result shown after the same non-graphic rescue.
func begin_rescue_cinematic(won: bool) -> void:
	if is_cinematic():
		return
	_restore_camera()
	feathers.clear()
	active = true
	visible = true
	finished = false
	_rescue_won = won
	_cinematic_time = 0.0
	_launch_spin = 0.0
	_rescue_cow_x = RESCUE_COW_START_X
	_stretcher_position = RESCUE_STRETCHER_START
	_ambulance_x = RESCUE_AMBULANCE_ARRIVE_X
	_rescue_loaded = false
	_rescue_finished_sent = false
	goose_position = RESCUE_GOOSE_START
	neck_extension = 0.0
	attack_live = false
	attack_hitbox = Rect2()
	cow_pending = false
	cow_in_flight = false
	_set_action("rescue_cow_charge", RESCUE_COW_CHARGE)
	rescue_started.emit(won)
	queue_redraw()


func _tick_cinematic(delta: float) -> void:
	_cinematic_time += delta
	action_left = maxf(0.0, action_left - delta)
	var progress := _action_progress()
	match action:
		"rescue_cow_charge":
			goose_position = RESCUE_GOOSE_START
			# Charging in from the right, easing out so the hit lands hard and reads.
			_rescue_cow_x = lerpf(RESCUE_COW_START_X, RESCUE_COW_HIT_X,
				ease(progress, 0.35))
			if action_left <= 0.0:
				_launch_spin = 0.0
				strike_shake_requested.emit(0.92, 0.30)
				cow_impact_requested.emit()
				_set_action("rescue_launch", CINEMATIC_LAUNCH_SECONDS)
		"rescue_launch":
			# A broad readable arc, kept entirely in frame. The spin and the swung
			# wings sell the impact without any injury imagery.
			goose_position.x = lerpf(RESCUE_GOOSE_START.x, RESCUE_GOOSE_LAND.x,
				ease(progress, 0.42))
			goose_position.y = GROUND_Y - sin(minf(1.0, progress * 1.18) * PI) * 265.0
			_launch_spin = progress * TAU * 1.55
			# The cow brakes to a stop after the hit instead of driving through Nomi.
			_rescue_cow_x = lerpf(RESCUE_COW_HIT_X, RESCUE_COW_STOP_X,
				ease(minf(1.0, progress * 1.6), 0.5))
			if action_left <= 0.0:
				goose_position = RESCUE_GOOSE_LAND
				_launch_spin = 0.0
				_rescue_cow_x = RESCUE_COW_STOP_X
				strike_shake_requested.emit(0.58, 0.20)
				_set_action("rescue_landed", RESCUE_LAND_HOLD)
		"rescue_landed":
			var bounce := sin(progress * PI) * 18.0 * (1.0 - progress)
			goose_position = RESCUE_GOOSE_LAND + Vector2(0.0, -bounce)
			if action_left <= 0.0:
				goose_position = RESCUE_GOOSE_LAND
				# The cow has left the shot; only the rescue cast remains.
				_rescue_cow_x = RESCUE_COW_STOP_X
				_set_action("rescue_run_in", RESCUE_RUN_IN)
		"rescue_run_in":
			# Responders run in from the left with the stretcher while the ambulance
			# reverses into its parking spot from the right.
			_stretcher_position = RESCUE_STRETCHER_START.lerp(
				RESCUE_STRETCHER_PICKUP, ease(progress, 0.32))
			_ambulance_x = lerpf(RESCUE_AMBULANCE_ARRIVE_X,
				RESCUE_AMBULANCE_PARK_X, ease(progress, 0.3))
			if action_left <= 0.0:
				_stretcher_position = RESCUE_STRETCHER_PICKUP
				_ambulance_x = RESCUE_AMBULANCE_PARK_X
				_set_action("rescue_load", RESCUE_LOAD)
		"rescue_load":
			# The team lifts her up and sets her down on the stretcher.
			var lift := smoothstep(0.10, 0.86, progress)
			var arc := sin(progress * PI) * 26.0
			goose_position = RESCUE_GOOSE_LAND.lerp(
				RESCUE_STRETCHER_PICKUP + Vector2(0.0, 2.0), lift) \
				+ Vector2(0.0, -arc)
			if action_left <= 0.0:
				goose_position = RESCUE_STRETCHER_PICKUP + Vector2(0.0, 2.0)
				_set_action("rescue_carry", RESCUE_CARRY)
		"rescue_carry":
			# A small comedic overshoot on arrival keeps the carry lively.
			var travel := smoothstep(0.0, 1.0, progress)
			var wobble := sin(progress * PI * 3.0) * 3.0 * (1.0 - progress)
			_stretcher_position = RESCUE_STRETCHER_PICKUP.lerp(
				RESCUE_STRETCHER_DOOR, travel) + Vector2(0.0, -wobble)
			goose_position = _stretcher_position + Vector2(0.0, 2.0)
			if action_left <= 0.0:
				_stretcher_position = RESCUE_STRETCHER_DOOR
				goose_position = _stretcher_position + Vector2(0.0, 2.0)
				_set_action("rescue_ambulance_load", RESCUE_AMBULANCE_LOAD)
		"rescue_ambulance_load":
			# Slide her through the rear opening; the vehicle then occludes her.
			_stretcher_position = RESCUE_STRETCHER_DOOR.lerp(
				RESCUE_STRETCHER_DOOR + Vector2(RESCUE_LOAD_SLIDE, 0.0),
				smoothstep(0.0, 1.0, progress))
			goose_position = _stretcher_position + Vector2(0.0, 2.0)
			if action_left <= 0.0:
				_rescue_loaded = true
				_set_action("rescue_depart", RESCUE_DEPART)
		"rescue_depart":
			_ambulance_x = lerpf(RESCUE_AMBULANCE_PARK_X,
				RESCUE_AMBULANCE_DEPART_X, progress * progress)
			_stretcher_position = Vector2(
				_ambulance_x + RESCUE_STRETCHER_DOOR.x - RESCUE_AMBULANCE_PARK_X,
				RESCUE_STRETCHER_DOOR.y)
			goose_position = _stretcher_position + Vector2(0.0, 2.0)
			if action_left <= 0.0:
				_finish_rescue()


func _finish_rescue() -> void:
	if finished or _rescue_finished_sent:
		return
	_rescue_finished_sent = true
	finished = true
	active = false
	attack_live = false
	attack_hitbox = Rect2()
	action = "finished"
	_status_dirty = true
	if is_instance_valid(victory_player):
		victory_player.release_arena_pause(true)
	_restore_camera()
	visible = false
	rescue_finished.emit(_rescue_won)
	if _rescue_won:
		victory_requested.emit()


func _restore_camera() -> void:
	if is_instance_valid(_camera_viewport):
		_camera_viewport.canvas_transform = Transform2D.IDENTITY
	elif is_inside_tree():
		get_viewport().canvas_transform = Transform2D.IDENTITY
	_camera_viewport = null
	_camera_owned = false


func _exit_tree() -> void:
	if _camera_owned:
		_restore_camera()


## Relative swept AABB (slab test). A union-of-frames test would falsely punish
## a horse rising out of a low attack; relative motion also catches a fast cow.
func _swept_intersects(a_before: Rect2, a_after: Rect2, b_before: Rect2, b_after: Rect2) -> bool:
	if a_before.intersects(b_before) or a_after.intersects(b_after):
		return true
	var motion: Vector2 = (a_after.position - a_before.position) - (b_after.position - b_before.position)
	var expanded := Rect2(b_before.position - a_before.size, b_before.size + a_before.size)
	var enter: float = 0.0
	var leave: float = 1.0
	for axis in 2:
		var point: float = a_before.position[axis]
		var velocity: float = motion[axis]
		var low: float = expanded.position[axis]
		var high: float = expanded.end[axis]
		if absf(velocity) < 0.000001:
			if point < low or point > high:
				return false
		else:
			var first: float = (low - point) / velocity
			var last: float = (high - point) / velocity
			if first > last:
				var swap: float = first
				first = last
				last = swap
			enter = maxf(enter, first)
			leave = minf(leave, last)
			if enter > leave:
				return false
	return enter <= leave and leave >= 0.0 and enter <= 1.0


func _action_progress() -> float:
	if _action_duration <= 0.0:
		return 1.0
	return clampf(1.0 - action_left / _action_duration, 0.0, 1.0)


func _lane_y() -> float:
	return UPPER_Y if attack_lane == 0 else LOWER_Y


func _publish_status() -> void:
	var text: String = status_text()
	var cow_text: String = cow_warning_text()
	if _status_dirty or text != _last_status or cow_text != _last_cow_status:
		_last_status = text
		_last_cow_status = cow_text
		_status_dirty = false
		status_changed.emit(text, cow_text)


# ---------------------------------------------------------------- procedural art
# A white long-necked goose, orange beak/webbed feet, outlined independent wings.
# Its torso, beak/head and the two charge bars need no external resources.
func _draw() -> void:
	if not visible or (not active and not finished and not _display_hold):
		return
	if is_cinematic():
		_draw_rescue_scene()
		return
	for feather in feathers:
		_draw_feather(feather)
	if not finished:
		var air: float = maxf(0.0, GROUND_Y - goose_position.y)
		_ellipse(Vector2(goose_position.x, GROUND_Y + 5.0), Vector2(maxf(18.0, 52.0 - air * 0.13), 7.0), Color(0.1, 0.15, 0.2, 0.22))
	var flying: bool = action in ["dive_select", "dive", "dive_return", "dive_warning", "phase_roar"]
	var lying: bool = action in ["intro_approach", "intro_bump", "bump_stun"]
	var roaring: bool = action in ["intro_roar", "phase_roar"]
	var necking: bool = action in ["neck_track", "neck_lock", "neck_strike", "neck_retract"]
	var double_wings: bool = (_released_feather_pair and _flap_left > 0.0) \
		or action == "round_recovery"
	# The wings only OPEN on the release. During the feather preparation they stay
	# folded while the silhouettes show the route, so a read never looks like a
	# finished cue that already demands a duck.
	var wings_up: bool = flying or _flap_left > 0.0
	var accent_wings: bool = _group_accent and (action == "feather_warning" or _flap_left > 0.0)
	var rotation_angle := 0.0
	draw_set_transform(goose_position, rotation_angle, Vector2.ONE * GOOSE_SCALE)
	if lying:
		_draw_lying_goose(action == "bump_stun")
	else:
		_draw_goose(flying, roaring, necking, wings_up, double_wings, accent_wings)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	_draw_charge_bar()
	_draw_feather_telegraph()
	_draw_locked_warning_lines()
	# All collision overlays are debug-only, never gameplay warnings.
	if show_hitboxes:
		draw_rect(body_hitbox(), Color(0.25, 0.95, 0.8, 0.65), false, 2.0)
		if attack_live:
			draw_rect(attack_hitbox, Color(1.0, 0.20, 0.10, 0.92), false, 2.0)
	if roaring:
		var mouth: Vector2 = goose_position + Vector2(-32.0, -127.0) * GOOSE_SCALE
		for i in 3:
			var radius: float = 24.0 + i * 13.0 + fmod(_pose_clock * 35.0, 13.0)
			draw_arc(mouth, radius, PI * 0.78, PI * 1.24, 12, Color(1.0, 0.45, 0.08, 0.65 - i * 0.13), 3.0, true)
	if is_cinematic():
		_draw_impact(HOME)


func _draw_rescue_scene() -> void:
	# ONE continuous side-on shot inside the fixed 800x600 canvas: no camera work,
	# nothing leaves frame, and no cut-away. Draw order is explicit so the actors
	# occlude each other correctly as Nomi moves from the road into the vehicle.
	var early_ambulance := action in ["rescue_run_in", "rescue_load", "rescue_carry"]
	var late_ambulance := action in ["rescue_ambulance_load", "rescue_depart"]
	if early_ambulance:
		_draw_ambulance(_ambulance_x)

	if action in ["rescue_cow_charge", "rescue_launch", "rescue_landed"]:
		_draw_rescue_cow(Vector2(_rescue_cow_x, GROUND_Y))

	# The responders and their stretcher are drawn BEFORE Nomi so she lies on top of
	# the stretcher they are holding, which is what sells "she is being carried".
	if action in ["rescue_run_in", "rescue_load", "rescue_carry",
			"rescue_ambulance_load"]:
		_draw_stretcher_team(_stretcher_position,
			action in ["rescue_load", "rescue_carry", "rescue_ambulance_load"])

	# Past the rear opening she is inside the vehicle, so she is no longer drawn.
	# `_rescue_loaded` latches once the load beat completes, so the departure can
	# never re-draw her through the ambulance body.
	var inside_ambulance := _rescue_loaded \
		or (action == "rescue_ambulance_load" and _action_progress() > 0.62)
	if not inside_ambulance:
		draw_set_transform(goose_position,
			_launch_spin if action == "rescue_launch" else 0.0,
			Vector2.ONE * GOOSE_SCALE)
		if action in ["rescue_landed", "rescue_run_in", "rescue_load",
				"rescue_carry", "rescue_ambulance_load"]:
			_draw_lying_goose(action == "rescue_landed")
		else:
			_draw_goose(true, false, false, true, true, false)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	if late_ambulance:
		_draw_ambulance(_ambulance_x)

	if action == "rescue_cow_charge":
		_draw_impact(RESCUE_GOOSE_START)
	elif action == "rescue_landed":
		for i in 3:
			var angle := _pose_clock * 4.0 + i * TAU / 3.0
			_draw_star(RESCUE_GOOSE_LAND + Vector2(cos(angle) * 54.0,
				-82.0 + sin(angle) * 9.0), 7.0, Color("#ffd45e"))
	_draw_rescue_caption()


func _draw_rescue_cow(feet: Vector2) -> void:
	# Mirrored so the charging cow faces left into the arena, matching its real
	# direction of travel; all local art stays the same otherwise.
	draw_set_transform(feet, 0.0, Vector2(-1.0, 1.0))
	var bounce := sin(_pose_clock * 24.0) * 3.0
	# Dust streaks turn the opening collision into a comic sprint, never an injury.
	for i in 4:
		draw_circle(Vector2(-76.0 - i * 17.0, -4.0 + (i % 2) * 5.0),
			7.0 - i, Color(0.78, 0.72, 0.60, 0.28))
	_ellipse(Vector2(0.0, -43.0 + bounce), Vector2(47.0, 28.0),
		Color("#f6ead4"), INK)
	_ellipse(Vector2(40.0, -59.0 + bounce), Vector2(25.0, 22.0),
		Color("#f6ead4"), INK)
	_ellipse(Vector2(-15.0, -48.0 + bounce), Vector2(18.0, 13.0),
		Color("#654538"))
	_ellipse(Vector2(34.0, -62.0 + bounce), Vector2(8.0, 10.0),
		Color("#654538"))
	_polygon(PackedVector2Array([Vector2(27, -78 + bounce), Vector2(17, -94 + bounce),
		Vector2(36, -84 + bounce)]), Color("#f2d19b"))
	_polygon(PackedVector2Array([Vector2(50, -78 + bounce), Vector2(62, -94 + bounce),
		Vector2(58, -74 + bounce)]), Color("#f2d19b"))
	draw_circle(Vector2(52.0, -64.0 + bounce), 3.0, INK)
	draw_circle(Vector2(53.0, -65.0 + bounce), 1.0, WHITE)
	for x in [-25.0, 2.0, 25.0, 43.0]:
		var kick := sin(_pose_clock * 25.0 + x) * 8.0
		draw_line(Vector2(x, -24 + bounce), Vector2(x + kick, -3.0), INK, 6.0, true)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _draw_stretcher_team(center: Vector2, carrying_goose: bool) -> void:
	# Four responders make the requested group effort explicit. Their alternating
	# steps give the carry a brisk, slightly over-serious comic rhythm.
	var mattress_y := center.y
	draw_rect(Rect2(center + Vector2(-86.0, -7.0), Vector2(172.0, 14.0)),
		Color("#ef7041"), true)
	draw_line(center + Vector2(-100.0, 8.0), center + Vector2(100.0, 8.0), INK, 5.0, true)
	for wheel_x in [-68.0, 68.0]:
		draw_line(center + Vector2(wheel_x, 8.0), center + Vector2(wheel_x, 35.0),
			INK, 3.0, true)
		draw_circle(center + Vector2(wheel_x, 38.0), 7.0, INK)
		draw_circle(center + Vector2(wheel_x, 38.0), 3.0, Color("#a8c6d7"))
	for i in 4:
		var side := -1.0 if i < 2 else 1.0
		var slot := i % 2
		var x := center.x + side * (54.0 + slot * 34.0)
		var step := sin(_pose_clock * 18.0 + i * 1.7) * 6.0
		_draw_rescuer(Vector2(x, mattress_y + 3.0), side, step,
			action == "rescue_load" or action == "rescue_ambulance_load")
	if not carrying_goose:
		# Empty stretcher has a folded blanket ready for Nomi.
		draw_rect(Rect2(center + Vector2(-35.0, -13.0), Vector2(58.0, 6.0)),
			Color("#8bcbd2"), true)


func _draw_rescuer(feet: Vector2, facing: float, stride: float, lifting: bool) -> void:
	var uniform := Color("#55a9b7")
	var dark := Color("#246b78")
	var head := feet + Vector2(0.0, -62.0)
	draw_circle(head, 11.0, Color("#f0c5a0"))
	# Compact rescue cap and high-visibility jacket preserve the game's chunky shapes.
	draw_rect(Rect2(head + Vector2(-13.0, -13.0), Vector2(26.0, 6.0)), dark, true)
	draw_rect(Rect2(feet + Vector2(-13.0, -50.0), Vector2(26.0, 32.0)), uniform, true)
	draw_rect(Rect2(feet + Vector2(-13.0, -38.0), Vector2(26.0, 5.0)),
		Color("#dff4e5"), true)
	var hand_y := -18.0 if lifting else -31.0
	draw_line(feet + Vector2(facing * 9.0, -43.0),
		feet + Vector2(facing * 22.0, hand_y), Color("#f0c5a0"), 5.0, true)
	draw_line(feet + Vector2(-7.0, -18.0), feet + Vector2(-8.0 + stride, 0.0), INK, 5.0, true)
	draw_line(feet + Vector2(7.0, -18.0), feet + Vector2(8.0 - stride, 0.0), INK, 5.0, true)


func _draw_ambulance(left: float) -> void:
	# Drawn facing LEFT: the rear doors are on the left edge (towards the rescue
	# team) and the cab is on the right. Same warm/cool palette as the HUD and Nomi,
	# so it needs no imported art and cannot clash with the existing style.
	var top := GROUND_Y - 126.0
	var width := RESCUE_AMBULANCE_BODY_WIDTH
	draw_rect(Rect2(left, top, width, 112.0), Color("#f7f3df"), true)
	draw_rect(Rect2(left, top, width, 112.0), INK, false, 4.0)
	# Rear doors (left) — the box they open into is where Nomi is loaded.
	draw_rect(Rect2(left + 8.0, top + 16.0, 74.0, 76.0), Color("#e9efe9"), true)
	draw_rect(Rect2(left + 8.0, top + 16.0, 74.0, 76.0), INK, false, 3.0)
	draw_line(Vector2(left + 45.0, top + 16.0), Vector2(left + 45.0, top + 92.0),
		INK, 3.0, true)
	# Cab window (right).
	draw_rect(Rect2(left + 172.0, top + 16.0, 64.0, 40.0), Color("#77b8cd"), true)
	draw_line(Vector2(left + 204.0, top + 16.0), Vector2(left + 204.0, top + 56.0),
		INK, 3.0, true)
	# Coral emergency stripe and the red cross panel.
	draw_rect(Rect2(left, top + 70.0, width, 15.0), Color("#e85b55"), true)
	var cross := Vector2(left + 150.0, top + 52.0)
	draw_rect(Rect2(cross + Vector2(-7.0, -21.0), Vector2(14.0, 42.0)),
		Color("#e85b55"), true)
	draw_rect(Rect2(cross + Vector2(-21.0, -7.0), Vector2(42.0, 14.0)),
		Color("#e85b55"), true)
	for wheel_x in [left + 52.0, left + 200.0]:
		draw_circle(Vector2(wheel_x, GROUND_Y - 12.0), 18.0, INK)
		draw_circle(Vector2(wheel_x, GROUND_Y - 12.0), 8.0, Color("#a8c6d7"))
	# Alternating beacon: the only blinking element, so motion still reads on a
	# frozen frame and it never competes with the caption.
	var flash := 0.45 + 0.55 * absf(sin(_pose_clock * 10.0))
	draw_rect(Rect2(left + 120.0, top - 12.0, 20.0, 12.0),
		Color(0.25, 0.65, 1.0, flash), true)
	draw_rect(Rect2(left + 143.0, top - 12.0, 20.0, 12.0),
		Color(1.0, 0.28, 0.25, 1.0 - flash * 0.55), true)


func _draw_rescue_caption() -> void:
	var box := RESCUE_CAPTION_BOX
	draw_rect(box, Color(0.06, 0.10, 0.16, 0.82), true)
	draw_rect(box, Palette.UI_BORDER, false, 3.0)
	# Auto-shrink one size at a time so a long localized line (German-length
	# Spanish/Russian strings) still fits inside the strip instead of overflowing.
	var font: Font = ThemeDB.fallback_font
	var text: String = tr(rescue_caption_source())
	var size := RESCUE_CAPTION_FONT_SIZE
	var available := box.size.x - 16.0
	while size > 13 and font.get_string_size(text,
			HORIZONTAL_ALIGNMENT_LEFT, -1, size).x > available:
		size -= 1
	draw_string(font, Vector2(box.position.x + 8.0, box.position.y + box.size.y * 0.5
		+ size * 0.36), text, HORIZONTAL_ALIGNMENT_CENTER, available, size,
		Palette.UI_TEXT)


func _draw_charge_bar() -> void:
	var progress: float = charge_progress()
	if progress < 0.0:
		return
	var bar := Rect2(goose_position + Vector2(-61.0, -154.0 * GOOSE_SCALE), Vector2(122.0, 12.0))
	var locked := action == "neck_lock"
	var color := _attack_color(locked, Color(1.0, 0.28, 0.18), Color(1.0, 0.66, 0.13))
	draw_rect(bar.grow(2.0), WHITE, true)
	draw_rect(bar, INK, true)
	draw_rect(Rect2(bar.position + Vector2(2.0, 2.0),
		Vector2((bar.size.x - 4.0) * progress, bar.size.y - 4.0)), color, true)
	if locked:
		draw_rect(bar.grow(5.0), Color(color, 0.55 + 0.25 * sin(_pose_clock * 18.0)), false, 2.0)


func _draw_locked_warning_lines() -> void:
	var y := neck_warning_y()
	var color := _attack_color(true, Color(0.93, 0.20, 0.36))
	if y < 0.0:
		y = dive_warning_y()
		color = _attack_color(false, Color(1.0, 0.40, 0.13), Color(1.0, 0.40, 0.13))
	if y < 0.0:
		return
	# The line spans the WHOLE play area at the locked lane height. That is the
	# point of it: it says "this entire lane is the danger line", not "the goose's
	# head is here". Starting it at the goose (x710) collapsed it into a ~74 px
	# stub in the far right corner and destroyed the read.
	var pulse: float = 0.66 + 0.24 * sin(_pose_clock * 16.0)
	var left := Vector2(WARNING_LINE_LEFT, y)
	var right := Vector2(WARNING_LINE_RIGHT, y)
	draw_line(left, right, Color(color, pulse * 0.14), 9.0, true)
	for x in range(int(WARNING_LINE_LEFT), int(WARNING_LINE_RIGHT), 30):
		draw_line(Vector2(x, y), Vector2(minf(x + 21.0, WARNING_LINE_RIGHT), y),
			Color(color, pulse), 2.8, true)


## PREPARATION ONLY, drawn on the goose's own body. One or two feather silhouettes
## sit on the wing edge at the lane that is about to fire, so the player can read
## HIGH/LOW and SINGLE/PAIR before any bird leaves the wing. It never moves, never
## counts down and never overlaps the horse: the lane line stays a LOCKED tell.
func _draw_feather_telegraph() -> void:
	if action != "feather_warning" or not active:
		return
	var count := 2 if _feather_pair_armed else 1
	var lane_y := FEATHER_UPPER_Y if attack_lane == 0 else LOWER_Y
	var color := _feather_color(attack_lane)
	# Ghosted to a solid outline as the wing fills, so the read grows but the
	# feather still is not yet travelling.
	var grow: float = clampf(_action_progress() * 1.6, 0.0, 1.0)
	var alpha: float = 0.30 + 0.55 * grow
	# Anchored on the FOLDED wing (local ~(7,-42)), so the silhouettes read as
	# feathers held at the wing edge rather than floating near the neck.
	var wing := goose_position + Vector2(7.0, -42.0) * GOOSE_SCALE
	for i in count:
		var center := wing + Vector2(-14.0 + i * 15.0, -4.0 - i * 13.0 - 6.0 * grow)
		var tip := center + Vector2(34.0 + 7.0 * grow, -6.0 - 4.0 * grow)
		draw_line(center, tip, Color(color, alpha), 5.0, true)
		draw_line(center + Vector2(0.0, 3.0), tip + Vector2(-2.0, 3.0),
			Color(INK, alpha * 0.6), 2.0, true)
	# Height hint: a short bracket at the lane the feather will actually travel.
	var bracket_y: float = lane_y
	var pulse: float = 0.35 + 0.25 * grow
	var bracket_x: float = goose_position.x - 62.0
	draw_line(Vector2(bracket_x, bracket_y - 10.0),
		Vector2(bracket_x, bracket_y + 10.0), Color(color, pulse), 3.0, true)
	draw_line(Vector2(bracket_x, bracket_y - 10.0),
		Vector2(bracket_x + 15.0, bracket_y - 10.0), Color(color, pulse), 3.0, true)
	draw_line(Vector2(bracket_x, bracket_y + 10.0),
		Vector2(bracket_x + 15.0, bracket_y + 10.0), Color(color, pulse), 3.0, true)


func _attack_color(danger: bool, normal_danger: Color,
		normal_accent := Color(1.0, 0.67, 0.12)) -> Color:
	if A11y.colorblind_active():
		return Palette.UI_DANGER if danger else Palette.UI_ACCENT
	return normal_danger if danger else normal_accent


func _feather_color(lane: int) -> Color:
	return _attack_color(lane != 0, Color(1.0, 0.26, 0.14))


func _draw_feather(feather: Dictionary) -> void:
	var center: Vector2 = feather["position"]
	var lane: int = feather["lane"]
	var color := _feather_color(lane)
	draw_line(center + Vector2(18.0, 0.0), center + Vector2(43.0, 0.0), Color(color, 0.4), 4.0, true)
	draw_set_transform(center, 0.0, Vector2.ONE)
	_polygon(PackedVector2Array([Vector2(-22.0, 0.0), Vector2(-8.0, -9.0), Vector2(7.0, -9.0),
		Vector2(20.0, -3.0), Vector2(17.0, 5.0), Vector2(2.0, 9.0), Vector2(-12.0, 6.0)]),
		color if A11y.colorblind_active() else WHITE)
	draw_line(Vector2(-19.0, 0.0), Vector2(22.0, 0.0), INK, 1.6, true)
	if A11y.colorblind_active():
		# One split stripe for the upper lane, two for the lower lane.
		for x in ([0.0] if lane == 0 else [-5.0, 5.0]):
			draw_line(Vector2(x - 3.0, -6.0), Vector2(x + 3.0, 0.0), INK, 2.4, true)
			draw_line(Vector2(x + 3.0, 0.0), Vector2(x - 3.0, 6.0), INK, 2.4, true)
	else:
		for x in [-8.0, 0.0, 8.0]:
			draw_line(Vector2(x - 3.0, -6.0), Vector2(x + 4.0, 0.0), SHADE.darkened(0.2), 1.3, true)
			draw_line(Vector2(x - 3.0, 6.0), Vector2(x + 4.0, 0.0), SHADE.darkened(0.2), 1.3, true)
	if show_hitboxes:
		draw_rect(Rect2(-FEATHER_SIZE * 0.5, FEATHER_SIZE), color, false, 1.0)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _draw_goose(flying: bool, roaring: bool, necking: bool, wings_up: bool,
		double_wings: bool, accent_wings: bool) -> void:
	# The neck-attack phases have a distinct front-facing standing silhouette.
	var frontal := not flying and (phase == 2 or (phase == 3 and subphase == 2))
	if wings_up and double_wings:
		_draw_wing(true, true, accent_wings)
	_polygon(PackedVector2Array([Vector2(33.0, -51.0), Vector2(62.0, -59.0), Vector2(43.0, -25.0)]), SHADE)
	_ellipse(Vector2(0.0, -38.0), Vector2(38.0 if frontal else 45.0,
		18.0 if flying else (33.0 if frontal else 28.0)), WHITE, INK)
	# Orange webbed feet (tucked backwards during flight).
	if flying:
		_webbed_foot(Vector2(26.0, -16.0), 0.65)
		_webbed_foot(Vector2(40.0, -19.0), 0.6)
	else:
		draw_line(Vector2(-13.0, -14.0), Vector2(-13.0, -2.0), ORANGE.darkened(0.17), 5.0, true)
		draw_line(Vector2(17.0, -14.0), Vector2(19.0, -2.0), ORANGE.darkened(0.17), 5.0, true)
		_webbed_foot(Vector2(-13.0, -1.0), 1.0)
		_webbed_foot(Vector2(19.0, -1.0), 1.0)
	if wings_up:
		_draw_wing(false, double_wings, accent_wings)
	elif frontal:
		for side in [-1.0, 1.0]:
			_ellipse(Vector2(side * 27.0, -38.0), Vector2(12.0, 24.0), SHADE, INK)
	else:
		_ellipse(Vector2(7.0, -42.0), Vector2(26.0, 16.0), SHADE, INK)
		for i in 3:
			draw_arc(Vector2(-1.0 + i * 7.0, -44.0), 14.0, -0.6, 1.2, 10, INK.lightened(0.34), 1.4, true)
	var head := Vector2(-49.0, -96.0)
	var neck := PackedVector2Array([Vector2(-23.0, -44.0), Vector2(-35.0, -63.0), Vector2(-35.0, -84.0), head])
	if roaring:
		head = Vector2(-11.0, -120.0)
		neck = PackedVector2Array([Vector2(-23.0, -45.0), Vector2(-23.0, -74.0), Vector2(-11.0, -100.0), head])
	elif necking:
		if action in ["neck_track", "neck_lock"]:
			head = Vector2(-12.0 - neck_extension,
				(_neck_observe_y - goose_position.y) / GOOSE_SCALE)
			neck = PackedVector2Array([Vector2(-8.0, -47.0), Vector2(-12.0, -62.0), head])
		else:
			head = Vector2((-85.0 - neck_extension) / GOOSE_SCALE,
				(_lane_y() - goose_position.y) / GOOSE_SCALE)
			neck = PackedVector2Array([Vector2(-23.0, -47.0), Vector2(-42.0, -24.0), head])
	elif flying:
		head = DIVE_HEAD_LOCAL
		neck = PackedVector2Array([Vector2(-24.0, -38.0), Vector2(-48.0, -27.0), head])
	draw_polyline(neck, INK, 22.0, true)
	draw_polyline(neck, WHITE, 16.0, true)
	for point in neck:
		draw_circle(point, 8.0, WHITE)
	# Neck-charge tell: the head and throat flush progressively red as the two
	# seconds run down, so the wind-up reads without a second HUD element.
	var flush: float = neck_flush()
	var head_color: Color = WHITE.lerp(Color(0.93, 0.20, 0.24), flush)
	if flush > 0.0:
		draw_polyline(neck, Color(0.86, 0.16, 0.22, 0.55 * flush), 16.0, true)
	_ellipse(head, Vector2(18.0, 15.0), head_color, INK)
	if roaring:
		_polygon(PackedVector2Array([head + Vector2(-14.0, -8.0), head + Vector2(-37.0, -24.0), head + Vector2(-26.0, 1.0)]), ORANGE)
		_polygon(PackedVector2Array([head + Vector2(-14.0, 2.0), head + Vector2(-39.0, 10.0), head + Vector2(-18.0, 12.0)]), ORANGE)
		draw_polygon(PackedVector2Array([head + Vector2(-14.0, -4.0), head + Vector2(-31.0, 4.0), head + Vector2(-15.0, 6.0)]), PackedColorArray([INK]))
	else:
		_polygon(PackedVector2Array([head + Vector2(-14.0, -5.0), head + Vector2(-41.0, 1.0), head + Vector2(-15.0, 10.0)]), ORANGE)
		draw_line(head + Vector2(-37.0, 2.0), head + Vector2(-17.0, 3.0), ORANGE.darkened(0.35), 1.5, true)
	draw_circle(head + Vector2(-6.0, -5.0), 3.4, INK)
	draw_circle(head + Vector2(-7.0, -6.0), 1.0, WHITE)
	if frontal and action in ["neck_track", "neck_lock"]:
		draw_circle(head + Vector2(7.0, -5.0), 3.4, INK)
		draw_circle(head + Vector2(6.0, -6.0), 1.0, WHITE)
	draw_line(head + Vector2(-12.0, -12.0), head + Vector2(1.0, -8.0), INK, 2.4, true)
	# A little orange cheek distinguishes the goose's face even at long range.
	_ellipse(head + Vector2(3.0, 4.0), Vector2(4.0, 2.0), Color(1.0, 0.68, 0.36, 0.65))


## 0 while idle, then a progressive flush across the whole track+lock warning.
## Locking is more saturated, but it never shortens the fixed remaining reaction window.
func neck_flush() -> float:
	if action not in ["neck_track", "neck_lock"]:
		return 0.0
	var progress := charge_progress()
	if progress < 0.0:
		return 0.0
	return progress * progress


func _draw_wing(back: bool, double_wings: bool, accented: bool = false) -> void:
	var pulse: float = sin(_pose_clock * 17.0) * (9.0 if accented else 7.0)
	var offset: float = -22.0 if back else 7.0
	var spread: float = -1.0 if back else 1.0
	var reach: float = (87.0 if double_wings else 78.0) + (10.0 if accented else 0.0)
	# Mirror the COMPLETE simple contour, including its base. Mirroring only the
	# feather tips made the rear wing self-intersect and fail triangulation.
	var contour := PackedVector2Array([Vector2(-14.0, -34.0), Vector2(-18.0, -59.0),
		Vector2(16.0, -reach - 24.0 + pulse), Vector2(30.0, -reach - 22.0 + pulse),
		Vector2(32.0, -reach - 6.0 + pulse), Vector2(43.0, -reach - 14.0 + pulse),
		Vector2(43.0, -reach + 6.0 + pulse), Vector2(52.0, -reach + 3.0 + pulse),
		Vector2(45.0, -reach + 26.0 + pulse), Vector2(29.0, -39.0)])
	for i in contour.size():
		contour[i] = Vector2(offset + spread * contour[i].x, contour[i].y)
	_polygon(contour, SHADE if back else WHITE)
	for i in 3:
		draw_line(Vector2(offset + spread * 9.0, -48.0), Vector2(offset + spread * (22.0 + i * 11.0),
			-reach + 4.0 + i * 8.0 + pulse), SHADE.darkened(0.15), 1.5, true)


func _draw_lying_goose(stunned: bool) -> void:
	_ellipse(Vector2(3.0, -22.0), Vector2(54.0, 21.0), WHITE, INK)
	_ellipse(Vector2(13.0, -27.0), Vector2(29.0, 14.0), SHADE, INK)
	_polygon(PackedVector2Array([Vector2(38.0, -33.0), Vector2(66.0, -34.0), Vector2(46.0, -12.0)]), WHITE)
	var neck := PackedVector2Array([Vector2(-31.0, -27.0), Vector2(-37.0, -12.0), Vector2(-55.0, -14.0), Vector2(-63.0, -27.0)])
	draw_polyline(neck, INK, 20.0, true)
	draw_polyline(neck, WHITE, 14.0, true)
	_ellipse(Vector2(-63.0, -27.0), Vector2(17.0, 13.0), WHITE, INK)
	_polygon(PackedVector2Array([Vector2(-77.0, -31.0), Vector2(-101.0, -26.0), Vector2(-76.0, -19.0)]), ORANGE)
	_webbed_foot(Vector2(29.0, -7.0), 0.8)
	_webbed_foot(Vector2(46.0, -8.0), 0.7)
	if stunned:
		draw_line(Vector2(-72.0, -33.0), Vector2(-63.0, -25.0), INK, 2.3, true)
		draw_line(Vector2(-72.0, -25.0), Vector2(-63.0, -33.0), INK, 2.3, true)
		for i in 3:
			var angle: float = _pose_clock * 3.0 + i * TAU / 3.0
			_draw_star(Vector2(-25.0 + cos(angle) * 45.0, -61.0 + sin(angle) * 9.0), 6.0, Color(1.0, 0.76, 0.15))
	else:
		draw_arc(Vector2(-66.0, -32.0), 5.0, 0.0, PI, 8, INK, 2.0, true)


func _webbed_foot(center: Vector2, size_scale: float) -> void:
	var shape := PackedVector2Array([Vector2(-6.0, -6.0), Vector2(3.0, -6.0), Vector2(15.0, 3.0),
		Vector2(4.0, 4.0), Vector2(0.0, 1.0), Vector2(-6.0, 4.0), Vector2(-16.0, 3.0)])
	for i in shape.size():
		shape[i] = center + shape[i] * size_scale
	_polygon(shape, ORANGE)


func _draw_impact(center: Vector2) -> void:
	var scale_factor: float = 1.0 + sin(_cinematic_time * 20.0) * 0.1
	for i in 8:
		var angle: float = i * TAU / 8.0
		var inner: Vector2 = center + Vector2(cos(angle), sin(angle)) * 48.0 * scale_factor + Vector2(0.0, -38.0)
		var outer: Vector2 = center + Vector2(cos(angle), sin(angle)) * 75.0 * scale_factor + Vector2(0.0, -38.0)
		draw_line(inner, outer, Color(1.0, 0.68, 0.12, 0.85), 5.0, true)


func _draw_star(center: Vector2, radius: float, color: Color) -> void:
	var points := PackedVector2Array()
	for i in 10:
		var angle: float = -PI * 0.5 + i * TAU / 10.0
		var r: float = radius if i % 2 == 0 else radius * 0.43
		points.append(center + Vector2(cos(angle), sin(angle)) * r)
	_polygon(points, color, 1.0)


func _ellipse(center: Vector2, radii: Vector2, color: Color, outline: Color = Color.TRANSPARENT) -> void:
	var points := PackedVector2Array()
	for i in 36:
		var angle: float = i * TAU / 36.0
		points.append(center + Vector2(cos(angle) * radii.x, sin(angle) * radii.y))
	draw_colored_polygon(points, color)
	if outline.a > 0.0:
		points.append(points[0])
		draw_polyline(points, outline, 2.7, true)


func _polygon(points: PackedVector2Array, color: Color, width: float = 2.5) -> void:
	draw_colored_polygon(points, color)
	var edge: PackedVector2Array = points.duplicate()
	edge.append(edge[0])
	draw_polyline(edge, INK, width, true)
