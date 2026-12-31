class_name ParallaxScenery
extends Node2D
## Layered skyline, street lamps and a low verge along the near pavement.

const ROAD_Y := 470.0
const VIEW_W := 800.0
const SCREEN_BOTTOM := 600.0
const FOREGROUND_IDLE_SPEED := 120.0
const SOFT_BLUR := preload("res://scripts/soft_blur.gdshader")
const LIGHT_BLOOM := preload("res://scripts/light_bloom.gdshader")

@export var speed := 0.0
@export var paused := false

var _lanes: Array = []
## Per-lane visibility gate for the near foreground (trees/grass). The challenge
## run hides it over its final stretch, where the road must read as a clean,
## hazard-free approach into the Boss arena.
var _foreground_hidden := false


func _ready() -> void:
	var kerb := ScrollingGround.kerb_y(ROAD_Y)

	# Keep the skyline architectural: layered houses/buildings only, with no
	# mountain ridge or distant treeline silhouettes behind them.
	_backdrop(0.055, "res://assets/sprites/city_far.png", 0.52,
		kerb, -70, 2.2, false)
	_backdrop(0.115, "res://assets/sprites/city_mid.png", 0.60,
		kerb + 16.0, -60, 1.9, true)
	_backdrop(0.200, "res://assets/sprites/city_near.png", 0.70,
		kerb + 32.0, -50, 1.6, true)

	# Street lamps remain on the far kerb, in front of the buildings but behind
	# the road and gameplay. A warm additive duplicate gives each lit head a halo.
	_props(0.42, ["res://assets/sprites/prop_lamp.png"], 0.62,
		kerb + 7.0, -20, 2.6, Color(0.88, 0.90, 0.95, 1.0))

	# Keep every grass blade below the near kerb and away from the road.
	_backdrop_texture(1.1, _make_grass(), 1.0, SCREEN_BOTTOM, 2,
		Color(1.0, 1.0, 1.0, 0.82), 1.4, false, true)
	A11y.colorblind_changed.connect(_refresh_palette)
	_refresh_palette(SaveData.colorblind_mode)


func _backdrop(factor: float, path: String, scale: float, y_bottom: float,
		z: int, blur_radius: float, bloom_windows: bool) -> void:
	var tex: Texture2D = load(path)
	_backdrop_texture(factor, tex, scale, y_bottom, z, Color.WHITE,
		blur_radius, bloom_windows)


func _backdrop_texture(factor: float, tex: Texture2D, scale: float,
		y_bottom: float, z: int, tint: Color, blur_radius: float,
		bloom: bool = false, foreground: bool = false) -> void:
	var w := float(tex.get_width()) * scale
	var copies := int(ceil(VIEW_W / w)) + 2
	var nodes: Array[Sprite2D] = []
	for i in copies:
		var s := Sprite2D.new()
		s.texture = tex
		s.centered = false
		s.scale = Vector2(scale, scale)
		s.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		s.modulate = tint
		s.position = Vector2(i * w - w * 0.5,
			y_bottom - float(tex.get_height()) * scale)
		s.z_index = z
		if blur_radius > 0.0:
			var soft := ShaderMaterial.new()
			soft.shader = SOFT_BLUR
			soft.set_shader_parameter("radius_pixels", blur_radius)
			s.material = soft
		if bloom:
			_add_bloom(s, 10.0, 0.78)
		add_child(s)
		nodes.append(s)
	_lanes.append({"factor": factor, "nodes": nodes, "wrap": w * copies,
		"foreground": foreground})


func _props(factor: float, paths: Array, scale: float, y_bottom: float, z: int,
		spacing: float, tint: Color) -> void:
	var nodes: Array[Sprite2D] = []
	var x := -160.0
	var i := 0
	while x < VIEW_W + 240.0:
		var path: String = paths[i % paths.size()]
		var tex: Texture2D = load(path)
		var sc := scale * randf_range(0.92, 1.08)
		var s := Sprite2D.new()
		s.texture = tex
		s.centered = false
		s.scale = Vector2(sc, sc)
		s.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		s.position = Vector2(x, y_bottom - float(tex.get_height()) * sc)
		s.z_index = z
		s.modulate = tint
		var soft := ShaderMaterial.new()
		soft.shader = SOFT_BLUR
		soft.set_shader_parameter("radius_pixels", 1.6)
		s.material = soft
		_add_bloom(s, 14.0, 0.90)
		add_child(s)
		nodes.append(s)
		x += float(tex.get_width()) * sc * spacing * randf_range(0.85, 1.35)
		i += 1
	_lanes.append({"factor": factor, "nodes": nodes, "wrap": -1.0})


func _add_bloom(parent: Sprite2D, radius: float, strength: float) -> void:
	var glow := Sprite2D.new()
	glow.texture = parent.texture
	glow.centered = parent.centered
	glow.position = Vector2.ZERO
	glow.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	glow.z_index = -1
	var material := ShaderMaterial.new()
	material.shader = LIGHT_BLOOM
	material.set_shader_parameter("radius_pixels", radius)
	material.set_shader_parameter("intensity", strength)
	glow.material = material
	parent.add_child(glow)


func _refresh_palette(mode: int) -> void:
	var active := mode != SaveData.Colorblind.OFF
	for lane in _lanes:
		for sprite in lane["nodes"]:
			var material := sprite.material as ShaderMaterial
			if material != null:
				material.set_shader_parameter("grade_strength", 0.88 if active else 0.0)
				material.set_shader_parameter("grade_dark", Palette.CITY_NEAR)
				material.set_shader_parameter("grade_light", Palette.SKY_MID)
			for bloom in sprite.get_children():
				bloom.visible = not active


func _process(delta: float) -> void:
	if paused:
		return
	for lane in _lanes:
		var factor: float = lane["factor"]
		var nodes: Array = lane["nodes"]
		if nodes.is_empty():
			continue
		var is_foreground: bool = bool(lane.get("foreground", false))
		var lane_speed := maxf(speed, FOREGROUND_IDLE_SPEED) \
			if is_foreground else speed
		var dx := lane_speed * factor * delta
		var wrap: float = lane["wrap"]
		if wrap > 0.0:
			for s in nodes:
				s.position.x -= dx
				if s.position.x + s.texture.get_width() * s.scale.x < -4.0:
					s.position.x += wrap
		else:
			for s in nodes:
				s.position.x -= dx
				var w: float = float(s.texture.get_width()) * absf(s.scale.x)
				if s.position.x + w < -40.0:
					var right := -INF
					for o in nodes:
						right = maxf(right, o.position.x)
					s.position.x = right + randf_range(w * 1.4, w * 3.2)


## Show/hide the near foreground lanes (trees + grass). They still scroll while
## hidden, so restoring them cannot cause a visible jump.
func set_foreground_visible(visible_now: bool) -> void:
	if _foreground_hidden == (not visible_now):
		return
	_foreground_hidden = not visible_now
	for lane in _lanes:
		if not bool(lane.get("foreground", false)):
			continue
		for s in lane["nodes"] as Array:
			s.visible = visible_now


func foreground_visible() -> bool:
	return not _foreground_hidden


func _make_grass() -> Texture2D:
	var img := Image.create(1024, 48, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 81119
	var w := float(img.get_width())
	var bank := PackedVector2Array([Vector2(0, 34)])
	for x in range(48, img.get_width(), 48):
		bank.append(Vector2(x, rng.randf_range(28.0, 37.0)))
	bank.append(Vector2(w, 34.0))
	bank.append(Vector2(w, 48.0))
	bank.append(Vector2(0, 48.0))
	_fill_polygon(img, bank, Color("#40595b"))
	for x in [96.0, 252.0, 466.0, 690.0, 872.0, 952.0]:
		var foot := Vector2(x, 39.0)
		_fill_polygon(img, PackedVector2Array([foot + Vector2(-10, 0),
			foot + Vector2(-14, -16), foot + Vector2(-3, -7), foot + Vector2(0, -22),
			foot + Vector2(5, -9), foot + Vector2(14, -15), foot + Vector2(9, 0)]),
			Color("#567373"))
	return ImageTexture.create_from_image(img)


func _fill_polygon(img: Image, points: PackedVector2Array, color: Color) -> void:
	if points.size() < 3:
		return
	var min_y := img.get_height() - 1
	var max_y := 0
	for p in points:
		min_y = mini(min_y, int(floor(p.y)))
		max_y = maxi(max_y, int(ceil(p.y)))
	min_y = clampi(min_y, 0, img.get_height() - 1)
	max_y = clampi(max_y, 0, img.get_height() - 1)
	for y in range(min_y, max_y + 1):
		var scan_y := float(y) + 0.5
		var crossings: Array[float] = []
		for i in points.size():
			var a := points[i]
			var b := points[(i + 1) % points.size()]
			if (a.y <= scan_y and b.y > scan_y) or (b.y <= scan_y and a.y > scan_y):
				crossings.append(a.x + (scan_y - a.y) * (b.x - a.x) / (b.y - a.y))
		crossings.sort()
		for i in range(0, crossings.size() - 1, 2):
			var left := clampi(int(ceil(crossings[i])), 0, img.get_width() - 1)
			var right := clampi(int(floor(crossings[i + 1])), 0, img.get_width() - 1)
			for px in range(left, right + 1):
				img.set_pixel(px, y, color)



