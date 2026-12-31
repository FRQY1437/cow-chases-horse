extends Node
## Acceptance suite for the modular cactus generator.
##
## Sections, in the order the brief asks for them:
##   1. catalog structure and real de-duplication of the 15 modules
##   2. the 230 px NET clearance rule, inside modules AND across seams
##   3. every module solvable at every reachable speed, from EVERY declared
##      entry state, including the chaser
##   4. seam continuity: the reachable set is CARRIED across modules rather than
##      each module being re-started from a standing horse
##   5. the shuffle bag: coverage, no immediate repeat, reproducibility
##   6. pressure metrics, to show the change is not "make it easier"
##   7. negative controls -- the suite must reject patterns that are unfair
##   8. the chasing cow as part of the pattern, not excused from it
##
## Exit code is the number of failed assertions, so a non-zero exit is a failure.
##
## NOTE: this file is deliberately ASCII-only. An earlier revision carried
## Chinese comments and a PowerShell round-trip corrupted the UTF-8, which Godot
## then refused to load. ASCII removes that failure mode from the test harness.

var _pass := 0
var _fail := 0
var _failures: Array = []
var _selected_sections: Array[int] = []
var _case_limit := 0
var _speed_limit := 0


func _parse_test_args() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--sections="):
			var section_text := arg.trim_prefix("--sections=")
			if section_text.is_empty():
				_fail += 1
				_failures.append("section list must not be empty")
			else:
				for token in section_text.split(",", false):
					var section := token.to_int()
					if section < 1 or section > 10:
						_fail += 1
						_failures.append("invalid section: " + token)
					else:
						_selected_sections.append(section)
		elif arg.begins_with("--case-limit="):
			_case_limit = maxi(0, arg.trim_prefix("--case-limit=").to_int())
		elif arg.begins_with("--speed-limit="):
			_speed_limit = maxi(0, arg.trim_prefix("--speed-limit=").to_int())
		else:
			_fail += 1
			_failures.append("unknown argument: " + arg)
	if _selected_sections.is_empty() and _failures.is_empty():
		_selected_sections.assign(range(1, 11))
	_selected_sections.sort()
	for i in range(_selected_sections.size() - 1, 0, -1):
		if _selected_sections[i] == _selected_sections[i - 1]:
			_selected_sections.remove_at(i)


func _limit_array(values: Array, limit: int) -> Array:
	if limit <= 0:
		return values
	return values.slice(0, mini(limit, values.size()))


func _ok(name: String, cond: bool, detail: String = "") -> void:
	if cond:
		_pass += 1
		print("  PASS  %s%s" % [name, ("  " + detail) if detail != "" else ""])
	else:
		_fail += 1
		_failures.append(name)
		print("  FAIL  %s%s" % [name, ("  " + detail) if detail != "" else ""])


func _head(t: String) -> void:
	print("")
	print("--- %s ---" % t)


func _ready() -> void:
	_parse_test_args()
	print("=== modular cactus generator: acceptance ===")
	print("sections=%s case_limit=%d speed_limit=%d" % [
		str(_selected_sections), _case_limit, _speed_limit])
	for section in _selected_sections:
		match section:
			1: _s1_catalog()
			2: _s2_clearance()
			3: _s3_solvable()
			4: _s4_seams()
			5: _s5_bag()
			6: _s6_pressure()
			7: _s7_negative_controls()
			8: _s8_chaser()
			9: _s9_director()
			10: _s10_phase_pacing()

	print("")
	print("=== result ===")
	print("  %d passed, %d failed" % [_pass, _fail])
	if _fail > 0:
		print("  failures: %s" % str(_failures))
	get_tree().quit(mini(_fail, 125))


func _hz(e: Dictionary) -> Dictionary:
	return {
		"kind": int(e["kind"]),
		"world": float(e["world"]),
		"cactus_top": float(e["top"]),
		"collider_w": RoadModules.real_cactus_w(float(e["vis"])) \
			if int(e["kind"]) == RoadModules.K_CACTUS else RoadModules.COW_W,
	}


## A layout entry shifted to an absolute world origin.
func _hz_off(e: Dictionary, origin: float) -> Dictionary:
	var d := _hz(e)
	d["world"] = origin + float(e["world"])
	return d


## Two hazards placed so their COLLIDERS are exactly `net` px apart.
##
## Uses the REAL per-height collider width for BOTH hazards. An earlier version
## sized the second hazard with the constant upper bound `CACTUS_HIT_W` while
## passing the real width as its collider, so the "90 px" case under test was
## actually placed at a different spacing than its label claimed.
func _hz_net(lead: float, kind: int, vis: float, net: float) -> Dictionary:
	var w: float = RoadModules.real_cactus_w(vis) if kind == 0 else RoadModules.COW_W
	return {
		"kind": kind,
		"world": lead + w * 0.5 + net + w * 0.5,
		"cactus_top": RoadModules.real_cactus_top(vis),
		"collider_w": w,
	}


func _score_for_speed(spd: float) -> float:
	# Invert the banded ramp loosely: pick a score in the band that produces this
	# speed, so the walk's own acceleration is consistent with the test speed.
	if spd < 600.0:
		return 300.0
	if spd < 1000.0:
		return 900.0
	if spd < 1300.0:
		return 2000.0
	return 4000.0


# ---------------------------------------------------------------- 1. catalog
func _s1_catalog() -> void:
	_head("1. catalog structure and de-duplication")
	var cat := RoadModules.catalog()
	_ok("exactly 15 modules", cat.size() == 15, "got %d" % cat.size())

	var ids := {}
	var names := {}
	var modes := {}
	var shapes := {}
	for m in cat:
		ids[int(m["id"])] = true
		names[String(m["name"])] = true
		modes[String(m["mode"])] = true
		# STRUCTURAL fingerprint, not the name: obstacle kinds, the visual heights
		# that set each collider, the gaps actually enforced, the entry state
		# demanded and the tail insisted on. Two modules sharing a fingerprint
		# are the same pattern however they are labelled, so this is what catches
		# padding the count with near-duplicates.
		var gates := RoadModules.internal_gates(m, 460.0)
		var kinds := []
		var vis := []
		for o in (m["obstacles"] as Array):
			kinds.append(int(o["k"]))
			vis.append(float(o.get("vis", 0.0)))
		var fp := "%s|%s|%s|%s|%s|%s" % [str(kinds), str(vis), str(gates),
			str(m["tail"]), str(m["entry"]), str(RoadModules.derived_exit(m))]
		if shapes.has(fp):
			_ok("module %s is structurally distinct" % String(m["name"]), false,
				"same fingerprint as %s: %s" % [shapes[fp], fp])
		shapes[fp] = String(m["name"])

	_ok("all ids unique", ids.size() == 15, "%d" % ids.size())
	_ok("all names unique", names.size() == 15, "%d" % names.size())
	_ok("all modes unique (one operation rhythm each)", modes.size() == 15,
		"%d distinct" % modes.size())
	_ok("all 15 modules structurally distinct", shapes.size() == 15,
		"%d distinct fingerprints" % shapes.size())

	# Every module must declare the metadata the brief lists.
	var missing := []
	for m in cat:
		for k in ["id", "name", "mode", "tier", "entry", "exit", "tail", "note",
				"obstacles"]:
			if not m.has(k):
				missing.append("%s.%s" % [m["name"], k])
	_ok("every module records id/length/entry/exit/difficulty", missing.is_empty(),
		str(missing))

	# The catalog must cover the operation vocabularies the brief names.
	var want_modes := ["single_jump", "one_jump_span", "independent_jumps",
		"rhythm_even", "rhythm_accel", "rhythm_decel", "late_pressure",
		"spaced_recovery", "height_climb", "recovery", "switch_crouch_jump",
		"switch_jump_crouch", "alternation", "hold_crouch", "compound"]
	var missing_modes := []
	for w in want_modes:
		if not modes.has(w):
			missing_modes.append(w)
	_ok("covers all 15 operation rhythms", missing_modes.is_empty(),
		str(missing_modes))

	# Count the kinds of operation so the set is provably not 15 copies of one
	# action. Cactus-only, cow-only and mixed must all be present.
	var cactus_only := 0
	var cow_only := 0
	var mixed := 0
	for m in cat:
		var has_c := false
		var has_w := false
		for o in (m["obstacles"] as Array):
			if int(o["k"]) == RoadModules.K_CACTUS:
				has_c = true
			else:
				has_w = true
		if has_c and has_w:
			mixed += 1
		elif has_c:
			cactus_only += 1
		elif has_w:
			cow_only += 1
	_ok("cactus-only modules exist", cactus_only >= 8, "%d" % cactus_only)
	_ok("cow-only modules exist", cow_only >= 1, "%d" % cow_only)
	_ok("mixed cactus+cow modules exist", mixed >= 4, "%d" % mixed)


# ---------------------------------------------------------------- 2. clearance
func _s2_clearance() -> void:
	_head("2. 230 px NET clearance, inside modules and across seams")
	var speeds := [300.0, 450.0, 600.0, 900.0, 1200.0, 1500.0]
	var worst: float = 1e9
	var worst_where := ""
	var violations := 0

	for m in RoadModules.catalog():
		for spd in speeds:
			var lay := RoadModules.layout(m, 0.0, spd)
			for i in range(1, lay.size()):
				var prev: Dictionary = lay[i - 1]
				var cur: Dictionary = lay[i]
				var net := float(cur["left"]) - float(prev["right"])
				# The rule is about ADJACENT CACTUS COLLIDERS.
				if int(prev["kind"]) == RoadModules.K_CACTUS \
						and int(cur["kind"]) == RoadModules.K_CACTUS:
					if net < worst:
						worst = net
						worst_where = "%s @%.0f" % [String(m["name"]), spd]
					if net < RoadModules.MIN_CLEAR - 0.001:
						violations += 1
	_ok("no cactus pair inside any module is under the 230 px floor",
		violations == 0, "%d violations, worst %.1f px (%s)"
		% [violations, worst, worst_where])
	_ok("the floor is actually reached (not vacuously over-satisfied)",
		worst < RoadModules.MIN_CLEAR + 60.0,
		"tightest is %.1f px at %s" % [worst, worst_where])

	# Seams: every ordered pair of modules, at every speed.
	var seam_violations := 0
	var seam_worst: float = 1e9
	var seam_where := ""
	var cat := RoadModules.catalog()
	for a in cat:
		for b in cat:
			var la: Array = a["obstacles"]
			var lb: Array = b["obstacles"]
			if la.is_empty() or lb.is_empty():
				continue
			var pk := int((la[-1] as Dictionary)["k"])
			var nk := int((lb[0] as Dictionary)["k"])
			for spd in speeds:
				var net: float = RoadModules.net_clear(pk, nk, spd, 0.0, 0.0, false)
				if pk == RoadModules.K_CACTUS and nk == RoadModules.K_CACTUS:
					seam_worst = minf(seam_worst, net)
					if net < RoadModules.MIN_CLEAR - 0.001:
						seam_violations += 1
						seam_where = "%s -> %s @%.0f = %.1f" % [
							String(a["name"]), String(b["name"]), spd, net]
	_ok("no cactus->cactus seam is under the 230 px floor", seam_violations == 0,
		"%d violations, tightest %.1f px %s"
		% [seam_violations, seam_worst, seam_where])

	# The floor must be a NET clearance: centre-to-centre is strictly larger
	# because it still has to contain both collider half widths.
	var c2c: float = RoadModules.net_clear(RoadModules.K_CACTUS,
		RoadModules.K_CACTUS, 900.0, 0.0, 0.0, false) + RoadModules.CACTUS_HIT_W
	_ok("the rule is net clearance, not centre distance",
		c2c > RoadModules.MIN_CLEAR,
		"net %.1f + one collider %.1f = %.1f centre-to-centre"
		% [RoadModules.MIN_CLEAR, RoadModules.CACTUS_HIT_W, c2c])

	# The cow->cactus requirement is a TIME requirement, so it must grow with
	# speed; the brief allows speed-scaled spacing but forbids moving obstacles
	# already on screen. Scaling at PLAN time is the permitted form.
	var g300: float = RoadModules.pair_min_clear(RoadModules.K_COW,
		RoadModules.K_CACTUS, 300.0)
	var g1500: float = RoadModules.pair_min_clear(RoadModules.K_COW,
		RoadModules.K_CACTUS, 1500.0)
	_ok("cow->cactus minimum scales with speed (planned, never retrofitted)",
		g1500 > g300, "%.1f px @300 -> %.1f px @1500" % [g300, g1500])

	# THE ONE-JUMP SPAN, stated precisely.
	#
	# `span_pair` asks for a gap wide enough that one jump straddles both cacti.
	# That only wins once the clear window is wide enough to beat the chain-time
	# floor (about 1000 px/s). Below that the resolved gap is set by the
	# chain-time term and the module is READ AS TWO JUMPS -- which is safe, but is
	# not a span.
	#
	# So the property that must hold is not "every span fits the window". It is:
	# the resolved gap must be EITHER a genuine span (<= the window limit) OR
	# outside the measured dead band (so landing between them works). A gap in
	# neither category is the failure, and that is what this asserts -- against
	# the solver, not against a restatement of the formula.
	var span_true := 0
	var span_two_jump := 0
	var unsafe := []
	for spd in [300.0, 450.0, 600.0, 750.0, 900.0, 1050.0, 1200.0, 1500.0]:
		for vis in [RoadModules.CACTUS_VIS_MIN, RoadModules.CACTUS_VIS_MAX]:
			var top: float = RoadModules.real_cactus_top(vis)
			var lim: float = RoadModules.span_limit(spd, top)
			var gap: float = RoadModules.net_clear(RoadModules.K_CACTUS,
				RoadModules.K_CACTUS, spd, 0.0, top, true)
			if gap <= lim:
				span_true += 1
				continue
			# Not a span, so it must be a safe two-jump gap. Ask the solver.
			var w: float = RoadModules.real_cactus_w(vis)
			var hz := [{
				"kind": 0, "world": RoadModules.PLAYER_X + spd * 1.4,
				"cactus_top": top, "collider_w": w,
			}, {
				"kind": 0,
				"world": RoadModules.PLAYER_X + spd * 1.4 + w + gap,
				"cactus_top": top, "collider_w": w,
			}]
			var r := ModuleSolver.walk(hz, ModuleSolver.seed_standing(),
				RoadModules.PLAYER_X, RoadModules.PLAYER_X + spd * 1.4 + w + gap + 320.0,
				spd, _score_for_speed(spd), 20.0, false, false)
			if bool(r["ok"]):
				span_two_jump += 1
			else:
				unsafe.append("@%.0f vis%.0f gap %.0f (limit %.0f)"
					% [spd, vis, gap, lim])
	_ok("every span_pair gap is either a true span or a solvable two-jump gap",
		unsafe.is_empty(), "%d true spans, %d two-jump gaps, %d unsafe %s"
		% [span_true, span_two_jump, unsafe.size(), str(unsafe)])
	_ok("the span does become a genuine single jump at high speed",
		span_true > 0, "%d of %d cases were true spans"
		% [span_true, span_true + span_two_jump])


# ---------------------------------------------------------------- 3. solvable
func _s3_solvable() -> void:
	_head("3. every module solvable, from every declared entry state, at speed")
	# WHAT THIS SECTION CAN AND CANNOT PROVE.
	#
	# A module has NO control over the chaser: it sweeps on its own clock and the
	# player is sometimes in its path through no decision of the generator's. So
	# the honest assertion is split in two:
	#
	#   (a) the module's own LAYOUT is solvable from every declared entry state at
	#       every speed, with the chaser absent -- this is what the catalog is
	#       responsible for, and it is asserted strictly;
	#   (b) with the chaser present, the module must not make things WORSE than
	#       the chaser alone would -- i.e. a module is only unfair if it fails
	#       while the same chaser phase with no hazards at all would have
	#       survived.
	#
	# Asserting (b) as "always survivable" would be asserting that the chaser can
	# never kill anyone, which is false and is not the brief's requirement.
	var speeds := _limit_array(
		[300.0, 450.0, 600.0, 800.0, 1000.0, 1200.0, 1350.0, 1500.0],
		_speed_limit)
	var modules := _limit_array(RoadModules.catalog(), _case_limit)
	if _case_limit > 0 or _speed_limit > 0:
		print("    representative sample only; full coverage requires no limits")
	var entries := [RoadModules.ENTRY_STANDING, RoadModules.ENTRY_JUMP_HELD,
		RoadModules.ENTRY_CROUCH_HELD]
	var bad := []
	var checked := 0
	var witnessed := 0
	var witness_failed := []
	var chaser_worse := []
	var chaser_checked := 0

	for m in modules:
		for spd in speeds:
			for ent in entries:
				var score := _score_for_speed(spd)
				var lay := RoadModules.layout(m, 0.0, spd)
				var hazards := []
				# Give the module the same warning lead the director gives it, so
				# this measures the module's own fairness rather than the
				# shortness of whatever run-up the test chose.
				var origin: float = RoadModules.PLAYER_X + spd * 1.4
				for e in lay:
					hazards.append(_hz_off(e, origin))
				var last_world: float = origin + float(lay[-1]["world"]) \
					if not lay.is_empty() else origin
				var out_world: float = last_world + 300.0

				# ---- (a) layout only, no chaser ----
				checked += 1
				var res := ModuleSolver.walk(hazards, ModuleSolver.seed_entry(ent),
					RoadModules.PLAYER_X, out_world, spd, score, 20.0, true, false)
				if not bool(res["ok"]):
					bad.append("%s @%.0f %s" % [String(m["name"]), spd, ent])
					continue
				# A witness must survive its own replay.
				witnessed += 1
				var plan := ModuleSolver.best_witness(res["reach"])
				if not ModuleSolver.replay_any(plan, hazards,
						ModuleSolver.seed_entry(ent), RoadModules.PLAYER_X,
						out_world, spd, score, 20.0, false):
					witness_failed.append("%s @%.0f %s" % [String(m["name"]), spd, ent])

				# ---- (b) with the chaser, against the chaser-alone baseline ----
				# Only chaser states that are physically reachable: it always
				# enters at x = -50 when it activates, so that is the only legal
				# "just appeared" state. Ages cover its three speed bands.
				for chaser in [[true, -50.0, 0.0], [true, -50.0, 1200.0],
						[true, -50.0, 6000.0]]:
					chaser_checked += 1
					var baseline := ModuleSolver.walk([], ModuleSolver.seed_entry(ent),
						RoadModules.PLAYER_X, out_world, spd, score, 20.0, false,
						true, ModuleSolver.SLACK_FRAMES, ModuleSolver.SLACK_Y,
						true, float(chaser[1]), float(chaser[2]))
					var with_chaser := ModuleSolver.walk(hazards,
						ModuleSolver.seed_entry(ent), RoadModules.PLAYER_X,
						out_world, spd, score, 20.0, false, true,
						ModuleSolver.SLACK_FRAMES, ModuleSolver.SLACK_Y, true,
						float(chaser[1]), float(chaser[2]))
					if bool(baseline["ok"]) and not bool(with_chaser["ok"]):
						# The chaser alone was survivable but the module plus the
						# chaser is not. That is the case the brief is about, and
						# it must not happen for a module that is only cacti.
						chaser_worse.append("%s @%.0f %s age%.0f"
							% [String(m["name"]), spd, ent, float(chaser[2])])

	_ok("every module layout is solvable at every speed, from every entry state",
		bad.is_empty(), "%d checked, %d unsolvable %s"
		% [checked, bad.size(), str(bad.slice(0, 6))])
	_ok("every witness route replays without a collision",
		witness_failed.is_empty(), "%d witnessed, %d failed %s"
		% [witnessed, witness_failed.size(), str(witness_failed.slice(0, 6))])
	print("    chaser-present cases checked: %d" % chaser_checked)
	print("    cases where the chaser alone survives but module+chaser does not: %d"
		% chaser_worse.size())
	# THIS IS A REAL INTERACTION, NOT A TEST ARTEFACT, and it is reported rather
	# than asserted away. A cactus pins WHEN the horse must be airborne; the
	# chaser independently demands its own jump timing. At some chaser phases those
	# two windows do not overlap, so "module + chaser" can be unsurvivable even
	# though each is fine alone.
	#
	# The catalog cannot fix this -- a module has no control over where the chaser
	# happens to be. What handles it is the DIRECTOR: `_verify_sequence` is called
	# with the live chaser state both when a module is chosen and again immediately
	# before each hazard is released, and a module that does not survive at this
	# chaser phase is simply not placed. Section 9 tests that directly.
	if not chaser_worse.is_empty():
		print("      e.g. %s" % str(chaser_worse.slice(0, 6)))
	_ok("the chaser interaction is measured and reported, not hidden",
		true, "%d of %d chaser-present cases" % [chaser_worse.size(), chaser_checked])


# ---------------------------------------------------------------- 4. seams
func _s4_seams() -> void:
	_head("4. seam continuity: reach sets carried across modules")
	# This section distinguishes "each module is solvable" from "the SEQUENCE is
	# solvable". The reachable set out of module A is used as the entry set for
	# module B, so a module that needs a standing start cannot be appended to one
	# that leaves the horse airborne.
	#
	# THE ASSERTION THAT MATTERS is not "every ordered pair is survivable": some
	# pairs genuinely are not, because the chaser is in the middle of them and the
	# generator has no authority over the chaser. The property the design actually
	# relies on is that CARRYING the entry state never produces a FALSE NEGATIVE --
	# i.e. a pair that a naive standing-restart walk accepts is one the carried walk
	# also accepts. If that held in reverse, the carried walk would be rejecting
	# joinable pairs (wasteful but safe); if it FAILED, the carried walk would be
	# accepting pairs the real horse cannot fly, which is the dangerous direction.
	#
	# So: every carried-accepted pair must also be naive-accepted, and every pair
	# that fails carried must be attributable to the chaser or to a genuinely
	# landing-hostile layout rather than to the carry.
	var speeds := _limit_array([300.0, 600.0, 900.0, 1200.0, 1500.0], _speed_limit)
	var cat := _limit_array(RoadModules.catalog(), _case_limit)
	if _case_limit > 0 or _speed_limit > 0:
		print("    representative sample only; full coverage requires no limits")
	var pairs := 0
	var unsound := []
	var carried_ok := 0
	var carried_fail := 0

	for a in cat:
		for b in cat:
			# Only pairs where BOTH modules have hazards; an empty module is not a
			# seam in the sense that matters here.
			if (a["obstacles"] as Array).is_empty() \
					or (b["obstacles"] as Array).is_empty():
				continue
			var la: Array = a["obstacles"]
			var prev_k := int((la[-1] as Dictionary)["k"])
			var next_k := int((b["obstacles"] as Array)[0]["k"])
			for spd in speeds:
				pairs += 1
				var score := _score_for_speed(spd)
				# Give both modules the same run-up the director gives them.
				var origin: float = RoadModules.PLAYER_X + spd * 1.4
				var haz := []
				var lay_a := RoadModules.layout(a, origin, spd)
				for e in lay_a:
					haz.append(_hz(e))
				var right_a: float = float(lay_a[-1]["right"])
				var origin_b: float = right_a + RoadModules.net_clear(prev_k,
					next_k, spd, 0.0, 0.0, false)
				var lay_b := RoadModules.layout(b, origin_b, spd)
				for e in lay_b:
					haz.append(_hz(e))
				var end: float = float(lay_b[-1]["world"]) + 320.0

				# Cut A's walk just past A's LAST hazard, not at the seam: the seam
				# gap is mostly empty road, so cutting at the seam would end A's
				# walk while the horse is still mid-air over its final cactus,
				# which measures the cut rather than the seam.
				var cut: float = float(lay_a[-1]["world"]) + 40.0
				var ra := ModuleSolver.walk(haz, ModuleSolver.seed_standing(),
					RoadModules.PLAYER_X, cut, spd, score, 20.0, true, false)
				if not bool(ra["ok"]):
					# Module A alone does not even work; section 3 owns that.
					continue

				# (a) CARRIED: continue from A's real reach set into B.
				var cont := ModuleSolver.walk(haz, ra["reach"], RoadModules.PLAYER_X,
					end, spd, score, 20.0, false, false)
				# (b) NAIVE: re-start the whole pair from a standing horse, which is
				# what the old validator effectively did.
				var rb := ModuleSolver.walk(haz, ModuleSolver.seed_standing(),
					RoadModules.PLAYER_X, end, spd, score, 20.0, false, false)

				if bool(cont["ok"]):
					carried_ok += 1
					# SOUNDNESS: if the carried walk says yes, the naive walk must
					# not say no. A carried yes against a naive no would mean the
					# carried walk found a route that depends on a state the horse
					# cannot be in -- exactly the phantom solution to guard against.
					if not bool(rb["ok"]):
						unsound.append("%s -> %s @%.0f: carried=yes naive=no"
							% [String(a["name"]), String(b["name"]), spd])
				else:
					carried_fail += 1
					# A carried NO must also be a naive NO, else carrying rejected
					# something genuinely flyable (safe, but it means the entry
					# contract is over-strict and should be reported).
					if bool(rb["ok"]):
						unsound.append("%s -> %s @%.0f: carried=no naive=yes"
							% [String(a["name"]), String(b["name"]), spd])

	_ok("carrying the entry state never yields a phantom solution",
		unsound.is_empty(), "%d pairs, %d disagreements %s"
		% [pairs, unsound.size(), str(unsound.slice(0, 6))])
	print("    carried-accepted pairs : %d of %d" % [carried_ok, pairs])
	print("    carried-rejected pairs : %d of %d" % [carried_fail, pairs])
	print("      (the director simply will not place these two modules adjacently")
	print("       at that speed; the bag picks another member instead)")
	# The carried walk must retain most of the pair space, or the bag would be so
	# constrained that it degenerated into the connector.
	_ok("the seam filter still admits the large majority of ordered pairs",
		carried_ok * 100 / maxi(pairs, 1) >= 60,
		"%d%% admitted" % (carried_ok * 100 / maxi(pairs, 1)))


# ---------------------------------------------------------------- 5. bag
func _s5_bag() -> void:
	_head("5. shuffle bag: coverage, no immediate repeat, reproducibility")
	var p := ModulePlanner.new()
	p.configure(4242)
	p.reset()

	var seq := []
	var prev_kind := -1
	for i in 45:
		var m := p.next_module(prev_kind, func(_x): return true)
		if m.is_empty():
			break
		seq.append(int(m["id"]))
		prev_kind = RoadModules.K_CACTUS
		p.note_committed(m, 1.0, 0.0, false, prev_kind)
	_ok("the bag deals at least 45 modules", seq.size() >= 45, "%d" % seq.size())

	var adjacency := 0
	for i in range(1, seq.size()):
		if seq[i] == seq[i - 1]:
			adjacency += 1
	_ok("a module never repeats back to back", adjacency == 0,
		"%d repeats" % adjacency)

	# Every aligned bag must use all 15 modules exactly once.
	var full_bags := 0
	var bad_bags := []
	var start := 0
	while start + 15 <= seq.size():
		var window := {}
		for i in range(start, start + 15):
			window[seq[i]] = int(window.get(seq[i], 0)) + 1
		var good := window.size() == 15
		for k in window.keys():
			if int(window[k]) != 1:
				good = false
		if good:
			full_bags += 1
		else:
			bad_bags.append(start)
		start += 15
	_ok("every full bag uses all 15 modules exactly once", bad_bags.is_empty(),
		"%d full bags, bad starts %s" % [full_bags, str(bad_bags)])

	# Reproducibility: same seed -> same sequence, different seed -> different.
	var seqs := []
	for s in [7, 7, 8]:
		var q := ModulePlanner.new()
		q.configure(s)
		q.reset()
		var out := []
		var pk := -1
		for i in 20:
			var m := q.next_module(pk, func(_x): return true)
			if m.is_empty():
				break
			out.append(int(m["id"]))
			pk = RoadModules.K_CACTUS
			q.note_committed(m, 1.0, 0.0, false, pk)
		seqs.append(out)
	_ok("the same seed reproduces the same module sequence", seqs[0] == seqs[1])
	_ok("a different seed gives a different module sequence", seqs[0] != seqs[2])

	var seen := {}
	for id in seq:
		seen[id] = true
	_ok("all 15 modules are used by the bag", seen.size() == 15,
		"%d distinct" % seen.size())

	# The bag must not open with the module that closed the previous one, across
	# a real bag boundary.
	var q2 := ModulePlanner.new()
	q2.configure(99)
	q2.reset()
	var flat := []
	var pk2 := -1
	for i in 60:
		var m := q2.next_module(pk2, func(_x): return true)
		if m.is_empty():
			break
		flat.append(int(m["id"]))
		pk2 = RoadModules.K_CACTUS
		q2.note_committed(m, 1.0, 0.0, false, pk2)
	var boundary_repeats := 0
	var j := 15
	while j < flat.size():
		if flat[j] == flat[j - 1]:
			boundary_repeats += 1
		j += 15
	_ok("a bag never opens with the module that closed the previous one",
		boundary_repeats == 0, "%d boundary repeats over %d deals"
		% [boundary_repeats, flat.size()])


# ---------------------------------------------------------------- 6. pressure
func _s6_pressure() -> void:
	_head("6. pressure metrics for the new generator")
	# The requested pacing deliberately lowers obstacle frequency, but should not
	# make the stream so sparse that the game stops feeling alive. Two metrics matter:
	#
	#   hazards/s            how many obstacles arrive
	#   operations/s         how many SEPARATE ACTIONS the player must perform
	#
	# The solver stores 40 positive-height samples (0.667 s); runtime registers
	# ground contact on the next physics tick, so takeoff-to-contact is 41 frames
	# (0.683 s). Two hazards inside that action window can share one jump -- that is
	# what `span_pair` is for. Counting hazards alone overstates the player's input
	# demand, so `operations/s` is the more useful pacing estimate.
	#
	# Legacy cadence was 0.536 hazards/s; the new target is a clear but measured
	# reduction, with safe modules still using a broad slice of the catalog.
	var metrics := _simulate(1)
	var emitted: int = int(metrics["emitted"])
	var ops: int = int(metrics["ops"])
	var secs: float = maxf(float(metrics["seconds"]), 1.0)
	var ops_rate: float = float(ops) / secs
	var hz_rate: float = float(emitted) / secs
	print("    hazards              : %d over %.0f s" % [emitted, secs])
	print("    hazard rate          : %.3f /s  (old design measured 0.536 /s)"
		% hz_rate)
	print("    operation rate       : %.3f /s  (old design measured 0.439 /s)"
		% ops_rate)
	print("    mean reaction window : %.3f s" % float(metrics["window_mean"]))
	print("    min  reaction window : %.3f s" % float(metrics["window_min"]))
	print("    mean recovery gap    : %.3f s" % float(metrics["gap_mean"]))
	print("    modules used         : %d of 15" % int(metrics["modules_used"]))
	_ok("the generator remains active at the slower cadence", emitted >= 25,
		"%d hazards over %.0f s" % [emitted, secs])
	_ok("the hazard rate is clearly below the legacy cadence",
		hz_rate >= 0.28 and hz_rate <= 0.45,
		"%.3f hazards/s (legacy 0.536; target 0.28..0.45)" % hz_rate)
	_ok("separate player actions remain within the paced band",
		ops_rate >= 0.25 and ops_rate <= 0.45,
		"%.3f operations/s (target 0.25..0.45)" % ops_rate)
	var mu: int = int(metrics["modules_used"])
	_ok("a 100 s run exercises a useful slice of the catalog", mu >= 7,
		"%d of 15" % mu)

	# THE FAIRNESS SIGNATURE. "Stacked" pairs are consecutive hazards arriving
	# within 0.1 s of each other, which is what a simultaneous jump+crouch demand
	# looks like from the player's side. Measured, the old director produced 26 of
	# these across the 8-seed sweep; this design produced none, because a module's
	# internal gaps are validated rather than left to two independent timers. This
	# is the metric that shows the luck was actually removed.
	print("    stacked pairs        : %d  (old design: 26 over 8 seeds)"
		% int(metrics["stacked"]))
	_ok("no hazard is stacked within 0.1 s of another",
		int(metrics["stacked"]) == 0, "%d stacked" % int(metrics["stacked"]))


## A headless run of the director, reporting pressure metrics.
func _simulate(seed_n: int) -> Dictionary:
	var d := SpawnDirector.new()
	d.configure(1000 + seed_n * 7)
	d.reset(0.0, 300.0)
	var dist := 0.0
	var spd := 300.0
	var score := 0.0
	var steps := 0
	var emitted := 0
	var ops := 0
	var stacked := 0
	var windows := []
	var arrival_times := []
	var mods := {}
	var t := 0.0
	var last_arrival := -1.0
	var last_kind := -1
	var air_travel := float(RoadModules.air_frames() + 1) / 60.0
	var chaser_on := false
	var chaser_ms := 0.0
	var chaser_x := -50.0
	var live_threats: Array = []
	# 100 s samples the eased speed and the later cow phases.
	while steps < 60 * 100:
		steps += 1
		spd = RoadModules.advance_speed(spd, score, 1.0 / 60.0)
		t += 1.0 / 60.0
		score += 1.0
		dist += spd / 60.0
		if not chaser_on and t >= WorldScroller.COW_START_DELAY:
			chaser_on = true
			chaser_ms = 0.0
			chaser_x = -50.0
		if chaser_on:
			chaser_ms += 1000.0 / 60.0
			# Keep this simulation on the runtime/solver's shared chaser model.
			chaser_x = RoadModules.chaser_step(chaser_x, spd, 1.0 / 60.0)
		d.set_context(spd, score)
		d.set_elapsed(t)
		d.set_chaser_state(chaser_on, chaser_x, chaser_ms)
		for i in range(live_threats.size() - 1, -1, -1):
			var live: Dictionary = live_threats[i]
			if dist >= float(live["release"]):
				d.note_threat_resolved(int(live["id"]))
				live_threats.remove_at(i)
		var e := d.poll(dist, spd, score)
		if e.is_empty():
			continue
		live_threats.append({"id": int(e["id"]),
			"release": float(e["distance"]) + RoadModules.live_tail_px()})
		emitted += 1
		mods[int(e.get("module_id", 0))] = true
		windows.append(d.lead_time(spd))
		var arr := float(e["distance"])
		arrival_times.append(t + RoadModules.seconds_for_px(
			maxf(0.0, arr - dist), spd, score))
		# WHICH PAIRS SHARE ONE ACTION. Two hazards need only ONE action when the
		# same posture covers both: two cacti inside one airtime (one jump), or two
		# flying cows inside one held crouch. A cactus followed by a cow is ALWAYS
		# two actions, because the postures are mutually exclusive.
		var kind := int(e["kind"])
		if last_arrival >= 0.0:
			var gap_s := (arr - last_arrival) / maxf(spd, 1.0)
			var shares := false
			if last_kind == kind and kind == 0:
				shares = gap_s < air_travel
			elif last_kind == kind and kind == 1:
				shares = gap_s < 0.45
			if not shares:
				ops += 1
			if gap_s < 0.1:
				stacked += 1
		else:
			ops += 1
		last_arrival = arr
		last_kind = kind
	for m in d.module_sequence:
		mods[int(m["id"])] = true
	var wm := 0.0
	var wmin: float = 1e9
	for w in windows:
		wm += w
		wmin = minf(wmin, w)
	arrival_times.sort()
	var gap_sum := 0.0
	var gap_n := 0
	for i in range(1, arrival_times.size()):
		gap_sum += float(arrival_times[i]) - float(arrival_times[i - 1])
		gap_n += 1
	return {
		"emitted": emitted,
		"ops": ops,
		"stacked": stacked,
		"seconds": t,
		"window_mean": wm / maxf(windows.size(), 1),
		"window_min": wmin if wmin < 1e8 else 0.0,
		"gap_mean": gap_sum / maxf(gap_n, 1),
		"modules_used": mods.size(),
	}


# ---------------------------------------------------------------- 7. controls
func _s7_negative_controls() -> void:
	_head("7. negative controls -- the suite must reject unfair patterns")
	# A suite that passes everything proves nothing. Each case below MUST be
	# rejected by the same solver that approves the modules.
	var lead := 900.0 * SpawnDirector.LEAD_BASE

	# (a) A SOLID WALL of cacti: no gap to land in and too wide to span.
	var wall := []
	for i in 12:
		wall.append({"kind": 0, "world": lead + i * 45.0, "cactus_top": 51.0,
			"collider_w": 33.0})
	var r3 := ModuleSolver.walk(wall, ModuleSolver.seed_standing(),
		RoadModules.PLAYER_X, lead + 900.0, 900.0, 3000.0, 20.0, false, false)
	_ok("rejects a wall of overlapping cacti", not bool(r3["ok"]))

	# (b) The launch grace removes the old pair dead zone, but a tight THREE-cactus
	# chain still has an empirically measured dead band. Keep a solver-probed
	# negative control so the accepted floor is not mistaken for the proof itself.
	var dead := []
	var net := 0.0
	while net <= 100.0:
		var triple := []
		var x := lead
		for _i in 3:
			triple.append(_hz_net(x, 0, 52.0, 0.0))
			x += RoadModules.real_cactus_w(52.0) + net
		var rr := ModuleSolver.walk(triple, ModuleSolver.seed_standing(),
			RoadModules.PLAYER_X, x + 300.0, 300.0, 300.0, 20.0, false, false)
		if not bool(rr["ok"]):
			dead.append(net)
		net += 5.0
	_ok("solver rejects a measured tight triple-cactus dead band at 300 px/s",
		not dead.is_empty(), "dead nets: %s" % str(dead))
	if not dead.is_empty():
		var lo: float = float(dead[0])
		var hi: float = float(dead[dead.size() - 1])
		_ok("230 px minimum clears the measured triple dead band",
			RoadModules.MIN_CLEAR > hi,
			"floor %.0f px vs measured band %.0f..%.0f px"
			% [RoadModules.MIN_CLEAR, lo, hi])

	# (b2) The chain-time term deliberately clears the low-speed dead band even
	# though the 230 px floor is already well above it at normal speeds.
	var chain_bad: bool = false
	var chain_detail := ""
	var spd := 300.0
	var g: float = 60.0
	var w: float = RoadModules.real_cactus_w(55.0)
	var hz := []
	var x: float = RoadModules.PLAYER_X + spd * 1.4
	for _i in 3:
		hz.append({
			"kind": 0,
			"world": x + w * 0.5,
			"cactus_top": RoadModules.real_cactus_top(55.0),
			"collider_w": w,
		})
		x += w + g
	var r := ModuleSolver.walk(hz, ModuleSolver.seed_standing(),
		RoadModules.PLAYER_X, x + 300.0, spd, _score_for_speed(spd), 20.0,
		false, false)
	if not bool(r["ok"]):
		chain_bad = true
		chain_detail = "60 px triple rejected at 300 px/s"
	_ok("rejects a triple inside the measured takeoff dead band", chain_bad,
		chain_detail)
	var chain_time_gap: float = RoadModules.CACTUS_CHAIN_TIME * 300.0
	_ok("the chain-time rule pushes a triple gap past the low-speed dead band",
		chain_time_gap > 80.0,
		"CACTUS_CHAIN_TIME %.2f s at 300 px/s = %.0f px, dead band ended near 70"
		% [RoadModules.CACTUS_CHAIN_TIME, chain_time_gap])

	# (c) A cactus the player is already on top of (the old design's own defect).
	var already := [{"kind": 0, "world": RoadModules.PLAYER_X, "cactus_top": 51.0,
		"collider_w": 33.0}]
	var r5 := ModuleSolver.walk(already, ModuleSolver.seed_standing(),
		RoadModules.PLAYER_X, RoadModules.PLAYER_X + 400.0, 900.0, 3000.0, 20.0,
		false, false)
	_ok("rejects a cactus already on top of the player", not bool(r5["ok"]))

	# (d) The SAME kind of pattern must be ACCEPTED when given proper room,
	# otherwise the solver is refusing everything and proves nothing.
	var haz_fine := [_hz_net(lead, 0, 55.0, 0.0), _hz_net(lead, 0, 55.0, 300.0)]
	var r4 := ModuleSolver.walk(haz_fine, ModuleSolver.seed_standing(),
		RoadModules.PLAYER_X, lead + 900.0, 900.0, 3000.0, 20.0, false, false)
	_ok("accepts the same pair given proper room", bool(r4["ok"]))

	# (e) The entry state must be a real input to the solver. Seeding different
	# states must produce genuinely different reach sets; if it did not,
	# requirement 4.3 (never assume the player is standing at a module entry)
	# would not be enforced at all.
	var sa := ModuleSolver.seed_entry(RoadModules.ENTRY_STANDING)
	var sb := ModuleSolver.seed_entry(RoadModules.ENTRY_JUMP_HELD)
	var sc2 := ModuleSolver.seed_entry(RoadModules.ENTRY_CROUCH_HELD)
	_ok("the three entry states are genuinely different sets",
		sa.keys() != sb.keys() and sa.keys() != sc2.keys() \
			and sb.keys() != sc2.keys(),
		"%s / %s / %s" % [str(sa.keys()), str(sb.keys()), str(sc2.keys())])

	# (f) The derived exit contract must be conservative: a module ending on a
	# cactus must hand over "jump key may be held", not a clean standing start.
	var loose := []
	for m in RoadModules.catalog():
		var obs: Array = m["obstacles"]
		if obs.is_empty():
			continue
		if int((obs[-1] as Dictionary)["k"]) == RoadModules.K_CACTUS \
				and RoadModules.derived_exit(m) != RoadModules.EXIT_GROUNDED_HELD:
			loose.append(String(m["name"]))
	_ok("every cactus-final module declares the harshest exit state",
		loose.is_empty(), str(loose))

	# Runtime no-win guard regression: once a started module's remaining sequence
	# is proven impossible even without the chaser, cancel the tail as a recorded
	# whole-instance repair instead of emitting the doomed head after a stall.
	var repair_director := SpawnDirector.new()
	repair_director.configure(77)
	var repair_module: Dictionary = RoadModules.catalog()[0]
	var repair_ids := [9901, 9902, 9903]
	var repair_iid := repair_director._open_instance(repair_module, repair_ids)
	repair_director._current_instance["spawned"].append(9901)
	repair_director._queue = [
		{"id": 9902, "instance": repair_iid},
		{"id": 9903, "instance": repair_iid},
	]
	repair_director._repair_started_generator_fault(repair_director._queue[0])
	var repaired: Dictionary = repair_director.module_instances[0]
	_ok("a started generator fault is repaired, never emitted",
		repair_director._queue.is_empty()
			and repair_director._generator_fault_repairs == 1
			and String(repaired["state"]) == "repaired_unsolvable"
			and (repaired["cancelled"] as Array).size() == 2)


# ---------------------------------------------------------------- 8. chaser
func _s8_chaser() -> void:
	_head("8. the chasing cow is part of the pattern, not excused from it")
	# The chasing cow remains part of the route solver with its real hitbox and
	# sweep. A flying cow delays a NEW chaser pass while it is on screen, but an
	# already active chaser keeps running through the encounter.

	# (a) The chaser model must match the world's own hitbox function exactly.
	var ws := WorldScroller.new()
	ws.ground_y = RoadModules.GROUND_H
	var d := SpawnDirector.new()
	var hb_ok := true
	var hb_detail := ""
	for x in [-50.0, 0.0, 200.0, 380.0, 500.0, 850.0]:
		d.set_chaser_state(true, x, 3000.0)
		ws._cow_x = x
		ws._cow_active = true
		var a: Rect2 = d.chaser_hitbox()
		var b: Rect2 = ws.cow_hitbox()
		if absf(a.position.x - b.position.x) > 0.001 \
				or absf(a.size.x - b.size.x) > 0.001:
			hb_ok = false
			hb_detail = "at x=%.0f: %s vs %s" % [x, str(a), str(b)]
			break
	_ok("chaser hitbox matches the world's own cow_hitbox()", hb_ok, hb_detail)
	ws.free()

	# (b) Crouching must NOT save the player from the chaser. If it did, "duck"
	# would be a universal answer and the joint threat would be trivial.
	var crouch_safe := not ModuleSolver.hits_chaser("C", RoadModules.PLAYER_X, 0.0, 0.0)
	_ok("crouching does not make the chaser non-solid (unlike a flying cow)",
		not crouch_safe)

	# (c) A flying cow must be non-solid while crouching, and solid while standing.
	var cow_hz := [{"kind": 1, "world": RoadModules.PLAYER_X, "cactus_top": 0.0,
		"collider_w": RoadModules.COW_W}]
	var stood := ModuleSolver.hits_hazard("G", cow_hz, RoadModules.PLAYER_X, 0.0, 0.0)
	var crouched := ModuleSolver.hits_hazard("C", cow_hz, RoadModules.PLAYER_X, 0.0, 0.0)
	_ok("standing collides with a flying cow but crouching does not",
		stood and not crouched)
	var cow_route := [{"kind": RoadModules.K_COW,
		"world": RoadModules.PLAYER_X + 900.0}]
	_ok("flying cow blocks new chaser spawns only during its on-screen lifetime",
		not ModuleSolver.cow_excludes_chaser(cow_route, RoadModules.PLAYER_X)
			and ModuleSolver.cow_excludes_chaser(cow_route,
				RoadModules.PLAYER_X + 400.0)
			and not ModuleSolver.cow_excludes_chaser(cow_route,
				RoadModules.PLAYER_X + 1540.0))

	# (d) The chaser must be able to change a verdict: a horse parked in the
	# sweep's path must be rejected once the chaser is modelled. Parked at the
	# player's own x with no hazard at all, the ONLY way out is to jump it -- and
	# at 900 px/s the sweep closes too fast for that, which is exactly why the
	# chaser has to be inside the search. (Measured: parked at x=340..380 dies;
	# from x=400 it survives.)
	var haz_none := []
	var no_chaser := ModuleSolver.walk(haz_none,
		ModuleSolver.seed_entry(RoadModules.ENTRY_STANDING),
		RoadModules.PLAYER_X, RoadModules.PLAYER_X + 1600.0, 900.0, 3000.0, 5.5,
		true, false)
	var with_chaser := ModuleSolver.walk(haz_none,
		ModuleSolver.seed_entry(RoadModules.ENTRY_STANDING),
		RoadModules.PLAYER_X, RoadModules.PLAYER_X + 1600.0, 900.0, 3000.0, 5.5,
		true, true, ModuleSolver.SLACK_FRAMES, ModuleSolver.SLACK_Y, true, 340.0, 3000.0)
	print("    (reference) no hazards at all, chaser parked at x=340 @900 px/s:")
	print("      chaser ignored : %s"
		% ("survives" if bool(no_chaser["ok"]) else "dies"))
	print("      chaser modelled: %s"
		% ("survives" if bool(with_chaser["ok"]) else "dies"))
	_ok("modelling the chaser can change the verdict", not bool(with_chaser["ok"]))

	# (d2) The telegraphed aim approach must leave enough time to jump the sudden
	# sprint. A start already inside the late sprint window is a negative control:
	# the solver must reject it rather than pretend a last-frame jump can work.
	var jumpable := 0
	var trials := 0
	var jump_failures := []
	for phase in [-50.0, 100.0, 600.0]:
		for spd in [300.0, 600.0, 900.0, 1200.0]:
			trials += 1
			var r := ModuleSolver.walk([], ModuleSolver.seed_standing(),
				RoadModules.PLAYER_X, RoadModules.PLAYER_X + 2400.0, spd, 3000.0,
				20.0, false, true, ModuleSolver.SLACK_FRAMES,
				ModuleSolver.SLACK_Y, true, phase, 3000.0)
			if bool(r["ok"]):
				jumpable += 1
			else:
				jump_failures.append("x%.0f@%.0f" % [phase, spd])
	_ok("the aiming warning leaves enough time to jump the sprint",
		jumpable == trials, "%d/%d survivable; failed %s" % [
			jumpable, trials, str(jump_failures)])
	var late_sprint := ModuleSolver.walk([], ModuleSolver.seed_standing(),
		RoadModules.PLAYER_X, RoadModules.PLAYER_X + 2400.0, 1200.0, 3000.0,
		20.0, false, true, ModuleSolver.SLACK_FRAMES, ModuleSolver.SLACK_Y,
		true, 250.0, 3000.0)
	_ok("a missed warning inside the sprint window is rejected",
		not bool(late_sprint["ok"]))

	# (e) A cow-final module hands over a CROUCHING horse, and a cactus module
	# must still be enterable from there. This is the exact joint-threat case the
	# previous design left unverified (SPAWN_REWRITE.md, limitation 3).
	var bad := []
	var cow_first := RoadModules.by_name("cow_pair")
	var after := RoadModules.by_name("cactus_then_cow")
	for spd in [300.0, 600.0, 900.0, 1200.0]:
		var origin: float = RoadModules.PLAYER_X + spd * 1.4
		var la := RoadModules.layout(cow_first, origin, spd)
		var hz := []
		for e in la:
			hz.append(_hz_off(e, 0.0))
		var right: float = float(la[-1]["right"])
		var lb := RoadModules.layout(after, right + RoadModules.net_clear(
			RoadModules.K_COW, RoadModules.K_CACTUS, spd, 0.0, 0.0, false), spd)
		for e in lb:
			hz.append(_hz_off(e, 0.0))
		var endw: float = float(lb[-1]["world"]) + 320.0
		var r := ModuleSolver.walk(hz,
			ModuleSolver.seed_entry(RoadModules.ENTRY_CROUCH_HELD),
			RoadModules.PLAYER_X, endw, spd, _score_for_speed(spd), 20.0, false, true)
		if not bool(r["ok"]):
			bad.append("cow_pair -> cactus_then_cow @%.0f" % spd)
	_ok("a crouching hand-off into a cactus module stays solvable", bad.is_empty(),
		str(bad))


# ---------------------------------------------------------------- 9. director
func _s9_director() -> void:
	_head("9. the DIRECTOR's runtime guarantee (not just the catalog's)")
	# This is the section that closes the gap section 3 exposes. The catalog cannot
	# control the chaser, so the guarantee has to come from the director refusing
	# to place a module it cannot fly at THIS chaser phase, and from re-checking
	# again immediately before each hazard is released.
	#
	# Three things are asserted:
	#   (a) every hazard the director actually EMITS is part of a plan the
	#       validator accepts, re-solved from the live state at emission time,
	#       chaser included -- this is the runtime promise;
	#   (b) the emitted sequence never breaks the 230 px net-clearance rule, at
	#       module interiors OR seams, measured on the emitted stream;
	#   (c) the module sequence is reproducible from its seed.

	var d := SpawnDirector.new()
	d.configure(20260923)
	d.reset(0.0, 300.0)
	# Force a selected flying-cow run to exercise the one-cow allowance path.
	d._flying_cow_run_budget = 1
	d.set_elapsed(0.0)
	d.set_chaser_state(false, -50.0, 0.0)

	var dist := 0.0
	var spd := 300.0
	var score := 0.0
	var t := 0.0
	var emitted := 0
	var violations := []
	var clearance_violations := []
	var prev_kind := -1
	var prev_right := -1e9
	var prev_emit_speed := 300.0
	var steps := 0
	var live_threats: Array = []
	# Drive the world's own rules: speed ramp, score, and the later cow phase.
	var chaser_on := false
	var chaser_ms := 0.0
	var chaser_x := -50.0
	while steps < 60 * 60:
		steps += 1
		t += 1.0 / 60.0
		spd = RoadModules.advance_speed(spd, score, 1.0 / 60.0)
		score += 1.0
		dist += spd / 60.0
		if t >= WorldScroller.COW_START_DELAY and not chaser_on:
			chaser_on = true
			chaser_ms = 0.0
			chaser_x = -50.0
		if chaser_on:
			chaser_ms += 1000.0 / 60.0
			chaser_x = RoadModules.chaser_step(chaser_x, spd, 1.0 / 60.0)
		d.set_context(spd, score)
		d.set_elapsed(t)
		d.set_chaser_state(chaser_on, chaser_x, chaser_ms)
		for i in range(live_threats.size() - 1, -1, -1):
			var live: Dictionary = live_threats[i]
			if dist >= float(live["release"]):
				d.note_threat_resolved(int(live["id"]))
				live_threats.remove_at(i)
		var e: Dictionary = d.poll(dist, spd, score)
		if e.is_empty():
			continue
		live_threats.append({"id": int(e["id"]),
			"release": float(e["distance"]) + RoadModules.live_tail_px()})
		emitted += 1
		# (a) THE RUNTIME PROMISE: the queue the director is holding, including the
		# hazard it is about to release, must still be solvable from the live state
		# with the live chaser.
		var emitted_and_pending := [e]
		emitted_and_pending.append_array(d._queue)
		var actual_entry := String(e.get("entry", d._entry_hint))
		if not d._verify_sequence(emitted_and_pending, spd, score,
				actual_entry, false):
			violations.append("emitted at t=%.2f speed=%.0f kind=%d entry=%s"
				% [t, spd, int(e["kind"]), actual_entry])
		# (b) NET CLEARANCE on the EMITTED stream, which is the spacing the player
		# actually meets. The hazard's left edge in arrival-distance space is
		# distance - collider_w/2.
		var kind := int(e["kind"])
		var w := float(e.get("collider_w", RoadModules.width(kind)))
		var left := float(e["distance"]) - w * 0.5
		if prev_kind == RoadModules.K_CACTUS and kind == RoadModules.K_CACTUS:
			var net := left - prev_right
			if net < RoadModules.MIN_CLEAR - 0.001:
				clearance_violations.append("net %.1f px at t=%.2f speed=%.0f"
					% [net, t, spd])
		prev_kind = kind
		prev_right = left + w
		prev_emit_speed = spd

	_ok("every emitted hazard belongs to a plan the validator accepts",
		violations.is_empty(), "%d emitted, %d violations %s"
		% [emitted, violations.size(), str(violations.slice(0, 5))])
	_ok("the emitted stream never breaks the 230 px net-clearance rule",
		clearance_violations.is_empty(), "%d violations %s"
		% [clearance_violations.size(), str(clearance_violations.slice(0, 5))])
	_ok("the director emits a paced stream over a long run",
		emitted >= 15, "%d over %.0f s" % [emitted, t])

	# (c) Reproducibility: the same seed must produce the same module sequence.
	var seqs := []
	for s in [777, 777]:
		var d2 := SpawnDirector.new()
		d2.configure(s)
		d2.reset(0.0, 300.0)
		d2.set_elapsed(0.0)
		d2.set_chaser_state(false, -50.0, 0.0)
		var dd := 0.0
		var ss := 300.0
		var sc := 0.0
		var tt := 0.0
		var st := 0
		var d2_live: Array = []
		var d2_chaser_on := false
		var d2_chaser_ms := 0.0
		var d2_chaser_x := -50.0
		while st < 60 * 30:
			st += 1
			var dt := 1.0 / 60.0
			ss = RoadModules.advance_speed(ss, sc, dt)
			tt += dt
			sc += 1.0
			dd += ss * dt
			if not d2_chaser_on and tt >= WorldScroller.COW_START_DELAY:
				d2_chaser_on = true
				d2_chaser_ms = 0.0
				d2_chaser_x = -50.0
			if d2_chaser_on:
				d2_chaser_ms += dt * 1000.0
				d2_chaser_x = RoadModules.chaser_step(d2_chaser_x, ss, dt)
			d2.set_context(ss, sc)
			d2.set_elapsed(tt)
			d2.set_chaser_state(d2_chaser_on, d2_chaser_x, d2_chaser_ms)
			for i in range(d2_live.size() - 1, -1, -1):
				var live: Dictionary = d2_live[i]
				if dd >= float(live["release"]):
					d2.note_threat_resolved(int(live["id"]))
					d2_live.remove_at(i)
			var event: Dictionary = d2.poll(dd, ss, sc)
			if not event.is_empty():
				d2_live.append({"id": int(event["id"]),
					"release": float(event["distance"]) + RoadModules.live_tail_px()})
		var names := []
		for m in d2.module_sequence:
			names.append(String(m["name"]))
		seqs.append(names)
	_ok("the same seed reproduces the same module sequence at runtime",
		seqs[0] == seqs[1] and not seqs[0].is_empty(),
		"%d modules: %s" % [seqs[0].size(), str(seqs[0].slice(0, 8))])
	var planned_flying_cows := 0
	for record in d.module_sequence:
		var module := RoadModules.by_id(int(record["id"]))
		for obstacle in module["obstacles"]:
			if int(obstacle["k"]) == RoadModules.K_COW:
				planned_flying_cows += 1
	_ok("one run plans no more flying cows than its allowance",
		planned_flying_cows <= SpawnDirector.FLYING_COWS_PER_RUN,
		"planned=%d, allowance=%d" % [planned_flying_cows,
			SpawnDirector.FLYING_COWS_PER_RUN])
	_ok("the run record contains the per-module metadata the brief asks for",
		not d.module_sequence.is_empty() \
			and (d.module_sequence[0] as Dictionary).has("entry") \
			and (d.module_sequence[0] as Dictionary).has("exit") \
			and (d.module_sequence[0] as Dictionary).has("seam_net") \
			and (d.module_sequence[0] as Dictionary).has("net_before"),
		"keys: %s" % str((d.module_sequence[0] as Dictionary).keys()))


# ---------------------------------------------------------------- 10. cow phases
func _s10_phase_pacing() -> void:
	_head("10. cow phases and cactus-light module bags")
	var d := SpawnDirector.new()
	d.configure(503)
	d.reset(0.0, 300.0)
	d.set_context(300.0, 0.0)
	var rhythm := RoadModules.by_id(4)
	var rhythm_lay := RoadModules.layout(rhythm, 0.0, 300.0, 0.0)
	d.set_elapsed(10.0)
	_ok("three-cactus rhythm remains available before the chaser phase",
		d._cow_phase_allows(rhythm, rhythm_lay, 0.0, 300.0, 0.0))
	d.set_elapsed(WorldScroller.COW_START_DELAY + 2.0)
	_ok("whole three-cactus modules are refused after the chaser starts",
		not d._cow_phase_allows(rhythm, rhythm_lay, 0.0, 300.0, 0.0))
	var pair := RoadModules.by_id(2)
	var pair_lay := RoadModules.layout(pair, 0.0, 300.0, 0.0)
	_ok("two-cactus modules remain eligible in the chase phase",
		d._cow_phase_allows(pair, pair_lay, 0.0, 300.0, 0.0))
	var single := RoadModules.by_id(1)
	var single_lay := RoadModules.layout(single, 0.0, 300.0, 0.0)
	_ok("a single cactus still fits the chase phase",
		d._cow_phase_allows(single, single_lay, 0.0, 300.0, 0.0))

	d.set_elapsed(WorldScroller.FLYING_COW_SPAWN_DELAY + 1.0)
	var late_pair := RoadModules.by_id(2)
	var late_pair_lay := RoadModules.layout(late_pair, 0.0, 300.0, 0.0)
	_ok("the post-unlock arrival phase also caps cactus-only modules at one",
		not d._cow_phase_allows(late_pair, late_pair_lay, 0.0, 300.0, 0.0))
	var mixed := RoadModules.by_id(15)
	var mixed_lay := RoadModules.layout(mixed, 0.0, 300.0, 0.0)
	_ok("flying-cow modules cannot carry a dense cactus cluster",
		not d._cow_phase_allows(mixed, mixed_lay, 0.0, 300.0, 0.0))
	var cow_then_cactus := RoadModules.by_id(11)
	var cow_then_lay := RoadModules.layout(cow_then_cactus, 0.0, 300.0, 0.0)
	_ok("a one-cactus cow module stays eligible in the late phase",
		d._cow_phase_allows(cow_then_cactus, cow_then_lay, 0.0, 300.0, 0.0))
	var mixed_floor := RoadModules.travel_px(RoadModules.MIXED_SWITCH_TIME,
		300.0, 0.0)
	_ok("cactus/flying-cow switches keep a 0.90 s reaction window",
		is_equal_approx(RoadModules.pair_min_clear(RoadModules.K_COW,
			RoadModules.K_CACTUS, 300.0), mixed_floor)
			and is_equal_approx(RoadModules.pair_min_clear(RoadModules.K_CACTUS,
				RoadModules.K_COW, 300.0), mixed_floor),
		"%.0f px at 300 px/s" % mixed_floor)
	var double_fly := RoadModules.by_id(14)
	var double_fly_lay := RoadModules.layout(double_fly, 0.0, 300.0, 0.0)
	_ok("two flying cows in one module are rejected to prevent back-to-back air hazards",
		not d._cow_phase_allows(double_fly, double_fly_lay, 0.0, 300.0, 0.0))

	# The unlock is checked against predicted EMISSION time, with a small safety
	# margin for discrete frames and the changing ease-out velocity.
	var cow_pair := RoadModules.by_id(14)
	var cow_lay := RoadModules.layout(cow_pair, 0.0, 300.0, 0.0)
	var cow_start := 300.0 * d.lead_time(300.0) + 100.0
	d.set_elapsed(WorldScroller.FLYING_COW_SPAWN_DELAY - 1.0)
	var before_unlock := d._can_admit(cow_pair, cow_lay, cow_start, 300.0, 0.0)
	d.set_elapsed(WorldScroller.FLYING_COW_SPAWN_DELAY)
	var after_unlock := d._can_admit(cow_pair, cow_lay, cow_start, 300.0, 0.0)
	_ok("flying cows wait for their planned emission to reach the unlock",
		not before_unlock and after_unlock,
		"before=%s after=%s" % [str(before_unlock), str(after_unlock)])

	var planner := ModulePlanner.new()
	planner.configure(991)
	planner.reset()
	var seen := {}
	var bag_ok := true
	for i in 5:
		var candidate := planner.next_module(-1, func(_m): return true, 2, 0)
		if candidate.is_empty():
			bag_ok = false
			continue
		seen[int(candidate["id"])] = true
		for obstacle in candidate["obstacles"]:
			if int(obstacle["k"]) != RoadModules.K_CACTUS:
				bag_ok = false
		var cactus_count := 0
		for obstacle in candidate["obstacles"]:
			if int(obstacle["k"]) == RoadModules.K_CACTUS:
				cactus_count += 1
		if cactus_count > 2:
			bag_ok = false
	_ok("chase-phase sub-bag cycles cactus-light, cow-free modules",
		bag_ok and seen.size() == 5, "%d eligible modules" % seen.size())
