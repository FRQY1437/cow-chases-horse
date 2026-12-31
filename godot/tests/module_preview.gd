extends Node
## Renders the 15 road modules to PNG previews plus a machine-readable layout dump
## and a human-readable design table.
##
## WHY THIS EXISTS. The brief asks for a layout preview of the 15 modules as a
## deliverable. A text table of coordinates is not reviewable: the whole point of
## the change is that a module has a READABLE SHAPE, and the only honest way to
## review that is to look at it. So this draws each module to scale, with the real
## collider boxes, the enforced net clearance annotated, and the jump arc overlaid,
## and also emits the numbers so a reviewer can check the drawing.
##
## Outputs into `_module_preview/`:
##   module_XX_name.png    one to-scale card per module
##   all_modules.png       all 15 stacked, for a single-page overview
##   module_layouts.json   machine-readable layout (positions, clearances, metadata)
##   module_layouts.md     the design table
##
## Uses a real `Image` rather than a Control so it works under `--headless`, which
## is the only way this can run in CI.

const OUT_DIR := "res://../_module_preview"
## Pixels per world pixel in the preview. Modules run 33..790 px long, so 1.0 keeps
## them comparable and fits the widest inside a 900 px card with a margin.
const SCALE := 1.0
const CARD_W := 940
const CARD_H := 200
const LANE_Y := 150
const MARGIN := 40
## Speeds the layout is dumped at. 300 = the run's start, 900 = mid, 1500 = max.
const SPEEDS := [300.0, 900.0, 1500.0]

var _img: Image
var _rows: Array = []


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var cat := RoadModules.catalog()

	var sheets := []
	for m in cat:
		var card := _draw_module_card(m, 900.0)
		sheets.append(card)
		var fn := "%s/module_%02d_%s.png" % [OUT_DIR, int(m["id"]),
			String(m["name"])]
		card.save_png(ProjectSettings.globalize_path(fn))

	# One combined sheet: every module stacked.
	var all := Image.create(CARD_W, CARD_H * cat.size(), false, Image.FORMAT_RGBA8)
	all.fill(Color(0.10, 0.11, 0.14, 1.0))
	for i in sheets.size():
		all.blit_rect(sheets[i], Rect2i(0, 0, CARD_W, CARD_H), Vector2i(0, CARD_H * i))
	all.save_png(ProjectSettings.globalize_path("%s/all_modules.png" % OUT_DIR))

	_dump_json(cat)
	_dump_markdown(cat)
	print("")
	print("=== module previews written to %s ===" % OUT_DIR)
	print("  %d module cards + all_modules.png + module_layouts.json + module_layouts.md"
		% cat.size())
	get_tree().quit(0)


# ---------------------------------------------------------------- drawing
## A to-scale card for one module: lane, collider boxes, clearance gates, jump arc.
func _draw_module_card(m: Dictionary, speed: float) -> Image:
	var img := Image.create(CARD_W, CARD_H, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.10, 0.11, 0.14, 1.0))
	var lay := RoadModules.layout(m, 0.0, speed)
	var span: float = RoadModules.module_span(m, speed)
	# Fit the card.
	var usable := float(CARD_W - MARGIN * 2)
	var sc: float = minf(1.0, usable / maxf(span, 1.0))
	var x0 := float(MARGIN)

	# Lane line.
	_hline(img, int(x0), int(x0 + span * sc), LANE_Y, Color(0.32, 0.34, 0.40))

	# The player's box at the module's start, drawn for scale reference.
	_pbox(img, int(x0), LANE_Y, RoadModules.STAND_HALF_W * sc * 2.0,
		RoadModules.STAND_H * sc, Color(0.35, 0.62, 0.95, 0.55))

	# Cactus colliders + cow colliders.
	for i in lay.size():
		var e: Dictionary = lay[i]
		var lx := x0 + float(e["left"]) * sc
		var rx := x0 + float(e["right"]) * sc
		var w: float = maxf(rx - lx, 2.0)
		var k := int(e["kind"])
		if k == RoadModules.K_CACTUS:
			var top: float = float(e["top"]) * sc
			_fill(img, int(lx), LANE_Y - int(top), int(w), int(top),
				Color(0.30, 0.78, 0.40, 0.92))
			_outline(img, int(lx), LANE_Y - int(top), int(w), int(top),
				Color(0.70, 1.0, 0.75))
		else:
			var top2: float = RoadModules.COW_TOP * sc
			var under: float = RoadModules.COW_UNDER * sc
			_fill(img, int(lx), LANE_Y - int(top2), int(w), int(top2 - under),
				Color(0.92, 0.45, 0.35, 0.92))
			_outline(img, int(lx), LANE_Y - int(top2), int(w), int(top2 - under),
				Color(1.0, 0.80, 0.72))
		# Clearance gate annotation between consecutive hazards.
		if i > 0:
			var gap_px: float = float(e["gate_net"])
			var gl := x0 + float((lay[i - 1] as Dictionary)["right"]) * sc
			var gr := lx
			_hline(img, int(gl), int(gr), LANE_Y + 14, Color(0.95, 0.85, 0.35, 0.9))
			var label := "%.0f" % gap_px
			_text(img, int((gl + gr) * 0.5) - label.length() * 3,
				LANE_Y + 20, label, Color(0.98, 0.92, 0.60))

	# Jump arc overlaid from the module's first hazard approach, to show what the
	# spacing demands in terms of the real trajectory.
	_arc(img, x0, sc)

	# Header text: id, name, mode, and the enforced internal clearances.
	var hdr := "#%02d %s  [%s]" % [int(m["id"]), String(m["name"]),
		String(m["mode"])]
	_text(img, MARGIN, 18, hdr, Color(0.95, 0.96, 1.0))
	var sub := "tier %d  entry=%s  exit(derived)=%s  tail=%.2fs  span@900=%.0fpx" % [
		int(m["tier"]), String(m["entry"]), RoadModules.derived_exit(m),
		float(m["tail"]), span]
	_text(img, MARGIN, 32, sub, Color(0.62, 0.66, 0.76))
	if not lay.is_empty():
		var gates := []
		for i in range(1, lay.size()):
			gates.append("%.0f" % float((lay[i] as Dictionary)["gate_net"]))
		_text(img, MARGIN, 46, "net clearances (px, @900): %s   floor=%d" % [
			", ".join(gates) if not gates.is_empty() else "-",
			int(RoadModules.MIN_CLEAR)], Color(0.72, 0.88, 0.72))
	_text(img, MARGIN, LANE_Y + 34, "lane", Color(0.45, 0.48, 0.56))
	return img


func _arc(img: Image, x0: float, sc: float) -> void:
	var traj := RoadModules.trajectory()
	var prev := Vector2i(-1, -1)
	for i in traj.size():
		var h: float = traj[i] * sc
		var p := Vector2i(int(x0 + i * 8.0), int(LANE_Y - h))
		if prev.x >= 0:
			_dot_line(img, prev, p, Color(0.95, 0.75, 0.30, 0.45))
		prev = p


func _dot_line(img: Image, a: Vector2i, b: Vector2i, c: Color) -> void:
	var n := maxi(absi(b.x - a.x), absi(b.y - a.y))
	if n <= 0:
		return
	for i in n:
		var t := float(i) / float(n)
		var x := int(lerpf(a.x, b.x, t))
		var y := int(lerpf(a.y, b.y, t))
		if x >= 0 and x < img.get_width() and y >= 0 and y < img.get_height():
			img.set_pixel(x, y, c)


func _hline(img: Image, x1: int, x2: int, y: int, c: Color) -> void:
	for x in range(maxi(0, x1), mini(img.get_width(), x2 + 1)):
		if y >= 0 and y < img.get_height():
			img.set_pixel(x, y, c)


func _fill(img: Image, x: int, y: int, w: int, h: int, c: Color) -> void:
	for iy in range(maxi(0, y), mini(img.get_height(), y + h)):
		for ix in range(maxi(0, x), mini(img.get_width(), x + w)):
			img.set_pixel(ix, iy, c)


func _outline(img: Image, x: int, y: int, w: int, h: int, c: Color) -> void:
	_hline(img, x, x + w, y, c)
	_hline(img, x, x + w, y + h, c)
	for iy in range(maxi(0, y), mini(img.get_height(), y + h)):
		if x >= 0 and x < img.get_width():
			img.set_pixel(x, iy, c)
		if x + w >= 0 and x + w < img.get_width():
			img.set_pixel(x + w, iy, c)


func _pbox(img: Image, x: int, lane: int, w: float, h: float, c: Color) -> void:
	_outline(img, x, lane - int(h), int(w), int(h), c)


## A tiny 3x5 bitmap font, because `--headless` has no font server and the preview
## must render without a display.
const GLYPHS := {
	"0": ["111","101","101","101","111"], "1": ["010","110","010","010","111"],
	"2": ["111","001","111","100","111"], "3": ["111","001","111","001","111"],
	"4": ["101","101","111","001","001"], "5": ["111","100","111","001","111"],
	"6": ["111","100","111","101","111"], "7": ["111","001","001","001","001"],
	"8": ["111","101","111","101","111"], "9": ["111","101","111","001","111"],
	"A": ["111","101","111","101","101"], "B": ["110","101","110","101","110"],
	"C": ["111","100","100","100","111"], "D": ["110","101","101","101","110"],
	"E": ["111","100","111","100","111"], "F": ["111","100","111","100","100"],
	"G": ["111","100","101","101","111"], "H": ["101","101","111","101","101"],
	"I": ["111","010","010","010","111"], "J": ["001","001","001","101","111"],
	"K": ["101","101","110","101","101"], "L": ["100","100","100","100","111"],
	"M": ["101","111","111","101","101"], "N": ["110","101","101","101","101"],
	"O": ["111","101","101","101","111"], "P": ["111","101","111","100","100"],
	"Q": ["111","101","101","111","011"], "R": ["111","101","111","110","101"],
	"S": ["111","100","111","001","111"], "T": ["111","010","010","010","010"],
	"U": ["101","101","101","101","111"], "V": ["101","101","101","101","010"],
	"W": ["101","101","111","111","101"], "X": ["101","101","010","101","101"],
	"Y": ["101","101","010","010","010"], "Z": ["111","001","010","100","111"],
	"#": ["101","111","101","111","101"], "/": ["001","001","010","100","100"],
	"=": ["000","111","000","111","000"], "-": ["000","000","111","000","000"],
	".": ["000","000","000","000","010"], "_": ["000","000","000","000","111"],
	",": ["000","000","000","010","100"], ":": ["000","010","000","010","000"],
	" ": ["000","000","000","000","000"],
}


func _text(img: Image, x: int, y: int, s: String, c: Color) -> void:
	var cx := x
	for ch in s.to_upper():
		var g: Array = GLYPHS.get(ch, GLYPHS[" "])
		for ry in g.size():
			var row: String = g[ry]
			for rx in row.length():
				if row[rx] == "1":
					var px := cx + rx * 2
					var py := y + ry * 2
					for dy in 2:
						for dx in 2:
							if px + dx < img.get_width() and py + dy < img.get_height() \
									and px + dx >= 0 and py + dy >= 0:
								img.set_pixel(px + dx, py + dy, c)
		cx += 8


# ---------------------------------------------------------------- dumps
func _dump_json(cat: Array) -> void:
	var out := {
		"generated_by": "tests/module_preview.gd",
		"min_net_clearance_px": RoadModules.MIN_CLEAR,
		"cactus_chain_time_s": RoadModules.CACTUS_CHAIN_TIME,
		"design_margin_px": RoadModules.DESIGN_MARGIN,
		"measured_cactus_collider": {
			"worst_case_width_px": RoadModules.CACTUS_HIT_W,
			"top_min_px": RoadModules.CACTUS_TOP_MIN,
			"top_max_px": RoadModules.CACTUS_TOP_MAX,
		},
		"jump": {
			"apex_px": RoadModules.apex(),
			"air_frames": RoadModules.air_frames(),
		},
		"modules": [],
	}
	for m in cat:
		var entry := {
			"id": int(m["id"]),
			"name": String(m["name"]),
			"mode": String(m["mode"]),
			"tier": int(m["tier"]),
			"entry": String(m["entry"]),
			"exit_derived": RoadModules.derived_exit(m),
			"tail_seconds": float(m["tail"]),
			"cost": RoadModules.cost(m),
			"recovery_seconds": RoadModules.recovery_seconds(m),
			"note": String(m["note"]),
			"layouts": {},
		}
		for spd in SPEEDS:
			var lay := RoadModules.layout(m, 0.0, spd)
			var items := []
			for i in lay.size():
				var e: Dictionary = lay[i]
				items.append({
					"kind": "cactus" if int(e["kind"]) == RoadModules.K_CACTUS \
						else "flying_cow",
					"left_px": snappedf(float(e["left"]), 0.01),
					"right_px": snappedf(float(e["right"]), 0.01),
					"collider_w_px": snappedf(float(e["w"]), 0.01),
					"collider_top_px": snappedf(float(e["top"]), 0.01),
					"net_clearance_before_px": snappedf(float(e["gate_net"]), 0.01),
				})
			entry["layouts"]["%d" % int(spd)] = {
				"obstacles": items,
				"span_px": snappedf(RoadModules.module_span(m, spd), 0.01),
			}
		out["modules"].append(entry)
	var f := FileAccess.open(ProjectSettings.globalize_path(
		"%s/module_layouts.json" % OUT_DIR), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(out, "  "))
		f.close()


func _dump_markdown(cat: Array) -> void:
	var lines := []
	lines.append("# 15 road modules: design table")
	lines.append("")
	lines.append("Generated by `godot/tests/module_preview.gd`. All clearances are")
	lines.append("**horizontal NET clearance** (edge to edge), not centre-to-centre.")
	lines.append("")
	lines.append("Hard floor: **%d px**. Cactus chain time: **%.2f s**."
		% [int(RoadModules.MIN_CLEAR), RoadModules.CACTUS_CHAIN_TIME])
	lines.append("The frame-based solver remains the final solvability check.")
	lines.append("Design margin on every gate: %d px." % int(RoadModules.DESIGN_MARGIN))
	lines.append("")
	lines.append("| # | module | operation rhythm | tier | entry | exit (derived) | tail | cost | recovery |")
	lines.append("|---|---|---|---|---|---|---|---|---|")
	for m in cat:
		lines.append("| %d | `%s` | %s | %d | %s | %s | %.2fs | %.1f | %.2fs |" % [
			int(m["id"]), String(m["name"]), String(m["mode"]), int(m["tier"]),
			String(m["entry"]), RoadModules.derived_exit(m), float(m["tail"]),
			RoadModules.cost(m), RoadModules.recovery_seconds(m)])
	lines.append("")
	lines.append("## Enforced internal net clearances (px)")
	lines.append("")
	lines.append("| # | module | @300 px/s | @900 px/s | @1500 px/s | span @900 |")
	lines.append("|---|---|---|---|---|---|")
	for m in cat:
		var g := {}
		for spd in SPEEDS:
			var gates := []
			var lay := RoadModules.layout(m, 0.0, spd)
			for i in range(1, lay.size()):
				gates.append("%.0f" % float((lay[i] as Dictionary)["gate_net"]))
			g["%d" % int(spd)] = ", ".join(gates) if not gates.is_empty() else "-"
		lines.append("| %d | `%s` | %s | %s | %s | %.0f px |" % [
			int(m["id"]), String(m["name"]), g["300"], g["900"], g["1500"],
			RoadModules.module_span(m, 900.0)])
	lines.append("")
	lines.append("## Notes")
	lines.append("")
	for m in cat:
		lines.append("- **#%d `%s`** -- %s" % [int(m["id"]), String(m["name"]),
			String(m["note"])])
	var f := FileAccess.open(ProjectSettings.globalize_path(
		"%s/module_layouts.md" % OUT_DIR), FileAccess.WRITE)
	if f != null:
		f.store_string("\n".join(lines) + "\n")
		f.close()
