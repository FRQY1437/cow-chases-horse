extends Node
## Pressure measurement that works against BOTH the old director and the new one,
## so the before/after comparison in the brief is measured rather than asserted.
##
## Read-only. Uses only the API surface both versions share
## (`configure`/`reset`/`set_context`/`set_chaser_state`/`poll`) and guards every
## new-only call, so the same scene runs against either build.
##
## Metrics, all in the player's own terms:
##   hazards/s        operation FREQUENCY -- how often the player must act
##   warning lead     REACTION WINDOW -- seconds of notice before a hazard lands
##   on-screen time   how long the hazard is visible before it lands
##   gap mean/min     RECOVERY TIME between consecutive hazards
##   max gap          the longest dry spell, which is what "sparser" looks like
##   repeat rate      REPETITIVENESS -- how often consecutive hazards are the
##                    same kind, and how often the same shape recurs

const SEEDS := [1, 2, 3, 4, 5, 6, 7, 8]
const SECONDS := 100.0


func _ready() -> void:
	print("=== director pressure measurement ===")
	var tot := {
		"hazards": 0, "ops": 0, "time": 0.0, "lead": 0.0, "visible": 0.0,
		"gaps": [], "max_gap": 0.0, "same_kind": 0, "pairs": 0,
		"templates": {}, "kinds": {}, "stacked": 0, "history": [],
	}
	for s in SEEDS:
		_one(s, tot)
	var t: float = maxf(float(tot["time"]), 1.0)
	var hz: int = int(tot["hazards"])
	print("")
	print("--- totals over %d seeds, %.0f s each ---" % [SEEDS.size(), SECONDS])
	print("  hazards              : %d" % hz)
	print("  hazard rate          : %.3f /s" % (hz / t))
	print("  mean warning lead    : %.3f s" % (float(tot["lead"]) / maxf(hz, 1)))
	print("  mean on-screen time  : %.3f s" % (float(tot["visible"]) / maxf(hz, 1)))
	var gaps: Array = tot["gaps"]
	var gs := 0.0
	var gmin: float = 1e9
	for g in gaps:
		gs += float(g)
		gmin = minf(gmin, float(g))
	print("  mean recovery gap    : %.3f s" % (gs / maxf(gaps.size(), 1)))
	print("  min  recovery gap    : %.3f s" % (gmin if gmin < 1e8 else 0.0))
	print("  longest dry spell    : %.3f s" % float(tot["max_gap"]))
	print("  OPERATION rate       : %.3f /s  (separate actions the player must take;"
		% (float(tot["ops"]) / t))
	print("                         hazards closer together in time than one airtime")
	print("                         are covered by a SINGLE jump or crouch)")
	var pairs: int = int(tot["pairs"])
	print("  stacked pairs        : %d  (arriving < 0.1 s apart)" % int(tot["stacked"]))
	print("  same-kind adjacency  : %.1f%% (%d of %d transitions)"
		% [100.0 * float(tot["same_kind"]) / maxf(pairs, 1), int(tot["same_kind"]),
			pairs])
	print("  distinct shapes used : %d" % (tot["templates"] as Dictionary).size())
	print("  shapes               : %s" % str(tot["templates"]))
	# A module that emits nothing (`breather`) is invisible in an emitted-hazard
	# census, so the PLAN history is reported too -- that is what proves the module
	# set is actually being cycled rather than a subset being reused.
	var planned := {}
	for h in (tot["history"] as Array):
		planned[String(h)] = int(planned.get(String(h), 0)) + 1
	print("  distinct PLANNED     : %d (includes shapes that emit no hazard)"
		% planned.size())
	print("  plan mix             : %s" % str(planned))
	print("  kind mix             : %s" % str(tot["kinds"]))
	get_tree().quit(0)


func _one(seed_n: int, tot: Dictionary) -> void:
	var d = load("res://scripts/spawn_director.gd").new()
	d.configure(1000 + seed_n * 7)
	d.reset(0.0, 300.0)
	var dist := 0.0
	var spd := 300.0
	var score := 0.0
	var steps := 0
	var t := 0.0
	var prev_kind := -1
	var prev_dist := 0.0
	var prev_speed := 300.0
	var prev_t := 0.0
	var last_arrival := -1.0
	var last_kind := -1
	# Mirror the eased world clock, including the later chase-cow phase.
	var has_elapsed: bool = d.has_method("set_elapsed")
	var chaser_on := false
	var chaser_ms := 0.0
	var chaser_x := -50.0
	var live_threats: Array = []
	while steps < int(60 * SECONDS):
		steps += 1
		var dt := 1.0 / 60.0
		spd = RoadModules.advance_speed(spd, score, dt)
		t += dt
		score += 1.0
		dist += spd * dt
		if t >= WorldScroller.COW_START_DELAY and not chaser_on:
			chaser_on = true
			chaser_ms = 0.0
			chaser_x = -50.0
		if chaser_on:
			chaser_ms += 1000.0 / 60.0
			chaser_x = RoadModules.chaser_step(chaser_x, spd, 1.0 / 60.0)
		d.set_context(spd, score)
		if has_elapsed:
			d.set_elapsed(t)
		d.set_chaser_state(chaser_on, chaser_x, chaser_ms)
		SpawnSimHelpers.retire_expired(d, live_threats, dist)
		var e: Dictionary = d.poll(dist, spd, score)
		if e.is_empty():
			continue
		SpawnSimHelpers.track_emission(live_threats, e)
		tot["hazards"] = int(tot["hazards"]) + 1
		tot["lead"] = float(tot["lead"]) + float(d.lead_time(spd))
		tot["visible"] = float(tot["visible"]) + float(d.visible_time(spd))
		var kind := int(e["kind"])
		(tot["kinds"] as Dictionary)[kind] = int((tot["kinds"] as Dictionary).get(kind, 0)) + 1
		var shape := String(e.get("template", ""))
		(tot["templates"] as Dictionary)[shape] = int((tot["templates"] as Dictionary).get(shape, 0)) + 1
		if prev_kind == kind:
			tot["same_kind"] = int(tot["same_kind"]) + 1
		if prev_kind >= 0:
			tot["pairs"] = int(tot["pairs"]) + 1
		# RECOVERY GAP is measured in ARRIVAL terms: the interval the PLAYER
		# experiences between two hazards reaching them, which is the arrival
		# distance divided by the speed at that moment. Measuring emission time
		# instead would report the ~1 frame between two consecutive `poll()` pops
		# and say nothing about the player's experience -- the first version of
		# this metric did exactly that and reported 0.05 s gaps that never exist
		# in play.
		var arr := float(e["distance"])
		if last_arrival >= 0.0:
			var gap := (arr - last_arrival) / maxf(spd, 1.0)
			(tot["gaps"] as Array).append(gap)
			tot["max_gap"] = maxf(float(tot["max_gap"]), gap)
			# WHICH PAIRS SHARE ONE ACTION. Two hazards need only ONE action when
			# the same posture covers both:
			#   * both cacti, closer in time than one airtime -> one jump
			#   * both flying cows, inside a held crouch -> one crouch
			# A cactus followed by a cow (or the reverse) is ALWAYS two actions:
			# the postures are mutually exclusive, so the player must land, release
			# and switch. Getting this wrong would flatter whichever design happens
			# to emit more same-kind runs, which is exactly the comparison being
			# made -- so it is spelled out rather than approximated by a timer.
			var same_kind_share := (last_kind == kind)
			var shares_action := false
			if same_kind_share and kind == 0:
				shares_action = gap < 0.667
			elif same_kind_share and kind == 1:
				shares_action = gap < 0.45
			if not shares_action:
				tot["ops"] = int(tot["ops"]) + 1
		else:
			tot["ops"] = int(tot["ops"]) + 1
		# A "stacked" pair arrives within 0.1 s of the previous one. That is what
		# the old design's bursty output looks like, and it is the signature of the
		# simultaneous jump+crouch demands this rewrite exists to remove.
		if last_arrival >= 0.0 and (arr - last_arrival) / maxf(spd, 1.0) < 0.1:
			tot["stacked"] = int(tot["stacked"]) + 1
		last_arrival = arr
		last_kind = kind
		prev_kind = kind
		prev_dist = dist
		prev_speed = spd
		prev_t = t
	for h in d.template_history:
		(tot["history"] as Array).append(String(h))
	# The run's total measured time, accumulated over EVERY frame rather than
	# only the frames that emitted something.
	tot["time"] = float(tot["time"]) + t

