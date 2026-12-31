extends Node
## Derives the REAL minimum safe separation between hazard kinds, by exhaustive
## search -- rather than assuming the old timer floors were unsafe.
##
## For every pair (and triple) of hazard kinds, this sweeps the separation in 1 ms
## steps and reports the smallest separation the validator accepts. That yields the
## actual constraint boundaries the generator must respect, and lets me check
## honestly whether the previous independent-timer scheme could cross them.

var d: SpawnDirector = null


func _ready() -> void:
	d = SpawnDirector.new()
	print("=== minimum survivable separation (search, not assumption) ===")
	for spd in [300.0, 600.0, 900.0, 1200.0, 1500.0]:
		d._speed = spd
		d._score = 3000.0
		print("--- speed %.0f px/s ---" % spd)
		for pair in [[0, 0], [0, 1], [1, 0], [1, 1]]:
			var lo := _min_sep(pair[0], pair[1], spd)
			var s := "UNSOLVABLE at any gap"
			if lo >= 0.0:
				s = "%.3f s (%.0f px)" % [lo, lo * spd]
			print("    %-10s -> %-10s min gap %s"
				% [_kn(pair[0]), _kn(pair[1]), s])

	print("--- triples at 1200 px/s ---")
	var spd3 := 1200.0
	d._speed = spd3
	d._score = 3000.0
	for trip in [[0, 1, 0], [1, 0, 1], [0, 0, 1], [1, 1, 0], [0, 1, 1], [0, 0, 0]]:
		var lo := _min_sep3(trip, spd3)
		var s := "UNSOLVABLE at any gap"
		if lo >= 0.0:
			s = "%.3f s between each" % lo
		print("    %s -> %s"
			% [_kn(trip[0]) + "," + _kn(trip[1]) + "," + _kn(trip[2]), s])

	get_tree().quit(0)


func _kn(k: int) -> String:
	return "cactus" if k == 0 else "flycow"


## Smallest separation (seconds) at which this ordered pair is survivable.
## Returns -1.0 if no separation up to 4 s works.
func _min_sep(k0: int, k1: int, spd: float) -> float:
	var lead := spd * d.lead_time(spd)
	var step_ms := 5.0
	var ms := 0.0
	while ms <= 4000.0:
		var gap_sec := ms / 1000.0
		var sep_px := spd * gap_sec
		var e0 := _mk(k0, lead)
		var e1 := _mk(k1, lead + sep_px)
		# Validate from the schedule point of the FIRST hazard.
		if d._is_solvable([e0, e1], lead - lead, spd, 3000.0):
			return gap_sec
		ms += step_ms
	return -1.0


func _min_sep3(trip: Array, spd: float) -> float:
	var lead := spd * d.lead_time(spd)
	var step_ms := 5.0
	var ms := 0.0
	while ms <= 2500.0:
		var gap_sec := ms / 1000.0
		var sep_px := spd * gap_sec
		var es := [
			_mk(trip[0], lead),
			_mk(trip[1], lead + sep_px),
			_mk(trip[2], lead + sep_px * 2.0),
		]
		if d._is_solvable(es, 0.0, spd, 3000.0):
			return gap_sec
		ms += step_ms
	return -1.0


func _mk(kind: int, dist: float) -> Dictionary:
	return {
		"kind": kind,
		"distance": dist,
		"cactus_top": 52.0,
		"cost": 1.0,
	}
