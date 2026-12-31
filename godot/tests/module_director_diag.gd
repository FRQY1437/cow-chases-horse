extends Node
## Instrumentation for the director's own behaviour over a headless run.
##
## Read-only. Answers: how many modules actually get placed, how often the seam
## filter falls back to the empty connector, and what the resulting hazard rate
## and module mix are. This exists because a sparser game is a real regression
## that the brief explicitly forbids hiding.

func _ready() -> void:
	for seed_n in [1, 2, 3]:
		_run(seed_n)
	get_tree().quit(0)


func _run(seed_n: int) -> void:
	var d := SpawnDirector.new()
	d.configure(1000 + seed_n * 7)
	d.reset(0.0, 300.0)
	d.set_elapsed(0.0)
	d.set_chaser_state(false, -50.0, 0.0)
	var dist := 0.0
	var spd := 300.0
	var score := 0.0
	var steps := 0
	var emitted := 0
	var arrivals := []
	var mods := {}
	var modes := {}
	var t := 0.0
	var chaser_on := false
	var chaser_ms := 0.0
	var chaser_x := -50.0
	var live_threats: Array = []
	while steps < 60 * 100:
		steps += 1
		var dt := 1.0 / 60.0
		spd = RoadModules.advance_speed(spd, score, dt)
		t += dt
		score += 1.0
		dist += spd * dt
		if not chaser_on and t >= WorldScroller.COW_START_DELAY:
			chaser_on = true
			chaser_ms = 0.0
			chaser_x = -50.0
		if chaser_on:
			chaser_ms += dt * 1000.0
			chaser_x = RoadModules.chaser_step(chaser_x, spd, dt)
		d.set_context(spd, score)
		d.set_elapsed(t)
		d.set_chaser_state(chaser_on, chaser_x, chaser_ms)
		SpawnSimHelpers.retire_expired(d, live_threats, dist)
		var e := d.poll(dist, spd, score)
		if e.is_empty():
			continue
		SpawnSimHelpers.track_emission(live_threats, e)
		emitted += 1
		arrivals.append(float(e["distance"]))
		mods[int(e.get("module_id", 0))] = int(mods.get(int(e.get("module_id", 0)), 0)) + 1
		modes[String(e.get("module_mode", ""))] = int(modes.get(String(e.get("module_mode", "")), 0)) + 1

	var forced := 0
	var total_mods := 0
	var mix := {}
	for m in d.module_sequence:
		total_mods += 1
		if bool(m["forced"]):
			forced += 1
		mix[String(m["name"])] = int(mix.get(String(m["name"]), 0)) + 1

	print("=== seed %d: %.0f s run ===" % [seed_n, t])
	print("  hazards emitted      : %d  (%.3f /s)" % [emitted, emitted / t])
	print("  module decisions     : %d  (%.2f /s)" % [total_mods, total_mods / t])
	print("  forced connectors    : %d  (%.1f%% of decisions)"
		% [forced, 100.0 * forced / maxf(total_mods, 1)])
	print("  distinct modules used: %d of 15" % mix.size())
	print("  module mix           : %s" % str(mix))
	gaps_report(arrivals, t)


func gaps_report(arrivals: Array, t: float) -> void:
	if arrivals.size() < 2:
		return
	var worst := 0.0
	var worst_at := 0.0
	var sum := 0.0
	for i in range(1, arrivals.size()):
		var g: float = float(arrivals[i]) - float(arrivals[i - 1])
		sum += g
		if g > worst:
			worst = g
			worst_at = float(arrivals[i])
	# Report the longest dry spell in SECONDS, using the run's own mean speed as
	# the conversion. A long dry spell is what "the game got sparser" looks like.
	var mean_gap: float = sum / maxf(arrivals.size() - 1, 1)
	print("  longest hazard gap   : %.0f px (mean %.0f px)" % [worst, mean_gap])
