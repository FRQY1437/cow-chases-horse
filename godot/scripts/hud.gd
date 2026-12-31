class_name Hud
extends CanvasLayer
## Head-up display: records, hearts and independent flying/ground-cow cues.
##
## Built entirely in code (see `UiKit`) and driven by signals rather than polled,
## so it costs nothing on frames where the values do not change.

var _score := 0
var _best := 0
var _best_distance := 0
var _distance := 0
var _speed_kmh := 0
var _last_tier := 0
var _run_mode := 0
var _challenge_difficulty := 0
var _hearts := 3
var _challenge_notice_remaining := 0.0

const HEART_LIMIT := 5
const HEART_SIZE := 30.0
const HEART_GAP := 8.0
const HEART_FILL := Color("#e83c50")

const COW_ARROW_SIZE := Vector2(80, 34)
const COW_ARROW_LEFT := 8.0
# At logical 800x600 this centres on y=445, beside the ground cow's body.
const COW_ARROW_BOTTOM := 138.0
const COW_ARROW_FILL := Color("#ed7041")
const COW_ARROW_OUTLINE := Color("#44252b")

var mode_label: Label
var heart_row: Control
var heart_icons: Array[Control] = []
var boss_label: Label
## Boss ground-cow cue, separate from the original right-hand flying-cow cue.
var cow_arrow: Control
var cow_warning: Label
var challenge_notice: Label
var score_label: Label
var best_label: Label
var best_distance_label: Label
var distance_label: Label
var speed_label: Label
var tier_pop: Label
var invincible_status: Label
var fake_cactus_status: Label
var countdown: Label
var _last_count := 0
var controls_hint: Label

## Inbound-hazard warning. Deliberately a small, quiet cue near the player rather
## than a big centre banner: it must inform, not take over the screen or make the
## decision for the player.
var inbound: Label
var _inbound_kind := -1
var _inbound_shown := false
var _inbound_source := ""
## Death-beat readouts: what killed the player, and where contact happened.
var death_cause: Label
var contact_mark: Control


func _ready() -> void:
	layer = 10
	_build()
	A11y.colorblind_changed.connect(_refresh_palette)
	_refresh_palette(SaveData.colorblind_mode)
	PadInput.prompts_changed.connect(_refresh_controls_hint)
	L10n.language_changed.connect(_refresh_language)
	_refresh_language()
	Events.score_changed.connect(_on_score)
	Events.speed_changed.connect(_on_speed)
	Events.records_changed.connect(_on_records_changed)
	_on_records_changed(SaveData.best_score, SaveData.best_distance_meters)
	Events.distance_changed.connect(_on_distance)
	Events.distance_speed_tier_changed.connect(_on_distance_speed_tier)
	Events.hazard_warning.connect(_on_hazard_warning)


func _refresh_palette(_mode: int) -> void:
	for label in [best_label, best_distance_label, tier_pop, invincible_status,
			fake_cactus_status, countdown, boss_label, inbound]:
		label.add_theme_color_override("font_color", Palette.UI_ACCENT)
	for label in [controls_hint, distance_label, speed_label]:
		label.add_theme_color_override("font_color", Palette.UI_TEXT_DIM)
	mode_label.add_theme_color_override("font_color",
		Palette.UI_ACCENT if _run_mode == 1 else Palette.UI_TEXT_DIM)
	challenge_notice.add_theme_color_override("font_color", Palette.UI_TEXT)
	death_cause.add_theme_color_override("font_color", Palette.UI_DANGER)
	for icon in heart_icons:
		icon.queue_redraw()
	cow_arrow.queue_redraw()
	contact_mark.queue_redraw()


func _refresh_language() -> void:
	# Never call set_run_mode here: it clears Boss/notice/cow presentation clocks.
	_refresh_controls_hint()
	_on_records_changed(_best, _best_distance)
	_on_distance(_distance)
	if mode_label != null:
		# Same source as `set_run_mode`: the caption is rebuilt through one function
		# so a language switch cannot reintroduce a heart count in the corner.
		L10n.bind_text(mode_label, _mode_text())
	if boss_label != null and _run_mode == 1:
		var game := get_parent()
		if game != null and game.get("challenge_won") == true:
			boss_label.text = tr("诺米已获救！挑战成功")
		elif game != null:
			var encounter := game.get("boss") as Node
			if encounter != null and encounter.has_method("status_text"):
				# Read-only even when the Boss is paused. Do not republish ETA or
				# change any visibility/timer state merely to switch a language.
				boss_label.text = String(encounter.call("status_text"))
				if cow_warning.visible:
					cow_warning.text = String(encounter.call("cow_warning_text"))


func _refresh_controls_hint() -> void:
	if controls_hint != null:
		var game := get_parent()
		controls_hint.visible = not (game != null and game.has_method("is_cutscene_locked")
			and game.call("is_cutscene_locked"))
		controls_hint.text = PadInput.hint("run")


func _build() -> void:
	var root := Control.new()
	root.name = "HudRoot"
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	controls_hint = UiKit.make_outlined_label("", 14, Palette.UI_TEXT_DIM)
	root.add_child(controls_hint)
	controls_hint.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	controls_hint.offset_left = -548.0
	controls_hint.offset_right = -20.0
	controls_hint.offset_top = -40.0
	controls_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	controls_hint.offset_bottom = -5.0
	controls_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	controls_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE

	# ---- score (top-left) ----
	score_label = UiKit.make_outlined_label("0", 40)
	score_label.position = Vector2(26, 18)
	UiKit.apply_bold(score_label)
	root.add_child(score_label)

	# ---- saved records (top-right) ----
	best_label = UiKit.make_outlined_label("最高分  0", 16, Palette.UI_ACCENT)
	best_label.position = Vector2(548, 52)
	best_label.size = Vector2(220, 22)
	best_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	root.add_child(best_label)
	best_distance_label = UiKit.make_outlined_label("最高米数  0 米", 16,
		Palette.UI_ACCENT)
	best_distance_label.position = Vector2(548, 74)
	best_distance_label.size = Vector2(220, 22)
	best_distance_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	root.add_child(best_distance_label)

	# ---- distance (top-centre) ----
	distance_label = UiKit.make_outlined_label("0 米", 20, Palette.UI_TEXT_DIM)
	distance_label.position = Vector2(340, 24)
	distance_label.size = Vector2(120, 30)
	distance_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root.add_child(distance_label)

	# ---- speed (top-right) ----
	speed_label = UiKit.make_outlined_label("0 km/h", 20, Palette.UI_TEXT_DIM)
	speed_label.position = Vector2(600, 18)
	speed_label.size = Vector2(168, 28)
	speed_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	UiKit.apply_bold(speed_label)
	root.add_child(speed_label)

	tier_pop = UiKit.make_outlined_label("", 22, Palette.UI_ACCENT)
	tier_pop.position = Vector2(548, 100)
	tier_pop.size = Vector2(220, 26)
	tier_pop.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	root.add_child(tier_pop)
	tier_pop.modulate.a = 0.0

	invincible_status = UiKit.make_outlined_label("无敌", 16, Palette.UI_ACCENT)
	invincible_status.position = Vector2(548, 128)
	invincible_status.size = Vector2(220, 24)
	invincible_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	invincible_status.clip_text = true
	invincible_status.visible = false
	root.add_child(invincible_status)

	fake_cactus_status = UiKit.make_outlined_label("伪人掌替换 ON", 16,
		Palette.UI_ACCENT)
	fake_cactus_status.position = Vector2(548, 150)
	fake_cactus_status.size = Vector2(220, 44)
	fake_cactus_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	fake_cactus_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	fake_cactus_status.visible = false
	root.add_child(fake_cactus_status)

	# Chaser/cactus callouts are intentionally omitted. Only flying cows get the
	# inbound cue below.
	# ---- countdown, shown during the pre-run beat ----
	countdown = UiKit.make_outlined_label("", 96, Palette.UI_ACCENT)
	countdown.position = Vector2(360, 220)
	countdown.visible = false
	root.add_child(countdown)

	# ---- inbound hazard cue ----
	# Sits just above the horse, so it is read without looking away from the lane.
	inbound = UiKit.make_outlined_label("", 22, Palette.UI_ACCENT)
	inbound.position = Vector2(300, 352)
	inbound.visible = false
	root.add_child(inbound)

	# ---- challenge readouts: reserved sky space, well above the horse/lane ----
	mode_label = UiKit.make_outlined_label("无尽模式", 16, Palette.UI_TEXT_DIM)
	mode_label.position = Vector2(26, 72)
	mode_label.size = Vector2(265, 26)
	mode_label.clip_text = true
	mode_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(mode_label)

	# Screen-space hearts: bottom anchors, not a fixed y=600 or world position.
	# Each filled heart is independently visible; there are no empty slots/counts.
	heart_row = Control.new()
	heart_row.name = "HeartRow"
	heart_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(heart_row)
	heart_row.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	heart_row.offset_left = 26.0
	heart_row.offset_top = -28.0 - HEART_SIZE
	heart_row.offset_right = 26.0 + HEART_LIMIT * HEART_SIZE + (HEART_LIMIT - 1) * HEART_GAP
	heart_row.offset_bottom = -28.0
	for index in HEART_LIMIT:
		var icon := Control.new()
		icon.name = "Heart%d" % (index + 1)
		icon.position = Vector2(index * (HEART_SIZE + HEART_GAP), 0.0)
		icon.size = Vector2(HEART_SIZE, HEART_SIZE)
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icon.draw.connect(_draw_heart_icon.bind(icon))
		heart_row.add_child(icon)
		heart_icons.append(icon)

	boss_label = UiKit.make_outlined_label("", 19, Palette.UI_ACCENT)
	boss_label.position = Vector2(26, 108)
	boss_label.size = Vector2(470, 58)
	boss_label.add_theme_font_size_override("font_size", 17)
	boss_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	boss_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(boss_label)

	# A small screen-space arrow points RIGHT, the ground cow's approach from
	# the left. The game supplies the complete ETA; this HUD never runs a clock.
	# No top-of-screen red panel or cow-name text accompanies this cue.
	cow_arrow = Control.new()
	cow_arrow.name = "CowArrow"
	cow_arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cow_arrow.visible = false
	cow_arrow.draw.connect(_draw_cow_arrow)
	root.add_child(cow_arrow)
	cow_arrow.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	cow_arrow.offset_left = COW_ARROW_LEFT
	cow_arrow.offset_top = -COW_ARROW_BOTTOM - COW_ARROW_SIZE.y
	cow_arrow.offset_right = COW_ARROW_LEFT + COW_ARROW_SIZE.x
	cow_arrow.offset_bottom = -COW_ARROW_BOTTOM

	# Retain the public Label for existing set_boss_status callers, now INSIDE
	# the vector silhouette rather than an independent boxed warning.
	cow_warning = UiKit.make_outlined_label("", 16, Color("#fff4df"))
	cow_warning.name = "CowWarning"
	cow_warning.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	cow_warning.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	cow_warning.add_theme_constant_override("outline_size", 2)
	cow_warning.add_theme_color_override("font_outline_color", COW_ARROW_OUTLINE)
	cow_warning.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cow_warning.visible = false
	cow_arrow.add_child(cow_warning)
	cow_warning.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	cow_warning.offset_left = 2.0
	cow_warning.offset_right = -12.0

	challenge_notice = UiKit.make_outlined_label("", 19, Palette.UI_TEXT)
	challenge_notice.position = Vector2(26, 250)
	challenge_notice.size = Vector2(490, 58)
	challenge_notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	challenge_notice.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(challenge_notice)

	# ---- death beat ----
	# Cause text sits high and left, clear of the lane where the contact happened,
	# so reading it does not hide what it is talking about.
	death_cause = UiKit.make_outlined_label("", 24, Palette.UI_DANGER)
	death_cause.position = Vector2(26, 96)
	death_cause.size = Vector2(490, 68)
	death_cause.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	death_cause.mouse_filter = Control.MOUSE_FILTER_IGNORE
	death_cause.visible = false
	root.add_child(death_cause)

	# A ring drawn on the point of contact. Filled with a soft ring so it reads as
	# "here" without obscuring the sprite underneath.
	contact_mark = Control.new()
	contact_mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	contact_mark.visible = false
	contact_mark.draw.connect(_draw_contact)
	root.add_child(contact_mark)
	set_run_mode(_run_mode, _hearts)


## Clockwise right-pointing silhouette in the arrow's fixed 80x34 local space.
## Exposed as geometry for regression tests; drawing and assertions share it.
func cow_arrow_points() -> PackedVector2Array:
	return PackedVector2Array([
		Vector2(2, 6), Vector2(59, 6), Vector2(59, 2), Vector2(78, 17),
		Vector2(59, 32), Vector2(59, 28), Vector2(2, 28)])


func _draw_cow_arrow() -> void:
	var points := cow_arrow_points()
	var active := A11y.colorblind_active()
	cow_arrow.draw_colored_polygon(points, Palette.UI_DANGER if active else COW_ARROW_FILL)
	points.append(points[0])
	cow_arrow.draw_polyline(points, Palette.COW_DARK if active else COW_ARROW_OUTLINE,
		3.2 if active else 2.4, true)
	cow_arrow.draw_line(Vector2(5, 8), Vector2(55, 8),
		Palette.COW_DARK if active else Color("#ffb67a"), 1.0, true)


func _draw_heart_icon(icon: Control) -> void:
	# A filled vector silhouette, independent of fonts/Unicode or image assets.
	var points := PackedVector2Array([
		Vector2(15, 7), Vector2(13.5, 4.5), Vector2(11, 2.7), Vector2(8, 2),
		Vector2(5.1, 2.6), Vector2(2.8, 4.4), Vector2(1.6, 7), Vector2(1.5, 10),
		Vector2(2.2, 13), Vector2(4, 16), Vector2(7, 19.5), Vector2(11, 24),
		Vector2(15, 28), Vector2(19, 24), Vector2(23, 19.5), Vector2(26, 16),
		Vector2(27.8, 13), Vector2(28.5, 10), Vector2(28.4, 7), Vector2(27.2, 4.4),
		Vector2(24.9, 2.6), Vector2(22, 2), Vector2(19, 2.7), Vector2(16.5, 4.5)])
	var active := A11y.colorblind_active()
	icon.draw_colored_polygon(points, Palette.UI_DANGER if active else HEART_FILL)
	points.append(points[0])
	icon.draw_polyline(points, Palette.COW_DARK if active else Color("#702030"), 2.0, true)
	icon.draw_polyline(PackedVector2Array([
		Vector2(4.5, 8), Vector2(5.5, 5.7), Vector2(7.8, 4.7), Vector2(10, 5.2)]),
		Palette.COW_DARK if active else Color("#ffb5b6"), 1.3, true)


func set_run_mode(mode: int, hearts: int = 3, difficulty: int = 0) -> void:
	_run_mode = 1 if mode == 1 else 0
	_challenge_difficulty = 1 if difficulty == 1 else 0
	_hearts = clampi(hearts, 0, HEART_LIMIT)
	_challenge_notice_remaining = 0.0
	if mode_label == null:
		return
	var challenge := _run_mode == 1
	# Challenge never writes these endless records; do not suggest otherwise.
	best_label.visible = not challenge
	best_distance_label.visible = not challenge
	L10n.bind_text(mode_label, _mode_text())
	mode_label.add_theme_color_override("font_color",
		Palette.UI_ACCENT if challenge else Palette.UI_TEXT_DIM)
	mode_label.visible = true
	set_hearts(_hearts)
	boss_label.text = ""
	boss_label.visible = false
	_clear_cow_arrow()
	L10n.bind_text(challenge_notice, "")
	challenge_notice.visible = false
	challenge_notice.modulate.a = 1.0


## The top-left mode caption.
##
## It used to carry a heart COUNT written as text ("挑战 · 硬核 · 1 心"). That was
## the yellow number-as-health readout the brief asks to remove: health is shown by
## the heart silhouettes at the bottom of the screen, and repeating it as a numeral
## in the corner was both redundant and the only place a heart count appeared as
## text. The caption now names the MODE only, and never states a count.
##
## The rule is safe and explicit: nothing here may contain a heart count, in any
## language. `tests/hearts_hud_regression.gd` asserts the caption is count-free.
func _mode_text() -> String:
	if _run_mode == 1:
		return "挑战 · 硬核" if _challenge_difficulty == 1 else "挑战 · 休闲"
	return "无尽模式"


func set_hearts(value: int) -> void:
	var previous := _hearts
	_hearts = clampi(value, 0, HEART_LIMIT)
	if heart_row == null:
		return
	var challenge := _run_mode == 1
	heart_row.visible = challenge and _hearts > 0
	for index in heart_icons.size():
		heart_icons[index].visible = challenge and index < _hearts
	# The DISPLAY follows the same rule as the value: a lost heart pops and fades
	# out where it was, a gained heart pops in where it appears. Previously the row
	# only toggled visibility, so losing or regaining a heart was a single-frame
	# jump with no read at all.
	if _hearts < previous:
		_animate_heart_change(previous - 1, false)
	elif _hearts > previous:
		_animate_heart_change(_hearts - 1, true)


## Play the gain animation for the heart that has just been added. Called by the
## game when a milestone actually granted a heart (a heal at full health must not
## claim one), so the visual and the reward always agree.
func animate_heart_gain(_value: int) -> void:
	if heart_row == null or _run_mode != 1:
		return
	_animate_heart_change(_hearts - 1, true)


## A short pop on ONE icon. Purely presentational: it never changes which icons
## are visible, so it cannot desync from the value.
func _animate_heart_change(index: int, gained: bool) -> void:
	if heart_row == null or index < 0 or index >= heart_icons.size():
		return
	var icon := heart_icons[index]
	if not icon.visible:
		return
	icon.pivot_offset = icon.size * 0.5
	if gained:
		icon.scale = Vector2(1.55, 1.55)
		icon.modulate = Color.WHITE if A11y.colorblind_active() else Color(1.35, 1.25, 1.1, 1.0)
	else:
		icon.scale = Vector2(0.55, 0.55)
		icon.modulate = Color(0.65, 0.65, 0.65) if A11y.colorblind_active() else Color(1.4, 0.5, 0.5, 1.0)
	var pulse := icon.create_tween().set_parallel(true)
	pulse.tween_property(icon, "scale", Vector2.ONE, 0.22) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	pulse.tween_property(icon, "modulate", Color.WHITE, 0.22)


func visible_heart_count() -> int:
	var count := 0
	for icon in heart_icons:
		if icon.is_visible_in_tree():
			count += 1
	return count


func set_boss_status(text: String, cow_text: String = "") -> void:
	if boss_label == null:
		return
	if _run_mode != 1:
		_clear_cow_arrow()
		return
	boss_label.text = text
	boss_label.visible = not text.is_empty()
	cow_warning.text = cow_text
	var has_eta := not cow_text.is_empty()
	cow_warning.visible = has_eta
	cow_arrow.visible = has_eta


## Read the last game-supplied ETA without advancing it. -1 means no active ETA.
func cow_arrow_seconds() -> float:
	if cow_warning == null or cow_arrow == null or not cow_arrow.visible:
		return -1.0
	var number := cow_warning.text.strip_edges().trim_suffix("s")
	return maxf(0.0, number.to_float()) if number.is_valid_float() else -1.0


func _clear_cow_arrow() -> void:
	if cow_arrow != null:
		cow_arrow.visible = false
	if cow_warning != null:
		cow_warning.text = ""
		cow_warning.visible = false


func show_challenge_notice(text: String, duration: float = 2.0) -> void:
	if challenge_notice == null or _run_mode != 1:
		return
	_challenge_notice_remaining = maxf(0.0, duration)
	L10n.bind_text(challenge_notice, text)
	challenge_notice.modulate.a = 1.0
	challenge_notice.visible = not text.is_empty() and _challenge_notice_remaining > 0.0


func set_invincible_active(active: bool) -> void:
	if invincible_status != null:
		invincible_status.visible = active


func set_fake_cactus_cheat_active(active: bool) -> void:
	if fake_cactus_status != null:
		fake_cactus_status.visible = active


func _draw_contact() -> void:
	if contact_mark == null or not contact_mark.visible:
		return
	var c := contact_mark.size * 0.5
	var r := contact_mark.size.x * 0.5
	contact_mark.draw_arc(c, r, 0.0, TAU, 40, Palette.UI_DANGER, 3.0, true)
	contact_mark.draw_arc(c, r * 0.55, 0.0, TAU, 32,
		Color(Palette.UI_DANGER.r, Palette.UI_DANGER.g, Palette.UI_DANGER.b, 0.55),
		2.0, true)


## Show what is coming and how soon -- type + direction + urgency.
##
## It deliberately does NOT tell the player which key to press. A flying cow does
## not automatically mean "crouch now": the chasing cow sweeps through at its own
## cadence and a cactus may be arriving alongside, so naming an action here would
## be an unverified decision made on the player's behalf. The cue states the
## threat and its proximity; the read is the player's.
##
## `eta` is seconds until the threat's leading edge meets the player's box.
## `urgency` (0..1) drives opacity so proximity reads without a number.
## `source` is "queued" (planned, still off-screen) or "live" (in the world).
func _on_hazard_warning(kind: int, eta: float, urgency: float,
		source: String) -> void:
	# Keep cactus encounters readable without coaching them: the player asked to
	# remove cactus callouts, while retaining the less obvious flying-cow cue.
	if kind != Obstacle.Kind.FLYING_COW or eta > 1.6:
		if _inbound_shown:
			_inbound_shown = false
			inbound.visible = false
		_inbound_kind = -1
		return

	# Hazards always charge in from the right, so the arrow is honest at every
	# speed and in both stages (queued and live).
	var arrow := "▶ 仙人掌" if kind == 0 else "▶ 飞牛"
	if kind != _inbound_kind or _inbound_source != source:
		_inbound_kind = kind
		_inbound_source = source
		L10n.bind_text(inbound, arrow)
		inbound.add_theme_color_override("font_color",
			Palette.UI_ACCENT if kind == 0 else Palette.UI_DANGER)
	inbound.visible = true
	_inbound_shown = true
	# Closeness reads through opacity. A live threat is already on screen, so it
	# starts a little brighter than a queued one at the same eta.
	var base := 0.35 if source == "queued" else 0.55
	inbound.modulate.a = clampf(lerpf(base, 1.0, clampf(urgency, 0.0, 1.0)),
		0.0, 1.0)


## Clear both cow cues. Called on reset so a finished run cannot leave a stale
## warning/countdown on screen (reproduced defect R4).
func clear_warning() -> void:
	_inbound_shown = false
	_inbound_kind = -1
	_inbound_source = ""
	inbound.visible = false
	_clear_cow_arrow()


# ---------------------------------------------------------------- death beat
## Show WHY the run ended and WHERE the contact happened, during the death freeze.
##
## The results panel used to appear on the same frame as the death, covering the
## collision that caused it -- so the player was told "you hit a cactus" while the
## cactus itself was hidden behind the panel. This marks the actual spot instead of
## describing it, and deliberately does NOT diagnose the mistake ("jumped too
## early"): the game does not know that, and asserting it without evidence would be
## guesswork dressed up as feedback.
func show_death_cause(reason: StringName, world_pos: Vector2) -> void:
	if death_cause == null:
		return
	L10n.bind_text(death_cause, _death_cause_text(reason))
	death_cause.position = Vector2(26, 188 if _run_mode == 1 else 96)
	_clear_cow_arrow()
	if _run_mode == 1:
		challenge_notice.visible = false
		_challenge_notice_remaining = 0.0
	death_cause.visible = true
	death_cause.modulate.a = 1.0
	# Convert the world point to screen space so the ring lands on the contact.
	var vp := get_viewport()
	var screen_pos := world_pos
	if vp != null:
		screen_pos = vp.get_canvas_transform() * world_pos
	_mark_contact(screen_pos)


func clear_death_cause() -> void:
	_clear_cow_arrow()
	if death_cause != null:
		death_cause.visible = false
	if contact_mark != null:
		contact_mark.visible = false


func _death_cause_text(reason: StringName) -> String:
	match reason:
		&"cactus":
			return "★ 撞上仙人掌"
		&"flying_cow":
			return "★ 撞上飞牛"
		&"boss_feather":
			return "★ 被诺米的鹅毛击中"
		&"boss_head":
			return "★ 撞上诺米的头部"
		&"boss_dive":
			return "★ 被诺米俯冲撞中"
		&"hearts_empty":
			return "★ 剩余心数耗尽"
		_:
			return "★ 被奶牛追上"


## A ring around the point of contact. Drawn only during the death beat, never
## during normal play, so it cannot be used as a hitbox readout.
func _mark_contact(screen_pos: Vector2) -> void:
	if contact_mark == null:
		return
	contact_mark.position = screen_pos - Vector2(CONTACT_R, CONTACT_R)
	contact_mark.size = Vector2(CONTACT_R * 2.0, CONTACT_R * 2.0)
	contact_mark.visible = true

const CONTACT_R := 26.0


## Update the countdown ticker. Called by the game controller each frame while
## the run is starting, so the number, the scale pop and the label all live in
## one place.
func set_countdown(t: float) -> void:
	var n := int(ceil(t))
	if n <= 0:
		countdown.visible = false
		return
	countdown.visible = true
	countdown.text = str(n)
	# re-pop on each new number
	if n != _last_count:
		_last_count = n
		countdown.scale = Vector2(1.35, 1.35)
		countdown.pivot_offset = countdown.size * 0.5
	countdown.scale = countdown.scale.lerp(Vector2.ONE, 0.16)
	# also drives the speed-line effect so the start feels punchy
	Events.request_shake.emit(0.0, 0.0)


func _pulse_value(label: Control, scale_factor: float, duration: float) -> void:
	if label == null:
		return
	label.pivot_offset = label.size * 0.5
	label.scale = Vector2.ONE * scale_factor
	var pulse := label.create_tween()
	pulse.tween_property(label, "scale", Vector2.ONE, duration) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _on_score(score: int, best: int) -> void:
	if score != _score:
		_score = score
		score_label.text = str(score)
		# Score advances every physics tick; pulse at a readable cadence, not on
		# every frame, so the motion stays subtle instead of vibrating.
		if score > 0 and score % 60 == 0:
			_pulse_value(score_label, 1.08, 0.16)
	if best != _best:
		_on_records_changed(best, _best_distance)


func _on_records_changed(best_score: int, best_distance_meters: int) -> void:
	_best = best_score
	_best_distance = best_distance_meters
	if best_label != null:
		L10n.bind_text(best_label, "最高分  %d", [_best])
	if best_distance_label != null:
		L10n.bind_text(best_distance_label, "最高米数  %d 米", [_best_distance])


func _on_speed(speed: float, _tier: int) -> void:
	var speed_kmh := int(speed * 0.12)
	if speed_kmh != _speed_kmh or not speed_label.has_meta("l10n_source"):
		_speed_kmh = speed_kmh
		L10n.bind_text(speed_label, "%d km/h", [_speed_kmh])
		_pulse_value(speed_label, 1.055, 0.14)


func _on_distance(meters: int) -> void:
	_distance = meters
	if distance_label == null:
		return
	var text := tr("%d 米") % meters
	if text != distance_label.text:
		distance_label.text = text


func _on_distance_speed_tier(tier: int) -> void:
	# Runs reset to tier 1; avoid a stale higher tier suppressing later popups.
	if tier < _last_tier:
		_last_tier = tier
		return
	if tier > _last_tier and tier > 1:
		_last_tier = tier
		_pop_tier(tier)


func _process(delta: float) -> void:
	tier_pop.modulate.a = maxf(0.0, tier_pop.modulate.a - delta * 0.6)
	# Game inherits PROCESS_MODE_ALWAYS so settings work while paused. Explicitly
	# freeze the gameplay notice clock instead of using a wall-clock timer/tween.
	if _challenge_notice_remaining > 0.0 and not get_tree().paused:
		_challenge_notice_remaining = maxf(0.0, _challenge_notice_remaining - delta)
		challenge_notice.modulate.a = minf(1.0, _challenge_notice_remaining / 0.25)
		if _challenge_notice_remaining <= 0.0:
			challenge_notice.visible = false


func _pop_tier(tier: int) -> void:
	L10n.bind_text(tier_pop, "速度提升  LV.%d", [tier - 1])
	tier_pop.modulate.a = 1.0
	_pulse_value(tier_pop, 1.16, 0.22)
	Audio.play_sfx(&"button", -6.0)
