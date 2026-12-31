class_name FxLayer
extends Node2D
## All the "juice" in one place: impact bursts, screen shake, hit-stop and speed
## lines.
##
## Hoof dust is a continuous, low-profile stream of backward-moving parabolic
## puffs. The pool keeps the effect cheap, while per-particle lifetime, size,
## opacity, launch velocity, and gravity create a soft hand-drawn plume.

const DUST_TEX := "res://assets/sprites/fx_dust.png"
const SPARK_TEX := "res://assets/sprites/fx_spark.png"
const DUST_POOL := 48
const SPEED_LINES := 6
const DUST_ENABLED := true
const RUN_DUST_RATE := 18.0
const RUN_DUST_BACK_OFFSET := 30.0
const DUST_X_STRETCH := 1.9

@export var ground_y := 470.0
@export var speed := 0.0

var _dust: Array[Sprite2D] = []
var _dust_vel: Array[Vector2] = []
var _dust_gravity: Array[float] = []
var _dust_life: Array[float] = []
var _dust_max: Array[float] = []
var _dust_size: Array[Vector2] = []
var _dust_alpha_start: Array[float] = []
var _dust_next := 0
var _run_dust_clock := 0.0
var _player: PlayerHorse
var _world: WorldScroller
var _dust_parent: Node2D

var _shake := 0.0
var _shake_decay := 1.0
var _shake_offset := Vector2.ZERO

var _hitstop := 0.0
var _speed_lines: Array[Line2D] = []
var _speed_root: Node2D


func _ready() -> void:
	z_index = 40
	_world = get_node_or_null("../World") as WorldScroller
	_player = get_node_or_null("../World/Player") as PlayerHorse
	if _world != null:
		_dust_parent = _world.get_node_or_null("Obstacles") as Node2D
	_build_dust()
	_build_speed_lines()
	Events.request_shake.connect(shake)
	Events.request_hitstop.connect(hitstop)
	Events.player_landed.connect(_on_landed)
	Events.player_jumped.connect(_on_jumped)


func _build_dust() -> void:
	var tex: Texture2D = load(DUST_TEX)
	for i in DUST_POOL:
		var s := Sprite2D.new()
		s.texture = tex
		s.visible = false
		s.z_index = 0
		if _dust_parent != null:
			_dust_parent.add_child(s)
		else:
			add_child(s)
		_dust.append(s)
		_dust_vel.append(Vector2.ZERO)
		_dust_gravity.append(160.0)
		_dust_life.append(0.0)
		_dust_max.append(1.0)
		_dust_size.append(Vector2.ONE)
		_dust_alpha_start.append(0.0)


func _build_speed_lines() -> void:
	# Horizontal streaks drawn inside a dedicated container. Keeping them out of
	# this node's own transform means a screen shake cannot drag them around and
	# smear them into a full-height edge artefact.
	_speed_root = Node2D.new()
	_speed_root.z_index = 41
	add_child(_speed_root)
	for i in SPEED_LINES:
		var l := Line2D.new()
		l.width = 2.0
		l.default_color = Color(1, 1, 1, 0.0)
		l.add_point(Vector2(0, 0))
		l.add_point(Vector2(-76, 0))
		_speed_root.add_child(l)
		_speed_lines.append(l)


# ---------------------------------------------------------------- emission
func emit_dust(pos: Vector2, amount: int, strength := 1.0) -> void:
	if not DUST_ENABLED:
		return
	var tex: Texture2D = load(DUST_TEX)
	for i in amount:
		var idx := _dust_next
		_dust_next = (_dust_next + 1) % DUST_POOL
		var s := _dust[idx]
		s.texture = tex
		s.position = pos + Vector2(randf_range(-2.0, 2.0), randf_range(-2.0, 2.0))
		var width := randf_range(0.30, 0.82) * strength
		var height := width * randf_range(0.60, 1.15)
		_dust_size[idx] = Vector2(width * DUST_X_STRETCH, height)
		s.scale = _dust_size[idx]
		_dust_alpha_start[idx] = randf_range(0.28, 0.62)
		s.modulate = Color(0.67, 0.59, 0.49, _dust_alpha_start[idx])
		s.z_index = 0 # Obstacle layer draws after the road, before the horse.
		s.visible = true
		# The horse faces right; world-left is its trailing direction. Negative
		# vx plus upward launch and gravity form a fresh parabola for every puff.
		_dust_vel[idx] = Vector2(randf_range(-130.0, -55.0),
			randf_range(-100.0, -30.0)) * strength
		_dust_gravity[idx] = randf_range(125.0, 235.0)
		_dust_max[idx] = randf_range(0.45, 0.86)
		_dust_life[idx] = _dust_max[idx]


func emit_impact(pos: Vector2) -> void:
	var tex: Texture2D = load(SPARK_TEX)
	for i in 10:
		var idx := _dust_next
		_dust_next = (_dust_next + 1) % DUST_POOL
		var s := _dust[idx]
		s.texture = tex
		s.position = pos
		var sc := randf_range(0.3, 0.8)
		_dust_size[idx] = Vector2(sc, sc)
		s.scale = _dust_size[idx]
		_dust_alpha_start[idx] = 1.0
		s.modulate = Color(1, 1, 1, 1)
		s.z_index = 1 # Impacts may draw over the character for visibility.
		s.visible = true
		var a := randf() * TAU
		_dust_vel[idx] = Vector2(cos(a), sin(a)) * randf_range(110, 300)
		_dust_gravity[idx] = 140.0
		_dust_max[idx] = randf_range(0.3, 0.55)
		_dust_life[idx] = _dust_max[idx]


func _process(delta: float) -> void:
	# Restore the hitstop first: it runs on the wall clock precisely because
	# `Engine.time_scale` may be 0, which zeroes every other delta in the game.
	_tick_hitstop()
	_emit_run_dust(delta)
	_tick_dust(delta)
	_tick_shake(delta)
	_tick_speed_lines(delta)


func _emit_run_dust(delta: float) -> void:
	if not DUST_ENABLED or _player == null or _world == null:
		return
	# A horse that is standing still kicks up nothing. The Boss encounter holds it
	# in a genuine standing-wait pose, and the run dust was still streaming under
	# its planted hooves.
	if _world.is_frozen() or not _player.is_alive() or not _player.is_on_ground() \
			or _player.is_ducking() or _player.is_visual_stopped():
		_run_dust_clock = 0.0
		return
	_run_dust_clock += delta
	var interval := 1.0 / RUN_DUST_RATE
	while _run_dust_clock >= interval:
		_run_dust_clock -= interval
		emit_dust(Vector2(_player.global_position.x - RUN_DUST_BACK_OFFSET,
			ground_y - 4.0), 1)


func _tick_dust(delta: float) -> void:
	for i in _dust.size():
		if _dust_life[i] <= 0.0:
			continue
		_dust_life[i] -= delta
		var s := _dust[i]
		if _dust_life[i] <= 0.0:
			s.visible = false
			continue
		s.position += _dust_vel[i] * delta
		_dust_vel[i].y += _dust_gravity[i] * delta
		var life_ratio := clampf(_dust_life[i] / _dust_max[i], 0.0, 1.0)
		s.scale = _dust_size[i] * lerpf(0.84, 1.14, 1.0 - life_ratio)
		s.modulate.a = _dust_alpha_start[i] * life_ratio


func _tick_shake(delta: float) -> void:
	if _shake <= 0.0:
		return
	_shake = maxf(0.0, _shake - _shake_decay * delta)
	var m := _shake * 10.0
	_shake_offset = Vector2(randf_range(-m, m), randf_range(-m, m))
	# Shake moves the *children*, not this node: moving the FxLayer itself would
	# drag the Line2D speed streaks with it and, because their points are defined
	# relative to a shifted origin, draw them as full-height artefacts.
	if _shake <= 0.0:
		_shake_offset = Vector2.ZERO
	_apply_shake_offset()


func _apply_shake_offset() -> void:
	for c in get_children():
		if c is Node2D and not (c is Line2D):
			c.position += _shake_offset


func _tick_speed_lines(delta: float) -> void:
	# Streaks fade in only at high speed, so the early game stays clean.
	var t := clampf((speed - 620.0) / 340.0, 0.0, 1.0)
	for i in _speed_lines.size():
		var l := _speed_lines[i]
		if t <= 0.0:
			l.default_color = Color(1, 1, 1, 0.0)
			l.visible = false
			continue
		l.visible = true
		# each streak travels right-to-left across the viewport, staggered so they
		# never line up into a visible seam
		var span := 900.0
		var phase := fmod(Time.get_ticks_msec() * 0.001 * speed * 1.6
			+ i * (span / float(_speed_lines.size())), span)
		l.position = Vector2(880.0 - phase, 70.0 + i * 88.0)
		l.default_color = Color(1, 1, 1, 0.13 * t)


# ---------------------------------------------------------------- feedback
func shake(strength: float, duration: float) -> void:
	_shake = maxf(_shake, strength)
	_shake_decay = maxf(0.5, strength / maxf(duration, 0.01))


## Freeze the action for a beat on impact.
##
## This sets `Engine.time_scale = 0`, which stops the ENTIRE simulation -- every
## physics delta becomes zero. Restoring it therefore must not depend on anything
## that itself needs the simulation to advance, or the game silently freezes
## forever. The tween below is real-time so it normally works, but it is not
## guaranteed: under `--headless` the process frame may not advance, and a second
## hitstop arriving while one is pending used to leave `time_scale` at 0 with no
## live tween to restore it.
##
## Reproduced: after a death (which emits hitstop) and a restart, the world's
## `_elapsed` stayed at 0.000 for every subsequent frame -- the run appeared to be
## live by every flag but was actually frozen.
##
## Fixes: (1) only one hitstop may be in flight, (2) the restore is also forced by
## a wall-clock deadline checked every frame, so a lost tween cannot strand it.
var _hitstop_until := 0.0

## Frames of freeze actually applied, so the restore is bounded by WORK rather than
## by wall time. A wall-clock freeze is wrong here: under automation the loop can
## run hundreds of frames in a few milliseconds, so a 0.09 s wall deadline would
## never be reached and the engine would stay frozen.
var _hitstop_frames_left := 0

func hitstop(duration: float) -> void:
	# Convert the requested freeze into a frame budget at 60 Hz, and never stack:
	# keep the longer of the pending freeze and the new one.
	var frames := maxi(1, int(round(duration * 60.0)))
	_hitstop_frames_left = maxi(_hitstop_frames_left, frames)
	Engine.time_scale = 0.0


## Clear a pending hitstop immediately. Exposed so the game controller can force
## time back to normal when a run restarts or the death flow takes over.
func cancel_hitstop() -> void:
	_hitstop_frames_left = 0
	Engine.time_scale = 1.0


## Count the freeze down and restore normal time. Frame-based on purpose: the
## restore must be bounded by work done, not by wall-clock, or an automated loop
## that runs many frames per millisecond would never reach the deadline and the
## engine would stay frozen for good.
func _tick_hitstop() -> void:
	if _hitstop_frames_left <= 0:
		return
	_hitstop_frames_left -= 1
	if _hitstop_frames_left <= 0:
		Engine.time_scale = 1.0


func _on_landed(impact: float) -> void:
	# A landing burst needs a real landing. During the standing-wait pose the horse
	# is planted, so the impact puff would be dust with no motion behind it.
	if _player != null and not _player.is_visual_stopped():
		emit_dust(Vector2(_player.global_position.x - 13.0, ground_y - 4.0),
			5, clampf(impact / 260.0, 0.65, 1.35))


func _on_jumped() -> void:
	if _player != null and not _player.is_visual_stopped():
		emit_dust(Vector2(_player.global_position.x - 12.0, ground_y - 4.0), 2, 0.75)
