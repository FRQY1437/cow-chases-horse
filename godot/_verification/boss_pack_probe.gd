extends SceneTree
## Verify the NEW Boss contract from inside the compiled PCK. Runs from a clean
## mount root so nothing is read from the source tree beside the pack.

func _initialize() -> void:
	call_deferred("_probe")

func _constant_map(script: Script) -> Dictionary:
	return script.get_script_constant_map() if script != null else {}

func _probe() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		push_error("usage: --script boss_pack_probe.gd -- <pck>")
		quit(1)
		return
	if not ProjectSettings.load_resource_pack(args[0], false):
		push_error("cannot mount pack")
		quit(1)
		return
	var boss_script: Script = load("res://scripts/nomi_boss.gd")
	if boss_script == null:
		# Exported scripts are compiled to .gdc.
		boss_script = load("res://scripts/nomi_boss.gdc")
	print("BOSS_PACK_SCRIPT_LOADED=%s" % (boss_script != null))
	if boss_script == null:
		quit(1)
		return
	var c := _constant_map(boss_script)
	var ok := true
	# Seven-hit progression must be driven by the real authored plan, not a global
	# threshold of 2 that could skip substage 3-3.
	var boss: Node2D = boss_script.new() as Node2D
	boss.set("active", true)
	var contact_counts: Array[int] = []
	var hit_gates: Array[int] = []
	for stage in [Vector2i(1, 0), Vector2i(2, 0), Vector2i(3, 1), Vector2i(3, 2), Vector2i(3, 3)]:
		boss.call("reset")
		boss.set("active", true)
		# Drive the real stage entry so subphase and plan flags are genuine.
		boss.call("_enter_phase", stage.x)
		if stage.x == 3:
			boss.set("subphase", stage.y)
		boss.set("_cycle_is_recovery", false)
		boss.call("_start_cycle")
		contact_counts.append(int(boss.call("planned_contact_count")))
		# Count the real hits required before this stage's outcome fires.
		var hits := 0
		boss.set("cow_hits_total", 0)
		while hits < 8:
			boss.call("_finish_cow", true)
			hits += 1
			if bool(boss.call("is_cinematic")) \
					or String(boss.get("_bump_next")) in ["phase", "subphase"]:
				break
		hit_gates.append(hits)
	boss.free()
	print("BOSS_PACK_PLANNED_CONTACTS=%s" % str(contact_counts))
	print("BOSS_PACK_HITS_PER_STAGE=%s" % str(hit_gates))
	# Real authored shape: phase 1 = two 2-attack sentences (4 contacts); phase 2 =
	# two 3-attack sentences, the second one doubling its feather (6); phase 3 =
	# 7 / 7 / 6 because only 3-1 and 3-2 contain one paired feather each.
	var plan_ok: bool = contact_counts == [4, 6, 7, 7, 6]
	var gate_ok: bool = hit_gates == [2, 2, 1, 1, 1]
	print("BOSS_PACK_PLAN_SHAPE=%s" % plan_ok)
	print("BOSS_PACK_SEVEN_HITS=%s" % (gate_ok and hit_gates.reduce(func(a, b): return a + b, 0) == 7))
	var constants_ok: bool = c.get("LOW_CONTACT_GAP", 0.0) >= 0.95 \
		and c.get("STANCE_CONTACT_GAP", 0.0) >= 1.30 \
		and c.get("RECOVERY_PHRASE_MIN", 0.0) >= 4.0 \
		and c.get("RECOVERY_PHRASE_MAX", 0.0) <= 6.0 \
		and c.get("COW_WARNING", 0.0) == 1.5 \
		and c.get("BUMP_STUN", 9.9) < 1.0 \
		and c.get("PHASE_TRANSITION", 9.9) <= 2.0 \
		and not c.has("FEATHER_COUNT") and not c.has("NECK_COUNT") and not c.has("DIVE_COUNT")
	print("BOSS_PACK_CONSTANTS=%s" % constants_ok)
	ok = plan_ok and gate_ok and constants_ok
	print("BOSS_PACK_PROBE=%s" % ("PASS" if ok else "FAIL"))
	quit(0 if ok else 1)
