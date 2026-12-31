extends Node
## Probe: which uniform cactus chains are actually UNSOLVABLE at a given speed?
##
## Used to pick an honest negative-control sample. The task brief notes the
## spacing rule is NON-MONOTONIC -- a pair of cacti 80 px apart is fatal while the
## same pair touching is fine (one jump clears both) -- so "very tight" is not
## automatically "unsolvable", and a negative control has to be chosen from the
## measured dead band rather than assumed.

func _ready() -> void:
	var d := SpawnDirector.new()
	d.configure(1)
	for sp in [600.0, 900.0, 1200.0]:
		var line := "  @%4.0f px/s  " % sp
		for net in [0, 40, 80, 120, 160, 180, 200, 220, 260, 320, 400, 500]:
			var w: float = RoadModules.CACTUS_HIT_W
			var centre_step: float = float(net) + w
			var entries := []
			for i in 3:
				entries.append({
					"kind": SpawnDirector.KIND_CACTUS,
					"distance": 600.0 + float(i) * centre_step,
					"cost": 1.0, "id": 100 + i,
					"cactus_top": 51.0, "collider_w": w,
				})
			d.reset(0.0, sp)
			d.set_elapsed(20.0)
			d.set_context(sp, 4000.0)
			d.set_chaser_state(false, -RoadModules.CHASER_W, 0.0)
			var r := d._verify_sequence_ex(entries, sp, 4000.0,
				RoadModules.ENTRY_STANDING, false)
			line += "%d:%s " % [net, "OK " if bool(r["ok"]) else "BAD"]
		print(line)
	get_tree().quit(0)
