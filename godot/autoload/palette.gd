extends Node
## Global colour palette.
##
## Values are sampled from the Kenney "Background Elements Remastered" CC0 pack
## so that generated sprites, UI and the sky all sit in one consistent range.
##
## Each colour is declared as a `*_BASE` const (the shipped value)
## and mirrored by a live `var` under the ORIGINAL name. Call sites already read
## `Palette.UI_TEXT` as a property. Texture art opts into the role materials
## below, while vector art and UI can use the live colors directly.

enum Art { HORSE, COW, CACTUS, ROAD }

const ART_SHADER := preload("res://scripts/a11y_art.gdshader")
const ART_GROUP := &"color_vision_art"
const ART_META := &"color_vision_role"
var _art_materials: Dictionary = {}
var _art_enabled := false

# --- sky / time of day (dusk over a city) ---
const SKY_TOP_BASE := Color("#7fb2d8")
const SKY_MID_BASE := Color("#b3d2e8")
const SKY_LOW_BASE := Color("#e8dfd2")

# --- city ---
const CITY_FAR_BASE := Color("#b2c4d6")
const CITY_MID_BASE := Color("#8a9eb4")
const CITY_NEAR_BASE := Color("#607a96")
const WINDOW_LIT_BASE := Color("#ffdb8a")

# --- ground / road ---
const SIDEWALK_BASE := Color("#c6c8cc")
const ASPHALT_BASE := Color("#4c5058")
const ASPHALT_DARK_BASE := Color("#3e424a")
const ROAD_LINE_BASE := Color("#eeeada")

# --- characters ---
const HORSE_BASE := Color("#b77e4e")
const HORSE_DARK_BASE := Color("#76492c")
const COW_BASE := Color("#f7f5ee")
const COW_DARK_BASE := Color("#3c3836")
const COW_ACCENT_BASE := Color("#f0a6b6")

# --- obstacles ---
const CACTUS_BASE := Color("#5f9e58")
const CACTUS_DARK_BASE := Color("#477a42")

# --- fx ---
const DUST_BASE := Color("#d9cdb8")
const DUST_LIGHT_BASE := Color("#efe6d6")
const IMPACT_BASE := Color("#ffd98a")

# --- ui ---
const UI_PANEL_BASE := Color("#2f4a63")
const UI_PANEL_SOFT_BASE := Color("#3d5f7d")
const UI_BORDER_BASE := Color("#6f9dc9")
const UI_TEXT_BASE := Color("#f4f8fb")
const UI_TEXT_DIM_BASE := Color("#a8c0d4")
const UI_ACCENT_BASE := Color("#ffd45e")
const UI_DANGER_BASE := Color("#e86a5c")
const UI_SHADOW_BASE := Color(0.05, 0.09, 0.14, 0.35)

# --- live, preset-aware values (same names the game already reads) ---
var SKY_TOP := SKY_TOP_BASE
var SKY_MID := SKY_MID_BASE
var SKY_LOW := SKY_LOW_BASE
var CITY_FAR := CITY_FAR_BASE
var CITY_MID := CITY_MID_BASE
var CITY_NEAR := CITY_NEAR_BASE
var WINDOW_LIT := WINDOW_LIT_BASE
var SIDEWALK := SIDEWALK_BASE
var ASPHALT := ASPHALT_BASE
var ASPHALT_DARK := ASPHALT_DARK_BASE
var ROAD_LINE := ROAD_LINE_BASE
var HORSE := HORSE_BASE
var HORSE_DARK := HORSE_DARK_BASE
var COW := COW_BASE
var COW_DARK := COW_DARK_BASE
var COW_ACCENT := COW_ACCENT_BASE
var CACTUS := CACTUS_BASE
var CACTUS_DARK := CACTUS_DARK_BASE
var DUST := DUST_BASE
var DUST_LIGHT := DUST_LIGHT_BASE
var IMPACT := IMPACT_BASE
var UI_PANEL := UI_PANEL_BASE
var UI_PANEL_SOFT := UI_PANEL_SOFT_BASE
var UI_BORDER := UI_BORDER_BASE
var UI_TEXT := UI_TEXT_BASE
var UI_TEXT_DIM := UI_TEXT_DIM_BASE
var UI_ACCENT := UI_ACCENT_BASE
var UI_DANGER := UI_DANGER_BASE
var UI_SHADOW := UI_SHADOW_BASE


## Convenience: same colour with a different alpha.
func fade(c: Color, a: float) -> Color:
	return Color(c.r, c.g, c.b, a)


## Restore every live colour to the shipped constant. This is the "mode off"
## path and is deliberately a straight copy, so the original look cannot drift.
func reset_to_default() -> void:
	SKY_TOP = SKY_TOP_BASE
	SKY_MID = SKY_MID_BASE
	SKY_LOW = SKY_LOW_BASE
	CITY_FAR = CITY_FAR_BASE
	CITY_MID = CITY_MID_BASE
	CITY_NEAR = CITY_NEAR_BASE
	WINDOW_LIT = WINDOW_LIT_BASE
	SIDEWALK = SIDEWALK_BASE
	ASPHALT = ASPHALT_BASE
	ASPHALT_DARK = ASPHALT_DARK_BASE
	ROAD_LINE = ROAD_LINE_BASE
	HORSE = HORSE_BASE
	HORSE_DARK = HORSE_DARK_BASE
	COW = COW_BASE
	COW_DARK = COW_DARK_BASE
	COW_ACCENT = COW_ACCENT_BASE
	CACTUS = CACTUS_BASE
	CACTUS_DARK = CACTUS_DARK_BASE
	DUST = DUST_BASE
	DUST_LIGHT = DUST_LIGHT_BASE
	IMPACT = IMPACT_BASE
	UI_PANEL = UI_PANEL_BASE
	UI_PANEL_SOFT = UI_PANEL_SOFT_BASE
	UI_BORDER = UI_BORDER_BASE
	UI_TEXT = UI_TEXT_BASE
	UI_TEXT_DIM = UI_TEXT_DIM_BASE
	UI_ACCENT = UI_ACCENT_BASE
	UI_DANGER = UI_DANGER_BASE
	UI_SHADOW = UI_SHADOW_BASE


## Names of every live colour, in a stable order. The preset layer and the
## verification tests both iterate this rather than each keeping its own list.
const COLOR_NAMES := [
	"SKY_TOP", "SKY_MID", "SKY_LOW",
	"CITY_FAR", "CITY_MID", "CITY_NEAR", "WINDOW_LIT",
	"SIDEWALK", "ASPHALT", "ASPHALT_DARK", "ROAD_LINE",
	"HORSE", "HORSE_DARK", "COW", "COW_DARK", "COW_ACCENT",
	"CACTUS", "CACTUS_DARK",
	"DUST", "DUST_LIGHT", "IMPACT",
	"UI_PANEL", "UI_PANEL_SOFT", "UI_BORDER",
	"UI_TEXT", "UI_TEXT_DIM", "UI_ACCENT", "UI_DANGER", "UI_SHADOW",
]


func get_color(name: String) -> Color:
	return get(name)


func set_color(name: String, value: Color) -> void:
	set(name, value)


## True when every live colour equals its shipped constant.
func is_default() -> bool:
	for name in COLOR_NAMES:
		if get_color(name) != get(name + "_BASE"):
			return false
	return true


## Apply a name -> Color override map on top of the shipped constants.
func apply_overrides(overrides: Dictionary) -> void:
	reset_to_default()
	for name in overrides:
		set_color(String(name), overrides[name])
	_art_enabled = not overrides.is_empty()
	if _art_enabled:
		_update_art_materials()
	for item in get_tree().get_nodes_in_group(ART_GROUP):
		_apply_art(item, item.get_meta(ART_META))


## Shared role materials recolor the actual sprite pixels. Animation frames,
## transparent padding, and the anchors/hitboxes keep their original assets.
func bind_art(item: CanvasItem, role: Art) -> void:
	item.set_meta(ART_META, role)
	if not item.is_in_group(ART_GROUP):
		item.add_to_group(ART_GROUP)
	_apply_art(item, role)


func _apply_art(item: CanvasItem, role: Art) -> void:
	item.material = _art_materials[role] if _art_enabled else null


func _update_art_materials() -> void:
	# The tone anchors come from the original art's ink, body and highlight
	# samples, with pavement and lane markings serving as the road highlights.
	_set_art(Art.HORSE, Vector3(0.24, 0.53, 0.85), HORSE_DARK, HORSE,
		HORSE.lerp(UI_TEXT, 0.55))
	_set_art(Art.COW, Vector3(0.22, 0.78, 0.96), COW_DARK, COW_ACCENT, COW)
	_set_art(Art.CACTUS, Vector3(0.28, 0.60, 0.72), CACTUS_DARK, CACTUS,
		CACTUS.lerp(UI_TEXT, 0.24))
	_set_art(Art.ROAD, Vector3(0.31, 0.68, 0.93), ASPHALT, SIDEWALK, ROAD_LINE)


func _set_art(role: Art, samples: Vector3, dark: Color, mid: Color,
		light: Color) -> void:
	if not _art_materials.has(role):
		var shader_material := ShaderMaterial.new()
		shader_material.shader = ART_SHADER
		shader_material.set_shader_parameter("shadow_sample", samples.x)
		shader_material.set_shader_parameter("body_sample", samples.y)
		shader_material.set_shader_parameter("highlight_sample", samples.z)
		shader_material.set_shader_parameter("draw_outline", role != Art.ROAD)
		_art_materials[role] = shader_material
	var material: ShaderMaterial = _art_materials[role]
	material.set_shader_parameter("shadow", dark)
	material.set_shader_parameter("body", mid)
	material.set_shader_parameter("highlight", light)
