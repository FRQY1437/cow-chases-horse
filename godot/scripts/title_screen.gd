extends CanvasLayer
## Full-screen menu with a continuously animated horse-and-cow chase.

signal start_requested # Kept for older callers; menu buttons no longer emit it.
signal mode_selected(mode: int)
signal challenge_difficulty_selected(difficulty: int)
signal settings_closed
signal planet_star_requested(id: int)

# The game's decorative title keeps its original yellow independently of the
# accessibility accent palette; gameplay cues still use the active preset.
const TITLE_COLOR := Color("#ffd45e")
const TITLE_SHADOW_COLOR := Color(0.04, 0.07, 0.12, 0.95)
const TITLE_SHADOW_OFFSET_X := 2
const TITLE_SHADOW_OFFSET_Y := 4

## Shared geometry for the side-by-side mode/difficulty cards.
##
## Both cards in a row must have IDENTICAL internal metrics, or their rows drift.
## `custom_minimum_size` is a FLOOR, not a cap: the two buttons measured 61 px and
## 58 px of their own content height (different text pushed different font
## metrics), so pinning them to 58 left the taller one at 61 and its description
## still started 3 px lower. This value sits above both measured content floors, so
## both buttons resolve to exactly this height in every language.
const MODE_CHOICE_BUTTON_HEIGHT := 64.0
## Lines reserved for a card's description. Reserving the same count in every card
## stops a longer translation from changing one card's height and skewing the row.
const MODE_CHOICE_DESC_LINES := 3
const MODE_CHOICE_DESC_LINE_HEIGHT := 28.0

## Authored samples only: preview never creates a run or a fake gameplay hazard.
const A11Y_PREVIEW_IDS := ["instructions", "jump", "crouch", "counter", "damage", "death"]
const A11Y_PREVIEW_LABELS := ["操作说明", "跳跃提示", "下蹲提示", "反击提示", "受伤提示", "死亡提示"]
const A11Y_PREVIEW_INSTRUCTION := "试听不会开始游戏或修改设置。预备提示表示危险将至；行动提示表示现在跳跃、下蹲或反击。行动口令只播放声音；手柄震动仅用于受伤、死亡及其试听。开启视盲模式时背景音乐关闭。"


## Speaker button for the end of the volume rows.
##
## WHY A DRAWN ICON AND NOT A TEXT GLYPH: the game ships no icon font and the six
## UI languages include CJK, so a "🔇" emoji or a dingbat would render as a tofu box
## in at least one language. The speaker is therefore drawn from primitives, exactly
## like the accessibility earcons, so it is identical in every locale.
##
## The button is a plain `Button` whose own drawing is replaced, so it keeps the
## existing hover/press/focus-ring behaviour, keyboard and joypad focus, and the
## `UiKit.apply_focus_style` treatment the other settings controls get.
class SpeakerButton extends Button:
	## True while the output is muted: the icon gains a slash and dims.
	var muted := false:
		set(value):
			muted = value
			queue_redraw()

	func _init() -> void:
		flat = true
		focus_mode = Control.FOCUS_ALL
		# Keep an aligned hit target for each row's icon.
		custom_minimum_size = Vector2(38.0, UiKit.ROW_CONTROL_HEIGHT)
		size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		# The icon is the entire control, so its hover/press state must not be
		# overdrawn by a theme label the way a text button's background is.
		add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		add_theme_stylebox_override("hover", StyleBoxEmpty.new())
		add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
		add_theme_stylebox_override("focus", StyleBoxEmpty.new())

	func _draw() -> void:
		var center := size * 0.5
		var ink: Color = Palette.UI_TEXT if not muted else Palette.UI_TEXT_DIM
		# Speaker body: a small trapezoid cone plus its box, drawn to the LEFT of
		# centre so the sound arcs have room on the right.
		var body := PackedVector2Array([
			center + Vector2(-11.0, -4.0),
			center + Vector2(-5.0, -4.0),
			center + Vector2(1.0, -10.0),
			center + Vector2(1.0, 10.0),
			center + Vector2(-5.0, 4.0),
			center + Vector2(-11.0, 4.0),
		])
		draw_colored_polygon(body, ink)
		body.append(body[0])
		draw_polyline(body, ink.darkened(0.35), 1.6, true)
		if muted:
			# A slash across the cone reads as "silent" without needing an emoji.
			draw_line(center + Vector2(-13.0, -11.0), center + Vector2(13.0, 11.0),
				Color(0.93, 0.30, 0.30), 3.2, true)
			return
		# Two sound arcs, sized to fit the 40 px control in every language.
		for i in 2:
			var radius := 5.5 + i * 4.5
			draw_arc(center + Vector2(2.0, 0.0), radius, -PI * 0.42, PI * 0.42,
				14, ink, 2.4, true)


class OrbitStar extends Button:
	var dialogue_id: int
	var radii: Vector2
	var inclination: float
	var phase: float
	var angular_speed: float

	func configure(id: int, orbit_seed: int) -> void:
		dialogue_id = id
		name = "DialogueStar_%02d" % id
		size = Vector2(30.0, 30.0)
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		for style in ["normal", "hover", "pressed", "focus"]:
			add_theme_stylebox_override(style, StyleBoxEmpty.new())
		mouse_entered.connect(queue_redraw)
		mouse_exited.connect(queue_redraw)
		set_meta("a11y_label", "伪人掌星球")
		set_meta("a11y_value", CactusDialogue.LINES[id])

		var rng := RandomNumberGenerator.new()
		rng.seed = orbit_seed
		radii = Vector2(114.0 + 13.0 * id + rng.randf_range(-3.0, 3.0),
			54.0 + 5.0 * id + rng.randf_range(-1.0, 1.0))
		inclination = rng.randf_range(-0.08, 0.08)
		phase = rng.randf_range(0.0, TAU)
		angular_speed = rng.randf_range(0.095, 0.19) * (-1.0 if rng.randf() < 0.5 else 1.0)
		update_position(0.0)

	func update_position(time: float) -> void:
		var angle := phase + time * angular_speed
		var offset := Vector2(cos(angle) * radii.x, sin(angle) * radii.y)
		position = SkyBackdrop.SUN_POSITION + offset.rotated(inclination) - size * 0.5

	func _draw() -> void:
		var center := size * 0.5
		var radius := 8.3 if is_hovered() else 6.4
		var points := PackedVector2Array()
		draw_circle(center, radius + 3.2, Color(0.83, 0.95, 1.0, 0.22), true, -1.0, true)
		for i in 8:
			var corner := radius if i % 2 == 0 else radius * 0.30
			points.append(center + Vector2.from_angle(float(i) * TAU / 8.0) * corner)
		draw_colored_polygon(points, Color("#f1fbff"))
		points.append(points[0])
		draw_polyline(points, Color("#465875"), 1.2, true)



var _t := 0.0
var _horse_frames: Array[Texture2D] = []
var _cow_frames: Array[Texture2D] = []

## The runners clear the right edge before the mode card opens.
enum Intro { IDLE, RUNNING, DONE }
const INTRO_RUN_SECONDS := 0.72
const INTRO_COW_OFFSET := 92.0
const HORSE_IDLE_X := 430.0
const COW_IDLE_X := 0.0
var _intro: Intro = Intro.IDLE
var _intro_elapsed := 0.0
var _intro_horse_from := HORSE_IDLE_X
var _intro_cow_from := COW_IDLE_X
var _run_anim := 0.0

var _horse_home := Vector2(HORSE_IDLE_X, 323)
var _cow_home := Vector2(COW_IDLE_X, 323)
var horse: TextureRect
var cow: TextureRect
var cow_details: Node2D
var best: Label
var hint: Label
var build: Label
var main_menu: VBoxContainer
var start_button: Button
var settings_button: Button
var quit_button: Button
var mode_back_button: Button
var mode_note: Label
var challenge_description: Label
var settings_note: Label
var _mode_origin_focus: Control
var _settings_origin_focus: Control
var settings_overlay: Control
var mode_overlay: Control
var endless_button: Button
var challenge_button: Button
var challenge_difficulty_overlay: Control
var casual_button: Button
var hardcore_button: Button
var hardcore_lock_icon: Control
var _casual_desc: Label
var _hardcore_desc: Label
var difficulty_back_button: Button
var hardcore_status: Label
var master_volume_slider: HSlider
var master_volume_value: Label
var music_volume_slider: HSlider
var music_volume_value: Label
var sfx_volume_slider: HSlider
var sfx_volume_value: Label
## One small speaker button per audio row.
##
## ORDER IS PART OF THE REQUIREMENT: every volume row reads
##     label  ->  small button  ->  slider
## so the button that silences a channel sits immediately next to the text that
## names the channel, before the level control. The value readout stays at the far
## right of the row, where it cannot push the button around.
##
## The button is deliberately SMALL (40 px, one row tall) and its label is never
## drawn as text, so a long translation of the row label cannot widen or break it.
## Focus is a real Control focus, so controller up/down walks the rows exactly as
## it did before.
var master_mute_button: Button
var music_mute_button: Button
var sfx_mute_button: Button
var language_option: OptionButton
var _title_label: Label
var window_mode_option: OptionButton
var resolution_option: OptionButton
var auto_pause_check: CheckBox
var settings_back_button: Button
## Accessibility entry and rows. The settings card holds a single button; the rows
## themselves live in a second-level menu, because there are now seven of them and
## inlining them pushed the audio rows and the back button off the card.
##
## The two modes stay independent of the audio rows above them: colour-blind mode
## is a rendering preset and screen-reader mode is a narration channel, and each
## persists to its own file so enabling one never disturbs the other.
var a11y_button: Button
var a11y_summary_label: Label
var a11y_menu_overlay: Control
var a11y_menu_back_button: Button
var colorblind_option: OptionButton
var _colorblind_preview: Control
var screen_reader_check: CheckBox
var haptics_check: CheckBox
var haptics_strength_slider: HSlider
var haptics_strength_value: Label
var a11y_preview_option: OptionButton
var a11y_preview_play_button: Button
var a11y_preview_stop_button: Button
var a11y_preview_notice: Label
var _a11y_preview_prepared := false
var earcons_check: CheckBox
var speech_rate_slider: HSlider
var speech_voice_option: OptionButton
var status_key_button: Button
var a11y_status_label: Label
var _a11y_menu_card: Control
var _a11y_origin_focus: Control
var _menu_root: Control
## The chase stage: the ONLY node the menu camera transforms. The UI (title text,
## buttons, overlays) lives on the menu root and is therefore never scaled or moved
## by the camera -- a push-in that also grew the settings card would be a bug.
var _chase_stage: Control
var _settings_card: Control
var _settings_from_pause := false
var _pause_hidden_items: Array[Dictionary] = []
var _orbit_layer: Control
var _orbit_stars: Array[OrbitStar] = []


func _ready() -> void:
	layer = 20
	_build()
	for i in 8:
		_horse_frames.append(load("res://assets/sprites/char/horse_run_%d.png" % i))
		_cow_frames.append(load("res://assets/sprites/char/cow_run_%d.png" % i))
	horse.texture = _horse_frames[0]
	cow.texture = _cow_frames[0]
	_cow_home.y = _horse_home.y + _visible_art_bottom_offset(horse, horse.texture) \
		- _visible_art_bottom_offset(cow, cow.texture)
	cow.position.y = _cow_home.y
	# The animated cow frames already contain their own face; do not layer a
	# second independently positioned face over the sprite.
	cow_details = null
	Events.records_changed.connect(_on_records_changed)
	_on_records_changed(SaveData.best_score, SaveData.best_distance_meters)
	PadInput.prompts_changed.connect(_refresh_prompts)
	L10n.language_changed.connect(_on_language_changed)
	A11y.preview_finished.connect(_on_a11y_preview_finished)
	A11y.colorblind_changed.connect(_refresh_colorblind_preview)
	Input.joy_connection_changed.connect(_on_a11y_joy_connection_changed)
	_on_language_changed()
	_focus_start.call_deferred()


func _exit_tree() -> void:
	A11y.stop_preview()
	_hide_settings_popups()


func _on_records_changed(score: int, meters: int) -> void:
	if best != null:
		L10n.bind_text(best, "最高分  %d\n最高米数  %d 米", [score, meters])


func _visible_art_bottom_offset(control: TextureRect, texture: Texture2D) -> float:
	var scale := minf(control.size.x / float(texture.get_width()),
		control.size.y / float(texture.get_height()))
	var vertical_padding := (control.size.y - texture.get_height() * scale) * 0.5
	var used := Anchoring.used_rect(texture)
	return vertical_padding + float(used.end.y) * scale


func _build() -> void:
	var root := Control.new()
	_menu_root = root
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	var wash := ColorRect.new()
	wash.color = Color(0.025, 0.055, 0.085, 0.10)
	wash.set_anchors_preset(Control.PRESET_FULL_RECT)
	wash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(wash)

	# The game world already scrolls the city and road in the title state. These
	# runners animate on that moving backdrop to make the chase visibly continuous.
	var stage := Control.new()
	stage.name = "TitleChaseStage"
	stage.set_anchors_preset(Control.PRESET_FULL_RECT)
	stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Reveal off-screen runners at the fixed viewport edge, never over its black bars.
	stage.clip_contents = true
	root.add_child(stage)
	_chase_stage = stage

	horse = TextureRect.new()
	horse.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	horse.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	horse.size = Vector2(170, 170)
	horse.custom_minimum_size = horse.size
	horse.position = _horse_home
	horse.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	stage.add_child(horse)
	Palette.bind_art(horse, Palette.Art.HORSE)

	cow = TextureRect.new()
	cow.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	cow.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	# Keep the cow's wide natural shape, but set its visible height to about 70%
	# of the horse rather than scaling both characters equally tall.
	cow.size = Vector2(170, 131)
	cow.custom_minimum_size = cow.size
	cow.position = _cow_home
	cow.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	stage.add_child(cow)
	Palette.bind_art(cow, Palette.Art.COW)

	var title := UiKit.make_label("奶牛追马", 62, TITLE_COLOR)
	title.name = "GameTitle"
	_title_label = title
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.z_index = 23
	title.position = Vector2(62, 42)
	title.size = Vector2(440, 78)
	title.add_theme_color_override("font_shadow_color", TITLE_SHADOW_COLOR)
	title.add_theme_constant_override("shadow_offset_x", TITLE_SHADOW_OFFSET_X)
	title.add_theme_constant_override("shadow_offset_y", TITLE_SHADOW_OFFSET_Y)
	root.add_child(title)

	var subtitle := UiKit.make_label("COW CHASES HORSE   ·   跑酷躲避，逃过追逐", 18,
		Palette.UI_TEXT)
	subtitle.z_index = 23
	subtitle.position = Vector2(68, 125)
	subtitle.size = Vector2(430, 32)
	subtitle.add_theme_font_size_override("font_size", 15)
	subtitle.clip_text = true
	subtitle.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	root.add_child(subtitle)

	build = UiKit.make_label(BuildInfo.label(), 13, Palette.UI_TEXT_DIM)
	build.z_index = 23
	build.position = Vector2(70, 164)
	build.size = Vector2(330, 24)
	root.add_child(build)

	best = UiKit.make_label("最高分  0\n最高米数  0 米", 18, Palette.UI_TEXT)
	best.z_index = 23
	best.anchor_left = 1.0
	best.anchor_right = 1.0
	best.anchor_top = 0.0
	best.anchor_bottom = 0.0
	best.offset_left = -300.0
	best.offset_right = -52.0
	best.offset_top = 40.0
	best.offset_bottom = 102.0
	best.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	best.clip_text = true
	best.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	best.add_theme_constant_override("outline_size", 5)
	best.add_theme_color_override("font_outline_color", Color(0.035, 0.06, 0.10, 1.0))
	best.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(best)

	# Text-only choices, anchored to the viewport's lower-right safe margin.
	var menu := VBoxContainer.new()
	main_menu = menu
	menu.anchor_left = 1.0
	menu.anchor_right = 1.0
	menu.anchor_top = 1.0
	menu.anchor_bottom = 1.0
	menu.offset_left = -220.0
	menu.offset_right = -48.0
	menu.offset_top = -276.0
	menu.offset_bottom = -66.0
	menu.alignment = BoxContainer.ALIGNMENT_CENTER
	menu.add_theme_constant_override("separation", 6)
	menu.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(menu)

	start_button = _make_text_button("开始游戏", 24)
	start_button.pressed.connect(_on_start_pressed)
	menu.add_child(start_button)
	settings_button = _make_text_button("设置", 22)
	settings_button.pressed.connect(_open_settings)
	menu.add_child(settings_button)
	quit_button = _make_text_button("退出", 22)
	quit_button.pressed.connect(_on_quit_pressed)
	menu.add_child(quit_button)
	_build_orbit_stars(root)
	UiKit.configure_focus(_main_controls())

	# The hint tracks the bottom-centre at every window size and uses a strong
	# light-on-dark outline for contrast against both sky and asphalt.
	hint = UiKit.make_label("空格 / ↑ 跳跃    ↓ / S 下蹲    P / ESC 暂停    R 重开", 19,
		Color(1.0, 1.0, 1.0, 1.0))
	hint.anchor_left = 0.5
	hint.anchor_right = 0.5
	hint.anchor_top = 1.0
	hint.anchor_bottom = 1.0
	hint.offset_left = -350.0
	hint.offset_right = 350.0
	hint.offset_top = -62.0
	hint.offset_bottom = -24.0
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_font_size_override("font_size", 17)
	hint.offset_top = -68.0
	hint.add_theme_constant_override("outline_size", 5)
	hint.add_theme_color_override("font_outline_color", Color(0.035, 0.06, 0.10, 1.0))
	hint.add_theme_color_override("font_shadow_color", Color(0.04, 0.07, 0.12, 0.95))
	hint.add_theme_constant_override("shadow_offset_x", 2)
	hint.add_theme_constant_override("shadow_offset_y", 4)
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(hint)

	_build_mode_selection(root)
	_build_challenge_difficulty(root)
	_build_settings(root)
	_build_a11y_menu(root)


func _build_orbit_stars(root: Control) -> void:
	_orbit_layer = Control.new()
	_orbit_layer.name = "DialogueStars"
	_orbit_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_orbit_layer.z_index = 24
	root.add_child(_orbit_layer)
	var orbits := SaveData.planet_dialogue_orbits()
	for id in range(1, CactusDialogue.LINES.size()):
		if not orbits.has(id):
			continue
		var star := OrbitStar.new()
		star.configure(id, orbits[id])
		star.pressed.connect(_on_orbit_star_pressed.bind(id))
		_orbit_layer.add_child(star)
		UiKit.apply_focus_style(star)
		_orbit_stars.append(star)
	main_menu.visibility_changed.connect(_sync_orbit_visibility)
	_sync_orbit_visibility()


func _main_controls() -> Array:
	return [start_button, settings_button, quit_button] + _orbit_stars


func _sync_orbit_visibility() -> void:
	_orbit_layer.visible = main_menu.visible and _intro == Intro.IDLE


func _on_orbit_star_pressed(id: int) -> void:
	if is_inside_tree() and visible and _orbit_layer.visible:
		Audio.play_sfx(&"button", -9.0)
		planet_star_requested.emit(id)


func _build_mode_selection(root: Control) -> void:
	mode_overlay = Control.new()
	mode_overlay.name = "ModeSelection"
	mode_overlay.z_index = 24
	mode_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	# Only the card is a hit target. A full-screen STOP overlay would swallow
	# unrelated controls; the main menu itself is hidden while choosing a mode.
	mode_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mode_overlay.visible = false
	root.add_child(mode_overlay)

	var dim := ColorRect.new()
	dim.color = Color(0.025, 0.05, 0.08, 0.58)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mode_overlay.add_child(dim)

	var panel_color := Palette.UI_PANEL if A11y.colorblind_active() else Color("#263f57")
	var card := UiKit.make_panel(panel_color, Palette.UI_BORDER)
	card.set_anchors_preset(Control.PRESET_CENTER)
	card.offset_left = -342.0
	card.offset_right = 342.0
	card.offset_top = -225.0
	card.offset_bottom = 225.0
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	mode_overlay.add_child(card)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 12)
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(col)

	var heading := UiKit.make_label("选择模式", 32, Palette.UI_ACCENT)
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	heading.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(heading)
	mode_note = UiKit.make_label("选择一种玩法开始；按 ESC 可返回标题。", 16,
		Palette.UI_TEXT_DIM)
	mode_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	mode_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	mode_note.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(mode_note)

	var choices := HBoxContainer.new()
	choices.add_theme_constant_override("separation", 16)
	choices.size_flags_vertical = Control.SIZE_EXPAND_FILL
	choices.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(choices)
	endless_button = _add_mode_choice(choices, "1 · 无尽模式",
		"沿用原版无尽规则。\n持续奔跑、躲避障碍，追求更高分与更远距离。", Palette.UI_BORDER)
	endless_button.pressed.connect(select_mode.bind(0))
	challenge_button = _add_mode_choice(choices, "2 · 挑战模式",
		"初始 3 心，每跑 1000 米 +1 心。\n2000 米迎战 Boss 诺米。\n空格跳跃 / S 下蹲，躲牛撞鹅。", Palette.UI_BORDER, true)
	challenge_button.pressed.connect(select_mode.bind(1))

	mode_back_button = UiKit.make_button("返回标题", 18)
	mode_back_button.custom_minimum_size = Vector2(190, 46)
	mode_back_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	mode_back_button.pressed.connect(_return_to_title_from_submenu)
	col.add_child(mode_back_button)
	UiKit.configure_focus([endless_button, challenge_button, mode_back_button])


func _build_challenge_difficulty(root: Control) -> void:
	challenge_difficulty_overlay = Control.new()
	challenge_difficulty_overlay.name = "ChallengeDifficultySelection"
	challenge_difficulty_overlay.z_index = 25
	challenge_difficulty_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	challenge_difficulty_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	challenge_difficulty_overlay.visible = false
	root.add_child(challenge_difficulty_overlay)

	var dim := ColorRect.new()
	dim.color = Color(0.025, 0.05, 0.08, 0.66)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	challenge_difficulty_overlay.add_child(dim)

	var card := UiKit.make_panel(Color("#263f57"), Palette.UI_BORDER)
	card.set_anchors_preset(Control.PRESET_CENTER)
	card.offset_left = -342.0
	card.offset_right = 342.0
	card.offset_top = -225.0
	card.offset_bottom = 225.0
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	challenge_difficulty_overlay.add_child(card)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 12)
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(col)

	var heading := UiKit.make_label("选择挑战难度", 32, Palette.UI_ACCENT)
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	heading.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(heading)

	var note := UiKit.make_label("休闲模式保持原规则；硬核模式固定只有一颗心。", 16,		Palette.UI_TEXT_DIM)
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(note)

	var choices := HBoxContainer.new()
	choices.add_theme_constant_override("separation", 16)
	choices.size_flags_vertical = Control.SIZE_EXPAND_FILL
	choices.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(choices)

	# The two descriptions keep an EXPLICIT line break: the break is authored, not
	# incidental, and removing it left a lone punctuation mark on its own line.
	#
	# The break is part of the TRANSLATION KEY, which is why these labels used to
	# stay Chinese in every language: `tr()` is an exact string match and the
	# catalog rows were written without the newline. The fix is therefore in
	# `i18n/ui.json` (the keys now carry the same "\n" as these literals), not here.
	casual_button = _add_mode_choice(choices, "1 · 休闲模式",
		"默认解锁。沿用挑战模式的\n生命值、回血与玩法规则。", Palette.UI_BORDER)
	casual_button.pressed.connect(_confirm_challenge_difficulty.bind(0))
	_casual_desc = casual_button.get_parent().get_child(1) as Label
	hardcore_button = _add_mode_choice(choices, "2 · 硬核模式",
		"固定 1 心；受到一次有效\n伤害立即结束。", Palette.UI_DANGER)
	hardcore_button.pressed.connect(_confirm_challenge_difficulty.bind(1))
	_hardcore_desc = hardcore_button.get_parent().get_child(1) as Label
	hardcore_lock_icon = Control.new()
	hardcore_lock_icon.name = "LockIcon"
	hardcore_lock_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Anchored to the button's left edge with explicit offsets: `position` is
	# derived from anchors/offsets, so writing it here would be overwritten on the
	# next layout pass and the lock could drift into the label.
	hardcore_lock_icon.anchor_left = 0.0
	hardcore_lock_icon.anchor_right = 0.0
	hardcore_lock_icon.anchor_top = 0.5
	hardcore_lock_icon.anchor_bottom = 0.5
	hardcore_lock_icon.offset_left = 16.0
	hardcore_lock_icon.offset_right = 43.0
	hardcore_lock_icon.offset_top = -13.5
	hardcore_lock_icon.offset_bottom = 13.5
	hardcore_lock_icon.draw.connect(_draw_hardcore_lock)
	hardcore_button.add_child(hardcore_lock_icon)

	hardcore_status = UiKit.make_label("通关休闲模式后解锁", 17, Palette.UI_ACCENT)
	hardcore_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hardcore_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(hardcore_status)

	difficulty_back_button = UiKit.make_button("返回模式选择", 18)
	difficulty_back_button.custom_minimum_size = Vector2(190, 46)
	difficulty_back_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	difficulty_back_button.pressed.connect(_back_to_mode_selection)
	col.add_child(difficulty_back_button)
	UiKit.configure_focus([casual_button, hardcore_button, difficulty_back_button])
	_refresh_challenge_difficulty()


func _draw_hardcore_lock() -> void:
	if hardcore_lock_icon == null:
		return
	var color := Palette.UI_ACCENT
	hardcore_lock_icon.draw_arc(Vector2(13.5, 10.5), 7.0, PI, TAU, 18,
		color, 3.0, true)
	hardcore_lock_icon.draw_rect(Rect2(5.0, 10.0, 17.0, 14.0), color, true)
	hardcore_lock_icon.draw_circle(Vector2(13.5, 16.0), 2.0, Color("#263f57"))
	hardcore_lock_icon.draw_line(Vector2(13.5, 17.5), Vector2(13.5, 21.0),
		Color("#263f57"), 2.0, true)


func _refresh_challenge_difficulty() -> void:
	if hardcore_button == null:
		return
	var unlocked := SaveData.hardcore_unlocked
	hardcore_button.disabled = not unlocked
	hardcore_button.focus_mode = Control.FOCUS_ALL if unlocked else Control.FOCUS_NONE
	L10n.bind_text(hardcore_button, "2 · 硬核模式")
	if hardcore_lock_icon != null:
		hardcore_lock_icon.visible = not unlocked
	L10n.bind_text(hardcore_status,
		"已解锁 · 固定 1 心，受到一次有效伤害即结束。" if unlocked \
		else "通关休闲模式后解锁")
	hardcore_status.add_theme_color_override("font_color",
		Color("#8be3b0") if unlocked else Palette.UI_ACCENT)


func show_challenge_difficulty() -> void:
	if challenge_difficulty_overlay == null or _settings_from_pause:
		return
	_refresh_challenge_difficulty()
	mode_overlay.visible = false
	main_menu.visible = false
	challenge_difficulty_overlay.visible = true
	casual_button.grab_focus()
	PadInput.quarantine()


func _back_to_mode_selection() -> void:
	if challenge_difficulty_overlay != null:
		challenge_difficulty_overlay.visible = false
	mode_overlay.visible = true
	main_menu.visible = false
	challenge_button.grab_focus()
	PadInput.quarantine()


func _confirm_challenge_difficulty(difficulty: int) -> void:
	if difficulty not in [0, 1]:
		return
	if difficulty == 1 and not SaveData.hardcore_unlocked:
		_refresh_challenge_difficulty()
		return
	close_mode_selection()
	challenge_difficulty_selected.emit(difficulty)


func _add_mode_choice(parent: HBoxContainer, button_text: String,
		description: String, border: Color, dynamic_challenge := false) -> Button:
	var card := UiKit.make_panel(Palette.UI_PANEL, border)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(card)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 14)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(col)
	var button := UiKit.make_button(button_text, 19)
	button.clip_text = true
	button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	# Pin the height instead of letting the label's own font metrics decide it.
	# Two buttons whose text differs came out 61 px and 58 px tall, which pushed the
	# description below them to different y positions so the two cards' rows did not
	# line up. A fixed row height makes every card's rows agree.
	button.custom_minimum_size.y = MODE_CHOICE_BUTTON_HEIGHT
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	col.add_child(button)
	var desc := UiKit.make_label(description, 18, Palette.UI_TEXT)
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	desc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	desc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Reserve the same number of text lines in EVERY card, so the card height and
	# the following rows do not depend on how a particular translation wrapped.
	desc.custom_minimum_size.y = MODE_CHOICE_DESC_LINES * MODE_CHOICE_DESC_LINE_HEIGHT
	col.add_child(desc)
	if dynamic_challenge:
		challenge_description = desc
	return button


func show_mode_selection() -> void:
	if mode_overlay == null or _settings_from_pause:
		return
	_mode_origin_focus = get_viewport().gui_get_focus_owner()
	if not is_instance_valid(_mode_origin_focus) \
			or not main_menu.is_ancestor_of(_mode_origin_focus):
		_mode_origin_focus = start_button
	_close_settings()
	_refresh_challenge_difficulty()
	if challenge_difficulty_overlay != null:
		challenge_difficulty_overlay.visible = false
	mode_overlay.visible = true
	main_menu.visible = false
	endless_button.grab_focus()
	PadInput.quarantine()


func close_mode_selection() -> void:
	var was_open := (mode_overlay != null and mode_overlay.visible) \
		or (challenge_difficulty_overlay != null and challenge_difficulty_overlay.visible)
	if mode_overlay != null:
		mode_overlay.visible = false
	if challenge_difficulty_overlay != null:
		challenge_difficulty_overlay.visible = false
	if main_menu != null and (settings_overlay == null or not settings_overlay.visible):
		main_menu.visible = true
	if was_open:
		if is_instance_valid(_mode_origin_focus) and _mode_origin_focus.is_visible_in_tree():
			_mode_origin_focus.grab_focus()
		else:
			start_button.grab_focus()
		PadInput.quarantine()


## 从标题界面的子界面（模式选择 / 挑战难度）退回主标题。
##
## 这与游戏结束或暂停里的"返回标题"不同：那里走
## `_return_to_main_menu` -> `_apply_state(TITLE)` -> `play_open`，会重建整屏并
## 淡入。这里已经停在标题层级内，不需要重建可见性或整屏淡入，但必须保证两件事：
##   1) 牛和马归位到待机位置（否则它们可能仍停在上一轮跑出屏幕外的 DONE 状态）；
##   2) 镜头重新平移到牛马身上，而不是停在任意取景。
## 这样"再次点击开始游戏"才能从镜头聚焦的待机画面里把二者重新跑出屏幕外，而不是
## 从一片空路的画面里突然起跑（那会读成镜头没动、动物凭空出现）。
func _return_to_title_from_submenu() -> void:
	close_mode_selection()
	if settings_overlay != null and settings_overlay.visible and not _settings_from_pause:
		_close_settings()
	reset_intro()
	_focus_start.call_deferred()


func select_mode(mode: int) -> void:
	if mode not in [0, 1]:
		return
	if mode == 1:
		show_challenge_difficulty()
		return
	close_mode_selection()
	mode_selected.emit(mode)


func _make_text_button(text: String, font_size: int) -> Button:
	var button := Button.new()
	# Keep the Button as the mouse hit target, but draw its two text layers
	# explicitly: this guarantees the title-matching shadow on every renderer.
	button.text = ""
	button.custom_minimum_size = Vector2(150, 48)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.focus_mode = Control.FOCUS_ALL
	button.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	button.add_theme_font_size_override("font_size", font_size)
	button.add_theme_color_override("font_color", Color.WHITE)
	button.add_theme_color_override("font_hover_color", Color.WHITE)
	button.add_theme_color_override("font_pressed_color", Color.WHITE)
	button.add_theme_color_override("font_focus_color", Color.WHITE)
	button.add_theme_color_override("font_shadow_color", TITLE_SHADOW_COLOR)
	button.add_theme_constant_override("shadow_offset_x", TITLE_SHADOW_OFFSET_X)
	button.add_theme_constant_override("shadow_offset_y", TITLE_SHADOW_OFFSET_Y)
	# Transparent styleboxes intentionally remove the old blue button slabs.
	for state in ["normal", "hover", "pressed", "focus", "disabled"]:
		button.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	UiKit.apply_focus_style(button)

	var shadow := Label.new()
	shadow.name = "TextShadow"
	shadow.text = text
	shadow.set_anchors_preset(Control.PRESET_FULL_RECT)
	shadow.offset_left = TITLE_SHADOW_OFFSET_X
	shadow.offset_right = TITLE_SHADOW_OFFSET_X
	shadow.offset_top = TITLE_SHADOW_OFFSET_Y
	shadow.offset_bottom = TITLE_SHADOW_OFFSET_Y
	shadow.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	shadow.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	shadow.clip_text = true
	shadow.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	shadow.add_theme_font_size_override("font_size", font_size)
	shadow.add_theme_color_override("font_color", TITLE_SHADOW_COLOR)
	shadow.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0))
	shadow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	button.add_child(shadow)

	var foreground := Label.new()
	foreground.name = "TextForeground"
	foreground.text = text
	foreground.set_anchors_preset(Control.PRESET_FULL_RECT)
	foreground.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	foreground.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	foreground.clip_text = true
	foreground.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	foreground.add_theme_font_size_override("font_size", font_size)
	foreground.add_theme_color_override("font_color", Color.WHITE)
	foreground.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0))
	foreground.mouse_filter = Control.MOUSE_FILTER_IGNORE
	button.add_child(foreground)
	UiKit.attach_button_motion(button)
	return button


func _build_settings(root: Control) -> void:
	settings_overlay = Control.new()
	settings_overlay.z_index = 24
	settings_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	settings_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	settings_overlay.visible = false
	root.add_child(settings_overlay)

	var dim := ColorRect.new()
	dim.color = Color(0.025, 0.05, 0.08, 0.78)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	settings_overlay.add_child(dim)

	var card := UiKit.make_panel(Color("#263f57"), Palette.UI_BORDER)
	_settings_card = card
	card.anchor_left = 0.5
	card.anchor_right = 0.5
	card.anchor_top = 0.5
	card.anchor_bottom = 0.5
	card.offset_left = -320.0
	card.offset_right = 320.0
	card.offset_top = -286.0
	card.offset_bottom = 286.0
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	settings_overlay.add_child(card)

	# The row list is taller than the card now that the accessibility rows are in
	# it, so it scrolls. A plain VBoxContainer would push the last rows and the
	# back button outside the card, where they are invisible but still focusable --
	# the worst case for a blind player, who would hear a row they cannot see.
	var scroll := ScrollContainer.new()
	scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	scroll.offset_left = 22.0
	scroll.offset_right = -22.0
	scroll.offset_top = 16.0
	scroll.offset_bottom = -16.0
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	# Follow the focused row. Without this the highlight can move to a row that is
	# scrolled out of sight, which is exactly the "announced but invisible" state a
	# screen-reader user cannot reconcile.
	scroll.follow_focus = true
	card.add_child(scroll)

	var col := VBoxContainer.new()
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	# Tight enough that the whole list still fits the card without scrolling, so a
	# sighted player keeps seeing every row at once. The ScrollContainer stays as a
	# safety net for smaller windows and for rows added later.
	col.add_theme_constant_override("separation", 5)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(col)

	var heading := UiKit.make_label("游戏设置", 32, Palette.UI_ACCENT)
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(heading)

	var language_row := HBoxContainer.new()
	language_row.add_theme_constant_override("separation", 12)
	col.add_child(language_row)
	var language_label := UiKit.make_label("语言", 19, Palette.UI_TEXT)
	language_label.custom_minimum_size.x = 125.0
	language_row.add_child(language_label)
	language_option = OptionButton.new()
	language_option.name = "LanguageOption"
	language_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# Native names are intentionally never translated, including the popup items.
	language_option.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	language_option.get_popup().auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	# PopupMenu's full-list minimum otherwise overrides Window.max_size, especially
	# for embedded popups. Allow its native scroll container to shrink first.
	language_option.get_popup().set_shrink_height(true)
	language_option.get_popup().wrap_controls = false
	language_option.get_popup().max_size = Vector2i(800, 140)
	language_option.get_popup().about_to_popup.connect(func():
		_limit_language_popup.call_deferred())
	language_option.get_popup().window_input.connect(_on_language_popup_input)
	language_option.set_meta("a11y_label", "语言")
	for i in L10n.NAMES.size():
		language_option.add_item(L10n.NAMES[i], i)
	language_option.select(L10n.locale_index())
	language_option.item_selected.connect(_on_language_selected)
	language_row.add_child(language_option)

	var master_controls := _add_volume_row(col, "总音量", SaveData.master_volume,
		_on_master_volume_changed, "master")
	master_volume_slider = master_controls["slider"] as HSlider
	master_volume_value = master_controls["value"] as Label
	master_mute_button = master_controls["mute"] as Button
	var music_controls := _add_volume_row(col, "音乐", SaveData.music_volume,
		_on_music_volume_changed, "music")
	music_volume_slider = music_controls["slider"] as HSlider
	music_volume_value = music_controls["value"] as Label
	music_mute_button = music_controls["mute"] as Button
	var sfx_controls := _add_volume_row(col, "音效", SaveData.sfx_volume,
		_on_sfx_volume_changed, "sfx")
	sfx_volume_slider = sfx_controls["slider"] as HSlider
	sfx_volume_value = sfx_controls["value"] as Label
	sfx_mute_button = sfx_controls["mute"] as Button
	_refresh_mute_buttons()

	var mode_row := HBoxContainer.new()
	mode_row.add_theme_constant_override("separation", 12)
	col.add_child(mode_row)
	var mode_label := UiKit.make_label("显示模式", 19, Palette.UI_TEXT)
	mode_label.custom_minimum_size.x = 125.0
	mode_row.add_child(mode_label)
	window_mode_option = OptionButton.new()
	window_mode_option.add_item("全屏", 0)
	window_mode_option.add_item("窗口化", 1)
	window_mode_option.select(0 if SaveData.fullscreen else 1)
	window_mode_option.item_selected.connect(_on_window_mode_selected)
	mode_row.add_child(window_mode_option)

	var resolution_row := HBoxContainer.new()
	resolution_row.add_theme_constant_override("separation", 12)
	col.add_child(resolution_row)
	var resolution_label := UiKit.make_label("分辨率", 19, Palette.UI_TEXT)
	resolution_label.custom_minimum_size.x = 125.0
	resolution_row.add_child(resolution_label)
	resolution_option = OptionButton.new()
	resolution_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	resolution_option.item_selected.connect(_on_resolution_selected)
	resolution_row.add_child(resolution_option)
	_populate_resolution_options()

	auto_pause_check = CheckBox.new()
	auto_pause_check.text = "切换到其他窗口时自动暂停"
	auto_pause_check.add_theme_font_size_override("font_size", 19)
	auto_pause_check.add_theme_color_override("font_color", Palette.UI_TEXT)
	auto_pause_check.button_pressed = SaveData.auto_pause_on_focus_loss
	auto_pause_check.toggled.connect(_on_auto_pause_toggled)
	col.add_child(auto_pause_check)

	_build_a11y_entry(col)

	settings_note = UiKit.make_label("失焦时暂停；切回后按 P / ESC 继续。", 15,
		Palette.UI_TEXT_DIM)
	settings_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	settings_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(settings_note)

	settings_back_button = UiKit.make_button("返回标题", 19)
	settings_back_button.custom_minimum_size = Vector2(190, 46)
	settings_back_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	settings_back_button.pressed.connect(_on_settings_back_pressed)
	col.add_child(settings_back_button)
	for control in _settings_controls():
		UiKit.apply_focus_style(control)
	UiKit.configure_focus(_settings_controls())
	_constrain_settings_rows(col)


func _constrain_settings_rows(col: VBoxContainer) -> void:
	for row in col.get_children():
		if row is HBoxContainer:
			for control in row.get_children():
				if control is Label and control.horizontal_alignment != HORIZONTAL_ALIGNMENT_RIGHT:
					control.custom_minimum_size.x = 150.0
					control.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				elif control is Button:
					# The per-row speaker draws its own icon and has no text, so it
					# must NOT be stretched to the text-button width: it stays the
					# small 40 px control its own minimum size declares. Long
					# translations of the row label therefore cannot widen it.
					if control is SpeakerButton:
						continue
					control.clip_text = true
					control.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
				elif control is OptionButton:
					control.clip_text = true
					control.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		elif row is CheckBox:
			row.clip_text = true
			row.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS


## One row on the settings card that leads to the accessibility menu.
##
## WHY A SECOND LEVEL: the accessibility settings grew to seven rows (preset, two
## toggles, rate, voice, key, status). Inlining them made the card taller than the
## 800x600 canvas, so the audio rows and the back button were pushed out of sight
## while still being focusable -- the worst case for a screen-reader user, who
## would hear rows that are not on screen. One entry row keeps every settings row
## visible at once and groups the accessibility options where they belong.
func _build_a11y_entry(parent: VBoxContainer) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	parent.add_child(row)

	var label := UiKit.make_label("无障碍模式", 19, Palette.UI_TEXT)
	label.custom_minimum_size.x = 125.0
	row.add_child(label)

	a11y_button = UiKit.make_row_button("进入设置…", 19)
	# Deliberately NOT SIZE_EXPAND_FILL: it used to stretch across the whole card
	# and read as a banner rather than a row control. It hugs its label instead.
	a11y_button.set_meta("a11y_label", "无障碍模式设置")
	a11y_button.pressed.connect(open_a11y_menu)
	row.add_child(a11y_button)

	# The current state, read from the settings themselves rather than cached, so it
	# cannot drift from what the second-level menu shows.
	a11y_summary_label = UiKit.make_label("", 15, Palette.UI_TEXT_DIM)
	a11y_summary_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	a11y_summary_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(a11y_summary_label)
	_refresh_a11y_summary()


## A one-line digest of both modes, shown on the settings card and attached to the
## entry button's own announcement so a blind player hears the state without having
## to open the menu and walk every row.
func _refresh_a11y_summary() -> void:
	if a11y_summary_label == null:
		return
	L10n.bind_text(a11y_summary_label, "色盲 %s · 视盲 %s", [
		L10n.message(SaveData.COLORBLIND_LABELS[SaveData.colorblind_mode]),
		L10n.message("声音" if SaveData.screen_reader_enabled else "关闭")])
	var text := a11y_summary_label.text
	if a11y_button != null:
		a11y_button.set_meta("a11y_value", text)


## The second-level accessibility menu. Built like `_build_mode_selection`: its own
## full-screen overlay with a card, so the settings card underneath keeps every one
## of its own rows visible.
##
## It holds both accessibility modes and their narration sub-options. They are kept
## visually separate from the audio rows so it is clear that 视盲模式 is a narration
## channel and not another volume slider, and so 色盲模式 reads as a rendering preset
## rather than an on/off toggle.
func _build_a11y_menu(root: Control) -> void:
	a11y_menu_overlay = Control.new()
	a11y_menu_overlay.name = "A11yMenu"
	a11y_menu_overlay.z_index = 26
	a11y_menu_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	# Only the card is a hit target, matching the mode-selection overlay: a
	# full-screen STOP layer would swallow the controls behind it.
	a11y_menu_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	a11y_menu_overlay.visible = false
	root.add_child(a11y_menu_overlay)

	var dim := ColorRect.new()
	dim.color = Color(0.025, 0.05, 0.08, 0.78)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	# Unlike the mode-selection overlay, the settings card behind this one stays
	# VISIBLE, so the dim has to be a hit target: an IGNORE layer would let a click
	# outside the card land on a settings row the player cannot see behind it. The
	# card is added after this and therefore still receives input on top of it.
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	a11y_menu_overlay.add_child(dim)

	var card := UiKit.make_panel(Color("#263f57"), Palette.UI_BORDER)
	_a11y_menu_card = card
	card.set_anchors_preset(Control.PRESET_CENTER)
	card.offset_left = -330.0
	card.offset_right = 330.0
	card.offset_top = -272.0
	card.offset_bottom = 272.0
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	a11y_menu_overlay.add_child(card)

	# Same reason as the settings card: the rows must all fit, and a ScrollContainer
	# keeps the last row reachable on a smaller window instead of pushing it out of
	# the card where it would still take focus but be invisible.
	var scroll := ScrollContainer.new()
	scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	scroll.offset_left = 22.0
	scroll.offset_right = -22.0
	scroll.offset_top = 16.0
	scroll.offset_bottom = -16.0
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	card.add_child(scroll)

	var col := VBoxContainer.new()
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_theme_constant_override("separation", 5)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(col)

	var heading := UiKit.make_label("无障碍模式", 30, Palette.UI_ACCENT)
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(heading)

	_build_accessibility_rows(col)

	a11y_menu_back_button = UiKit.make_button("返回设置", 19)
	a11y_menu_back_button.custom_minimum_size = Vector2(190, 46)
	a11y_menu_back_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	a11y_menu_back_button.pressed.connect(close_a11y_menu)
	col.add_child(a11y_menu_back_button)
	for control in _a11y_controls():
		UiKit.apply_focus_style(control)
	_configure_a11y_focus()
	_constrain_settings_rows(col)


## Open the accessibility menu from the settings card. Focus goes to the first row
## so a blind player lands on the colour-blind preset rather than somewhere
## arbitrary, and the origin is remembered so closing returns the highlight to the
## entry row it came from.
func open_a11y_menu() -> void:
	if a11y_menu_overlay == null or a11y_menu_overlay.visible:
		return
	_a11y_origin_focus = get_viewport().gui_get_focus_owner()
	if not is_instance_valid(_a11y_origin_focus) \
			or not settings_overlay.is_ancestor_of(_a11y_origin_focus):
		_a11y_origin_focus = a11y_button
	_refresh_a11y_menu()
	a11y_menu_overlay.process_mode = Node.PROCESS_MODE_ALWAYS
	a11y_menu_overlay.visible = true
	PadInput.quarantine()
	colorblind_option.grab_focus()


func close_a11y_menu() -> void:
	_stop_a11y_preview()
	_hide_a11y_popups()
	if a11y_menu_overlay == null or not a11y_menu_overlay.visible:
		return
	a11y_menu_overlay.visible = false
	# The summary on the settings card is refreshed here rather than on each row
	# change, because it is only ever looked at once the menu closes.
	_refresh_a11y_summary()
	if is_instance_valid(_a11y_origin_focus) and _a11y_origin_focus.is_visible_in_tree():
		_a11y_origin_focus.grab_focus()
	elif a11y_button != null:
		a11y_button.grab_focus()
	PadInput.quarantine()


func is_a11y_menu_open() -> bool:
	return a11y_menu_overlay != null and a11y_menu_overlay.visible


## Pull every row back from the persisted settings. The menu is reachable from the
## pause menu as well as the title, so it cannot assume it was built from the
## current values.
func _refresh_a11y_menu() -> void:
	if colorblind_option == null:
		return
	colorblind_option.select(colorblind_option.get_item_index(SaveData.colorblind_mode))
	screen_reader_check.set_pressed_no_signal(SaveData.screen_reader_enabled)
	haptics_check.set_pressed_no_signal(SaveData.haptics_enabled)
	haptics_strength_slider.set_value_no_signal(SaveData.haptics_strength)
	_refresh_haptics_strength()
	_refresh_a11y_preview_notice()
	earcons_check.set_pressed_no_signal(SaveData.earcons_enabled)
	speech_rate_slider.set_value_no_signal(float(SaveData.speech_rate))
	_populate_voice_options()
	_refresh_status_key_button()
	_refresh_a11y_status()


func _a11y_controls() -> Array:
	return [colorblind_option, screen_reader_check,
		haptics_check, haptics_strength_slider, earcons_check,
		speech_rate_slider, speech_voice_option, status_key_button,
		a11y_preview_option, a11y_preview_play_button, a11y_preview_stop_button,
		a11y_menu_back_button]


## Keep native keyboard navigation consistent with UiKit's controller walk. The
## voice row may become enabled after an OFF-mode preview probes the real engine.
func _configure_a11y_focus() -> void:
	var available: Array[Control] = []
	for item in _a11y_controls():
		var control := item as Control
		if not is_instance_valid(control):
			continue
		if control is BaseButton and control.disabled:
			continue
		available.append(control)
	UiKit.configure_focus(available)


func _build_accessibility_rows(parent: VBoxContainer) -> void:
	var cb_row := HBoxContainer.new()
	cb_row.add_theme_constant_override("separation", 12)
	parent.add_child(cb_row)
	var cb_label := UiKit.make_label("色盲模式", 19, Palette.UI_TEXT)
	cb_label.custom_minimum_size.x = 125.0
	cb_row.add_child(cb_label)
	colorblind_option = OptionButton.new()
	colorblind_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	colorblind_option.set_meta("a11y_label", "色盲模式")
	for mode in SaveData.COLORBLIND_MENU_ORDER:
		colorblind_option.add_item(tr(SaveData.COLORBLIND_LABELS[mode]), mode)
	colorblind_option.select(colorblind_option.get_item_index(SaveData.colorblind_mode))
	colorblind_option.item_selected.connect(_on_colorblind_selected)
	cb_row.add_child(colorblind_option)
	_build_colorblind_preview(parent)

	screen_reader_check = CheckBox.new()
	screen_reader_check.text = "视盲模式（语音报读）"
	screen_reader_check.add_theme_font_size_override("font_size", 19)
	screen_reader_check.add_theme_color_override("font_color", Palette.UI_TEXT)
	screen_reader_check.button_pressed = SaveData.screen_reader_enabled
	screen_reader_check.toggled.connect(_on_screen_reader_toggled)
	parent.add_child(screen_reader_check)

	_build_haptics_rows(parent)

	earcons_check = CheckBox.new()
	earcons_check.text = "危险提示音（下蹲/跳跃/奶牛）"
	earcons_check.add_theme_font_size_override("font_size", 17)
	earcons_check.add_theme_color_override("font_color", Palette.UI_TEXT_DIM)
	earcons_check.button_pressed = SaveData.earcons_enabled
	earcons_check.toggled.connect(_on_earcons_toggled)
	parent.add_child(earcons_check)

	# Speech rate. Bounded to a range a listener can still follow: past roughly
	# 1.6x the hazard words run into each other and stop being intelligible, which
	# defeats the point of the mode.
	var rate_row := HBoxContainer.new()
	rate_row.add_theme_constant_override("separation", 12)
	parent.add_child(rate_row)
	var rate_label := UiKit.make_label("语速", 17, Palette.UI_TEXT_DIM)
	rate_label.custom_minimum_size.x = 125.0
	rate_row.add_child(rate_label)
	speech_rate_slider = HSlider.new()
	speech_rate_slider.min_value = -4.0
	speech_rate_slider.max_value = 6.0
	speech_rate_slider.step = 1.0
	speech_rate_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	speech_rate_slider.set_meta("a11y_label", "语速")
	speech_rate_slider.value = SaveData.speech_rate
	speech_rate_slider.value_changed.connect(_on_speech_rate_changed)
	rate_row.add_child(speech_rate_slider)

	# Voice. Populated from what the machine really has; when the probe has not
	# finished or found nothing, the row says so instead of offering an empty list.
	var voice_row := HBoxContainer.new()
	voice_row.add_theme_constant_override("separation", 12)
	parent.add_child(voice_row)
	var voice_label := UiKit.make_label("语音", 17, Palette.UI_TEXT_DIM)
	voice_label.custom_minimum_size.x = 125.0
	voice_row.add_child(voice_label)
	speech_voice_option = OptionButton.new()
	speech_voice_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	speech_voice_option.set_meta("a11y_label", "语音")
	speech_voice_option.item_selected.connect(_on_speech_voice_selected)
	voice_row.add_child(speech_voice_option)
	_populate_voice_options()

	# Status-query key. The whole point is that it is remappable, so it is a button
	# that listens for the next key rather than a fixed hint in a label.
	var key_row := HBoxContainer.new()
	key_row.add_theme_constant_override("separation", 12)
	parent.add_child(key_row)
	var key_label := UiKit.make_label("状态查询键", 17, Palette.UI_TEXT_DIM)
	key_label.custom_minimum_size.x = 125.0
	key_row.add_child(key_label)
	status_key_button = UiKit.make_row_button("", 17, 132.0)
	# Same reasoning as the accessibility entry: hug the key name, do not stretch.
	# 132 px holds "Shift + Tab" at 17 px without growing to the card width.
	status_key_button.set_meta("a11y_label", "状态查询键")
	status_key_button.pressed.connect(_on_status_key_pressed)
	key_row.add_child(status_key_button)
	_refresh_status_key_button()
	# The capture is owned by `A11y`, so the row refreshes from its signal rather
	# than from the button handler -- otherwise a cancelled capture would leave the
	# row reading "请按新的按键…" forever.
	if not A11y.status_key_changed.is_connected(_on_status_key_changed):
		A11y.status_key_changed.connect(_on_status_key_changed)

	_build_a11y_preview_rows(parent)

	# The real capability, not the setting. A player whose machine has no voice
	# installed must see that here instead of discovering it mid-run.
	a11y_status_label = UiKit.make_label("", 15, Palette.UI_TEXT_DIM)
	a11y_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	a11y_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(a11y_status_label)
	_refresh_a11y_status()


## The master motor switch controls hurt/death feedback and their test previews.
## Accessibility action prompts remain sound-only, independent of this setting.
func _build_haptics_rows(parent: VBoxContainer) -> void:
	haptics_check = CheckBox.new()
	haptics_check.name = "ControllerFeedbackCheck"
	haptics_check.text = "手柄震动（仅受伤、死亡）"
	haptics_check.add_theme_font_size_override("font_size", 17)
	haptics_check.add_theme_color_override("font_color", Palette.UI_TEXT_DIM)
	haptics_check.button_pressed = SaveData.haptics_enabled
	haptics_check.toggled.connect(_on_haptics_toggled)
	parent.add_child(haptics_check)

	var strength_row := HBoxContainer.new()
	strength_row.add_theme_constant_override("separation", 12)
	parent.add_child(strength_row)
	var strength_label := UiKit.make_label("震动强度", 17, Palette.UI_TEXT_DIM)
	strength_row.add_child(strength_label)
	haptics_strength_slider = HSlider.new()
	haptics_strength_slider.name = "HapticsStrengthSlider"
	haptics_strength_slider.min_value = 0.0
	haptics_strength_slider.max_value = 1.0
	haptics_strength_slider.step = 0.05
	haptics_strength_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	haptics_strength_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	haptics_strength_slider.set_meta("a11y_label", "震动强度")
	haptics_strength_slider.value = SaveData.haptics_strength
	haptics_strength_slider.value_changed.connect(_on_haptics_strength_changed)
	strength_row.add_child(haptics_strength_slider)
	haptics_strength_value = UiKit.make_label("", 17, Palette.UI_TEXT_DIM)
	haptics_strength_value.custom_minimum_size.x = 52.0
	haptics_strength_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	strength_row.add_child(haptics_strength_value)
	_refresh_haptics_strength()


func _build_a11y_preview_rows(parent: VBoxContainer) -> void:
	var sample_row := HBoxContainer.new()
	sample_row.add_theme_constant_override("separation", 12)
	parent.add_child(sample_row)
	var sample_label := UiKit.make_label("辅助试听", 17, Palette.UI_TEXT_DIM)
	sample_row.add_child(sample_label)
	a11y_preview_option = OptionButton.new()
	a11y_preview_option.name = "A11yPreviewOption"
	a11y_preview_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	a11y_preview_option.set_meta("a11y_label", "辅助试听")
	for i in A11Y_PREVIEW_LABELS.size():
		a11y_preview_option.add_item(A11Y_PREVIEW_LABELS[i], i)
	a11y_preview_option.select(0)
	a11y_preview_option.item_selected.connect(_on_a11y_preview_selected)
	sample_row.add_child(a11y_preview_option)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 12)
	actions.alignment = BoxContainer.ALIGNMENT_CENTER
	parent.add_child(actions)
	a11y_preview_play_button = UiKit.make_row_button("试听", 17, 100.0)
	a11y_preview_play_button.name = "A11yPreviewPlay"
	a11y_preview_play_button.set_meta("a11y_value", A11Y_PREVIEW_INSTRUCTION)
	a11y_preview_play_button.pressed.connect(_on_a11y_preview_play_pressed)
	actions.add_child(a11y_preview_play_button)
	a11y_preview_stop_button = UiKit.make_row_button("停止", 17, 100.0)
	a11y_preview_stop_button.name = "A11yPreviewStop"
	# Always focusable: finishing a sample must not evict a listener's focus or
	# silently remove a row from the keyboard/controller walk.
	a11y_preview_stop_button.pressed.connect(_stop_a11y_preview)
	actions.add_child(a11y_preview_stop_button)

	var instruction := UiKit.make_label(A11Y_PREVIEW_INSTRUCTION, 14, Palette.UI_TEXT_DIM)
	instruction.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	instruction.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(instruction)
	a11y_preview_notice = UiKit.make_label("", 14, Palette.UI_TEXT_DIM)
	a11y_preview_notice.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	a11y_preview_notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	a11y_preview_notice.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	a11y_preview_notice.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(a11y_preview_notice)
	_refresh_a11y_preview_tooltips()
	_refresh_a11y_preview_notice()


func _refresh_a11y_preview_tooltips() -> void:
	for control in [haptics_check, haptics_strength_slider, a11y_preview_option,
			a11y_preview_play_button, a11y_preview_stop_button]:
		if is_instance_valid(control):
			control.tooltip_text = tr(A11Y_PREVIEW_INSTRUCTION)
	_fit_a11y_preview_actions()


## clip_text keeps row controls from widening the card, but it also removes their
## natural text-width minimum. Restore only the width actually needed in this
## locale: Chinese stays compact, while English/Russian Play and Stop are not cut.
func _fit_a11y_preview_actions() -> void:
	for button in [a11y_preview_play_button, a11y_preview_stop_button]:
		if not is_instance_valid(button):
			continue
		var font: Font = button.get_theme_font("font")
		var font_size: int = button.get_theme_font_size("font_size")
		var width: float = font.get_string_size(tr(button.text), HORIZONTAL_ALIGNMENT_LEFT,
			-1, font_size).x + button.get_theme_stylebox("normal").get_minimum_size().x
		button.custom_minimum_size.x = maxf(100.0, ceilf(width + 4.0))


func _refresh_haptics_strength() -> void:
	if haptics_strength_value != null:
		L10n.bind_text(haptics_strength_value, "%d%%", [roundi(SaveData.haptics_strength * 100.0)])


func _refresh_a11y_preview_notice() -> void:
	if a11y_preview_notice == null:
		return
	var lines: Array[String] = []
	if A11y.preview_active():
		var selected := clampi(a11y_preview_option.selected, 0, A11Y_PREVIEW_LABELS.size() - 1)
		lines.append(tr("正在试听：%s") % tr(A11Y_PREVIEW_LABELS[selected]))
	var speech_report := A11y.capability_report()
	if bool(speech_report.get("audio_muted", false)):
		lines.append(tr("当前音量已静音；试听可能无声。"))
	elif (_a11y_preview_prepared or SaveData.screen_reader_enabled) \
			and not bool(speech_report.get("speech_available", false)):
		lines.append(tr("语音不可用：%s（提示音仍可试听）") % \
			L10n.render(String(speech_report.get("speech_detail", "未检测"))))
	if not SaveData.haptics_enabled:
		lines.append(tr("手柄震动已关闭；受伤和死亡试听也只播放声音。"))
	else:
		var connected := bool(Haptics.capability_report().get("connected", false))
		lines.append(tr("已连接手柄；仅受伤和死亡试听会震动，效果取决于设备支持。") if connected \
			else tr("未连接手柄；仍可使用声音辅助。"))
	a11y_preview_notice.text = "\n".join(lines)
	a11y_preview_notice.visible = not lines.is_empty()


func _on_haptics_toggled(enabled: bool) -> void:
	SaveData.set_haptics_enabled(enabled)
	_refresh_a11y_preview_notice()


func _on_haptics_strength_changed(value: float) -> void:
	SaveData.set_haptics_strength(value)
	_refresh_haptics_strength()


func _on_a11y_preview_selected(_index: int) -> void:
	_stop_a11y_preview()


func _on_a11y_preview_play_pressed() -> void:
	if not is_a11y_menu_open():
		return
	var index := a11y_preview_option.selected
	if index < 0 or index >= A11Y_PREVIEW_IDS.size():
		return
	# Probe/start while OFF, without setting screen_reader_enabled or touching
	# preferences. A missing speech engine must not prevent the authored tones.
	A11y.prepare_preview()
	_a11y_preview_prepared = true
	var started := A11y.preview_sample(A11Y_PREVIEW_IDS[index])
	_populate_voice_options()
	_refresh_a11y_status()
	_refresh_a11y_preview_notice()
	if not started:
		a11y_preview_notice.text = tr("试听未能开始；请检查声音输出。") \
			+ ("\n" + a11y_preview_notice.text if not a11y_preview_notice.text.is_empty() else "")
		a11y_preview_notice.visible = true


func _stop_a11y_preview() -> void:
	A11y.stop_preview()
	_refresh_a11y_preview_notice()


func _on_a11y_preview_finished() -> void:
	_refresh_a11y_preview_notice()


func _on_a11y_joy_connection_changed(_device: int, _connected: bool) -> void:
	if is_a11y_menu_open():
		_refresh_a11y_preview_notice()


func _refresh_a11y_status() -> void:
	if a11y_status_label == null:
		return
	var report := A11y.capability_report()
	if not bool(report["screen_reader_enabled"]):
		L10n.bind_text(a11y_status_label, "色盲模式：%s", [
			L10n.message(String(report["colorblind_label"]))])
		a11y_status_label.add_theme_color_override("font_color", Palette.UI_TEXT_DIM)
		return
	if bool(report["speech_available"]) and not bool(report["audio_muted"]):
		L10n.bind_text(a11y_status_label, "语音已就绪：%s", [
			L10n.message(String(report["speech_detail"]))])
		a11y_status_label.add_theme_color_override("font_color", Palette.UI_ACCENT)
	elif bool(report["audio_muted"]):
		L10n.bind_text(a11y_status_label, "语音可用，但当前音量已静音")
		a11y_status_label.add_theme_color_override("font_color", Palette.UI_DANGER)
	else:
		L10n.bind_text(a11y_status_label, "语音不可用：%s", [
			L10n.message(String(report["speech_detail"]))])
		a11y_status_label.add_theme_color_override("font_color", Palette.UI_DANGER)


func _build_colorblind_preview(parent: VBoxContainer) -> void:
	_colorblind_preview = HBoxContainer.new()
	_colorblind_preview.name = "ColorVisionPreview"
	_colorblind_preview.custom_minimum_size.y = 56.0
	_colorblind_preview.alignment = BoxContainer.ALIGNMENT_CENTER
	_colorblind_preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_colorblind_preview.draw.connect(_draw_colorblind_preview)
	parent.add_child(_colorblind_preview)
	var examples := [
		["res://assets/sprites/char/horse_run_0.png", Palette.Art.HORSE, Vector2(88, 52)],
		["res://assets/sprites/cactus2.png", Palette.Art.CACTUS, Vector2(52, 38)],
		["res://assets/sprites/char/cow_fly_0.png", Palette.Art.COW, Vector2(96, 52)],
	]
	for example in examples:
		var icon := TextureRect.new()
		icon.texture = load(example[0])
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.custom_minimum_size = example[2]
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_colorblind_preview.add_child(icon)
		Palette.bind_art(icon, example[1])


func _draw_colorblind_preview() -> void:
	var width := _colorblind_preview.size.x
	var height := _colorblind_preview.size.y
	_colorblind_preview.draw_rect(Rect2(0.0, 0.0, width, height), Palette.CITY_MID)
	_colorblind_preview.draw_rect(Rect2(0.0, height - 15.0, width, 15.0), Palette.ASPHALT)
	_colorblind_preview.draw_rect(Rect2(0.0, 0.0, width, height), Palette.UI_BORDER, false)


func _refresh_colorblind_preview(mode: int) -> void:
	colorblind_option.select(colorblind_option.get_item_index(mode))
	_colorblind_preview.queue_redraw()
	var background := Color("#263f57") if mode == SaveData.Colorblind.OFF else Palette.UI_PANEL
	_a11y_menu_card.add_theme_stylebox_override("panel",
		UiKit.panel_style(background, Palette.UI_BORDER))


func _on_colorblind_selected(index: int) -> void:
	var mode := colorblind_option.get_item_id(index)
	SaveData.set_colorblind_mode(mode)
	_refresh_a11y_status()
	_refresh_a11y_summary()
	A11y.announce_row(tr("色盲模式"), tr(SaveData.COLORBLIND_LABELS[mode]))


func _on_screen_reader_toggled(enabled: bool) -> void:
	if not enabled:
		_stop_a11y_preview()
	SaveData.set_screen_reader_enabled(enabled)
	_refresh_a11y_preview_notice()
	# Probing happens inside the setter's callback; the report below therefore
	# reflects the real result rather than the requested state.
	_refresh_a11y_status()
	_refresh_a11y_summary()
	# The probe is what fills the voice list, so the list is only meaningful once
	# the mode has been switched on and the probe has run.
	_populate_voice_options()
	if enabled and not bool(A11y.capability_report()["speech_available"]):
		L10n.bind_text(a11y_status_label, "语音不可用：%s", [
			L10n.message(String(A11y.capability_report()["speech_detail"]))])


func _on_earcons_toggled(enabled: bool) -> void:
	SaveData.set_earcons_enabled(enabled)
	_refresh_a11y_summary()


func _on_speech_rate_changed(value: float) -> void:
	SaveData.set_speech_rate(int(round(value)))


## Voices come from the live probe, so this is refreshed whenever the list could
## have changed. An empty list is a real answer -- it means narration has no voice
## to use -- and is shown as such rather than leaving the row blank.
func _populate_voice_options() -> void:
	if speech_voice_option == null:
		return
	var report := A11y.capability_report()
	var voices: Array = report["voices"]
	speech_voice_option.clear()
	if voices.is_empty():
		speech_voice_option.add_item(tr("（未检测到语音）"), 0)
		speech_voice_option.disabled = true
		_configure_a11y_focus()
		return
	speech_voice_option.disabled = false
	for i in voices.size():
		speech_voice_option.add_item(String(voices[i]), i)
	# Always offered: on a machine without usable system speech this is the only
	# narration available, and it must be selectable rather than implied.
	speech_voice_option.add_item(A11y.bundled_voice_name(), voices.size())
	_configure_a11y_focus()
	var current := String(report["speech_detail"])
	for i in voices.size():
		if String(voices[i]) == current:
			speech_voice_option.select(i)
			return
	if current == A11y.bundled_voice_name():
		speech_voice_option.select(voices.size())


func _on_speech_voice_selected(index: int) -> void:
	if index < 0 or index >= speech_voice_option.item_count:
		return
	SaveData.set_speech_voice(speech_voice_option.get_item_text(index))


func _on_status_key_pressed() -> void:
	# The button becomes a key listener: the next key the player presses becomes
	# the query key. `A11y` owns the capture because its `_input` runs before any
	# menu's `_unhandled_input`, so the capture is not bypassed by the pad routing.
	A11y.begin_status_key_capture()
	L10n.bind_text(status_key_button, "请按新的按键…（ESC 取消）")
	status_key_button.release_focus()


func _refresh_status_key_button() -> void:
	if status_key_button == null:
		return
	if A11y.is_capturing_status_key():
		L10n.bind_text(status_key_button, "请按新的按键…（ESC 取消）")
		return
	var keycode := A11y.status_key()
	var name := OS.get_keycode_string(keycode)
	L10n.bind_text(status_key_button, name if not name.is_empty() else "未设置")


func _on_status_key_changed(_keycode: int) -> void:
	_refresh_status_key_button()


## Align the three volume sliders and place their mute toggles in the last column.
func _add_volume_row(parent: VBoxContainer, label_text: String, initial_value: float,
		changed: Callable, channel: String) -> Dictionary:
	var row := HBoxContainer.new()
	row.name = "VolumeRow_%s" % channel
	row.add_theme_constant_override("separation", 12)
	row.custom_minimum_size.y = UiKit.ROW_CONTROL_HEIGHT
	parent.add_child(row)

	var label := UiKit.make_label(label_text, 19, Palette.UI_TEXT)
	label.custom_minimum_size.x = 150.0
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(label)

	var slider := HSlider.new()
	slider.min_value = 0.0
	slider.max_value = 1.0
	slider.step = 0.01
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# Centre the 16 px slider in the taller row so it lines up with the button beside
	# it instead of sitting against the top edge.
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.custom_minimum_size.x = 170.0
	slider.value = initial_value
	slider.value_changed.connect(changed)
	row.add_child(slider)

	var value_label := UiKit.make_label("", 18, Palette.UI_TEXT_DIM)
	L10n.bind_text(value_label, "%d%%", [roundi(initial_value * 100.0)])
	value_label.custom_minimum_size.x = 52.0
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(value_label)
	var mute := SpeakerButton.new()
	mute.name = "MuteButton_%s" % channel
	mute.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mute.pressed.connect(_on_channel_mute_pressed.bind(channel))
	row.add_child(mute)
	return {"slider": slider, "value": value_label, "row": row, "mute": mute}


func _populate_resolution_options() -> void:
	resolution_option.clear()
	var choices := SaveData.resolution_choices()
	for i in choices.size():
		var size: Vector2i = choices[i]
		var label := tr("显示器原生分辨率") if SaveData.fullscreen and size.x < 0 \
			else tr("%d × %d") % [size.x, size.y]
		resolution_option.add_item(label, i)
	resolution_option.select(SaveData.resolution_index)


func _open_settings() -> void:
	if _intro == Intro.RUNNING:
		return
	_settings_origin_focus = get_viewport().gui_get_focus_owner()
	if not is_instance_valid(_settings_origin_focus) \
			or not main_menu.is_ancestor_of(_settings_origin_focus):
		_settings_origin_focus = settings_button
	close_mode_selection()
	close_a11y_menu()
	_settings_from_pause = false
	layer = 20
	L10n.bind_text(settings_back_button, "返回标题")
	_show_settings()


func open_pause_settings() -> void:
	close_mode_selection()
	close_a11y_menu()
	_settings_from_pause = true
	L10n.bind_text(settings_back_button, "返回暂停菜单")
	_hide_title_controls_for_pause_settings()
	layer = 30
	visible = true
	_show_settings()


func _hide_title_controls_for_pause_settings() -> void:
	_pause_hidden_items.clear()
	var root := settings_overlay.get_parent()
	for child in root.get_children():
		if child == settings_overlay:
			continue
		if child is CanvasItem:
			_pause_hidden_items.append({"node": child, "visible": child.visible})
			child.visible = false


func _restore_title_controls_after_pause_settings() -> void:
	for item in _pause_hidden_items:
		var node := item.get("node") as CanvasItem
		if is_instance_valid(node):
			node.visible = bool(item.get("visible", true))
	_pause_hidden_items.clear()


func _show_settings() -> void:
	_refresh_settings()
	main_menu.visible = false
	settings_overlay.process_mode = Node.PROCESS_MODE_ALWAYS
	settings_overlay.visible = true
	settings_overlay.modulate.a = 0.0
	if _settings_card != null:
		_settings_card.pivot_offset = _settings_card.size * 0.5
		_settings_card.scale = Vector2(0.96, 0.96)
	var transition := settings_overlay.create_tween().set_parallel(true)
	transition.tween_property(settings_overlay, "modulate:a", 1.0, 0.18)
	if _settings_card != null:
		transition.tween_property(_settings_card, "scale", Vector2.ONE, 0.24) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	master_volume_slider.grab_focus()
	PadInput.quarantine()


func is_pause_settings_open() -> bool:
	return _settings_from_pause and settings_overlay.visible


func cancel_pause_settings() -> void:
	_hide_settings_popups()
	close_a11y_menu()
	_settings_from_pause = false
	settings_overlay.visible = false
	_restore_title_controls_after_pause_settings()
	main_menu.visible = true
	layer = 20


func _close_settings() -> void:
	if not settings_overlay.visible:
		return
	_hide_settings_popups()
	# The accessibility menu lives on top of the settings card; leaving settings must
	# not leave it behind, or it would reappear over the title on the next open.
	close_a11y_menu()
	settings_overlay.visible = false
	PadInput.quarantine()
	if _settings_from_pause:
		_settings_from_pause = false
		_restore_title_controls_after_pause_settings()
		settings_closed.emit()
	else:
		main_menu.visible = true
		if is_instance_valid(_settings_origin_focus) \
				and _settings_origin_focus.is_visible_in_tree():
			_settings_origin_focus.grab_focus()
		else:
			settings_button.grab_focus()


## 设置卡片的"返回标题"按钮。
##
## 设置可以从两个入口打开：标题主菜单（`_settings_from_pause == false`）和暂停菜单
## （`true`）。暂停入口的"返回标题"实际是"返回暂停菜单"，必须保持原 `_close_settings`
## 行为；只有标题入口才退回主标题，并让牛马归位、镜头平移到它们身上，使之后"开始游戏"
## 能再次把二者跑出屏幕外。
func _on_settings_back_pressed() -> void:
	if _settings_from_pause:
		_close_settings()
	else:
		_return_to_title_from_submenu()


func _hide_settings_popups() -> void:
	# Every OptionButton in either level, because a popup left open would float over
	# the title screen after the card it belongs to is gone.
	for option in [language_option, window_mode_option, resolution_option]:
		if is_instance_valid(option):
			option.get_popup().hide()
	_hide_a11y_popups()


func _hide_a11y_popups() -> void:
	for option in [colorblind_option, speech_voice_option, a11y_preview_option]:
		if is_instance_valid(option):
			option.get_popup().hide()


func _settings_controls() -> Array:
	# Visual order, used verbatim by the controller walk. Each audio row reads
	# label -> speaker -> slider, so the walk visits the speaker and then its slider
	# before moving to the next row, and every row contributes BOTH controls.
	#
	# `_show_settings` focuses `master_volume_slider` directly (it is the row the
	# player came to adjust), and that control is in this list, so a following
	# D-pad press moves to the next entry in reading order.
	return [language_option, master_volume_slider, master_mute_button,
		music_volume_slider, music_mute_button,
		sfx_volume_slider, sfx_mute_button,
		window_mode_option, resolution_option, auto_pause_check,
		a11y_button, settings_back_button]


func _focus_start() -> void:
	if start_button.is_visible_in_tree() and visible \
			and not settings_overlay.visible and not mode_overlay.visible \
			and not challenge_difficulty_overlay.visible:
		start_button.grab_focus()

func _limit_language_popup() -> void:
	var popup := language_option.get_popup()
	if popup.visible:
		# OptionButton sizes its popup to all rows on every open. Resize afterwards,
		# once the native scroll container exists; no custom input path is needed.
		var width := maxi(180, ceili(language_option.get_global_rect().size.x))
		popup.size = Vector2i(width, 140)


func _language_popup_scroll(node: Node) -> ScrollContainer:
	if node is ScrollContainer:
		return node as ScrollContainer
	for child in node.get_children(true):
		var scroll := _language_popup_scroll(child)
		if scroll != null:
			return scroll
	return null


func _on_language_popup_input(event: InputEvent) -> void:
	if not event is InputEventMouseButton or not event.pressed:
		return
	if event.button_index not in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		return
	var popup := language_option.get_popup()
	var scroll := _language_popup_scroll(popup)
	if scroll != null:
		# Explicitly forward wheels into the native scroller: an embedded PopupMenu
		# can otherwise consume them before its ScrollContainer sees the event.
		var direction := 1 if event.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1
		scroll.scroll_vertical += direction * 32
		popup.set_input_as_handled()


func _on_language_selected(index: int) -> void:
	if index >= 0 and index < L10n.LOCALES.size():
		L10n.set_language(L10n.LOCALES[index])


func _on_language_changed() -> void:
	for star in _orbit_stars:
		star.tooltip_text = tr(CactusDialogue.LINES[star.dialogue_id])
	# Old-language samples/popups must not survive a text-only locale refresh.
	_stop_a11y_preview()
	_hide_a11y_popups()
	_refresh_a11y_preview_tooltips()
	_on_records_changed(SaveData.best_score, SaveData.best_distance_meters)
	_refresh_prompts()
	_refresh_a11y_summary()
	_refresh_a11y_status()
	_refresh_status_key_button()
	_refresh_challenge_difficulty()
	_populate_voice_options()
	if language_option != null:
		language_option.select(L10n.locale_index())
	if window_mode_option != null:
		window_mode_option.set_item_text(0, tr("全屏"))
		window_mode_option.set_item_text(1, tr("窗口化"))
	if colorblind_option != null:
		for i in colorblind_option.item_count:
			var mode := colorblind_option.get_item_id(i)
			colorblind_option.set_item_text(i, tr(SaveData.COLORBLIND_LABELS[mode]))
	if a11y_preview_option != null:
		for i in A11Y_PREVIEW_LABELS.size():
			a11y_preview_option.set_item_text(i, tr(A11Y_PREVIEW_LABELS[i]))
	_refresh_haptics_strength()
	if resolution_option != null:
		_populate_resolution_options()
	if settings_back_button != null:
		L10n.bind_text(settings_back_button,
			"返回暂停菜单" if _settings_from_pause else "返回标题")
	_refresh_mute_buttons()
	_fit_title()


func _fit_title() -> void:
	if _title_label == null:
		return
	var font: Font = L10n.font
	var translated := tr("奶牛追马")
	var font_size := 62
	while font_size > 28 and font.get_string_size(translated,
			HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > 438.0:
		font_size -= 1
	_title_label.add_theme_font_size_override("font_size", font_size)


func _refresh_prompts() -> void:
	hint.text = PadInput.hint("menu")
	L10n.bind_text(mode_note, "选择一种玩法开始；按 %s 可返回标题。", [
		PadInput.button_label("back") if PadInput.is_gamepad() else "ESC"])
	L10n.bind_text(challenge_description,
		"初始 3 心，每跑 1000 米 +1 心。\n2000 米迎战 Boss 诺米。\n%s跳跃 / %s 下蹲，躲牛撞鹅。", [
		PadInput.button_label("accept") + " " if PadInput.is_gamepad() else L10n.message("空格"),
		PadInput.button_label("crouch") if PadInput.is_gamepad() else "S"])
	settings_note.text = PadInput.hint("settings")


func handle_pad(command: StringName) -> void:
	if not visible or _intro == Intro.RUNNING:
		return
	if a11y_menu_overlay != null and a11y_menu_overlay.visible:
		# The second-level menu sits on top of the settings card, so it consumes pad
		# input first. UiKit handles an open native popup before anything else.
		if UiKit.pad_menu(_a11y_controls(), command):
			return
		if command in [&"back", &"menu"]:
			close_a11y_menu()
		return
	if settings_overlay.visible:
		# UiKit consumes Back for an open native popup before closing settings.
		if UiKit.pad_menu(_settings_controls(), command):
			return
		if command in [&"back", &"menu"]:
			_close_settings()
		return
	if challenge_difficulty_overlay.visible:
		if command in [&"back", &"menu"]:
			_back_to_mode_selection()
		else:
			UiKit.pad_menu([casual_button, hardcore_button, difficulty_back_button],
				command, true)
		return
	if mode_overlay.visible:
		if command in [&"back", &"menu"]:
			_return_to_title_from_submenu()
		else:
			# The two mode cards sit side by side, so left/right walks between them.
			UiKit.pad_menu([endless_button, challenge_button, mode_back_button], command, true)
		return
	UiKit.pad_menu(_main_controls(), command)


func _refresh_settings() -> void:
	master_volume_slider.set_value_no_signal(SaveData.master_volume)
	L10n.bind_text(master_volume_value, "%d%%", [roundi(SaveData.master_volume * 100.0)])
	music_volume_slider.set_value_no_signal(SaveData.music_volume)
	L10n.bind_text(music_volume_value, "%d%%", [roundi(SaveData.music_volume * 100.0)])
	sfx_volume_slider.set_value_no_signal(SaveData.sfx_volume)
	L10n.bind_text(sfx_volume_value, "%d%%", [roundi(SaveData.sfx_volume * 100.0)])
	_refresh_mute_buttons()
	window_mode_option.select(0 if SaveData.fullscreen else 1)
	_populate_resolution_options()
	auto_pause_check.set_pressed_no_signal(SaveData.auto_pause_on_focus_loss)
	_refresh_a11y_summary()


func play_open() -> void:
	if _menu_root == null:
		return
	# A return from gameplay/settings must never resurrect an old mode card.
	cancel_pause_settings()
	close_mode_selection()
	# ...and the menu must be back in its idle chase, not stuck with the cast
	# parked off-screen from an intro that ran before the run started.
	reset_intro()
	layer = 20
	_focus_start.call_deferred()
	_menu_root.modulate.a = 0.0
	var transition := _menu_root.create_tween()
	transition.tween_property(_menu_root, "modulate:a", 1.0, 0.24) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)


func _on_start_pressed() -> void:
	# The intro owns the transition: the mode card opens when the horse has left the
	# frame, never on this frame.
	_request_start()


func _on_quit_pressed() -> void:
	get_tree().quit()


func _on_master_volume_changed(value: float) -> void:
	SaveData.set_master_volume(value)
	L10n.bind_text(master_volume_value, "%d%%", [roundi(value * 100.0)])
	# Dragging the slider to a real level is itself an unmute, so the icon must
	# follow immediately or it would claim the channel is silent while it is audible.
	_refresh_mute_buttons()


func _on_music_volume_changed(value: float) -> void:
	SaveData.set_music_volume(value)
	L10n.bind_text(music_volume_value, "%d%%", [roundi(value * 100.0)])
	_refresh_mute_buttons()


func _on_sfx_volume_changed(value: float) -> void:
	SaveData.set_sfx_volume(value)
	L10n.bind_text(sfx_volume_value, "%d%%", [roundi(value * 100.0)])
	_refresh_mute_buttons()


## Each row's speaker toggles ONLY that channel, and never changes a slider. The
## chosen level is remembered, so unmuting restores exactly the volume the player
## had set rather than a default.
func _on_channel_mute_pressed(channel: String) -> void:
	SaveData.toggle_channel_muted(channel)
	_refresh_mute_buttons()
	_announce_mute_state(channel)


## Keep every icon, tooltip and spoken state in one place, so a button can never
## show a speaker with sound arcs while its channel is silent.
func _refresh_mute_buttons() -> void:
	for entry in [["master", master_mute_button], ["music", music_mute_button],
			["sfx", sfx_mute_button]]:
		var channel := String(entry[0])
		var button := entry[1] as Button
		if not is_instance_valid(button):
			continue
		var muted: bool = SaveData.channel_muted(channel)
		(button as SpeakerButton).muted = muted
		var action := "取消静音" if muted else "静音"
		button.tooltip_text = tr(action)
		button.set_meta("a11y_label", action)
		button.set_meta("a11y_state", "已静音" if muted else "有声")
		button.queue_redraw()


## Spoken feedback for the toggle, matching the pattern the other toggles use. The
## channel is named so a screen-reader user knows WHICH row changed.
func _announce_mute_state(channel: String) -> void:
	if not SaveData.screen_reader_enabled:
		return
	var names := {"master": "总音量", "music": "音乐", "sfx": "音效"}
	A11y.speak(tr("%s，%s") % [tr(String(names.get(channel, "静音"))),
		tr("已关闭" if SaveData.channel_muted(channel) else "已开启")],
		A11y.Priority.NORMAL, "", 0.0, false)


func _on_window_mode_selected(index: int) -> void:
	SaveData.set_window_mode(index == 0)
	_populate_resolution_options()


func _on_resolution_selected(index: int) -> void:
	SaveData.set_resolution(index)


func _on_auto_pause_toggled(enabled: bool) -> void:
	SaveData.set_auto_pause(enabled)


func _input(event: InputEvent) -> void:
	if not visible or mode_overlay == null:
		return
	if challenge_difficulty_overlay != null and challenge_difficulty_overlay.visible:
		if event.is_action_pressed("back"):
			_back_to_mode_selection()
			get_viewport().set_input_as_handled()
			return
		if event is InputEventKey and event.pressed and not event.echo:
			if event.keycode in [KEY_1, KEY_KP_1]:
				_confirm_challenge_difficulty(0)
				get_viewport().set_input_as_handled()
			elif event.keycode in [KEY_2, KEY_KP_2]:
				_confirm_challenge_difficulty(1)
				get_viewport().set_input_as_handled()
		return
	if not mode_overlay.visible:
		return
	if event.is_action_pressed("back"):
		_return_to_title_from_submenu()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode in [KEY_1, KEY_KP_1]:
			select_mode(0)
			get_viewport().set_input_as_handled()
		elif event.keycode in [KEY_2, KEY_KP_2]:
			select_mode(1)
			get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	if not visible or not event.is_action_pressed("back"):
		return
	# Back leaves the deepest open level first, so one press never skips a level.
	if a11y_menu_overlay != null and a11y_menu_overlay.visible:
		close_a11y_menu()
		get_viewport().set_input_as_handled()
	elif settings_overlay.visible:
		_close_settings()
		get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	if not visible or _horse_frames.is_empty() or is_pause_settings_open():
		return
	_t += delta
	if _orbit_layer.visible:
		for star in _orbit_stars:
			star.update_position(_t)
	var charge := clampf(_intro_elapsed / INTRO_RUN_SECONDS, 0.0, 1.0)
	_run_anim += delta * lerpf(13.0, 23.0, charge)
	var frame := int(_run_anim) % _horse_frames.size()
	horse.texture = _horse_frames[frame]
	cow.texture = _cow_frames[frame]
	hint.modulate.a = 0.95 + 0.05 * sin(_t * 3.0)
	if _intro == Intro.RUNNING:
		_advance_intro(delta)


func _advance_intro(delta: float) -> void:
	_intro_elapsed += delta
	var progress := clampf(_intro_elapsed / INTRO_RUN_SECONDS, 0.0, 1.0)
	var eased := progress * progress
	var exit_x := intro_escape_x() + INTRO_COW_OFFSET
	horse.position.x = lerpf(_intro_horse_from, exit_x, eased)
	cow.position.x = lerpf(_intro_cow_from, exit_x - INTRO_COW_OFFSET, eased)
	if progress >= 1.0:
		_intro = Intro.DONE
		_open_mode_selection_now()


func intro_escape_x() -> float:
	return maxf(800.0, _chase_stage.size.x) + 8.0


func _request_start() -> void:
	if _intro == Intro.RUNNING or not main_menu.visible:
		return
	if _intro == Intro.DONE:
		reset_intro()
	_intro = Intro.RUNNING
	_sync_orbit_visibility()
	_intro_elapsed = 0.0
	_intro_horse_from = horse.position.x
	_intro_cow_from = cow.position.x
	start_button.release_focus()
	PadInput.quarantine()


func reset_intro() -> void:
	_intro = Intro.IDLE
	_sync_orbit_visibility()
	_intro_elapsed = 0.0
	horse.position = _horse_home
	cow.position = _cow_home


func _open_mode_selection_now() -> void:
	show_mode_selection()
