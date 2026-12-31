class_name SpawnSimHelpers
extends RefCounted
## Keep headless director simulations in sync with WorldScroller's obstacle pool.

static func retire_expired(director: SpawnDirector, live: Array, distance: float) -> void:
	for i in range(live.size() - 1, -1, -1):
		var threat: Dictionary = live[i]
		if distance >= float(threat["release"]):
			director.note_threat_resolved(int(threat["id"]))
			live.remove_at(i)


static func track_emission(live: Array, event: Dictionary) -> void:
	if event.is_empty():
		return
	var spawn_x := float(event.get("spawn_x", RoadModules.PLAYER_X))
	var arrival_distance := float(event["distance"])
	var emit_distance := arrival_distance - (spawn_x - RoadModules.PLAYER_X)
	live.append({
		"id": int(event["id"]),
		"kind": int(event["kind"]),
		"spawn_x": spawn_x,
		"emit_distance": emit_distance,
		"release": arrival_distance + RoadModules.live_tail_px(),
	})


static func chaser_suspension_remaining_px(live: Array, distance: float) -> float:
	var remaining := 0.0
	for threat in live:
		if int(threat.get("kind", -1)) != RoadModules.K_COW:
			continue
		var x := float(threat["spawn_x"]) - (distance - float(threat["emit_distance"]))
		if x <= RoadModules.COW_EXCLUSION_ENTER_X \
				and x > RoadModules.COW_EXCLUSION_EXIT_X:
			remaining = maxf(remaining, x - RoadModules.COW_EXCLUSION_EXIT_X)
	return remaining
