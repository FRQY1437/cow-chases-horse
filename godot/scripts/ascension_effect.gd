extends Node2D
## A staged hand-drawn transformation built from the horse's own sprite frames.
## The source horse fades into a reassembled head/body, then the paired horse-leg
## rotors accelerate into a little propeller before the portal handoff.

class LegPropeller extends Node2D:
	var leg_color := Color("#b77c4d")
	var hoof_color := Color("#48392f")
	var blade_length := 37.0

	func _draw() -> void:
		var ink := Color("#4b392e")
		draw_circle(Vector2.ZERO, 4.5, ink)
		draw_circle(Vector2.ZERO, 2.5, Color("#f2cc74"))
		for blade in 2:
			var direction := Vector2(cos(float(blade) * PI),
				sin(float(blade) * PI))
			var side := Vector2(-direction.y, direction.x)
			var root := direction * 3.0
			var knee := direction * (blade_length * 0.43) \
				+ side * (5.0 if blade == 0 else -5.0)
			var hoof_tip := direction * blade_length
			var upper := PackedVector2Array([
				root + side * 3.0, knee + side * 2.4,
				knee - side * 2.4, root - side * 3.0,
			])
			draw_colored_polygon(upper, leg_color)
			draw_polyline(PackedVector2Array([
				root + side * 3.0, knee + side * 2.4,
				knee - side * 2.4,
				root - side * 3.0, root + side * 3.0,
			]), ink, 1.25, true)
			var lower := PackedVector2Array([
				knee + side * 2.4, hoof_tip + side * 2.0,
				hoof_tip - side * 2.0,
				knee - side * 2.4,
			])
			draw_colored_polygon(lower, leg_color.lightened(0.10))
			draw_polyline(PackedVector2Array([
				knee + side * 2.4, hoof_tip + side * 2.0,
				hoof_tip - side * 2.0,
				knee - side * 2.4,
			]), ink, 1.25, true)
			draw_circle(knee, 2.8, leg_color.darkened(0.08))
			var hoof := PackedVector2Array([
				hoof_tip + direction * 2.0 + side * 4.2,
				hoof_tip + direction * 5.0 + side * 3.1,
				hoof_tip + direction * 5.0 - side * 3.1,
				hoof_tip + direction * 2.0 - side * 4.2,
			])
			draw_colored_polygon(hoof, hoof_color)
			draw_polyline(PackedVector2Array([
				hoof[0], hoof[1], hoof[2], hoof[3], hoof[0],
			]), ink, 1.2, true)


var _clock := 0.0
var _progress := 0.0
var _source_sprite: Sprite2D
var _body: Sprite2D
var _head_from: Sprite2D
var _head_to: Sprite2D
var _front_rotor: LegPropeller
var _back_rotor: LegPropeller


func _ready() -> void:
	z_index = 12
	set_process(true)


func setup(source_sprite: Sprite2D) -> void:
	_source_sprite = source_sprite
	if _source_sprite != null:
		_source_sprite.visible = true
		_source_sprite.modulate = Color.WHITE
	_build_character()
	set_progress(0.0)


func _atlas(path: String, region: Rect2) -> AtlasTexture:
	var atlas := AtlasTexture.new()
	atlas.atlas = load(path) as Texture2D
	atlas.region = region
	return atlas


func _source_center(region: Rect2) -> Vector2:
	# The original horse sprites use a 176x148 canvas with the feet at y=136.
	return (region.position + region.size * 0.5 - Vector2(88.0, 136.0)) \
		* PlayerHorse.VISUAL_SCALE


func _build_character() -> void:
	var body_region := Rect2(12.0, 28.0, 132.0, 91.0)
	_body = Sprite2D.new()
	_body.texture = _atlas("res://assets/sprites/char/horse_jump.png", body_region)
	_body.centered = true
	_body.position = _source_center(body_region)
	_body.scale = Vector2.ONE * PlayerHorse.VISUAL_SCALE
	_body.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_body.modulate.a = 0.0
	add_child(_body)

	var head_region := Rect2(123.0, 0.0, 53.0, 64.0)
	_head_from = Sprite2D.new()
	_head_from.texture = _atlas("res://assets/sprites/char/horse_jump.png", head_region)
	_head_from.centered = true
	_head_from.position = _source_center(head_region)
	_head_from.scale = Vector2.ONE * PlayerHorse.VISUAL_SCALE
	_head_from.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_head_from.modulate.a = 0.0
	add_child(_head_from)

	# The falling-frame head is the new, backward-looking celestial pose. Its
	# slightly shifted neck join and mirrored muzzle make the head swap readable.
	_head_to = Sprite2D.new()
	_head_to.texture = _atlas("res://assets/sprites/char/horse_fall.png", head_region)
	_head_to.centered = true
	_head_to.position = _source_center(head_region) + Vector2(-7.0, 2.0)
	_head_to.scale = Vector2(-PlayerHorse.VISUAL_SCALE, PlayerHorse.VISUAL_SCALE)
	_head_to.rotation = -0.10
	_head_to.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_head_to.modulate.a = 0.0
	add_child(_head_to)

	_front_rotor = LegPropeller.new()
	_front_rotor.position = Vector2(13.0, -39.0)
	_front_rotor.blade_length = 39.0
	_front_rotor.leg_color = Color("#c28a59")
	_front_rotor.modulate.a = 0.0
	add_child(_front_rotor)

	_back_rotor = LegPropeller.new()
	_back_rotor.position = Vector2(-16.0, -39.0)
	_back_rotor.scale = Vector2(0.84, 0.84)
	_back_rotor.blade_length = 36.0
	_back_rotor.leg_color = Color("#a66e48")
	_back_rotor.modulate.a = 0.0
	add_child(_back_rotor)


func set_progress(value: float) -> void:
	_progress = clampf(value, 0.0, 1.0)
	var form := smoothstep(0.14, 0.50, _progress)
	var head_swap := smoothstep(0.35, 0.67, _progress)
	var rotor_show := smoothstep(0.24, 0.59, _progress)
	if _source_sprite != null:
		_source_sprite.modulate.a = 1.0 - smoothstep(0.08, 0.43, _progress)
	if _body != null:
		_body.modulate.a = form
		_head_from.modulate.a = form * (1.0 - head_swap)
		_head_to.modulate.a = form * head_swap
		_head_to.rotation = lerpf(-0.10, -0.24, head_swap)
	if _front_rotor != null:
		_front_rotor.modulate.a = rotor_show
		_back_rotor.modulate.a = rotor_show
		var spin_rate := lerpf(0.8, 12.5, smoothstep(0.20, 0.72, _progress))
		_front_rotor.rotation = _clock * spin_rate
		_back_rotor.rotation = -_clock * spin_rate * 0.88 + 0.38
	queue_redraw()


func _process(delta: float) -> void:
	_clock += delta
	if _front_rotor != null:
		var spin_rate := lerpf(0.8, 12.5, smoothstep(0.20, 0.72, _progress))
		_front_rotor.rotation = _clock * spin_rate
		_back_rotor.rotation = -_clock * spin_rate * 0.88 + 0.38
	queue_redraw()


func _draw() -> void:
	for band in 3:
		var center := Vector2(0.0, -56.0)
		var radius := 26.0 + float(band) * 10.0 \
			+ sin(_clock * 2.2 + float(band)) * 2.0
		var alpha := 0.58 - float(band) * 0.11
		draw_arc(center, radius, 0.0, TAU, 48,
			Palette.fade(Palette.UI_ACCENT, alpha), 1.7, true)

	for i in 9:
		var angle := _clock * (1.3 + float(i % 3) * 0.17) \
			+ TAU * float(i) / 9.0
		var radius := 39.0 + sin(_clock * 3.0 + float(i) * 1.9) * 8.0
		var point := Vector2(0.0, -56.0) + Vector2(cos(angle), sin(angle)) * radius
		var size := 1.3 + 0.7 * sin(_clock * 4.0 + float(i))
		draw_line(point - Vector2(size, size), point + Vector2(size, size),
			Palette.fade(Palette.UI_TEXT, 0.9), 1.4, true)
		draw_line(point + Vector2(size, -size), point + Vector2(-size, size),
			Palette.fade(Palette.UI_ACCENT, 0.8), 1.0, true)
