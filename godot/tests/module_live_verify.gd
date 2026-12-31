extends Node
## In-engine verification that the cacti the game ACTUALLY SPAWNS match the
## collider envelope the road modules did their spacing arithmetic against.
##
## This is the end-to-end counterpart to `tests/module_geometry.gd`: it drives the
## REAL world scene with the real director, and for every cactus that appears it
## compares the live collider against the module's promise. If the generator's
## geometry model and the spawned obstacles ever disagree, this is where it shows,
## and it is the check that would have caught the original random-collider defect.
##
## It also verifies the emitted SPACING the player meets, measured on the emitted
## arrival schedule rather than on the plan.
##
## This test earned its keep: it caught a real off-by-0.04 constant error
## (`CACTUS_TOP_MAX` was written as 51.0 while `58.0 * 0.88` is 51.04, so every tall
## cactus was flagged as an envelope overrun).
##
## The world's `obstacle_spawned` signal is used rather than scanning children:
## a cactus is issued at the spawn margin and is legitimately off-screen for a
## while, and pooling means a node scan also re-counts recycled instances.

var _n_cacti := 0
var _worst_over_w := 0.0
var _worst_over_top := 0.0
var _top_min: float = 1e9
var _top_max := 0.0
var _w_min: float = 1e9
var _w_max := 0.0
var _world: WorldScroller = null


func _ready() -> void:
	# The REAL world scene, not a bare `WorldScroller.new()`: the world's
	# `Obstacles` node only exists when the scene is instantiated, and a bare
	# instance makes `_physics_process` fail on a null child. The point of this
	# test is to exercise the shipping path, so it must use the shipping scene.
	var scene: PackedScene = load("res://scenes/world.tscn")
	_world = scene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_seed(20260923)
	_world.reset()
	_world.collider_checks = true
	# `_spawn()` publishes through the `Events` autoload, not through the
	# `WorldScroller.obstacle_spawned` signal, so this must listen there.
	Events.obstacle_spawned.connect(_on_spawn)
	_world.resume()

	for tick in 60 * 90:
		await get_tree().physics_frame

	_world.stop()

	# Spacing check from the director's own emitted log.
	var d: SpawnDirector = _world._director
	var prev_kind := -1
	var prev_right := -1e9
	var net_violations := []
	var net_min: float = 1e9
	for e in d.log_entries:
		var k := int(e["kind"])
		var w: float = RoadModules.COW_W if k == RoadModules.K_COW \
			else RoadModules.CACTUS_HIT_W
		var left := float(e["arrival"]) - w * 0.5
		if prev_kind == RoadModules.K_CACTUS and k == RoadModules.K_CACTUS:
			var net := left - prev_right
			net_min = minf(net_min, net)
			if net < RoadModules.MIN_CLEAR - 0.001:
				net_violations.append(net)
		prev_kind = k
		prev_right = left + w

	print("=== live in-engine verification ===")
	print("  cacti spawned and measured : %d" % _n_cacti)
	print("  collider width range       : %.2f .. %.2f px"
		% [_w_min if _n_cacti > 0 else 0.0, _w_max])
	print("  collider top range         : %.2f .. %.2f px"
		% [_top_min if _n_cacti > 0 else 0.0, _top_max])
	print("  module envelope (w, top)   : %.2f , %.2f"
		% [RoadModules.CACTUS_HIT_W, RoadModules.CACTUS_TOP_MAX])
	print("  worst envelope overrun     : w %.4f px, top %.4f px"
		% [_worst_over_w, _worst_over_top])
	print("  contract violations logged : %d" % _world.collider_mismatches)
	print("  emitted hazards            : %d" % d.log_entries.size())
	print("  tightest emitted cactus net: %.1f px (floor %d)"
		% [net_min if net_min < 1e8 else 0.0, int(RoadModules.MIN_CLEAR)])
	print("  net-clearance violations   : %d" % net_violations.size())

	var ok := true
	if _n_cacti < 20:
		print("  FAIL  too few cacti observed (%d)" % _n_cacti)
		ok = false
	if _worst_over_w > 0.01 or _worst_over_top > 0.01:
		print("  FAIL  a spawned collider exceeded the module envelope")
		ok = false
	if _world.collider_mismatches > 0:
		print("  FAIL  the world logged %d contract violations"
			% _world.collider_mismatches)
		ok = false
	if not net_violations.is_empty():
		print("  FAIL  emitted net clearance broke the floor: %s"
			% str(net_violations.slice(0, 5)))
		ok = false
	if d.log_entries.size() < 30:
		print("  FAIL  too few hazards emitted (%d)" % d.log_entries.size())
		ok = false
	print("=== live verification %s ===" % ("PASSED" if ok else "FAILED"))
	get_tree().quit(0 if ok else 1)


## Every cactus the world issues, measured AFTER `setup()` built its collider.
func _on_spawn(o: Obstacle) -> void:
	if o == null or o.kind not in [Obstacle.Kind.CACTUS,
			Obstacle.Kind.FAKE_CACTUS]:
		return
	if o.cactus_vis <= 0.0:
		return
	_n_cacti += 1
	var bound_w: float = RoadModules.real_cactus_w(o.cactus_vis)
	_worst_over_w = maxf(_worst_over_w, o.built_hit_w - bound_w)
	_worst_over_top = maxf(_worst_over_top,
		o.built_hit_top - RoadModules.CACTUS_TOP_MAX)
	_top_min = minf(_top_min, o.built_hit_top)
	_top_max = maxf(_top_max, o.built_hit_top)
	_w_min = minf(_w_min, o.built_hit_w)
	_w_max = maxf(_w_max, o.built_hit_w)
