extends Node
## Probe: recover the exact sprite geometry `obstacle.gd` builds its colliders
## from, so the road-module catalog can state collider sizes that are TRUE rather
## than assumed.
##
## Read-only. This is the measurement `RoadModules` cites for CACTUS_HIT_W,
## CACTUS_TOP_MIN/MAX and the per-sprite aspects.

const SIZES := [62.0, 65.0, 68.0]


func _ready() -> void:
	var scene: PackedScene = load("res://scenes/obstacle.tscn")
	print("=== cactus sprite geometry ===")
	print("sprite        canvas      used              aspect   vis_h  -> hit_w  hit_top")
	var aspects := {}
	for idx in [1, 2, 3]:
		var tex: Texture2D = load("res://assets/sprites/cactus%d.png" % idx)
		var used := Anchoring.used_rect(tex)
		var aspect := float(used.size.x) / float(used.size.y)
		aspects[idx] = aspect
		for vis in SIZES:
			print("cactus%d  %8s  %-16s  %.4f  %5.1f  -> %6.2f  %6.2f" % [
				idx, str(tex.get_size()), str(used), aspect, vis,
				0.72 * aspect * vis, 0.88 * vis])

	print("")
	print("=== widest collider per sprite (worst case for spacing) ===")
	var widest := 0.0
	for idx in aspects.keys():
		var a: float = aspects[idx]
		var w := 0.72 * a * RoadModules.CACTUS_VIS_MAX
		widest = maxf(widest, w)
		print("  cactus%d: aspect %.4f -> hit_w at vis %.0f = %.2f" % [
			idx, a, RoadModules.CACTUS_VIS_MAX, w])
	print("  worst-case collider width : %.2f px" % widest)
	print("  RoadModules.CACTUS_HIT_W  : %.2f px" % RoadModules.CACTUS_HIT_W)

	print("")
	print("=== engine agreement: pinned vs random ===")
	# Spawn with a pinned visual height and check the collider the engine really
	# builds matches the catalog's closed-form prediction.
	var worst_err := 0.0
	for idx in [1, 2, 3]:
		for vis in SIZES:
			var o: Obstacle = scene.instantiate()
			add_child(o)
			o.cactus_vis = vis
			o.cactus_sprite = idx
			o.setup(Obstacle.Kind.CACTUS, 300.0, 470.0, 70.0)
			var b := o.hitbox()
			var pred_w: float = 0.72 * float(aspects[idx]) * vis
			var pred_top: float = 0.88 * vis
			var real_top := 470.0 - b.position.y
			var ew := absf(b.size.x - pred_w)
			var et := absf(real_top - pred_top)
			worst_err = maxf(worst_err, maxf(ew, et))
			print("  cactus%d vis %.0f: engine w %.2f top %.2f | predicted w %.2f top %.2f | err %.3f/%.3f" % [
				idx, vis, b.size.x, real_top, pred_w, pred_top, ew, et])
			o.free()
	print("  WORST prediction error: %.4f px" % worst_err)

	print("")
	print("=== catalog gate sanity (net clearance >= 180) ===")
	for m in RoadModules.catalog():
		var gates := RoadModules.internal_gates(m, 460.0)
		var bad := 0
		for g in gates:
			if float(g) < RoadModules.MIN_CLEAR:
				bad += 1
		var w := RoadModules.module_span(m, 460.0)
		print("  #%-2d %-18s mode=%-18s obstacles=%d span@460=%.0fpx gates=%s%s" % [
			int(m["id"]), String(m["name"]), String(m["mode"]),
			(m["obstacles"] as Array).size(), w, str(gates),
			"  <-- VIOLATION" if bad > 0 else ""])
	get_tree().quit(0)
