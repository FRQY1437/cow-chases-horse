class_name Anchoring
extends RefCounted
## Puts a `Sprite2D`'s *visible* art onto its node origin.
##
## Shared by the player and the obstacles so their baselines cannot drift apart.
## Two details here are easy to get wrong, and both were:
##
## 1. `Sprite2D.offset` is in **local texture pixels** and is scaled by the node's
##    `scale` afterwards. Writing `offset = -used_bottom * scale` therefore applies
##    the scale twice, leaving the sprite off by
##    `used_bottom * scale * (1 - scale)` pixels:
##        scale 1.00 (the horse)  ->  0 px, so it looked correct
##        scale 0.48 (a cactus)   -> 34 px, which buried it in the road
##    The correct offset is the raw pixel value, with no scale factor.
##
## 2. Generated art is drawn on a fixed canvas that has a few pixels of
##    transparent padding under the feet. Anchoring the *canvas* bottom would
##    hover the character by that padding, so the opaque bounds are used instead.
##    Padding differs per sprite (the horse has ~13px, the cactus none), which is
##    exactly why the objects ended up at different heights.

## Opaque bounds per texture path, so `get_image()` is not called every frame.
static var _used: Dictionary = {}


## Opaque bounds of a texture in pixels; falls back to the full image.
static func used_rect(tex: Texture2D) -> Rect2i:
	if tex == null:
		return Rect2i()
	var key := tex.resource_path
	if _used.has(key):
		return _used[key]
	var r := Rect2i(Vector2i.ZERO, tex.get_size())
	var img := tex.get_image()
	if img != null:
		var u := img.get_used_rect()
		if u.size.x > 0 and u.size.y > 0:
			r = u
	_used[key] = r
	return r


## Put the bottom-centre of the visible art on the node's origin, so the node
## position becomes the character's feet (or a flying object's underside).
static func bottom_center(sprite: Sprite2D) -> void:
	if sprite.texture == null:
		return
	var used := used_rect(sprite.texture)
	sprite.centered = false
	sprite.offset = Vector2(
		-float(used.position.x) - float(used.size.x) * 0.5,
		-float(used.position.y) - float(used.size.y))


## Height of the visible art at the sprite's current scale.
static func drawn_height(sprite: Sprite2D) -> float:
	if sprite.texture == null:
		return 0.0
	return float(used_rect(sprite.texture).size.y) * absf(sprite.scale.y)


## Width of the visible art at the sprite's current scale.
static func drawn_width(sprite: Sprite2D) -> float:
	if sprite.texture == null:
		return 0.0
	return float(used_rect(sprite.texture).size.x) * absf(sprite.scale.x)


## Scale the sprite so its *visible* height becomes `target_h`.
##
## Dividing by the canvas height instead would under-size every sprite that has
## transparent padding: the flying cow's art occupies 97 of its 136 canvas rows,
## so asking for 58px produced 41px and the cow read as skimming the road.
static func scale_to_height(sprite: Sprite2D, target_h: float) -> void:
	if sprite.texture == null:
		return
	var used := used_rect(sprite.texture)
	if used.size.y <= 0:
		return
	var s := target_h / float(used.size.y)
	sprite.scale = Vector2(s, s)


## Scale the sprite so its *visible* width becomes `target_w`.
static func scale_to_width(sprite: Sprite2D, target_w: float) -> void:
	if sprite.texture == null:
		return
	var used := used_rect(sprite.texture)
	if used.size.x <= 0:
		return
	var s := target_w / float(used.size.x)
	sprite.scale = Vector2(s, s)
