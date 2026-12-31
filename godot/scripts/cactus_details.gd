class_name CactusDetails
extends Node2D
## Ivory spines attached to real cacti; hovering outside the body for 伪人掌.
## Each texture has its own silhouette, including branches and transparent gaps.

const SPINE := Color("#fff9e9")
const SPINE_SHADE := Color("#d5eadb")
const ALPHA_CUTOFF := 0.18
## Source-image pixels; at gameplay scale the visible body/spine gap is ~6 px.
const FLOAT_GAP := 16.0
const FLOAT_DRIFT_X := 1.2
const FLOAT_DRIFT_Y := 1.4

static var _pattern_cache: Dictionary = {}

var art_size := Vector2.ZERO
var spine_roots: Array[Vector2] = []
var spine_tips: Array[Vector2] = []
var detached_spines := false
var _float_time := 0.0


func _ready() -> void:
	set_process(false)


func configure(texture: Texture2D, used: Rect2i,
		p_detached_spines := false) -> void:
	detached_spines = p_detached_spines
	_float_time = 0.0
	set_process(detached_spines)
	art_size = Vector2(used.size)
	spine_roots.clear()
	spine_tips.clear()
	if texture == null or used.size.x <= 0 or used.size.y <= 0:
		queue_redraw()
		return

	var key := texture.resource_path
	if _pattern_cache.has(key):
		var cached: Dictionary = _pattern_cache[key]
		spine_roots.assign(cached["roots"])
		spine_tips.assign(cached["tips"])
		queue_redraw()
		return

	var image := texture.get_image()
	if image == null:
		queue_redraw()
		return
	var trunk_x := _find_trunk_center(image, used)
	var spine_length := clampf(art_size.x * 0.075, 3.5, 7.0)
	for row in 7:
		var source_y := used.position.y + int(round(used.size.y * (0.17 + row * 0.11)))
		source_y = clampi(source_y, used.position.y, used.position.y + used.size.y - 1)
		var solid_center := _nearest_solid_x(image, used, trunk_x, source_y)
		if solid_center < 0:
			continue
		var left := solid_center
		while left > used.position.x and _is_opaque(image, left - 1, source_y):
			left -= 1
		var right := solid_center
		while right + 1 < used.position.x + used.size.x \
				and _is_opaque(image, right + 1, source_y):
			right += 1
		if right <= left:
			continue
		var local_y := float(source_y - used.position.y) + 0.5
		var left_root := Vector2(float(left - used.position.x) + 0.5, local_y)
		var right_root := Vector2(float(right - used.position.x) + 0.5, local_y)
		spine_roots.append(left_root)
		spine_tips.append(left_root + Vector2(-spine_length, -spine_length * 0.28))
		spine_roots.append(right_root)
		spine_tips.append(right_root + Vector2(spine_length, -spine_length * 0.28))

	_pattern_cache[key] = {
		"roots": spine_roots.duplicate(),
		"tips": spine_tips.duplicate(),
	}
	queue_redraw()


func _find_trunk_center(image: Image, used: Rect2i) -> int:
	var y0 := used.position.y + int(used.size.y * 0.12)
	var y1 := used.position.y + int(used.size.y * 0.90)
	var best_x: int = used.position.x + int(used.size.x / 2)
	var best_hits := -1
	for x in range(used.position.x, used.position.x + used.size.x):
		var hits := 0
		for y in range(y0, y1, 2):
			if _is_opaque(image, x, y):
				hits += 1
		if hits > best_hits:
			best_hits = hits
			best_x = x
	return best_x


func _nearest_solid_x(image: Image, used: Rect2i, preferred_x: int, y: int) -> int:
	for distance in range(0, used.size.x):
		var left := preferred_x - distance
		if left >= used.position.x and _is_opaque(image, left, y):
			return left
		var right := preferred_x + distance
		if right < used.position.x + used.size.x and _is_opaque(image, right, y):
			return right
	return -1


func _is_opaque(image: Image, x: int, y: int) -> bool:
	return image.get_pixel(x, y).a >= ALPHA_CUTOFF


func _process(delta: float) -> void:
	_float_time += delta
	queue_redraw()


func _draw() -> void:
	if art_size.x <= 0.0:
		return
	for i in mini(spine_roots.size(), spine_tips.size()):
		var root := spine_roots[i]
		var tip := spine_tips[i]
		if detached_spines:
			# Leave a clear gap from the cactus body, then let every spine drift
			# independently so they read as hovering rather than attached thorns.
			var direction := (tip - root).normalized()
			var drift := Vector2(
				sin(_float_time * 2.6 + float(i) * 1.7) * FLOAT_DRIFT_X,
				cos(_float_time * 2.1 + float(i) * 1.3) * FLOAT_DRIFT_Y)
			root = root + direction * FLOAT_GAP + drift
			tip = root + direction * 4.0
		draw_line(root, tip, SPINE_SHADE, 3.2, true)
		draw_line(root, tip, SPINE, 1.9, true)
		draw_circle(tip, 0.85, SPINE)
