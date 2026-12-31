class_name ModulePlanner
extends RefCounted
## Places the 15 road modules in a shuffled order and turns each one into
## concrete hazard arrivals.
##
## ---------------------------------------------------------------------------
## SHUFFLE BAG, NOT WEIGHTED RANDOM
## The old director rolled a weighted random template every time, so a run could
## draw `single_cactus` five times in a row and never see `staircase`, or see the
## same three shapes for two minutes. That variance is exactly what makes a score
## depend on luck.
##
## This planner fills a BAG with eligible module ids, shuffles it, and deals each
## id once before refilling. Normal play cycles the full 15-module catalog; later
## cow phases use smaller cactus-light bags. Rejected candidates remain in their
## bag and every accepted module is still delivered in full.
##
## Randomness is confined to two places, both bounded:
##   1. which module goes in which bag slot (the shuffle),
##   2. a small gap-scaling factor per module instance.
## Module INTERNALS are never re-rolled, because a re-rolled layout is unverified.
##
## ---------------------------------------------------------------------------
## THE ORDER IS CONSTRAINED, NOT FREE
## A shuffle order is a request, not a guarantee. Before a module is committed the
## planner checks the seam against what is actually reachable coming out of the
## previous module, and if the seam does not close it tries a different module
## from the same bag. If the whole bag fails it inserts the verified `breather`
## connector rather than forcing an unsafe join. The bag order therefore bends to
## the reachability constraints -- it is never the other way round.

## A module instance may scale its internal gaps by this much, so a learned rhythm
## does not become a memorised pixel count. Bounded tightly: the module was
## verified at 1.0, and the verify pass re-checks the scaled instance, so a scaled
## instance that stops being flyable is rejected rather than shipped.
const GAP_SCALE_MIN := 0.94
const GAP_SCALE_MAX := 1.12

## How many bag members to try at one seam before giving up and using `breather`.
const SEAM_TRIES := 12

var rng := RandomNumberGenerator.new()
var _bag: Array = []
var _bag_index := 0
## The module id dealt last, across bag boundaries too. The brief requires the
## last module of one bag not to be the first of the next, and this is what
## enforces it.
var _last_id := -1
var _last_kind := -1
## Every module actually used, in order: {id, name, gap_scale, seam_net, forced}.
var history: Array = []


func configure(p_seed: int) -> void:
	rng.seed = p_seed


func reset() -> void:
	_bag.clear()
	_bag_index = 0
	_last_id = -1
	_last_kind = -1
	history.clear()


# ---------------------------------------------------------------- bag
## Refill and shuffle the currently eligible pool, keeping `_last_id` out of the
## first slot. The exclusion uses a swap, preserving the shuffle of other members.
func _refill(max_cactus_count: int = -1, max_flying_cow_count: int = -1) -> void:
	_bag.clear()
	for m in RoadModules.catalog():
		if _matches_phase_limits(m, max_cactus_count, max_flying_cow_count):
			_bag.append(int(m["id"]))
	# Fisher-Yates.
	for i in range(_bag.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var t = _bag[i]
		_bag[i] = _bag[j]
		_bag[j] = t
	# No module may open a bag if it closed the previous one.
	if _bag.size() > 1 and int(_bag[0]) == _last_id:
		var swap_at := rng.randi_range(1, _bag.size() - 1)
		var t2 = _bag[0]
		_bag[0] = _bag[swap_at]
		_bag[swap_at] = t2
	_bag_index = 0


func _matches_phase_limits(module: Dictionary, max_cactus_count: int,
		max_flying_cow_count: int) -> bool:
	var cacti := 0
	var flying_cows := 0
	for obstacle in (module["obstacles"] as Array):
		if int(obstacle["k"]) == RoadModules.K_CACTUS:
			cacti += 1
		else:
			flying_cows += 1
	return (max_cactus_count < 0 or cacti <= max_cactus_count) \
		and (max_flying_cow_count < 0 or flying_cows <= max_flying_cow_count)


func _has_eligible_remaining(max_cactus_count: int,
		max_flying_cow_count: int) -> bool:
	for i in range(_bag_index, _bag.size()):
		var module := RoadModules.by_id(int(_bag[i]))
		if not module.is_empty() and _matches_phase_limits(module,
				max_cactus_count, max_flying_cow_count):
			return true
	return false


func bag_state() -> Dictionary:
	return {"bag": _bag.duplicate(), "index": _bag_index}


func bag_position() -> int:
	return _bag_index


# ---------------------------------------------------------------- ordering
## Choose the next module for a seam.
##
## `prev_last_kind` is the kind of the last hazard already placed, or -1 if this
## is the first module of the run. `accepts` is a callable taking the module
## dictionary and returning true when the caller can actually verify the seam.
##
## Returns the module dictionary, or `{}` if the caller must handle it.
##
## IMPORTANT: a REJECTED module is NOT consumed from the bag.
##
## The first version advanced `_bag_index` for every candidate it looked at, so a
## seam that rejected a few modules silently drained the bag. Measured impact: the
## bag was exhausted inside a single `_plan()` call, `next_module` returned nothing,
## and the director fell back to the empty connector for 42-60% of its decisions --
## destroying exactly the "every module appears once per round" property the bag
## exists to provide. A rejection is about THIS seam, not about the module being
## unavailable for the rest of the round.
##
## So the remaining bag members are scanned and only the CHOSEN one is removed. A
## module rejected here stays available for the next seam, which is what makes the
## coverage guarantee real under a constrained order.
func next_module(prev_last_kind: int, accepts: Callable,
		max_cactus_count: int = -1, max_flying_cow_count: int = -1) -> Dictionary:
	if _bag_index >= _bag.size() or not _has_eligible_remaining(
			max_cactus_count, max_flying_cow_count):
		_refill(max_cactus_count, max_flying_cow_count)
	# Try eligible remaining members in a shuffled order. Phase-ineligible modules
	# stay untouched until the eligible sub-bag is exhausted.
	var order := []
	for i in range(_bag_index, _bag.size()):
		var candidate := RoadModules.by_id(int(_bag[i]))
		if _matches_phase_limits(candidate, max_cactus_count,
				max_flying_cow_count):
			order.append(i)
	for i in range(order.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var t = order[i]
		order[i] = order[j]
		order[j] = t
	var tried := 0
	for idx in order:
		if tried >= SEAM_TRIES:
			break
		var id := int(_bag[idx])
		# Never take the same module twice in a row, even across a bag boundary.
		if id == _last_id:
			continue
		tried += 1
		var m := RoadModules.by_id(id)
		if m.is_empty():
			continue
		if not bool(accepts.call(m)):
			continue
		# Remove ONLY the chosen member, sliding the rest down.
		_bag.remove_at(idx)
		if idx < _bag_index:
			_bag_index -= 1
		_last_id = id
		return m
	# No remaining member closed this seam. Return nothing WITHOUT draining the bag;
	# the caller inserts the connector and the bag is left intact.
	return {}


func note_committed(module: Dictionary, gap_scale: float, seam_net: float,
		forced: bool, last_kind: int) -> void:
	_last_id = int(module["id"])
	_last_kind = last_kind
	history.append({
		"id": int(module["id"]),
		"name": String(module["name"]),
		"mode": String(module["mode"]),
		"gap_scale": gap_scale,
		"seam_net": seam_net,
		"forced": forced,
	})


func last_module_id() -> int:
	return _last_id


## Draw a bounded gap-scaling factor for an instance.
func draw_gap_scale() -> float:
	return rng.randf_range(GAP_SCALE_MIN, GAP_SCALE_MAX)


## Build the concrete arrival plan for one module instance.
##
## `origin_left` is where the module's first obstacle's left edge sits; the caller
## has already applied the seam rule. `gap_scale` breathes the INTERNAL gaps only
## -- the seam is the caller's contract and is not scaled.
##
## Returns {"hazards": [...], "tail": px, "exit": String, ...}. The hazard dicts
## are in the director's own arrival-distance format.
func instantiate(module: Dictionary, origin_left: float, speed: float,
		distance_origin: float, gap_scale: float, with_span: bool = true,
		score: float = 0.0) -> Dictionary:
	var lay := RoadModules.layout(module, origin_left, speed, score)
	var hazards := []
	var prev_right := 0.0
	var prev_kind := -1
	var prev_vis := RoadModules.CACTUS_VIS_MAX
	for i in lay.size():
		var e: Dictionary = lay[i]
		var vis := float(e["vis"])
		var left := float(e["left"])
		if i > 0 and not is_equal_approx(gap_scale, 1.0):
			# Breathe the gap by scaling the MODULE'S OWN ASK (in seconds), never
			# by scaling the already-resolved gate. Scaling the resolved gap would
			# divide the 230 px floor and the chain-time term too, which are hard
			# minimums rather than rhythm -- the first version of this did exactly
			# that and could hand back a gap under the floor.
			var obs: Array = module["obstacles"]
			var ask := float((obs[i] as Dictionary).get("dx", 0.0)) * gap_scale
			var span_top := 0.0
			var want_span := bool((obs[i] as Dictionary).get("want_span", false))
			if want_span:
				span_top = maxf(RoadModules.real_cactus_top(prev_vis),
					RoadModules.real_cactus_top(vis))
			var gap := RoadModules.net_clear(prev_kind, int(e["kind"]), speed,
				RoadModules.gap_px_ramp(ask, speed, score), span_top, want_span)
			# The resolved gate is already the floor-and-margin result; only ever
			# widen, and never below what `layout` computed.
			left = prev_right + maxf(gap, float(e["gate_net"]))
		var w := float(e["w"])
		var centre := left + w * 0.5
		hazards.append({
			"kind": int(e["kind"]),
			"world": centre,
			# Convert world x to the director's arrival distance. Both are
			# measured along the same axis, so this is a translation only.
			"distance": distance_origin + centre,
			"left": left,
			"right": left + w,
			"net_before": float(e["gate_net"]) if i > 0 else 0.0,
			"net_before_real": left - prev_right if i > 0 else 0.0,
			"cactus_top": float(e["top"]),
			"cactus_vis": vis,
			"module_id": int(module["id"]),
			"module_name": String(module["name"]),
			"index": i,
		})
		prev_right = left + w
		prev_kind = int(e["kind"])
		prev_vis = vis
	# `tail` is declared in SECONDS. It is recovery ROAD, so it must be converted
	# to pixels by the motion model (`tail_px`), which integrates the real
	# acceleration ramp. The previous code multiplied the seconds by the current
	# speed, which silently under-delivered the recovery -- and an earlier
	# revision added the raw seconds value to a pixel cursor, giving a `tail: 1.5`
	# breather 1.5 px of quiet road.
	var tail := RoadModules.tail_px(module, speed, score) \
		* (gap_scale if not lay.is_empty() else 1.0)
	return {
		"hazards": hazards,
		"tail": tail,
		"exit": String(module["exit"]),
		"entry": String(module["entry"]),
		"name": String(module["name"]),
		"id": int(module["id"]),
		"mode": String(module["mode"]),
		"length": prev_right - origin_left + tail if not lay.is_empty() else tail,
	}
