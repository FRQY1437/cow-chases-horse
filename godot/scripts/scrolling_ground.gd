class_name ScrollingGround
extends Node2D
## The road the player runs along.
##
## One seamless strip (see `gen_road.py`) drawn as a SINGLE sprite whose texture
## region is scrolled; with `texture_repeat` the texture tiles inside that region,
## so no join can ever appear (two adjacent sprites always show a 1px seam where
## their edge pixels meet).
##
## Vertical anchoring is explicit and exact: `SURFACE_TEX_Y` is the texture row
## that represents the road surface, and the strip is positioned so that row lands
## on `ground_y`. Everything else in the game treats `ground_y` as "the road", so
## the player, obstacles and the chasing cow all line up on it by construction.

const STRIP := "res://assets/sprites/road_strip.png"
const FILL := "res://assets/sprites/road_fill.png"

## The dashed marking is halfway between BOTH visible kerbs: (16 + 144) / 2.
## gen_road.py paints rows 76..84; its centre maps to the shared gameplay baseline.
## Do not move the character to compensate for a wrongly generated texture.
const SURFACE_TEX_Y := 80
## Texture row at the bottom of the kerb, i.e. where the pavement meets the road.
## Street furniture on the far side anchors here so it stands on the pavement and
## is not hidden behind the road strip.
const KERB_TEX_Y := 16
const NEAR_KERB_TEX_Y := 144
const STRIP_DRAW_H := 150.0
const TEX_H := 160.0
const SCALE_Y := STRIP_DRAW_H / TEX_H

## World-space y of the far kerb, derived so scenery and the road agree without
## duplicating the strip's layout numbers.
static func kerb_y(road_y: float) -> float:
	return road_y - float(SURFACE_TEX_Y - KERB_TEX_Y) * SCALE_Y


static func near_kerb_y(road_y: float) -> float:
	return road_y + float(NEAR_KERB_TEX_Y - SURFACE_TEX_Y) * SCALE_Y

@export var speed := 0.0
@export var ground_y := 470.0
@export var viewport_width := 800.0

var _strip_w := 0.0
var _scroll := 0.0
var _strip: Sprite2D
var _fills: Array[Sprite2D] = []
var _fill_scroll := 0.0


func _ready() -> void:
	_build()


func _build() -> void:
	var tex: Texture2D = load(STRIP)
	_strip_w = float(tex.get_width())
	var sy := STRIP_DRAW_H / float(tex.get_height())

	_strip = Sprite2D.new()
	_strip.texture = tex
	Palette.bind_art(_strip, Palette.Art.ROAD)
	_strip.centered = false
	_strip.scale = Vector2(1.0, sy)
	_strip.texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
	_strip.region_enabled = true
	_strip.region_rect = Rect2(0.0, 0.0,
		viewport_width + _strip_w, float(tex.get_height()))
	# Place the strip so the surface row sits exactly on ground_y.
	_strip.position = Vector2(0.0, ground_y - SURFACE_TEX_Y * sy)
	# Z-ordering is load-bearing here. The road must draw BEHIND the gameplay
	# layer, but IN FRONT of the city backdrops:
	#   backdrops  -70..-20   (parallax_scenery)
	#   road        -10..-8   <-- this file
	#   gameplay      0       (player, obstacles, chaser)
	#   fx           39..41   (fx_layer)
	# The previous positive z values (8..10) put asphalt on top of every
	# character, which cut the horse off at the ankle and hid cacti entirely.
	_strip.z_index = -9
	add_child(_strip)

	# --- foreground pavement below the NEAR kerb, not endless extra asphalt ---
	var fill: Texture2D = load(FILL)
	var fw := float(fill.get_width())
	var fh := float(fill.get_height())
	var y := ground_y + (STRIP_DRAW_H - SURFACE_TEX_Y * sy)
	while y < 600.0 + fh:
		var f := Sprite2D.new()
		f.texture = fill
		Palette.bind_art(f, Palette.Art.ROAD)
		f.centered = false
		f.texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
		f.region_enabled = true
		f.region_rect = Rect2(0.0, 0.0, viewport_width + fw, fh)
		f.position = Vector2(0.0, y)
		# behind the road strip, but still in front of the backdrops
		f.z_index = -10
		# Same pavement colour as the strip's near side, with no artificial seam.
		add_child(f)
		_fills.append(f)
		y += fh


func _process(delta: float) -> void:
	var dx := speed * delta
	_scroll = fmod(_scroll + dx, _strip_w)
	_strip.region_rect.position.x = _scroll

	if _fills.is_empty():
		return
	# Horizontal wrap uses width (256), not height (96).
	var fw := float(_fills[0].texture.get_width())
	_fill_scroll = fmod(_fill_scroll + dx, fw)
	for f in _fills:
		f.region_rect.position.x = _fill_scroll


## World-space y of the road surface the player runs on.
func surface_y() -> float:
	return ground_y
