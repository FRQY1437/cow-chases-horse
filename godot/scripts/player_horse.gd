class_name PlayerHorse
extends Node2D
## The horse the player controls.
##
## Gameplay is a faithful port of the original pygame build's `Horse` class.
## The original integrates vertical motion by hand, so it is done by hand here
## too -- the numbers below are transcribed from the original's real bytecode
## (see REPORT_ORIGINAL_RULES.md), not re-tuned:
##
##   * gravity              GRAVITY = 800
##   * jump impulse         velocity_y = -JUMP_STRENGTH = -500
##   * airborne step        gravity is integrated with delta * 1.8
##                          (`jump_speed_multiplier`), i.e. a *faster* fall while
##                          airborne -- NOT a one-shot velocity boost
##   * stand / crouch box   height 60 -> 35 (difference 25)
##   * crouch is capped     1.5s maximum; release/repress to duck again
##   * crouch cancels jump   `Cow.crouch()` zeroes velocity_y and drops `jumping`
##
## The original had none of the affordances a modern runner usually adds, and
## the remake had layered several on. They are deliberately absent here because
## they change the feel the original asked for:
##
##   * no coyote time            -- you jump only while grounded
##   * no jump buffering         -- a press while airborne is simply lost
##   * no variable jump height   -- releasing early does not cut the rise
##   * no apex hang / fast fall  -- one gravity, scaled only by the 1.8 factor
## Current requested exception: duck automatically ends after 1.5 seconds.
##
## Squash & stretch and the contact shadow are presentation only and never touch
## the logical hitbox, so they are kept.

signal died()

# ---------------------------------------------------------------- tuning
# All values below mirror the original's constants 1:1. Changing them changes
# gameplay away from the original, so they are intentionally not "improved".
const GRAVITY := 800.0
const JUMP_STRENGTH := 500.0
## The original multiplies the *delta used for the airborne integration* by this.
## It makes the arc snappier without altering the initial impulse.
const AIR_STEP_MULTIPLIER := 1.8
## `Horse.__init__` sets `crouch_height = 35` against a 60-tall standing body.
const STAND_HEIGHT := 60.0
const CROUCH_HEIGHT := 35.0
const CROUCH_MAX_SECONDS := RoadModules.CROUCH_MAX_SECONDS
## `Horse.__init__` body box is 40 x 60.
const BODY_WIDTH := 40.0
## Artwork-only scale; the logical 40 x 60 standing and 40 x 35 crouch boxes stay fixed.
const VISUAL_SCALE := 0.72
## The ground ellipse tracks the horse's visible length instead of the smaller hitbox.
const SHADOW_WIDTH_FACTOR := 0.84

@export_group("Body")
## Ground line, set by the game controller.
@export var ground_y := 470.0


@export_group("Debug")
## Debug draw of the collision box. Off by default.
@export var debug_show_hitbox := false

# ---------------------------------------------------------------- nodes
@onready var rig: Node2D = $Rig
@onready var sprite: Sprite2D = $Rig/Sprite
## Soft ellipse on the road under the horse. Without it a sprite with no feet
## contact reads as floating, even when its geometry is exactly on the lane line.
var _shadow: Sprite2D
var _shadow_art_width := 0.0

# ---------------------------------------------------------------- state
enum State { RUN, AIR, DUCK, DEAD }
var state: State = State.RUN

## Vertical velocity only; horizontal motion belongs to the world.
var velocity_y := 0.0

## Mirrors the original's `jumping` flag: true from take-off until the feet
## touch the ground again.
var _jumping := false
var _feet_y := 0.0                ## y of the character's feet
var _crouching := false
var crouch_time_left := 0.0
## Set when a jump overrides a held crouch key. While set, the held key no longer
## re-crouches (which would cancel the jump); releasing the key clears it. See
## `_handle_crouch()` for why this exists.
var _crouch_suppressed := false
var _alive := true
var _on_ground := true
## The game state owns whether gameplay input may affect the horse. This keeps
## title/countdown screens from leaking their confirm key into a live jump.
var _controls_enabled := false
## Explicit cinematic presentation hold. Road motion and input ownership cannot
## imply this: the Boss arena stops the road while jump/crouch remain playable.
var _visual_stopped := false
## True while the horse owns the Boss encounter portrait; set through
## `set_arena_pause()`/`release_arena_pause()` so the arena cannot clear itself.
var _arena_pause_latched := false
## Whether the arena's wait is currently APPLIED (the owner may latch it while the
## horse is still travelling in, so the latch alone must not freeze the legs).
var _arena_pause_applied := false
## Owner-set cinematic stop (intro, close-up); a bridge, never a game rule.
var _cinematic_stop := false

## Seconds of take-off protection still remaining; 0 means none.
## Mirrors the original's `run_frame`; drives the leg animation and was also the
## original's airborne animation clock.
var _run_frame := 0

# squash & stretch (presentation only)
var _scale_current := Vector2.ONE
var _scale_target := Vector2.ONE

## Animation phase is in frames, with the playback rate eased toward world speed so
## tier boosts never cause a one-frame jump in leg cadence.
var _run_anim_phase := 0.0
var _run_animation_fps := 12.6666667
const RUN_ANIMATION_RESPONSE := 4.0
var _run_frame_bottom_y := 0.0
var _frames: Dictionary = {}


func _ready() -> void:
	Palette.bind_art(sprite, Palette.Art.HORSE)
	_feet_y = ground_y
	_load_frames()
	_cache_shadow_art_width()
	_build_shadow()
	_sync_position()
	_apply_visual(0.0)


func _cache_shadow_art_width() -> void:
	# Use the widest opaque horse frame so the ellipse stays stable as the run
	# animation changes silhouettes, while still matching the rendered character.
	for frame_set in _frames.values():
		for frame in frame_set:
			var texture := frame as Texture2D
			if texture != null:
				_shadow_art_width = maxf(_shadow_art_width,
					float(Anchoring.used_rect(texture).size.x) * VISUAL_SCALE)


## A contact shadow on the road. Even with the anchor exact, a sprite with no
## ground contact reads as hovering -- the shadow is what sells "planted".
## It reuses the soft radial dust texture, tinted dark; no new asset needed.
func _build_shadow() -> void:
	var tex: Texture2D = load("res://assets/sprites/fx_dust.png")
	if tex == null:
		return
	_shadow = Sprite2D.new()
	_shadow.texture = tex
	_shadow.modulate = Color(0.05, 0.07, 0.11, 0.42)
	_shadow.z_index = -1
	_shadow.centered = true
	add_child(_shadow)


func _load_frames() -> void:
	_frames = {
		"idle": _seq("res://assets/sprites/char/horse_idle_%d.png", 2),
		"run": _seq("res://assets/sprites/char/horse_run_%d.png", 8),
		"jump": [load("res://assets/sprites/char/horse_jump.png")],
		"fall": [load("res://assets/sprites/char/horse_fall.png")],
		"duck": [load("res://assets/sprites/char/horse_duck.png")],
		"hit": [load("res://assets/sprites/char/horse_hit.png")],
	}
	# Use one shared run-cycle anchor rather than bottom-centering each frame's
	# changing opaque pixels independently; per-frame anchor changes make the legs
	# and torso hop a few pixels and read as a twitch.
	_run_frame_bottom_y = 0.0
	for run_texture in _frames["run"]:
		var run_used := Anchoring.used_rect(run_texture as Texture2D)
		_run_frame_bottom_y = maxf(_run_frame_bottom_y, float(run_used.end.y))
	sprite.texture = _frames["run"][0]


func _seq(pattern: String, count: int) -> Array:
	var out := []
	for i in count:
		out.append(load(pattern % i))
	return out


# ---------------------------------------------------------------- input
## Input is polled rather than read from events so that real keyboards and the
## headless auto-play driver (which uses `Input.action_press`) both work, and so
## every input decision happens on the fixed physics step.
func _physics_process(delta: float) -> void:
	if not _alive:
		# death tumble: keep falling and drifting, no input
		velocity_y += GRAVITY * delta
		_feet_y += velocity_y * delta
		position.x += -70.0 * delta
		position.y = _feet_y
		rig.position = Vector2.ZERO
		_apply_visual(delta)
		return

	# The stance timer uses gameplay delta only; paused physics does not consume it.
	_handle_crouch(delta)

	# Airborne integration, exactly as the original `Horse._update_logic`:
	#     jump_delta = delta * jump_speed_multiplier (1.8) while jumping
	#     velocity_y += GRAVITY * jump_delta
	#     y          += velocity_y * jump_delta
	if _jumping:
		var jump_delta := delta * AIR_STEP_MULTIPLIER
		velocity_y += GRAVITY * jump_delta
		_feet_y += velocity_y * jump_delta

	# `run_frame` advances at 60 steps/s in the original regardless of state.
	_run_frame = (_run_frame + int(delta * 60.0)) % 60

	# Land on the ground line.
	var ground := ground_y
	if _feet_y >= ground:
		_feet_y = ground
		velocity_y = 0.0
		_jumping = false
		_on_ground = true
	else:
		_on_ground = false

	# The world scrolls past a player who stays put horizontally; only the death
	# tumble is allowed to drift.
	_sync_position()
	_update_state()
	_apply_visual(delta)


## The original `Horse.crouch()` / `Horse.stand_up()`:
##   * crouch while the key is held
##   * a crouch cancels an in-progress jump (`jumping = False; velocity_y = 0`)
##   * **and drops the horse onto the ground line**, because the original then
##     assigns `y = SCREEN_HEIGHT - GROUND_HEIGHT - height`
##   * releasing the key stands straight back up
## Current requested change: at 1.5s automatically stand, suppressing the still-
## held key until released. Repeated OS key echoes never refill the timer.
##
## WHY THE GROUND SNAP MATTERS: without it, crouching in mid-air froze the horse
## where it was and re-armed `_jumping`, so "jump -> mid-air crouch -> jump"
## climbed without limit (measured: 752 px after 8 cycles, vs a 148.8 px apex).
## That made the game unlosable and destroyed any meaningful notion of a solvable
## hazard pattern. Snapping to the ground restores the original behaviour.
##
## INPUT PRIORITY FIX (this is a deliberate change from the original, not a port):
## a jump taken while the crouch key is HELD used to be swallowed. `jump()` cleared
## `_crouching`, but the very next physics frame `_handle_crouch()` ran first, saw
## the key still down, and re-crouched -- which cancels the jump it had just
## started. Measured on the pre-fix build: holding S and pressing space produced a
## 0 px rise, still ducking 30/30 frames.
##
## A player who presses jump has asked to jump. So a jump **suppresses the held
## crouch** until they release the key and press it again -- the crouch is a held
## stance, and re-entering it must be a fresh press. This cannot be used to cheat:
## jumping out of a crouch was always legal, and the crouch is fully restored the
## moment the key is released and pressed again.
func _handle_crouch(delta: float = 1.0 / 60.0) -> void:
	if not _controls_enabled or not _alive:
		_end_crouch()
		_crouch_suppressed = false
		return

	var held := PadInput.crouch_pressed()

	# The suppression latch clears itself on release, so the next press crouches
	# again normally. Holding the key through a jump does NOT re-crouch.
	if not held:
		_crouch_suppressed = false

	if held and not _crouch_suppressed:
		if not _crouching:
			# entering the crouch cancels a jump, exactly like the original.
			# Only a FRESH press may do this -- see the latch note above.
			_jumping = false
			velocity_y = 0.0
			_crouching = true
			crouch_time_left = CROUCH_MAX_SECONDS
			# ...and puts the horse on the ground, like `crouch()` assigning
			# `y = SCREEN_HEIGHT - GROUND_HEIGHT - crouch_height`.
			_feet_y = ground_y
			_on_ground = true
			Events.player_ducked.emit()
			_squash(Vector2(1.14, 0.84))
		crouch_time_left = maxf(0.0, crouch_time_left - maxf(0.0, delta))
		if crouch_time_left <= 0.000001:
			_end_crouch()
			_crouch_suppressed = true
	else:
		_end_crouch()


func _end_crouch() -> void:
	crouch_time_left = 0.0
	if _crouching:
		_crouching = false
		Events.player_crouch_ended.emit()
		_squash(Vector2(0.90, 1.10))


## Public jump entry point, called by the game controller on the jump action.
## Mirrors the original `Horse.jump()`: it is ignored while already airborne, and
## there is no coyote time or input buffer.
##
## DIFFERENCE FROM THE ORIGINAL: a jump taken from a crouch now also suppresses the
## still-held crouch key, so the jump is not cancelled by the next physics frame.
## Pressing jump is an explicit request to leave the ground and it wins over a key
## that was already down. Releasing crouch and pressing it again crouches normally.
func jump() -> void:
	# `jump()` is the single funnel for BOTH keyboard and gamepad, so the grace
	# rules are identical on every device. An ignored request (dead, controls off,
	# already airborne) returns here WITHOUT refreshing anything.
	if not _alive or not _controls_enabled:
		return
	if _jumping:
		return
	velocity_y = -JUMP_STRENGTH
	_jumping = true
	_crouching = false
	crouch_time_left = 0.0
	# A held crouch must not immediately re-crouch and cancel this jump.
	_crouch_suppressed = PadInput.crouch_pressed()
	_on_ground = false
	_squash(Vector2(0.80, 1.24))
	Events.player_jumped.emit()
	Audio.play_sfx(&"jump")


func _sync_position() -> void:
	# `position` IS the character's feet. The rig stays at the origin and each
	# sprite is anchored by its bottom edge in `_apply_visual`, so a frame of any
	# size stands correctly on the road instead of sinking into it.
	position.y = _feet_y
	rig.position = Vector2.ZERO
	_update_shadow()


func _update_shadow() -> void:
	if _shadow == null:
		return
	# The shadow always sits on the lane line, never on the horse: height above
	# the road only shrinks and fades it.
	var air := maxf(0.0, ground_y - _feet_y)
	var t := clampf(air / 120.0, 0.0, 1.0)
	_shadow.position = Vector2(0.0, ground_y - _feet_y + 2.0)
	var visible_width := _shadow_art_width
	if visible_width <= 0.0 and sprite.texture != null:
		visible_width = float(Anchoring.used_rect(sprite.texture).size.x) * VISUAL_SCALE
	var body_squash := absf(_scale_current.x)
	var base_w := maxf(BODY_WIDTH, visible_width * SHADOW_WIDTH_FACTOR) * body_squash
	var s := lerpf(1.0, 0.55, t)
	_shadow.scale = Vector2(base_w / float(_shadow.texture.get_width()) * s,
		14.0 / float(_shadow.texture.get_height()) * s)
	_shadow.modulate.a = lerpf(0.42, 0.10, t)


func _update_state() -> void:
	if not _alive:
		state = State.DEAD
	elif _crouching:
		state = State.DUCK
	elif _on_ground:
		state = State.RUN
	else:
		state = State.AIR


# ---------------------------------------------------------------- visuals
func _squash(target: Vector2) -> void:
	_scale_target = target


func _apply_visual(delta: float) -> void:
	_scale_current = _scale_current.lerp(_scale_target, 1.0 - exp(-20.0 * delta))
	_scale_target = _scale_target.lerp(Vector2.ONE, 1.0 - exp(-10.0 * delta))
	rig.scale = _scale_current

	var pose := _state_name()
	var frames: Array = _frames.get(pose, _frames["run"])
	var idx := 0
	# Idle is a planted stance, not a two-frame animation (even a blink can read
	# as restless legs). Hold idle_0 and preserve the run cadence for the resume.
	if pose == "run" and frames.size() > 1:
		# Follow world speed, but ease the cadence so a tier boost cannot make the
		# legs skip abruptly from one frame rate to another.
		var target_fps := lerpf(9.0, 20.0, clampf(_world_speed / 900.0, 0.0, 1.0))
		var response := 1.0 - exp(-RUN_ANIMATION_RESPONSE * delta)
		_run_animation_fps = lerpf(_run_animation_fps, target_fps, response)
		_run_anim_phase += delta * _run_animation_fps
		idx = int(floor(_run_anim_phase)) % frames.size()
	var tex: Texture2D = frames[idx]
	if sprite.texture != tex:
		sprite.texture = tex
	# Anchor by the bottom edge: `centered = false` plus an offset of half the
	# drawn height puts the sprite's feet exactly on the node origin (the road).
	_anchor_sprite()


func _anchor_sprite() -> void:
	# Artwork is smaller than the logical hitbox by design; setting this on the
	# sprite never changes the 40 x 60 / 40 x 35 gameplay boxes.
	sprite.scale = Vector2.ONE * VISUAL_SCALE
	if _state_name() == "run" and _run_frame_bottom_y > 0.0:
		# Fix the run-cycle origin across all eight textures. Anchoring each frame to
		# its own opaque bounds shifts the horse as feet lift/reach, causing visible
		# frame-to-frame judder. Keep the canvas centre fixed and use the lowest run
		# hoof as the shared baseline; lifted hooves then move naturally above it.
		sprite.centered = false
		sprite.offset = Vector2(-float(sprite.texture.get_width()) * 0.5,
			-_run_frame_bottom_y)
	else:
		Anchoring.bottom_center(sprite)


func _state_name() -> String:
	match state:
		State.AIR:
			return "jump" if velocity_y < 0.0 else "fall"
		State.DUCK:
			return "duck"
		State.DEAD:
			return "hit"
		_:
			if _visual_stopped and _on_ground and _alive and not _crouching:
				return "idle"
			return "run"


# ---------------------------------------------------------------- external API
## World speed, used only to pace the run animation.
var _world_speed := 300.0
func set_world_speed(s: float) -> void:
	_world_speed = s


## Only presentation stops: collision, gravity, jumps and the crouch timer keep
## their normal rules. The caller owns genuine cinematic stop/start boundaries.
func set_visual_stopped(stopped: bool) -> void:
	if _cinematic_stop == stopped:
		return
	_cinematic_stop = stopped
	_apply_visual_stop()


func _apply_visual_stop() -> void:
	_visual_stopped = _cinematic_stop or _arena_pause_applied
	if not is_node_ready():
		return
	# A jump may have happened since the last physics tick. Never replace an
	# airborne/duck/death pose with idle just because the flag changes now.
	_update_state()
	_apply_visual(0.0)


func is_visual_stopped() -> bool:
	return _visual_stopped


## Boss-arena portrait: the horse waits out the whole encounter on the spot and
## only its legs stop. `standing_room` is the owner's physical check that an
## idle pose still fits beside the goose, so a jump is never silently removed.
## Latched: while it holds, later stop requests cannot clear it, and a deliberate
## release (a real rush) re-engages by itself on the next arena step.
func set_arena_pause(paused: bool, standing_room: bool = true) -> void:
	_arena_pause_latched = paused
	_arena_pause_applied = paused and standing_room
	# Deliberately not `set_visual_stopped()`: that early-returns when its own flag
	# is unchanged, so the effective pose would stay stale the moment the arena
	# clears its latch. Recompute the effective value directly instead.
	_apply_visual_stop()


## Leave the arena latch behind (title, next run, revive...). Until the owner
## calls set_arena_pause(true) again the horse animates normally.
func release_arena_pause(clear_cinematic: bool = false) -> void:
	_arena_pause_latched = false
	_arena_pause_applied = false
	if clear_cinematic:
		_cinematic_stop = false
	_apply_visual_stop()


func is_arena_pause_latched() -> bool:
	return _arena_pause_latched


## Current collision box, in world coordinates.
##
## This is the original `Horse.get_rect()`: a 40 x 60 body box, shrunk to
## `(x+10, y+10, w-20, h-10)` while crouching. The remake's asymmetric
## `hitbox_rear_inset` trimming has been removed because it widens the dodge
## window relative to the original.
func hitbox() -> Rect2:
	var h := current_height()
	var left := position.x - BODY_WIDTH * 0.5
	if _crouching:
		# Rect2(x + 10, y + 10, width - 20, height - 10) relative to the box.
		return Rect2(left + 10.0, _feet_y - h + 10.0, BODY_WIDTH - 20.0, h - 10.0)
	return Rect2(left, _feet_y - h, BODY_WIDTH, h)


func current_height() -> float:
	return CROUCH_HEIGHT if _crouching else STAND_HEIGHT


## Ground hazards are ignored during a real jump.
func has_jump_grace() -> bool:
	return _jumping and not _on_ground


func is_ducking() -> bool:
	return _crouching


func is_on_ground() -> bool:
	return _on_ground


func is_ascending() -> bool:
	return _jumping and velocity_y < 0.0


func is_alive() -> bool:
	return _alive


func set_controls_enabled(enabled: bool, require_fresh_crouch := false) -> void:
	if enabled and require_fresh_crouch:
		_crouch_suppressed = PadInput.crouch_pressed()
	_controls_enabled = enabled


func die(reason: StringName) -> void:
	if not _alive:
		return
	_alive = false
	_controls_enabled = false
	state = State.DEAD
	_crouching = false
	crouch_time_left = 0.0
	_crouch_suppressed = false
	_jumping = false
	velocity_y = -280.0
	_squash(Vector2(1.25, 0.78))
	Events.player_died.emit(reason)


func revive() -> void:
	_alive = true
	_visual_stopped = false
	_arena_pause_latched = false
	_arena_pause_applied = false
	_cinematic_stop = false
	state = State.RUN
	velocity_y = 0.0
	_feet_y = ground_y
	_on_ground = true
	_crouching = false
	crouch_time_left = 0.0
	_crouch_suppressed = false
	_jumping = false
	_run_frame = 0
	_run_anim_phase = 0.0
	_run_animation_fps = 12.6666667
	_scale_current = Vector2.ONE
	_scale_target = Vector2.ONE
	_sync_position()
	_apply_visual(0.0)


# ---------------------------------------------------------------- debug
## Green box is the live collision box. Off by default.
func _draw() -> void:
	if not debug_show_hitbox:
		return
	var box := hitbox()
	var local := box.position - position
	draw_rect(Rect2(local, box.size), Color(0.25, 1.0, 0.35, 0.85), false, 2.0)


func _process(_delta: float) -> void:
	if debug_show_hitbox:
		queue_redraw()
