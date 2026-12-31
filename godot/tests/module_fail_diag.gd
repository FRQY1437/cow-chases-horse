extends Node
## Lists exactly which (module, speed, entry, chaser) combinations the solver
## rejects, so the remaining failures can be attributed rather than guessed at.
##
## Read-only.

func _ready() -> void:
	print("=== failing (module, speed, entry, chaser) combinations ===")
	var speeds := [300.0, 450.0, 600.0, 800.0, 1000.0, 1200.0, 1350.0, 1500.0]
	var entries := [RoadModules.ENTRY_STANDING, RoadModules.ENTRY_JUMP_HELD,
		RoadModules.ENTRY_CROUCH_HELD]
	var by_chaser := {}
	var by_module := {}
	var by_speed := {}
	var total := 0
	var fails := 0
	var examples := []
	for m in RoadModules.catalog():
		for spd in speeds:
			for ent in entries:
				for chaser in [[false, -50.0, 0.0], [true, -50.0, 0.0],
						[true, -50.0, 1200.0], [true, -50.0, 3000.0]]:
					total += 1
					var lay := RoadModules.layout(m, 0.0, spd)
					var origin: float = RoadModules.PLAYER_X + spd * 1.4
					var hz := []
					for e in lay:
						hz.append({
							"kind": int(e["kind"]),
							"world": origin + float(e["world"]),
							"cactus_top": float(e["top"]),
							"collider_w": RoadModules.real_cactus_w(float(e["vis"])) \
								if int(e["kind"]) == 0 else RoadModules.COW_W,
						})
					var endw: float = origin + float(lay[-1]["world"]) + 300.0 \
						if not lay.is_empty() else origin + 300.0
					var r := ModuleSolver.walk(hz, ModuleSolver.seed_entry(ent),
						RoadModules.PLAYER_X, endw, spd, _score(spd), 20.0, false,
						true, ModuleSolver.SLACK_FRAMES, ModuleSolver.SLACK_Y,
						bool(chaser[0]), float(chaser[1]), float(chaser[2]))
					if bool(r["ok"]):
						continue
					fails += 1
					var ck := "chaser=OFF" if not bool(chaser[0]) \
						else ("chaser=ON age%.0f" % float(chaser[2]))
					by_chaser[ck] = int(by_chaser.get(ck, 0)) + 1
					by_module[String(m["name"])] = int(by_module.get(String(m["name"]), 0)) + 1
					by_speed[spd] = int(by_speed.get(spd, 0)) + 1
					if examples.size() < 30:
						examples.append("%-18s @%5.0f %-12s %s"
							% [String(m["name"]), spd, ent, ck])

	print("  %d/%d cases rejected" % [fails, total])
	print("")
	print("  by chaser:")
	var ks := by_chaser.keys()
	ks.sort()
	for k in ks:
		print("    %-22s %d" % [k, int(by_chaser[k])])
	print("  by speed:")
	var ss := by_speed.keys()
	ss.sort()
	for k in ss:
		print("    @%6.0f  %d" % [float(k), int(by_speed[k])])
	print("  by module:")
	var ms := by_module.keys()
	ms.sort()
	for k in ms:
		print("    %-18s %d" % [k, int(by_module[k])])
	print("")
	print("  examples:")
	for e in examples:
		print("    " + e)

	# Is the module itself sound when the chaser is simply ABSENT? That separates
	# "the module layout is wrong" from "the chaser makes this instant unfair".
	print("")
	print("=== module soundness with NO chaser at all ===")
	var bad := []
	for m in RoadModules.catalog():
		for spd in speeds:
			for ent in entries:
				var lay := RoadModules.layout(m, 0.0, spd)
				var origin: float = RoadModules.PLAYER_X + spd * 1.4
				var hz := []
				for e in lay:
					hz.append({
						"kind": int(e["kind"]),
						"world": origin + float(e["world"]),
						"cactus_top": float(e["top"]),
						"collider_w": RoadModules.real_cactus_w(float(e["vis"])) \
							if int(e["kind"]) == 0 else RoadModules.COW_W,
					})
				var endw: float = origin + float(lay[-1]["world"]) + 300.0 \
					if not lay.is_empty() else origin + 300.0
				var r := ModuleSolver.walk(hz, ModuleSolver.seed_entry(ent),
					RoadModules.PLAYER_X, endw, spd, _score(spd), 20.0, false,
					false)
				if not bool(r["ok"]):
					bad.append("%s @%.0f %s" % [String(m["name"]), spd, ent])
	print("  %d unsolvable without the chaser" % bad.size())
	for b in bad:
		print("    " + str(b))
	get_tree().quit(0)


func _score(spd: float) -> float:
	if spd < 600.0:
		return 300.0
	if spd < 1000.0:
		return 900.0
	if spd < 1300.0:
		return 2000.0
	return 4000.0
