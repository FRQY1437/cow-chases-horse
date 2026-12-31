class_name SkyBackdrop
extends Node2D
## Soft gradient sky with drifting cloud sprites and a warm, illustrated sun.
##
## The sky gradient is drawn once into a small texture and stretched; the weather
## details reuse the game's existing cloud art and remain well above the play lane.

@export var speed := 0.0
@export var paused := false

const SUN_POSITION := Vector2(470.0, 170.0)

var _clouds: Array[Sprite2D] = []
var _clock := 0.0
var _sky_gradient: Gradient
var _sun: SunDecor


class SunDecor extends Node2D:
	var clock := 0.0
	var _outer_glow: Sprite2D
	var _glow: Sprite2D
	var _disc: Sprite2D

	func _ready() -> void:
		# Two additive radial halos create a visible warm bloom beyond the sun disc;
		# the broad outer ring stays soft while the inner aura is clearly luminous.
		_outer_glow = _make_additive_glow(260, 0.24, -2)
		add_child(_outer_glow)
		_glow = _make_additive_glow(196, 0.34, -1)
		add_child(_glow)

		# Use ordinary sprites for the sun marks so they remain visible with the
		# project's CanvasItem ordering and both supported render backends.
		var ray_image := Image.create(1, 1, false, Image.FORMAT_RGBA8)
		ray_image.fill(Color("#ffd276"))
		var ray_texture := ImageTexture.create_from_image(ray_image)
		for i in 12:
			var angle := TAU * float(i) / 12.0
			var direction := Vector2(cos(angle), sin(angle))
			var ray := Sprite2D.new()
			ray.texture = ray_texture
			ray.position = direction * 43.0
			ray.scale = Vector2(3.0, 9.0)
			ray.rotation = angle - PI * 0.5
			add_child(ray)

		var gradient := Gradient.new()
		gradient.offsets = PackedFloat32Array([0.0, 0.72, 0.92, 1.0])
		gradient.colors = PackedColorArray([
			Color("#fff2ac"), Color("#ffdb7c"),
			Color("#ffc05d"), Color(1.0, 0.68, 0.32, 0.0),
		])
		var texture := GradientTexture2D.new()
		texture.gradient = gradient
		texture.fill = GradientTexture2D.FILL_RADIAL
		texture.fill_from = Vector2(0.5, 0.5)
		texture.fill_to = Vector2(1.0, 0.5)
		texture.width = 96
		texture.height = 96
		_disc = Sprite2D.new()
		_disc.texture = texture
		_disc.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		add_child(_disc)

	func _make_additive_glow(diameter: int, peak_alpha: float,
			depth: int) -> Sprite2D:
		var gradient := Gradient.new()
		gradient.offsets = PackedFloat32Array([0.0, 0.30, 0.62, 0.86, 1.0])
		gradient.colors = PackedColorArray([
			Color(1.0, 0.76, 0.38, peak_alpha),
			Color(1.0, 0.64, 0.27, peak_alpha * 0.78),
			Color(1.0, 0.48, 0.17, peak_alpha * 0.38),
			Color(1.0, 0.36, 0.12, peak_alpha * 0.10),
			Color(1.0, 0.30, 0.08, 0.0),
		])
		var texture := GradientTexture2D.new()
		texture.gradient = gradient
		texture.fill = GradientTexture2D.FILL_RADIAL
		texture.fill_from = Vector2(0.5, 0.5)
		texture.fill_to = Vector2(1.0, 0.5)
		texture.width = diameter
		texture.height = diameter
		var glow := Sprite2D.new()
		glow.texture = texture
		glow.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		var additive := CanvasItemMaterial.new()
		additive.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
		glow.material = additive
		glow.z_index = depth
		return glow

	func _process(delta: float) -> void:
		clock += delta
		if _disc != null:
			_disc.modulate.a = 0.96 + 0.04 * sin(clock * 1.2)
		if _glow != null:
			_glow.modulate.a = 0.86 + 0.14 * sin(clock * 1.2)
		if _outer_glow != null:
			_outer_glow.modulate.a = 0.90 + 0.10 * sin(clock * 0.9)


func _ready() -> void:
	z_index = -1000
	_paint_sky()
	_build_sun()
	_build_clouds()
	A11y.colorblind_changed.connect(_refresh_palette)
	_refresh_palette(SaveData.colorblind_mode)
	set_process(true)


func _paint_sky() -> void:
	_sky_gradient = Gradient.new()
	_sky_gradient.add_point(0.5, Palette.SKY_MID)

	var tex := GradientTexture2D.new()
	tex.gradient = _sky_gradient
	tex.width = 8
	tex.height = 256
	tex.fill_from = Vector2(0, 0)
	tex.fill_to = Vector2(0, 1)

	var s := Sprite2D.new()
	s.texture = tex
	s.centered = false
	s.scale = Vector2(800.0 / 8.0, 600.0 / 256.0)
	s.z_index = -1000
	add_child(s)


func _build_sun() -> void:
	# Keep the sun on the world canvas, just above the sky layer but behind clouds,
	# buildings, foreground, and UI. A sibling avoids the backdrop's deep z stack.
	var sun := SunDecor.new()
	_sun = sun
	sun.name = "SunOverlay"
	sun.position = SUN_POSITION
	sun.z_as_relative = false
	sun.z_index = -999
	var main_root := get_parent()
	if main_root != null:
		main_root.add_child.call_deferred(sun)
	else:
		add_child.call_deferred(sun)


func _build_clouds() -> void:
	var paths := [
		"res://assets/sprites/cloud1.png",
		"res://assets/sprites/cloud2.png",
		"res://assets/sprites/cloud3.png",
		"res://assets/sprites/cloud4.png",
	]
	var x_positions := [-28.0, 183.0, 416.0, 686.0]
	var y_positions := [151.0, 111.0, 170.0, 145.0]
	var scales := [0.48, 0.38, 0.43, 0.35]
	for i in paths.size():
		var texture := load(paths[i]) as Texture2D
		if texture == null:
			continue
		var cloud := Sprite2D.new()
		cloud.texture = texture
		cloud.position = Vector2(x_positions[i], y_positions[i])
		cloud.scale = Vector2.ONE * scales[i]
		cloud.modulate = Color(1.0, 1.0, 1.0, 0.86)
		cloud.z_index = 70
		cloud.set_meta("drift", 5.0 + float(i % 3) * 1.6)
		add_child(cloud)
		_clouds.append(cloud)


func _refresh_palette(mode: int) -> void:
	_sky_gradient.set_color(0, Palette.SKY_TOP)
	_sky_gradient.set_color(1, Palette.SKY_MID)
	_sky_gradient.set_color(2, Palette.SKY_LOW)
	var active := mode != SaveData.Colorblind.OFF
	_sun.modulate.a = 0.52 if active else 1.0
	for cloud in _clouds:
		cloud.modulate.a = 0.27 if active else 0.86


func _process(delta: float) -> void:
	if paused:
		return
	_clock += delta
	for cloud in _clouds:
		var drift := float(cloud.get_meta("drift", 6.0))
		cloud.position.x -= drift * delta
		var width := float(cloud.texture.get_width()) * cloud.scale.x
		if cloud.position.x + width * 0.5 < -24.0:
			cloud.position.x = 824.0 + width * 0.5

