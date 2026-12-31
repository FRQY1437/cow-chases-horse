class_name Obstacle
extends Area2D
## Pooled hazards: a ground cactus, a harmless floating-spine cactus, or a flying cow.
##
## Instances are never freed -- the world returns them to the pool. That is the
## single biggest win over the original pygame build, where every cactus was a
## brand-new Python object and every hit test rebuilt rects from scratch.

enum Kind { CACTUS, FLYING_COW, FAKE_CACTUS }
## How tall the flying cow's ARTWORK is drawn, in pixels. The brief asks for a
## slightly larger, more readable silhouette, so this is raised 50 -> 60 (+20%).
##
## THE COLLIDER IS DERIVED FROM THIS, so the hazard grows with the art instead of
## the art growing inside a fixed box: `_box` is `drawn_w * 0.80 x drawn_h * 0.70`,
## and `RoadModules.COW_W` / `COW_TOP` are the measured envelope of exactly that
## expression. Enlarging this WITHOUT re-measuring those two constants would make
## the planner reason about a hazard smaller than the real one.
##
## The ART body is what grows; the decorative accents (`cow_cartoon_details.gd`,
## drawn as children of the sprite) scale with the sprite but are never part of
## `_box`, so a horn or tail tuft cannot deal damage.
const FLYING_COW_VIS_HEIGHT := RoadModules.COW_VIS_H
const FLYING_COW_DIVE_START_X := 820.0
const FLYING_COW_DIVE_PEAK_X := RoadModules.PLAYER_X
const FLYING_COW_DIVE_EXIT_X := RoadModules.COW_EXCLUSION_EXIT_X
# Flying feet stay on the shared horse-head line throughout the flap cycle.
const FLYING_COW_DIVE_OFFSET := 0.0
const FLYING_COW_DIVE_PITCH := 0.0
const FLYING_COW_FOOT_ANCHOR := Vector2(96.0, 112.0)

## Emitted when this obstacle scrolls off-screen; the world recycles it.
## (Untyped: a class cannot reference itself in its own declaration.)
signal recycled(o)

var kind: Kind = Kind.CACTUS
var world_speed := 0.0
## Stable id linking this instance to the director's threat record, so the warning
## can follow the hazard across the plan -> spawn -> passed handover. 0 = untracked
## (a hazard created directly by a test, not by the director).
var threat_id := 0

## PINNED COLLIDER SIZE.
##
## The cactus branch below used to call `Anchoring.scale_to_height(sprite,
## randf_range(52.0, 66.0))` and pick a random sprite, so every cactus re-rolled
## its real collider at spawn. Measured over 400 spawns that produced width
## 19.16..32.75 px and collider top 45.77..58.04 px above the lane, while the
## hazard planner validated against a fixed 32 px wide / 46..57 px tall box. The
## planner was therefore reasoning about a hazard that does not exist.
##
## A road module now states the visual height it wants (`cactus_vis`), so the
## collider is fixed and known BEFORE the cactus is built:
##     hit_w   = drawn_w * 0.72      (drawn_w = drawn_h * sprite aspect)
##     hit_top = drawn_h * 0.88
## `cactus_vis <= 0` keeps the old random behaviour, which is what tests that
## spawn obstacles directly still get.
var cactus_vis := 0.0

## 1/2/3 forces a specific Kenney cactus sprite; 0 derives one deterministically
## from the pinned height and the obstacle's threat id. Pinning it is what makes
## the module previews (and a replayed seed) draw the same cactus every time.
var cactus_sprite := 0

## What `setup()` actually built, in world pixels. For cacti these are the real
## collider width and height; the world writes its promised values alongside so a
## mismatch between the module's arithmetic and the real collider is detectable
## rather than silent.
var built_hit_w := 0.0
var built_hit_top := 0.0

var _active := false
## Where this instance was issued, so the flying cow's approach ramp is measured
## from its own spawn rather than from a stale position.
var _flight_road_gap := 0.0
var made_contact := false
var counted_clear := false
var _anim_time := 0.0
var _flight_base_y := 0.0
var _flight_base_scale := Vector2.ONE
var _previous_hitbox := Rect2()
var _frames: Array = []
var _box: RectangleShape2D
var _cow_details: Node2D
var _cactus_details: Node2D

@onready var sprite: Sprite2D = $Sprite
@onready var shape: CollisionShape2D = $CollisionShape2D


func _ready() -> void:
	# The shape resource is shared between instances of the same scene, so each
	# instance must own a duplicate before it starts varying size.
	_box = (shape.shape as RectangleShape2D).duplicate()
	shape.shape = _box
	# Overlap is resolved by the world with a cheap rect test; disabling the
	# physics monitor keeps this node out of the broadphase entirely.
	monitoring = false
	monitorable = false
	_cow_details = Node2D.new()
	_cow_details.set_script(load("res://scripts/cow_cartoon_details.gd"))
	_cow_details.visible = false
	sprite.add_child(_cow_details)
	_cactus_details = Node2D.new()
	_cactus_details.set_script(load("res://scripts/cactus_details.gd"))
	_cactus_details.visible = false
	sprite.add_child(_cactus_details)
	set_physics_process(false)
	visible = false


func cow_ramp_progress() -> float:
	return 1.0 - clampf(_flight_road_gap / RoadModules.COW_RAMP_DISTANCE, 0.0, 1.0)


## Called by the world whenever this instance is (re)issued.
func setup(p_kind: Kind, p_speed: float, ground_y: float, clearance: float) -> void:
	kind = p_kind
	world_speed = p_speed
	_anim_time = 0.0
	# A pooled flying cow can leave its swoop transform behind; every issuance
	# starts clean and faces the direction it will charge from.
	sprite.position = Vector2.ZERO
	sprite.rotation = 0.0
	sprite.flip_h = kind == Kind.FLYING_COW
	Palette.bind_art(sprite, Palette.Art.COW if sprite.flip_h else Palette.Art.CACTUS)
	_cow_details.visible = kind == Kind.FLYING_COW
	_cow_details.call("set_flying_mode", kind == Kind.FLYING_COW)
	_cactus_details.visible = kind in [Kind.CACTUS, Kind.FAKE_CACTUS]
	# setup() also supports switching kinds without a pool release in between.
	_cactus_details.set_process(false)

	if kind in [Kind.CACTUS, Kind.FAKE_CACTUS]:
		# the Kenney cactus sprites are numbered from 1
		_frames = _load("res://assets/sprites/cactus%d.png", 3, 1)
		var tex: Texture2D
		var vis_h := 0.0
		if cactus_vis > 0.0:
			# PINNED: the road module decided the height, so the collider is known
			# ahead of time. Every sprite is scaled to that same height, so which
			# one is drawn changes the silhouette and the WIDTH but never the
			# height. `RoadModules.CACTUS_HIT_W` is the measured worst case over
			# all three sprites, so spacing is safe whichever is chosen.
			var pick := cactus_sprite
			if pick < 1 or pick > _frames.size():
				pick = (absi(int(round(cactus_vis * 7.0))) + absi(threat_id)) \
					% _frames.size() + 1
			tex = _frames[pick - 1]
			vis_h = cactus_vis
		else:
			tex = _frames[randi() % _frames.size()]
			vis_h = randf_range(RoadModules.CACTUS_VIS_MIN,
				RoadModules.CACTUS_VIS_MAX)
		sprite.texture = tex
		sprite.modulate = Color.WHITE
		# Size from the *visible* art, not the canvas: the sprites carry transparent
		# padding, and dividing by the canvas height would under-size the hazard.
		Anchoring.scale_to_height(sprite, vis_h)
		# Bottom of the visible art sits on the node origin, which is the lane line.
		Anchoring.bottom_center(sprite)
		# hitbox from the drawn size, with a small inset so the edges are forgiving
		var dw := Anchoring.drawn_width(sprite)
		var dh := Anchoring.drawn_height(sprite)
		_box.size = Vector2(dw * 0.72, dh * 0.88)
		shape.position = Vector2(0.0, -_box.size.y * 0.5)
		position.y = ground_y
		# Record what was actually built, so the world can assert it matches what
		# the module promised. See `tests/module_geometry.gd`.
		built_hit_w = _box.size.x
		built_hit_top = _box.size.y
	else:
		_frames = _load("res://assets/sprites/char/cow_fly_%d.png", 4)
		sprite.texture = _frames[0]
		# The cow's FEET share the horse-head art line. High-hazard contact is
		# resolved horizontally by the controller: only grounded ducking is safe.
		# The original player/cactus/chaser boxes are deliberately unchanged.
		# Scale from the *tallest* frame so the body keeps one size across the whole
		# flap cycle: frames that are shorter in opaque bounds just leave more
		# padding under the wings instead of shrinking the cow mid-flap.
		var max_h := 0.0
		for tex in _frames:
			var used := Anchoring.used_rect(tex)
			max_h = maxf(max_h, float(used.size.y))
		sprite.scale = Vector2.ONE * (FLYING_COW_VIS_HEIGHT / max_h)
		_flight_base_scale = sprite.scale
		_anchor_flying_cow()
		_box.size = Vector2(RoadModules.COW_W, RoadModules.COW_BODY_H)
		_flight_road_gap = RoadModules.flying_cow_gap(position.x)
		shape.position = Vector2(0.0, -_box.size.y * 0.5)
		position.y = ground_y - clearance
		_flight_base_y = position.y

	_sync_cow_details()
	_sync_cactus_details()
	_previous_hitbox = hitbox()
	made_contact = false
	counted_clear = false
	_active = true
	visible = true
	set_physics_process(true)


func deactivate() -> void:
	_active = false
	visible = false
	set_physics_process(false)
	if _cactus_details != null:
		_cactus_details.set_process(false)


func is_active() -> bool:
	return _active


## 0 off-screen, 1 at the horse lane: a smooth, deterministic dive envelope.
## Only horizontal/vertical body compression uses this envelope now; feet and
## the collision body's altitude stay fixed on the shared horse-head line.
func flying_charge_strength() -> float:
	if kind != Kind.FLYING_COW:
		return 0.0
	var dive_in := 1.0 - smoothstep(FLYING_COW_DIVE_PEAK_X,
		FLYING_COW_DIVE_START_X, position.x)
	var dive_out := smoothstep(FLYING_COW_DIVE_EXIT_X,
		FLYING_COW_DIVE_PEAK_X, position.x)
	return clampf(minf(dive_in, dive_out), 0.0, 1.0)


func death_reason() -> StringName:
	match kind:
		Kind.FLYING_COW:
			return &"flying_cow"
		Kind.FAKE_CACTUS:
			return &"fake_cactus"
		_:
			return &"cactus"


func _physics_process(delta: float) -> void:
	if not _active:
		return
	# Record genuine pre-motion bounds for fast horizontal contact sweeps.
	_previous_hitbox = hitbox()
	if kind == Kind.FLYING_COW:
		_flight_road_gap -= world_speed * delta
		position.x = RoadModules.flying_cow_x(_flight_road_gap)
		_anim_time += delta
		var i := int(_anim_time * 12.0) % _frames.size()
		if sprite.texture != _frames[i]:
			sprite.texture = _frames[i]
			# Wings change bounds; the family foot anchor never moves.
			_anchor_flying_cow()
			_sync_cow_details()
		# Keep legs level with the horse's head: no vertical swoop/bob/pitch.
		# Wing animation and subtle body compression retain the charging pose.
		var dive := flying_charge_strength()
		position.y = _flight_base_y
		sprite.position.y = 0.0
		sprite.rotation = 0.0
		sprite.scale = Vector2(
			_flight_base_scale.x * (1.0 + 0.07 * dive),
			_flight_base_scale.y * (1.0 - 0.05 * dive))

	if kind != Kind.FLYING_COW:
		position.x -= world_speed * delta
	if position.x < -260.0:
		recycled.emit(self)


## Keep cactus spines aligned to the visible source-image canvas after anchoring.
func _sync_cactus_details() -> void:
	if _cactus_details == null or kind not in [Kind.CACTUS, Kind.FAKE_CACTUS] \
			or sprite.texture == null:
		return
	var used := Anchoring.used_rect(sprite.texture)
	# Sprite2D.offset only moves the sprite's draw quad; child Nodes do not inherit
	# that draw-only offset. Position the detail layer at the visible art's real
	# local top-left, including any transparent source padding.
	_cactus_details.position = sprite.offset + Vector2(used.position)
	_cactus_details.call("configure", sprite.texture, used,
		kind == Kind.FAKE_CACTUS)


## Keep the vector accents on the source-image canvas after each texture re-anchor.
func _sync_cow_details() -> void:
	if _cow_details == null or sprite.texture == null:
		return
	if kind == Kind.FLYING_COW and sprite.flip_h:
		# Sprite2D.flip_h mirrors only the texture, not its child canvas items.
		# Mirror the vector accents around the source canvas so face/feathers agree.
		_cow_details.scale = Vector2(-1.0, 1.0)
		_cow_details.position = sprite.offset + Vector2(sprite.texture.get_width(), 0.0)
	else:
		_cow_details.scale = Vector2.ONE
		_cow_details.position = sprite.offset


func _anchor_flying_cow() -> void:
	sprite.centered = false
	sprite.offset = -FLYING_COW_FOOT_ANCHOR


func previous_hitbox() -> Rect2:
	return _previous_hitbox


## Actual artwork body bounds; high flight contact uses these X bounds only.
func hitbox() -> Rect2:
	# `shape.position` is local to this node, so the box is expressed in the same
	# space the world scrolls in.
	var centre := position + shape.position
	return Rect2(centre - _box.size * 0.5, _box.size)


func _load(pattern: String, count: int, first := 0) -> Array:
	var out := []
	for i in range(first, first + count):
		out.append(load(pattern % i))
	return out
