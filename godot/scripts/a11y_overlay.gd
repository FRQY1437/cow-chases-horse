extends CanvasLayer
## Colour-blind non-colour cue layer.
##
## WHY NOT JUST A FILTER. A full-screen colour transform remaps hues; it cannot
## help a player who cannot separate the cactus green from the horse brown in the
## first place, and it does nothing under grayscale. This layer adds the
## information a colour-blind player is actually missing -- SHAPE, BORDER, LINE
## STYLE and TEXT -- so every distinction survives total colour loss.
##
## OCCLUSION. Everything here is drawn in a HUD layer above the world and the
## effects layer, at fixed positions beside the player, and is deliberately thin
## and hollow: an accessibility cue that hides the hazard it describes is worse
## than no cue. Nothing is drawn over the road surface where the player's eye
## needs to be.

const LINE_W := 3.0
const GLYPH_BOX := 34.0
## The lane guide sits at the player's x so it reads as "this is what is about to
## reach you", not as a decoration on the scenery.
const LANE_SPAN_LEFT := 150.0
const LANE_SPAN_RIGHT := 690.0
## High-lane guide, in the same world y the boss and the flying cow use. Read from
## `A11y` so the drawn line and the spoken lane can never disagree.
const HIGH_LANE_Y := A11y.HIGH_LANE_Y
## Low-lane guide: the flying cow's own flight line, so the two never overlap.
const LOW_LANE_Y := A11y.LOW_LANE_Y

var _cue: Control
var _lane: Control
var _hearts_badge: Control
var _damage_ring: Control
var _font: Font

## Copied from `A11y` every frame so this layer and the audio cues can never
## describe different situations.
var cue_kind := ""
var cue_action := ""
var cue_lane := -1
var cue_eta := -1.0
var cue_stage := "none"
var cue_lane_locked := false
var cue_proximity := -1.0
var cue_counter := false
var damage_flash := 0.0
var hearts := -1
var hearts_max := 5
var challenge := false


func _ready() -> void:
	layer = 12 # Above the HUD (10) and the effects layer; below pause (25).
	process_mode = Node.PROCESS_MODE_ALWAYS
	_font = L10n.font if L10n.font != null else ThemeDB.fallback_font

	_lane = Control.new()
	_lane.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_lane.draw.connect(_draw_lane)
	add_child(_lane)

	_cue = Control.new()
	_cue.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cue.draw.connect(_draw_cue)
	add_child(_cue)

	# Hearts get a SHAPE + BORDER + TEXT distinction, not just a fill colour.
	_hearts_badge = Control.new()
	_hearts_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hearts_badge.position = Vector2(26.0, 512.0)
	_hearts_badge.size = Vector2(220.0, 34.0)
	_hearts_badge.draw.connect(_draw_hearts_badge)
	add_child(_hearts_badge)

	_damage_ring = Control.new()
	_damage_ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_damage_ring.draw.connect(_draw_damage_ring)
	add_child(_damage_ring)

	visible = false
	L10n.language_changed.connect(_on_language_changed)


func _on_language_changed() -> void:
	_font = L10n.font if L10n.font != null else ThemeDB.fallback_font
	sync()


func active() -> bool:
	return A11y.colorblind_active()


## Refresh from the single cue source of truth. Called by `A11y` every frame.
func sync() -> void:
	var on := active()
	visible = on
	if not on:
		return
	cue_kind = A11y.cue_kind
	cue_action = A11y.cue_action
	cue_lane = A11y.cue_lane
	cue_eta = A11y.cue_eta
	cue_stage = A11y.cue_stage
	cue_lane_locked = A11y.cue_lane_locked
	cue_proximity = A11y.cue_proximity
	cue_counter = A11y.cue_counter
	damage_flash = A11y.damage_flash()
	hearts = A11y.observed_hearts()
	hearts_max = A11y.observed_heart_limit()
	challenge = A11y.observed_challenge()
	_lane.queue_redraw()
	_cue.queue_redraw()
	_hearts_badge.queue_redraw()
	_damage_ring.queue_redraw()


# ---------------------------------------------------------------- lane guides
## The line STYLE carries the required posture, independently of colour:
##   high attack  -> DASHED line at head height, plus a crouch (down) glyph
##   low  attack  -> SOLID  line at body height, plus a jump (up) glyph
## A dashed line reads as "go under/through the gaps"; a solid line reads as
## "there is something here to clear". Both remain distinguishable in grayscale
## because dash pattern and position are not colour properties.
func _draw_lane() -> void:
	if cue_stage == "none" or not cue_lane_locked or cue_lane < 0:
		return
	var y := HIGH_LANE_Y if cue_lane == 0 else LOW_LANE_Y
	var dashed := cue_lane == 0
	var color := Color(0.05, 0.05, 0.05, 0.85) if dashed \
		else Color(0.02, 0.02, 0.02, 0.95)
	# A light halo underneath keeps the line legible over both the bright sky and
	# the dark road, so it is never lost against the background.
	var halo := Color(1.0, 1.0, 1.0, 0.75)
	_draw_styled_line(_lane, y, dashed, halo, LINE_W + 3.0)
	_draw_styled_line(_lane, y, dashed, color, LINE_W)
	# The counter is the one cue where jumping is the ATTACK, not the dodge, so its
	# guide is double-stroked: a second parallel line is a shape difference that
	# survives grayscale and cannot be confused with the single hazard lines.
	if cue_counter:
		_draw_styled_line(_lane, y - 9.0, dashed, halo, LINE_W + 2.0)
		_draw_styled_line(_lane, y - 9.0, dashed, color, LINE_W - 1.0)
	# An end marker makes the line's direction unambiguous even in a still frame.
	var marker := "▼" if dashed else "▲"
	_draw_text(_lane, marker, Vector2(LANE_SPAN_RIGHT + 6.0, y - 9.0), 18,
		color, halo)


func _draw_styled_line(canvas: Control, y: float, dashed: bool, color: Color,
		width: float) -> void:
	if not dashed:
		canvas.draw_line(Vector2(LANE_SPAN_LEFT, y), Vector2(LANE_SPAN_RIGHT, y),
			color, width, true)
		return
	var dash := 16.0
	var gap := 10.0
	var x := LANE_SPAN_LEFT
	while x < LANE_SPAN_RIGHT:
		var end := minf(x + dash, LANE_SPAN_RIGHT)
		canvas.draw_line(Vector2(x, y), Vector2(end, y), color, width, true)
		x = end + gap


# ---------------------------------------------------------------- action glyph
## The glyph is the primary non-colour signal: a downward chevron with a bar for
## crouch, an upward chevron for jump. Drawn as geometry, not a font glyph, so it
## renders identically even if the font fails to load.
func _draw_cue() -> void:
	if cue_stage == "none" or cue_action.is_empty():
		return
	var origin := Vector2(560.0, 210.0)
	if cue_action == "crouch":
		_draw_crouch_glyph(origin)
	else:
		_draw_jump_glyph(origin)
	if cue_double_marker():
		# A second contact needs a second action; show it as two chevrons.
		_draw_jump_glyph(origin + Vector2(GLYPH_BOX + 8.0, 0.0))
	# The urgency bar drains as the real contact approaches, so "now" is visible
	# and not only audible.
	var bar := Rect2(origin + Vector2(0.0, GLYPH_BOX + 10.0), Vector2(GLYPH_BOX * 2.0, 8.0))
	_cue.draw_rect(bar, Color(1, 1, 1, 0.65), true)
	_cue.draw_rect(bar, Color(0.05, 0.05, 0.05, 0.9), false, 2.0)
	var frac := clampf(1.0 - cue_eta / PREPARE_WINDOW, 0.0, 1.0)
	_cue.draw_rect(Rect2(bar.position + Vector2(2, 2),
		Vector2(maxf(0.0, (bar.size.x - 4.0) * frac), bar.size.y - 4.0)),
		Color(0.05, 0.05, 0.05, 0.95), true)
	_draw_text(_cue, action_word(), origin + Vector2(0.0, -8.0), 20,
		Color(0.03, 0.03, 0.03), Color(1, 1, 1, 0.9))


const PREPARE_WINDOW := 1.6


func cue_double_marker() -> bool:
	return A11y.cue_double


func action_word() -> String:
	if cue_counter:
		return tr("跳牛反击")
	if cue_action == "crouch":
		return tr("下蹲")
	if cue_double_marker():
		return tr("连跳两次")
	return tr("跳跃")


## Downward chevron over a ground bar: "get low".
func _draw_crouch_glyph(o: Vector2) -> void:
	var ink := Color(0.03, 0.03, 0.03)
	var halo := Color(1, 1, 1, 0.85)
	var chevron := PackedVector2Array([
		o + Vector2(0.0, 2.0), o + Vector2(GLYPH_BOX * 0.5, GLYPH_BOX * 0.62),
		o + Vector2(GLYPH_BOX, 2.0)])
	_cue.draw_polyline(chevron, halo, 9.0, true)
	_cue.draw_polyline(chevron, ink, 5.0, true)
	# The ground bar is what makes this glyph unambiguous at a glance.
	var bar_y := o.y + GLYPH_BOX * 0.92
	_cue.draw_line(Vector2(o.x - 2.0, bar_y), Vector2(o.x + GLYPH_BOX + 2.0, bar_y),
		halo, 8.0, true)
	_cue.draw_line(Vector2(o.x - 2.0, bar_y), Vector2(o.x + GLYPH_BOX + 2.0, bar_y),
		ink, 4.0, true)


## Upward chevron with a lift bar: "get up and over".
func _draw_jump_glyph(o: Vector2) -> void:
	var ink := Color(0.03, 0.03, 0.03)
	var halo := Color(1, 1, 1, 0.85)
	var chevron := PackedVector2Array([
		o + Vector2(0.0, GLYPH_BOX * 0.62), o + Vector2(GLYPH_BOX * 0.5, 2.0),
		o + Vector2(GLYPH_BOX, GLYPH_BOX * 0.62)])
	_cue.draw_polyline(chevron, halo, 9.0, true)
	_cue.draw_polyline(chevron, ink, 5.0, true)
	var bar_y := o.y + GLYPH_BOX * 0.92
	_cue.draw_line(Vector2(o.x - 2.0, bar_y), Vector2(o.x + GLYPH_BOX + 2.0, bar_y),
		halo, 8.0, true)
	_cue.draw_line(Vector2(o.x - 2.0, bar_y), Vector2(o.x + GLYPH_BOX + 2.0, bar_y),
		ink, 4.0, true)


# ---------------------------------------------------------------- hearts
## Hearts already differ by COUNT, but a colour-blind player also needs to read a
## single heart's state without relying on the red fill. Each heart gets a solid
## outline plus a filled/empty interior and a numeric total, so the value is
## readable as text alone.
func _draw_hearts_badge() -> void:
	if not challenge or hearts < 0:
		return
	var ink := Color(0.03, 0.03, 0.03)
	var halo := Color(1, 1, 1, 0.9)
	var text := tr("血量 %d / %d") % [hearts, hearts_max]
	_draw_text(_hearts_badge, text, Vector2(0.0, 16.0), 22, ink, halo)
	# A proportional bar: length is the redundant channel, so the value survives
	# even when the digits are too small to read.
	var track := Rect2(Vector2(0.0, 22.0), Vector2(180.0, 10.0))
	_hearts_badge.draw_rect(track, Color(1, 1, 1, 0.6), true)
	_hearts_badge.draw_rect(track, ink, false, 2.0)
	var frac := clampf(float(hearts) / maxf(1.0, float(hearts_max)), 0.0, 1.0)
	var segments := hearts_max
	var seg_w := (track.size.x - 4.0) / float(segments)
	for i in segments:
		var filled := i < hearts
		var seg := Rect2(track.position + Vector2(2.0 + seg_w * float(i), 2.0),
			Vector2(seg_w - 2.0, track.size.y - 4.0))
		# Filled vs. hollow, not red vs. dark: this survives grayscale.
		_hearts_badge.draw_rect(seg, ink if filled else Color(1, 1, 1, 0.35), true)
		_hearts_badge.draw_rect(seg, ink, false, 1.0)


## A shape-based damage indicator: a thick ring around the screen edge. Distinct
## from the flash alone, which a colour-blind player may not register.
func _draw_damage_ring() -> void:
	if damage_flash <= 0.0:
		return
	var alpha := clampf(damage_flash, 0.0, 1.0) * 0.85
	var view := get_viewport().get_visible_rect().size
	var ink := Color(0.02, 0.02, 0.02, alpha)
	var halo := Color(1, 1, 1, alpha * 0.5)
	for inset in [6.0, 20.0]:
		var rect := Rect2(Vector2(inset, inset),
			view - Vector2(inset * 2.0, inset * 2.0))
		_damage_ring.draw_rect(rect, halo, false, 10.0)
		_damage_ring.draw_rect(rect, ink, false, 6.0)


func _draw_text(canvas: Control, text: String, at: Vector2, size: int, color: Color,
		halo: Color) -> void:
	if _font == null or text.is_empty():
		return
	# Outline first, then the fill: this is the "does it survive a busy
	# background" guarantee, and it is also what keeps the text readable in
	# high-contrast mode.
	canvas.draw_string_outline(_font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size,
		4, halo)
	canvas.draw_string(_font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)
