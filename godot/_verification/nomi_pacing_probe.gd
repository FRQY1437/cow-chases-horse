extends SceneTree
## Passive pacing instrumentation around the existing native-physics joypad route.
## No production script, damage rule, attack timing or combat progress is changed.

class PacingObserver extends Node:
	var case_node: Node
	var seconds := 0.0
	var last_key := ""
	var last_hits := 0
	var last_air := false
	var last_duck := false
	var jumps := 0
	var ducks := 0
	var reported := false
	var timeline: Array[Dictionary] = []
	var hit_times: Array[float] = []
	var phase_seconds: Dictionary = {}
	var action_seconds: Dictionary = {}
	var final_hearts := 0
	var final_hits := 0
	var won := false
	var report_path := "res://_verification/nomi_pacing_report.json"
	var packed_run := false
	var encounter_log: Array = []
	var encounter_events := 0

	func _ready() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS
		process_physics_priority = 1000

	func _physics_process(delta: float) -> void:
		if reported or not is_instance_valid(case_node):
			return
		var game: Node = case_node.get("main")
		if not is_instance_valid(game):
			return
		var boss: Node = game.get("boss")
		if not is_instance_valid(boss):
			return
		final_hearts = int(game.get("hearts"))
		final_hits = int(boss.get("cow_hits_total"))
		won = bool(game.get("challenge_won"))
		if won:
			_flush()
			return
		if not bool(boss.get("active")):
			return
		seconds += delta
		var phase_id := "%d-%d" % [int(boss.get("phase")), int(boss.get("subphase"))]
		var action_id := String(boss.get("action"))
		phase_seconds[phase_id] = float(phase_seconds.get(phase_id, 0.0)) + delta
		var action_key := phase_id + ":" + action_id
		action_seconds[action_key] = float(action_seconds.get(action_key, 0.0)) + delta
		var key := "%s:%s:%d:%d:%d" % [phase_id, action_id,
			int(boss.get("attack_lane")), int(boss.get("_plan_index")),
			int(boss.get("_group_shot"))]
		if key != last_key:
			timeline.append({"seconds": seconds, "phase": phase_id, "action": action_id,
				"lane": int(boss.get("attack_lane")), "duration": float(boss.get("action_left")),
				"hits": final_hits, "feathers": (boss.get("feathers") as Array).size()})
			last_key = key
		if final_hits != last_hits:
			hit_times.append(seconds)
			last_hits = final_hits
		var horse: Node = game.get("player")
		var airborne: bool = not horse.call("is_on_ground")
		var ducking: bool = horse.call("is_ducking")
		if airborne and not last_air:
			jumps += 1
		if ducking and not last_duck:
			ducks += 1
		last_air = airborne
		last_duck = ducking
		# The encounter records every real danger passage and cow outcome itself.
		var log: Array = boss.get("encounter_log")
		if log.size() != encounter_events:
			encounter_log = log.duplicate(true)
			encounter_events = log.size()

	func _contact_gap_stats() -> Dictionary:
		var contacts: Array = []
		for event in encounter_log:
			if String(event.get("event", "")) == "attack_contact":
				contacts.append(event)
		var low_min := 999.0
		var stance_min := 999.0
		for i in range(1, contacts.size()):
			var gap := float(contacts[i]["time"]) - float(contacts[i - 1]["time"])
			if int(contacts[i]["lane"]) == int(contacts[i - 1]["lane"]):
				if int(contacts[i]["lane"]) == 1:
					low_min = minf(low_min, gap)
			else:
				stance_min = minf(stance_min, gap)
		return {"attack_contacts": contacts.size(),
			"min_same_low_gap": 0.0 if low_min > 900.0 else low_min,
			"min_stance_change_gap": 0.0 if stance_min > 900.0 else stance_min}

	func _cow_stats() -> Dictionary:
		var hits := 0
		var misses := 0
		var recoveries: Array = []
		var hit_times_out: Array = []
		var recover_durations: Array = []
		for event in encounter_log:
			match String(event.get("event", "")):
				"cow_hit":
					hits += 1
					hit_times_out.append(float(event.get("time", 0.0)))
				"cow_failure":
					misses += 1
				"recovery_complete":
					recoveries.append(encounter_log.find(event))
					recover_durations.append(float(event.get("duration", 0.0)))
		return {"cow_hits": hits, "cow_misses": misses,
			"hit_times": hit_times_out, "recovery_durations": recover_durations}

	func _flush() -> void:
		if reported:
			return
		reported = true
		var contacts := _contact_gap_stats()
		var cows := _cow_stats()
		var report := {"runtime": "exported_pck" if packed_run else "source",
			"provenance": "Existing challenge_live native physics at 60Hz; genuine joypad input; arena-entry mileage/speed fixture only; no combat phase/hit/heart/immune edits",
			"won": won, "hearts": final_hearts, "cow_hits": final_hits,
			"encounter_seconds": seconds, "phase_seconds": phase_seconds,
			"action_seconds": action_seconds, "hit_times": hit_times,
			"jump_edges": jumps, "duck_edges": ducks, "timeline": timeline,
			"real_attack_contacts": contacts, "cow_outcomes": cows,
			"encounter_log": encounter_log}
		var output := FileAccess.open(report_path, FileAccess.WRITE)
		if output != null:
			output.store_string(JSON.stringify(report, "\t"))
			output.close()
		print("NOMI_PACING_SUMMARY %s" % JSON.stringify({"won": won, "seconds": seconds,
			"phases": phase_seconds, "hits": hit_times, "jumps": jumps, "ducks": ducks,
			"contacts": contacts, "cows": cows}))

	func _exit_tree() -> void:
		_flush()


func _initialize() -> void:
	call_deferred("_start")


func _start() -> void:
	var source_dir := ""
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--observed-source-dir="):
			source_dir = argument.trim_prefix("--observed-source-dir=").replace("\\", "/")
	var route: Node
	if source_dir.is_empty():
		var scene := load("res://tests/challenge_live.tscn") as PackedScene
		route = scene.instantiate()
	else:
		# Load only the external test fixture/driver. Production res:// scenes and
		# scripts remain the actual compiled pack. Refuse accidental source runs.
		if FileAccess.file_exists("res://scripts/nomi_boss.gd") \
				or not FileAccess.file_exists("res://scripts/nomi_boss.gdc"):
			push_error("Pacing pack run requires compiled production scripts")
			quit(1)
			return
		print("NOMI_PACING_PACK_COMPILED=true")
		var fixture := GDScript.new()
		fixture.source_code = FileAccess.get_file_as_string(source_dir + "/tests/challenge_live.gd") \
			.replace("res://tests/", source_dir + "/tests/") \
			.replace("res://_verification/", source_dir + "/_verification/")
		if fixture.reload() != OK:
			push_error("Cannot compile external pacing fixture")
			quit(1)
			return
		route = Node.new()
		route.set_script(fixture)
	root.add_child(route)
	var observer := PacingObserver.new()
	observer.case_node = route
	observer.packed_run = not source_dir.is_empty()
	if observer.packed_run:
		observer.report_path = source_dir + "/_verification/nomi_pacing_packed_report.json"
	root.add_child(observer)
