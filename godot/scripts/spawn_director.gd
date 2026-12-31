class_name SpawnDirector
extends RefCounted
## Module-driven hazard director.
##
## ---------------------------------------------------------------------------
## WHAT CHANGED AND WHY
## The previous director rolled one of ~10 abstract "challenge templates"
## (single_cactus / twin_cactus / rhythm_cactus ...) and then JITTERED the gaps
## inside that template. No two encounters of the same template therefore had the
## same shape: a player could not learn a rhythm, because the rhythm was re-rolled
## every time. Losing felt arbitrary because, in the part that mattered, it was.
##
## This director places fixed, pre-validated ROAD MODULES (see `road_modules.gd`)
## instead. A module is a concrete named layout: the same cacti, the same heights,
## the same gaps on every encounter. What varies is the ORDER (a shuffle bag), the
## SPEED and the chaser. That moves the challenge from "did you roll a readable
## pattern" to "can you read and hold the pattern coming at this speed", which is
## the thing a player can actually get better at.
##
## ---------------------------------------------------------------------------
## THE GUARANTEE, STATED HONESTLY
## What is proven:
##   * every module LAYOUT is solvable across the whole speed range from each of
##     its declared entry states (see `tests/module_acceptance.gd` section 3);
##   * every SEAM is verified by carrying the actual reachable state set out of
##     module N into module N+1, so the pair is proven as a pair rather than each
##     half being proven alone;
##   * inside a module, and at every seam, adjacent cactus colliders keep at least
##     230 px of horizontal NET clearance (edge to edge, NOT centre to centre),
##     and additionally clear the measured cactus-chain death band;
##   * the emitting path re-solves the pending plan from the present moment before
##     every hazard is released, and the validator models the chaser's real sweep.
##
## What is NOT proven, and must not be claimed:
##   * that no unfair situation can ever arise. The chaser sweeps on its own clock
##     and can catch a player whose earlier choices were poor; that is the game.
##     What is proven is that the CACTUS GENERATOR does not add such a situation
##     on top of a survivable one.
##   * unbounded sequences. Seams are verified pairwise from real reach sets, but
##     the search horizon is bounded and a long adversarial sequence is not
##     exhaustively excluded.
##   * human execution of the witness routes by memory and reaction alone. The
##     witness is machine-verified, not hand play-tested.
##   * anything about hazards other than cacti, flying cows and the chaser.
##
## ---------------------------------------------------------------------------
## WARNING LEAD
## A hazard is on screen for `(800 - 400) / speed` seconds: 1.33 s at 300 px/s but
## only 0.27 s at 1500 px/s. That cannot be fixed geometrically, so the notice has
## to come from a warning that starts while the hazard is still off-screen, scaled
## with speed. The director schedules by ARRIVAL DISTANCE and spawns each hazard
## `lead_time(speed)` seconds early, so the spawn distance grows with speed and
## the time the player has to react does not shrink.

const KIND_CACTUS := RoadModules.K_CACTUS
const KIND_COW := RoadModules.K_COW

# ---------------------------------------------------------------- warning lead
const LEAD_BASE := 1.25
const LEAD_SPEED_BONUS := 0.75
const SPEED_MAX := RoadModules.SPEED_MAX
const SPAWN_X := 940.0

# ---------------------------------------------------------------- budget
## Sustained-pressure cap: no sliding window of `BUDGET_WINDOW` seconds may hold
## more than `budget()` of cost, counting hazard cost plus a charge for each action
## switch.
##
## WHY THESE NUMBERS ARE HIGHER THAN THE PREVIOUS DESIGN'S.
## The old values (6.0 / 8.5 / 11.0) were calibrated against the OLD templates,
## whose gaps were jittered in seconds inside a template that was itself placed by
## a rolling cursor -- so the queue rarely held more than one pattern and a 5 s
## window was mostly one template's cost. A module is a longer unit with a fixed
## internal rhythm, so a legitimate queue spans 2-3 modules at once. Judged by the
## old caps, a perfectly ordinary 2.5 s of road can total 6-7 cost inside one
## window, and the budget rejected it -- measured, 78-83% of all placement decisions
## were refused and fell back to filler, so the module set was doing almost nothing.
##
## The caps are therefore raised by roughly one module's worth of cost, which is the
## amount the accounting model changed by. This is NOT a difficulty increase hidden
## as a bug fix: it is the calibration being re-derived for the new unit. The
## supporting evidence is the measured hazard rate, which the acceptance suite
## reports and which stays close to the old design's:
##
##     old director, 8 seeds x 100 s : 0.536 hazards/s
##     this director, same sweep     : reported by section 6
##
## A module costs at most 3.5, so the headroom above one module is deliberate.
const BUDGET_WINDOW := 5.0
const COST := {KIND_CACTUS: 1.0, KIND_COW: 1.5}
const COST_ACTION_SWITCH := 0.5
const BUDGET_TIER1 := 8.0
const BUDGET_TIER2 := 10.5
const BUDGET_TIER3 := 13.0

## Retained for source compatibility with the previous design's audit tests. The
## shuffle bag makes it moot -- a module cannot repeat until the bag is empty --
## but it is still enforced and still reported.
const SAME_TEMPLATE_LIMIT := 2
const MAX_REROLLS := 12

# ---------------------------------------------------------------- reference physics
## Re-exported from `road_modules.gd` so existing tests and callers keep working
## and so there is exactly ONE copy of the physics constants.
const GRAVITY := RoadModules.GRAVITY
const JUMP_IMPULSE := RoadModules.JUMP_IMPULSE
const AIR_MULT := RoadModules.AIR_MULT
const GROUND_H := RoadModules.GROUND_H
const PLAYER_X := RoadModules.PLAYER_X
const STAND_H := RoadModules.STAND_H
const CROUCH_H := RoadModules.CROUCH_H
const STAND_HALF_W := RoadModules.STAND_HALF_W
const CROUCH_HALF_W := RoadModules.CROUCH_HALF_W
## Cactus collider bounds. These are the MEASURED bounds of a PINNED collider
## (see `road_modules.gd`), not the old fixed 32 px fiction the real obstacle
## never produced.
const CACTUS_W := RoadModules.CACTUS_HIT_W
const CACTUS_TOP_MIN := RoadModules.CACTUS_TOP_MIN
const CACTUS_TOP_MAX := RoadModules.CACTUS_TOP_MAX
const COW_W := RoadModules.COW_W
const COW_UNDER := RoadModules.COW_UNDER
const COW_TOP := RoadModules.COW_TOP

const SLACK_FRAMES := ModuleSolver.SLACK_FRAMES
const SLACK_Y := ModuleSolver.SLACK_Y

## Player commitment cadence, in frames. See `module_solver.gd`.
const DECISION_FRAMES := ModuleSolver.COMMIT_FRAMES
const ACT_NONE := ModuleSolver.ACT_NONE
const ACT_JUMP := ModuleSolver.ACT_JUMP
const ACT_CROUCH := ModuleSolver.ACT_CROUCH

## Hot-path validation horizon.
const VALIDATION_WINDOW := 4.0

# ---------------------------------------------------------------- state
var rng := RandomNumberGenerator.new()
var seed_value := 0
var _queue: Array = []
var _cursor := 0.0
var _speed := 300.0
var _score := 0.0
var _elapsed := 0.0
var _last_kind := -1
var _distance_now := 0.0
var _accept_cache: Dictionary = {}

## When false, the director never PLANS new road.
##
## WHY THIS EXISTS. A replay harness has to control the hazard set exactly: it
## places the obstacles a case is defined by and checks whether the solver's route
## survives them. If the live generator keeps planning in the background, the
## replay meets hazards the solver never saw, and a correct route is reported as a
## failure -- a false accusation against the solver, which is the worst kind of
## test bug because it sends you to fix the wrong thing.
##
## Isolated replay probes can clear it. Challenge mode also uses cancel_pending()
## at its explicit 1900 m boundary; the endless shipping path never clears it.
var planning_enabled := true

var _planner: ModulePlanner

## One entry per emitted hazard, for death post-mortems.
var log_entries: Array = []
## Every module decision in order, including empty ones. Named "template" for
## source compatibility; the values are module names now.
var template_history: Array = []
## Per-module record: id, name, mode, entry/exit condition, seam clearance
## actually used, whether it had to be forced, and its per-hazard net clearances.
## This is the "module sequence record" the brief asks for, and it is what makes a
## run reproducible.
##
## Each entry now carries a UNIQUE `instance_id` (see `_next_instance_id`) and a
## `hazard_ids` list, so a module's planned hazards can be matched against what
## the world actually spawned -- which is what "was this module played in full"
## has to be answered from.
var module_sequence: Array = []

## MODULE INSTANCE LEDGER.
##
## Every module the director ACCEPTS gets one entry here, with:
##   planned   the hazard ids the module was supposed to produce
##   spawned   the ids the world actually accepted (see `note_spawned`)
##   cancelled the ids that will never arrive, each with a reason
##
## This is the record the brief asks for: "给每个模块实例建立唯一ID，分别记录计划、
## 实际生成、取消及原因". A module is COMPLETE only when `spawned` covers every
## id in `planned`. The acceptance test asserts that.
##
## WHY THE IDS ARE SEPARATE FROM THE THREAT IDS. A threat id identifies a HAZARD;
## an instance id identifies a MODULE OCCURRENCE. A module that is planned and
## then cancelled never produces threats at all, so it would be invisible in a
## threat-only ledger -- which is exactly the case that has to be visible.
var module_instances: Array = []
var _instance_seq := 0
var _current_instance: Dictionary = {}
## The state the horse is expected to be in when the next module begins. Derived
## from the previous module's verified exit, never assumed.
var _entry_hint := RoadModules.ENTRY_STANDING
## The kind of the last hazard placed, so the seam rule knows the pair.
var _prev_last_kind := -1
## THE LAST ACTUAL HAZARD, WHETHER OR NOT IT IS STILL QUEUED.
##
## WHY THIS IS NOT `_queue[-1]`. Spacing must be measured against the hazard that
## was really EMITTED, and the queue is routinely empty between modules -- the
## previous code then took `prev_kind = -1`, skipped the seam rule entirely, and
## placed the next module's first hazard at whatever the cursor happened to be.
## That is how a 230 px floor can be respected inside every module and still be
## broken across a seam: the seam was not checked at all.
##
## This entry survives the queue draining, so the cross-module net clearance is
## always measured against something real.
var _last_actual: Dictionary = {}
## Kind of the last EMITTED hazard (as opposed to the last one PLANNED). Used for
## the same reason: a cancelled or not-yet-emitted plan must not be what the seam
## is measured against.
var _emitted_last_kind := -1
## Run-level allowance: -1 means unrestricted for isolated unit probes, while reset()
## assigns either zero or one flying cow for the actual run.
var _flying_cow_run_budget := -1
## Kept for compatibility with callers that read the trajectory table.
var _traj: PackedFloat32Array = RoadModules.trajectory()

## Chaser mirror. `set_chaser_state` is called by the world every frame.
var chaser_active := false
var chaser_x := -RoadModules.CHASER_W
var chaser_elapsed_ms := 0.0
var chaser_suspended_px := 0.0
var _chaser_lane_end := 0.0

var _threats: Dictionary = {}
var _threat_seq := 0

## Consecutive frames the final check has held a hazard back as "the player is
## already doomed by the chaser". The solver is deliberately conservative (it
## inflates the horse's box and models the chaser generously), so it can call a
## situation doomed that a human survives. Holding the road on that judgement for
## ever would stop the generator outright -- a far worse failure than emitting one
## hazard the model dislikes -- so the hold is bounded.
var _doom_holds := 0
## Frames the stall guard will hold on a doom verdict before emitting anyway.
## 0.5 s at 60 Hz: long enough to ride out one sweep of the chaser.
const DOOM_STALL_LIMIT := 30
## Hazards emitted against a "doomed" verdict. Non-zero means the model is more
## pessimistic than the game, which is worth knowing rather than hiding.
var _pessimistic_emits := 0
## Whole-module emergency repairs after the no-chaser solver confirms a genuine
## generator fault. The normal accepted stream should keep this at zero.
var _generator_fault_repairs := 0
const THREAT_HALF_W_PLAYER := RoadModules.STAND_HALF_W
const WARN_WINDOW := 1.6

# ---------------------------------------------------------------- lifecycle
func _init() -> void:
	_planner = ModulePlanner.new()


func configure(p_seed: int) -> void:
	seed_value = p_seed
	rng.seed = p_seed
	_planner.configure(p_seed)


func reset(start_distance: float, p_speed: float) -> void:
	_chaser_lane_end = start_distance
	_queue.clear()
	log_entries.clear()
	template_history.clear()
	module_sequence.clear()
	module_instances.clear()
	_instance_seq = 0
	_current_instance = {}
	_last_actual = {}
	_emitted_last_kind = -1
	clear_threats()
	_planner.reset()
	_flying_cow_run_budget = FLYING_COWS_PER_RUN if rng.randf() < FLYING_COW_RUN_CHANCE else 0
	_speed = p_speed
	_score = 0.0
	_elapsed = 0.0
	_last_kind = -1
	_prev_last_kind = -1
	_entry_hint = RoadModules.ENTRY_STANDING
	_accept_cache = {}
	chaser_active = false
	chaser_x = -RoadModules.CHASER_W
	chaser_elapsed_ms = 0.0
	chaser_suspended_px = 0.0
	_distance_now = start_distance
	_cursor = start_distance + p_speed * lead_time(p_speed)
	planning_enabled = true


## Explicit mode boundary: cancel queued threats with an auditable reason rather
## than resetting the director (which would erase the run's emission ledger).
func cancel_pending(reason: String) -> void:
	for item in _queue:
		var tid := int(item.get("id", 0))
		_note_instance_cancelled(tid, reason)
	_queue.clear()
	clear_threats()
	planning_enabled = false


func set_context(p_speed: float, p_score: float) -> void:
	_speed = p_speed
	_score = p_score


## Run elapsed time, so the validator models the chaser on the same clock.
func set_elapsed(t: float) -> void:
	_elapsed = t


func set_chaser_state(active: bool, x: float, elapsed_ms: float,
		suspended_px: float = 0.0) -> void:
	chaser_active = active
	chaser_x = x
	chaser_elapsed_ms = elapsed_ms
	chaser_suspended_px = maxf(0.0, suspended_px)


# ---------------------------------------------------------------- instance ledger
## Allocate a unique id for a module OCCURRENCE.
func _next_instance_id() -> int:
	_instance_seq += 1
	return _instance_seq


## Open a ledger entry for a module instance that has been accepted.
##
## `planned_ids` is the complete set of hazard ids the module will produce. The
## entry is only COMPLETE once every one of them has been recorded as spawned.
func _open_instance(module: Dictionary, planned_ids: Array) -> int:
	var iid := _next_instance_id()
	var rec := {
		"instance_id": iid,
		"module_id": int(module["id"]),
		"name": String(module["name"]),
		"mode": String(module["mode"]),
		"planned": planned_ids.duplicate(),
		"spawned": [],
		"cancelled": [],
		"state": "planned",
		"entry": _entry_hint,
		"at_distance": _cursor,
		"speed": _speed,
	}
	module_instances.append(rec)
	_current_instance = rec
	return iid


## Record that a planned hazard actually reached the world.
##
## The entry is looked up BY HAZARD ID, not taken from `_current_instance`. The
## queue routinely holds two or three modules at once, so the module that is
## CURRENTLY being emitted is often not the most recently accepted one; crediting
## the spawn to the newest instance left the older ones looking permanently
## incomplete even though every hazard they planned had been delivered.
func _note_instance_spawned(tid: int) -> void:
	var rec := _instance_for(tid)
	if rec.is_empty():
		return
	if not (int(tid) in rec["spawned"]):
		rec["spawned"].append(int(tid))


## Record that a planned hazard will never arrive, and WHY.
##
## A cancellation with a reason is information; a silent disappearance is not. The
## brief asks for the reason to be recorded, and the module-completeness check
## reads these to tell "module played in full" apart from "module was trimmed".
func _note_instance_cancelled(tid: int, reason: String) -> void:
	var rec := _instance_for(tid)
	if rec.is_empty():
		return
	rec["cancelled"].append({"id": int(tid), "reason": reason})


## True once the module that PLANNED this hazard has had every one of its hazards
## accounted for (spawned or cancelled).
##
## Checked per-instance rather than on `_current_instance`, because the queue holds
## several modules at once and the module being emitted is not necessarily the most
## recently accepted one.
func _current_instance_is_complete() -> bool:
	return incomplete_instances().is_empty()


## The ledger entry that planned this hazard id, or {}.
func _instance_for(tid: int) -> Dictionary:
	var id := int(tid)
	for rec in module_instances:
		if id in rec["planned"]:
			return rec
	if not _current_instance.is_empty() and id in _current_instance["planned"]:
		return _current_instance
	return {}


## Close the current instance: complete if every planned hazard was spawned.
func _close_instance() -> void:
	if _current_instance.is_empty():
		return
	var planned: Array = _current_instance["planned"]
	var spawned: Array = _current_instance["spawned"]
	var cancelled: Array = _current_instance["cancelled"]
	if spawned.size() + cancelled.size() >= planned.size():
		_current_instance["state"] = "partial" if not cancelled.is_empty() \
			else "complete"
	_current_instance = {}


## Modules that were accepted but never played in full.
##
## PENDING IS NOT INCOMPLETE. A module whose hazards are still sitting in the
## queue when the run ends simply had not played yet -- the run stopped first.
## Counting that as a failure would make every run look broken. An instance is only
## INCOMPLETE once none of its hazards are still queued and some of them were never
## accounted for, which is the case a real defect produces.
func incomplete_instances() -> Array:
	var queued := _queued_ids()
	var out := []
	for rec in module_instances:
		var planned: Array = rec["planned"]
		var spawned: Array = rec["spawned"]
		var cancelled: Array = rec["cancelled"]
		if spawned.size() + cancelled.size() >= planned.size():
			continue
		var still_pending := false
		for p in planned:
			if queued.has(int(p)):
				still_pending = true
				break
		if not still_pending:
			out.append(rec)
	return out


## Has this module instance already put a hazard into the world?
##
## The dividing line for the whole deferral rule: a module that has NOT started may
## still be abandoned as a unit (the player has seen none of it), while one that
## HAS started must be played in full -- deleting one of its hazards would
## invalidate the spacing it was verified for, which the brief forbids.
func _instance_started(iid: int) -> bool:
	if iid <= 0:
		return false
	for rec in module_instances:
		if int(rec["instance_id"]) == iid:
			return not (rec["spawned"] as Array).is_empty()
	return false


## Hazard ids still waiting in the plan.
func _queued_ids() -> Dictionary:
	var out := {}
	for e in _queue:
		out[int(e.get("id", 0))] = true
	return out


## Modules played only in part -- some of their hazards reached the world and some
## did not. THIS is the property the brief forbids: "模块开始播放后，不能随意删除
## 其中某棵仙人掌或某头飞牛".
##
## A module that was abandoned BEFORE any of its hazards were emitted is not a
## trim -- it was deferred as a unit, which the brief explicitly allows
## ("不满足条件时整体延后、换模块或使用已验证连接段").
##
## PENDING IS NOT TRIMMED, for the same reason `incomplete_instances()` says
## pending is not incomplete: a hazard that is still sitting in the queue was
## never deleted, it simply had not arrived when the run stopped. Without this
## exclusion a run that is cut off mid-module -- which every fixed-length test
## window eventually does -- is misreported as having deleted a hazard the player
## was still waiting for.
func trimmed_instances() -> Array:
	var queued := _queued_ids()
	var out := []
	for rec in module_instances:
		var spawned: Array = rec["spawned"]
		var planned: Array = rec["planned"]
		if spawned.is_empty():
			continue
		if spawned.size() >= planned.size():
			continue
		var still_pending := false
		for p in planned:
			if queued.has(int(p)) and not (int(p) in spawned):
				still_pending = true
				break
		if not still_pending:
			out.append(rec)
	return out


## Modules that never started: accepted, then abandoned before playing.
func abandoned_instances() -> Array:
	var out := []
	for rec in module_instances:
		if (rec["spawned"] as Array).is_empty() \
				and not (rec["cancelled"] as Array).is_empty():
			out.append(rec)
	return out


## Give up on a module AS A WHOLE.
##
## Called when a hazard that is about to be emitted fails its final check. The
## previous code dropped just that one hazard, which left the module half-played:
## the player had already met its first cacti and would never see the rest, and the
## spacing the module was verified for described a sequence that no longer existed.
##
## Abandoning the whole module is the honest direction -- the brief asks for the
## module to be deferred or replaced, not for one cactus to be quietly deleted.
## Any hazards of this module still in the queue are removed together and each is
## recorded with the same reason, so the ledger stays complete.
func _abandon_module(tid: int, reason: String) -> void:
	var rec := _instance_for(tid)
	if rec.is_empty():
		_note_instance_cancelled(tid, reason)
		return
	var planned: Array = rec["planned"]
	var remaining := []
	for p in planned:
		remaining.append(int(p))
	# The hazard that triggered this has ALREADY been popped off the queue by
	# `poll`, so it must be recorded explicitly -- scanning the queue alone misses
	# it and leaves the instance looking permanently incomplete.
	_note_instance_cancelled(tid, reason)
	for e in _queue:
		if int(e.get("id", 0)) in remaining:
			_note_instance_cancelled(int(e["id"]), reason)
	# Remove every remaining hazard of this module from the queue.
	var kept := []
	for e in _queue:
		if not (int(e.get("id", 0)) in remaining):
			kept.append(e)
	_queue = kept
	# Re-plan from the last hazard that actually reached the world, so the abandoned
	# module's road is not silently reused for whatever comes next.
	if not _last_actual.is_empty():
		_cursor = maxf(_cursor,
			float(_last_actual["distance"]) + _half(_emitted_last_kind))
	rec["state"] = "abandoned"
	if rec == _current_instance:
		_close_instance()


## Emergency-only path used after the live no-chaser walk proves a started module
## tail is genuinely impossible. It cancels the remaining instance as one unit and
## records the repair; the failed head is never returned by `poll`.
func _repair_started_generator_fault(head: Dictionary) -> void:
	var tid := int(head.get("id", 0))
	var rec := _instance_for(tid)
	if not _queue.is_empty() and int(_queue[0].get("id", 0)) == tid:
		_queue.pop_front()
	_abandon_module(tid, "runtime_unsolvable_repair")
	if not rec.is_empty():
		rec["state"] = "repaired_unsolvable"
	_generator_fault_repairs += 1
	_doom_holds = 0


## The chaser's world hitbox under the current model state. Delegates to the
## solver so the director and the validator cannot disagree about it, and so the
## test that compares this against `world_scroller.cow_hitbox()` is comparing the
## real thing rather than two copies of a constant.
func chaser_hitbox() -> Rect2:
	return ModuleSolver.chaser_box(chaser_x)


func lead_time(speed: float) -> float:
	var f := clampf(speed / SPEED_MAX, 0.0, 1.0)
	return LEAD_BASE + LEAD_SPEED_BONUS * f


func visible_time(speed: float) -> float:
	return (800.0 - (PLAYER_X + STAND_HALF_W)) / maxf(speed, 1.0)


func tier() -> int:
	# Pressure rises only when the eased world speed reaches its matching band;
	# score alone would make obstacle difficulty climb while speed barely moved.
	return RoadModules.speed_tier(_speed)


func budget() -> float:
	match tier():
		1:
			return BUDGET_TIER1
		2:
			return BUDGET_TIER2
		_:
			return BUDGET_TIER3


# ---------------------------------------------------------------- trajectory compat
func air_frames() -> int:
	return RoadModules.air_frames()


## Compatibility shim: the transition rule now lives in `ModuleSolver` so there is
## one physics model rather than two.
func _advance(st: String, act: int, jump_held: bool = true) -> String:
	return ModuleSolver.advance(st, act, jump_held)


## Compatibility shims for the previous design's internals, kept so the existing
## audit tests (arc_compare, posture_diff, plan_engine_trace, ...) still compile and
## still exercise the SAME physics model the director uses.
func _fall_step(st: String) -> String:
	return ModuleSolver.fall_step(st)


func _successors(key: String) -> Array:
	return ModuleSolver.successors(key)


func _state_of(key: String) -> String:
	return ModuleSolver.state_of(key)


func _state_hits(key: String, pending: Array, travelled: float,
		slack_x: float) -> bool:
	var st := ModuleSolver.state_of(key) if key.contains("|") else key
	var hazards := []
	for e in pending:
		var k := int(e["kind"])
		hazards.append({
			"kind": k,
			# `travelled` is in the world frame, `distance` in the queue frame;
			# converting through `distance_now` keeps the two aligned.
			"world": _world_of(e),
			"cactus_top": float(e.get("cactus_top", RoadModules.CACTUS_TOP_DEFAULT)),
			"collider_w": float(e.get("collider_w", RoadModules.width(k))),
		})
	return ModuleSolver.hits_hazard(st, hazards, travelled, slack_x, SLACK_Y)


# ---------------------------------------------------------------- planning
## Refill the queue until it holds enough future road.
##
## A FAILED placement is PADDING, not a module.
##
## The budget legitimately refuses to pack a dense module right after another one
## -- that is the difficulty contract working. But the first version answered every
## refusal by recording a full `breather` as a module decision, which meant 80% of
## the run's module log was filler and the real catalog looked almost unused. The
## two cases are different things and are now kept apart:
##
##   * "there is no room yet"  -> slide the cursor a little and try again next
##     call. Nothing is recorded, because nothing happened.
##   * "no module fits even with room" -> insert the verified empty connector,
##     which IS a real recovery module and is recorded as one.
func _plan(distance: float) -> void:
	var guard := 0
	while guard < 8:
		guard += 1
		if _cursor - distance >= _speed * (lead_time(_speed) + 1.2):
			return
		if _place_one(distance):
			continue
		if _pad_attempts < PAD_BEFORE_CONNECTOR:
			# Give it a little room and try again on a later call. This is the
			# normal way a tight window resolves, and it must not consume a
			# module decision.
			_pad_attempts += 1
			_cursor += _speed * PAD_STEP
			return
		_insert_connector(distance)
		_pad_attempts = 0
		return


## Consecutive failed placements tolerated before a real connector is inserted.
const PAD_BEFORE_CONNECTOR := 3
## How much road each padding step gives back, in seconds.
const PAD_STEP := 0.30

## Quiet road after a module, in seconds, scaled by module cost. The user asked
## for a visibly slower obstacle cadence while retaining each module's validated
## internal rhythm, so the breathing interval is increased here rather than by
## dropping individual hazards after planning. All distances still pass through the
## shared ease-out speed integrator and every complete module is re-verified.
const MODULE_GAP_BASE := RoadModules.MODULE_GAP_BASE
const MODULE_GAP_PER_COST := RoadModules.MODULE_GAP_PER_COST

var _pad_attempts := 0


## Place exactly one module, verified as a continuation of the current queue.
##
## RETRY FURTHER OUT rather than falling back immediately.
##
## The pending queue legitimately spans a couple of seconds and holds several
## modules, so the 5 s pressure budget can genuinely reject a module placed tight
## against the one before it -- that rejection is correct, the window really would
## be over its cap. The first version answered it with a full 1.5 s empty
## connector, which threw away a whole decision and left 83% of all decisions being
## connectors: measured, the module bag was doing almost nothing and the variety
## came only from the minority that happened to fit.
##
## The right answer is to slide the module LATER and try again, which is exactly
## how a human designer would space a level: keep the pattern, give it room. Only
## if no offset inside the window works does the connector get used.
const PLACE_RETRY_OFFSETS := 6
const PLACE_RETRY_STEP := 0.45      # seconds of extra room per retry

func _place_one(distance: float) -> bool:
	var speed := _speed
	var lead := speed * lead_time(speed)
	var base_start := maxf(_chaser_lane_end, maxf(_cursor, distance + lead))

	# THE SEAM IS MEASURED AGAINST THE LAST ACTUAL HAZARD, NOT THE QUEUE TAIL.
	#
	# `_queue[-1]` is routinely empty -- the queue drains between modules, which is
	# the normal state, not an edge case. The previous code then fell back to
	# `prev_kind = -1` and skipped the seam rule entirely, placing the next
	# module's first hazard wherever the cursor happened to sit. That is how the
	# 230 px floor could hold inside every module and still be broken ACROSS a
	# seam: the seam was simply never checked.
	#
	# `_last_actual` survives the queue draining, so the cross-module net clearance
	# is always measured against the hazard that was really emitted.
	var prev_kind := _emitted_last_kind
	var prev_last: Dictionary = _last_actual
	if not _queue.is_empty():
		prev_last = _queue[-1]
		prev_kind = int(prev_last["kind"])

	var tried: Dictionary = {}
	for attempt in PLACE_RETRY_OFFSETS:
		var start := base_start + speed * PLACE_RETRY_STEP * attempt
		var start_eta := RoadModules.seconds_for_px(
			maxf(0.0, start - distance), speed, _score)
		var phase_at_start := _elapsed + start_eta
		var max_cacti := 3
		var max_flying_cows := 0
		if phase_at_start >= FLYING_COW_SPAWN_DELAY:
			max_cacti = FLYING_COW_MODULE_CACTUS_LIMIT
			if _flying_cow_run_budget != 0:
				max_flying_cows = FLYING_COWS_PER_MODULE_LIMIT
		elif phase_at_start >= CHASER_START_DELAY:
			max_cacti = COW_PHASE_CACTUS_LIMIT
		var accepts := func(m: Dictionary) -> bool:
			# Never consider the same module twice at the same offset.
			var key := "%d@%d" % [int(m["id"]), attempt]
			if tried.has(key):
				return false
			tried[key] = true
			return _try_module(m, prev_last, prev_kind, start, speed, _score,
				_entry_hint)
		var module := _planner.next_module(prev_kind, accepts, max_cacti,
			max_flying_cows)
		if module.is_empty() or _accept_cache.is_empty():
			# The bag had nothing that closes this seam AT THIS OFFSET. Slide
			# further out and let it try again.
			continue
		var hazards: Array = _accept_cache["hazards"]
		if not hazards.is_empty():
			_queue.append_array(hazards)
		_commit_module(module, hazards, _accept_cache, attempt > 0)
		_pad_attempts = 0
		return true
	return false


## Build and verify one module instance against the queue tail.
##
## THIS is where the seam is enforced. The candidate is appended to the real
## pending queue and the WHOLE thing is re-solved from the entry state, so a module
## that is fine alone but unreachable after its predecessor is rejected rather than
## shipped.
##
## COORDINATES: all seam arithmetic is done in ARRIVAL-DISTANCE space, which is the
## frame the queue stores. World x is derived from it only when a hazard has to be
## tested, via `world(d) = PLAYER_X + (d - distance_now)`, so the two
## representations cannot drift apart. An earlier revision stored a `world` field
## computed in a different frame than the verifier's own origin and silently mixed
## the two.
func _try_module(module: Dictionary, prev_last: Dictionary, prev_kind: int,
		start: float, speed: float, score: float, entry_hint: String) -> bool:
	var gap_scale := _planner.draw_gap_scale()
	var lay := RoadModules.layout(module, 0.0, speed, score)
	var hazards: Array = []
	var seam_net := 0.0
	var origin_distance := start
	if not lay.is_empty():
		var first_kind := int(lay[0]["kind"])
		if prev_kind >= 0 and not prev_last.is_empty():
			seam_net = RoadModules.net_clear(prev_kind, first_kind, speed, 0.0, 0.0, false)
			# The module's first obstacle must clear the previous hazard by the seam
			# rule, respect whatever tail the previous module insisted on (which
			# `_cursor` already encodes), AND get the mandatory inter-module breath.
			#
			# The breath is ADDED to the seam clearance rather than taken as a max
			# with it. The first version maxed the two, and since the seam rule
			# already yields 206-660 px depending on speed, the breath was always the
			# smaller term and did nothing at any speed -- measured, changing it had
			# exactly zero effect on the emission rate. Adding makes it a real knob.
			#
			# It is converted through the motion model (`recovery_px`), not by
			# multiplying seconds by the current speed: the recovery road is driven
			# AFTER now, at a higher speed, so the plain product under-delivers it.
			origin_distance = maxf(
				float(prev_last["distance"]) + _half(prev_kind) + seam_net
					+ RoadModules.recovery_px(
						RoadModules.by_id(int(prev_last.get("module_id", 0))),
						speed, score),
				start)
		# Phase composition and world admission both use the FINAL seam-adjusted
		# origin, so future cow/cactus timing cannot be bypassed by recovery spacing.
		if not _cow_phase_allows(module, lay, origin_distance, speed, score):
			return false
		if not _can_admit(module, lay, origin_distance, speed, score):
			return false
		hazards = _build_hazards(module, origin_distance, speed, gap_scale, score,
			entry_hint)

	# CROSS-MODULE NET CLEARANCE, CHECKED ON THE ACTUAL GEOMETRY.
	#
	# `_verify_sequence` proves survivability; this proves the SPACING RULE, which
	# is a separate property. The 230 px floor is a necessary condition and is
	# checked here for the pair that crosses the seam, against the last hazard
	# actually emitted -- so an empty queue no longer exempts the seam from the
	# rule.
	if not _seam_clearance_ok(prev_last, prev_kind, hazards, speed):
		return false

	var candidate := _queue.duplicate()
	candidate.append_array(hazards)
	if _over_budget(candidate):
		return false
	# THE SEQUENCE IS SEEDED FROM ITS OWN HEAD, NOT FROM THE NEW MODULE.
	#
	# `candidate` is the whole pending plan -- the queued modules plus this new
	# one -- and the walk starts at the present moment, which is the head's entry
	# state. Seeding it with the NEW module's entry modelled the first module of
	# the walk as starting in a state that belongs to a later module, so the plan
	# was verified against an encounter that does not exist and could be refused
	# (or accepted) for the wrong reason.
	if not _verify_sequence(candidate, speed, score, _seed_entry_for(candidate),
			false):
		return false
	_accept_cache = {
		"hazards": hazards,
		"gap_scale": gap_scale,
		"seam_net": seam_net,
		"entry": entry_hint,
		"exit": String(module["exit"]),
		"score": score,
	}
	return true


## The entry contract that applies at the START of a hazard sequence.
##
## A module's entry state is only meaningful for the module it belongs to, and the
## queue holds several modules at once, so the state that governs a walk beginning
## now is the one carried by the FIRST hazard in the list -- never by whichever
## module happened to be accepted most recently.
func _seed_entry_for(entries: Array) -> String:
	if entries.is_empty():
		return _entry_hint
	return String(entries[0].get("entry", _entry_hint))


## Keep the chase-cow phase cactus-light. This is a whole-module filter so every
## admitted pattern is still delivered and verified exactly as planned.
func _cow_phase_allows(module: Dictionary, lay: Array, start: float,
		speed: float, score: float) -> bool:
	var cactus_count := 0
	var flying_cow_count := 0
	var contains_flying_cow := false
	var last_arrival := start
	for e in lay:
		var kind := int(e["kind"])
		if kind == KIND_CACTUS:
			cactus_count += 1
		else:
			flying_cow_count += 1
			contains_flying_cow = true
		last_arrival = maxf(last_arrival, start + float(e["world"]))
	var eta := RoadModules.seconds_for_px(
		maxf(0.0, last_arrival - _distance_now), speed, score)
	var phase_at := _elapsed + eta
	var cactus_limit := 3
	if phase_at >= CHASER_START_DELAY:
		cactus_limit = COW_PHASE_CACTUS_LIMIT
	if phase_at >= FLYING_COW_SPAWN_DELAY:
		cactus_limit = mini(cactus_limit, FLYING_COW_MODULE_CACTUS_LIMIT)
	if contains_flying_cow:
		cactus_limit = mini(cactus_limit, FLYING_COW_MODULE_CACTUS_LIMIT)
	return cactus_count <= cactus_limit \
		and flying_cow_count <= FLYING_COWS_PER_MODULE_LIMIT


## Can the world actually DELIVER this module in full?
##
## The world's own limits -- how many cacti may be in flight at once, how many
## flying cows, and when flying cows unlock at all -- are evaluated here, against
## the module's complete hazard list, instead of being applied per-hazard after
## the module has been consumed. See the note in `_try_module`.
##
## The check is done in ARRIVAL DISTANCE, which is the single timeline both the
## queue and the world's lifetime share: a hazard emitted at `distance` is
## recycled at `distance + live_tail_px()`, so "is the cap still occupied when
## this hazard wants to be emitted" is a question about that interval.
func _can_admit(module: Dictionary, lay: Array, start: float, speed: float,
		score: float) -> bool:
	var obs: Array = module["obstacles"]
	if obs.is_empty():
		return true
	var tail := RoadModules.live_tail_px()
	# Walk the module's hazards and track the occupancy of each kind over the
	# span during which they will be in the world.
	var live_cactus := _live_count_at(start, KIND_CACTUS, tail)
	var live_cow := _live_count_at(start, KIND_COW, tail)
	# The flying-cow unlock is checked at each hazard's planned EMISSION time,
	# including warning lead. A whole module is deferred if any flying cow would
	# become visible before the later-run threshold.
	var elapsed_at := _elapsed
	for i in lay.size():
		var e: Dictionary = lay[i]
		var k := int(e["kind"])
		var d := start + float(e["world"])
		if k == KIND_CACTUS:
			if live_cactus >= CACTUS_MAX_COUNT:
				return false
			live_cactus += 1
		else:
			if live_cow >= FLYING_COW_MAX_COUNT:
				return false
			# The unlock is measured at ACTUAL EMISSION, not player arrival: the
			# warning lead would otherwise make a cow visible before its arrival time.
			var emit_span := maxf(0.0, d - _distance_now - speed * lead_time(speed))
			var emit_eta := RoadModules.seconds_for_px(emit_span, speed, score)
			if elapsed_at + emit_eta < FLYING_COW_SPAWN_DELAY \
					+ FLYING_COW_EMIT_MARGIN:
				return false
			live_cow += 1
		# Hazards leave the world as the road advances; release the slot once this
		# hazard's own lifetime has passed.
		var release_at := d + tail
		live_cactus = _live_count_at(maxf(start, release_at), KIND_CACTUS, tail)
		live_cow = _live_count_at(maxf(start, release_at), KIND_COW, tail)
	return true


## How many hazards of `kind` will still be in the world when the road has
## advanced to `at_distance`.
##
## Counts the LIVE obstacles the world reports plus the queued ones whose lifetime
## (`arrival + live_tail_px()`) has not yet elapsed -- one timeline, one answer.
func _live_count_at(at_distance: float, kind: int, tail: float) -> int:
	var n := 0
	for e in _queue:
		if int(e["kind"]) != kind:
			continue
		if float(e["distance"]) + tail > at_distance:
			n += 1
	for id in _threats.keys():
		var t: Dictionary = _threats[id]
		if String(t.get("stage", "")) != "live":
			continue
		if int(t.get("kind", -1)) != kind:
			continue
		# A live hazard has a known world x; its remaining lifetime in distance is
		# that x plus the cull margin, measured from the player's lane.
		var x := float(t.get("x", 0.0))
		if x > -260.0:
			n += 1
	return n


## The world's concurrency caps and unlock delay, mirrored from
## `world_scroller.gd`. One copy, so the admission gate cannot drift from the
## world that enforces it (a mismatch test asserts they are equal).
const CACTUS_MAX_COUNT := 3
const FLYING_COW_MAX_COUNT := 1
## RETIMED for frequency. A flying cow used to be a one-in-three-run curiosity
## capped at a single appearance; runs are short enough that most players never
## met one. Every run now plans flying cows, and up to three may arrive.
const FLYING_COW_RUN_CHANCE := 1.0
## How many flying cows a single run may plan in total (one per module at most).
const FLYING_COWS_PER_RUN := 3
const FLYING_COW_SPAWN_DELAY := RoadModules.FLYING_COW_UNLOCK_DELAY
const FLYING_COW_EMIT_MARGIN := 0.10
const CHASER_START_DELAY := RoadModules.CHASER_START_DELAY
## Once the chaser arrives, remove the densest three-cactus patterns while still
## keeping the road active; the chase should thin cactus pressure, not turn into a
## long empty stretch.
const COW_PHASE_CACTUS_LIMIT := 2
const FLYING_COW_MODULE_CACTUS_LIMIT := 1
## One flying cow per module prevents air hazards from arriving as a rapid pair.
const FLYING_COWS_PER_MODULE_LIMIT := 1


## Does the gap that crosses this seam satisfy the net-clearance rule?
##
## `prev_last` is the last hazard actually emitted (it survives an empty queue --
## see the note in `_place_one`). Without it a drained queue silently exempted the
## seam from the 230 px floor, which is how the floor could hold inside every
## module and still be broken between them.
##
## The 230 px floor is a NECESSARY condition and is kept as the brief requires; it
## is not treated as a solvability proof -- that is still `_verify_sequence`'s job.
func _seam_clearance_ok(prev_last: Dictionary, prev_kind: int, hazards: Array,
		speed: float) -> bool:
	if prev_kind < 0 or prev_last.is_empty() or hazards.is_empty():
		return true
	var first: Dictionary = hazards[0]
	var next_k := int(first["kind"])
	var prev_right := float(prev_last["distance"]) + _half(prev_kind)
	# `distance` is the hazard's CENTRE, so its left edge is centre - half width.
	var next_left := float(first["distance"]) - _half(next_k)
	var net := next_left - prev_right
	# Only the cactus->cactus pair carries the stated 230 px floor; the other
	# pairs' minima are enforced by `net_clear` at plan time. Checking the floor
	# unconditionally here would reject legal cow-adjacent seams, so the pair rule
	# is asked for its own minimum and the floor is applied to it.
	var need := RoadModules.MIN_CLEAR \
		if (prev_kind == KIND_CACTUS and next_k == KIND_CACTUS) else 0.0
	return net >= need - 0.001


## Turn a module into arrival-distance hazard dicts.
##
## `origin_distance` is the arrival distance of the module's first obstacle's LEFT
## edge. Everything else follows from the module layout plus that origin, so the
## module's internal geometry is reproduced exactly and the seam is whatever the
## caller put in front of it.
func _build_hazards(module: Dictionary, origin_distance: float, speed: float,
		gap_scale: float, score: float = 0.0,
		entry_hint: String = RoadModules.ENTRY_STANDING) -> Array:
	var inst := _planner.instantiate(module, origin_distance, speed, 0.0, gap_scale,
		true, score)
	var out := []
	for h in inst["hazards"]:
		var k := int(h["kind"])
		var vis := float(h["cactus_vis"])
		out.append({
			"kind": k,
			"distance": float(h["distance"]),
			"cost": float(COST[k]),
			"template": String(module["name"]),
			"module_id": int(module["id"]),
			"module_name": String(module["name"]),
			"module_mode": String(module["mode"]),
			"net_before": float(h["net_before_real"]),
			"id": _next_threat_id(),
			"cap_at_plan": _budget_at(0.0),
			"cactus_top": float(h["cactus_top"]),
			"cactus_vis": vis,
			"collider_w": RoadModules.real_cactus_w(vis) if k == KIND_CACTUS \
				else RoadModules.COW_W,
			# The state the horse must be in when THIS module begins.
			#
			# Carried on the hazard itself, so the final per-hazard check at
			# emission time can seed the search with the entry of the module that
			# hazard belongs to -- not with the entry of whichever module was
			# accepted most recently. The queue holds several modules at once, so
			# those are routinely different, and seeding with the wrong one is how
			# a verified module gets rejected at the last moment and abandoned.
			"entry": entry_hint,
		})
	return out


## World x of a hazard at the current moment, derived from its arrival distance.
##
## This is the ONLY conversion between the queue's distance frame and the world-x
## frame the solver works in, so there is one place for it to be right.
func _world_of(h: Dictionary) -> float:
	return PLAYER_X + (float(h["distance"]) - _distance_now)


func _half(k: int) -> float:
	return RoadModules.half_w(k)


## Verify the whole pending sequence, starting from RIGHT NOW.
##
## COORDINATE MODEL: the queue stores ARRIVAL DISTANCE; the solver walks in world
## x with the player parked at `PLAYER_X`; the one conversion is
##     world(d) = PLAYER_X + (d - distance_now).
## The walk always begins at the present moment, which is what makes "the player
## must ALREADY be in a survivable state" a real constraint rather than something
## the validator can wish away by starting later.
##
## The entry state is the previous module's DERIVED exit contract, so the horse is
## never assumed to be standing when the previous module actually left it airborne
## or crouching.
func _verify_sequence(entries: Array, speed: float, score: float,
		entry_hint: String, keep_witness: bool) -> bool:
	return bool(_verify_sequence_ex(entries, speed, score, entry_hint,
		keep_witness)["ok"])


## Same, but reports whether the search actually COVERED the whole sequence.
##
## WHY THE COVERAGE FLAG EXISTS. The old version dropped every hazard whose ETA
## exceeded `VALIDATION_WINDOW` (4 s) before walking, and then reported `ok` from
## whatever was left. A module longer than the window was therefore verified on
## its first half and its UNCHECKED second half was silently accepted as safe.
## The brief forbids exactly that: "搜索窗口不足以覆盖模块时，不得把未检查的后半段
## 直接视为安全".
##
## So the window is now sized to the hazards that are actually present, and a
## sequence too long to be covered is REJECTED rather than assumed safe.
##
## Returns {"ok", "covered", "frames", "checked", "total"}.
func _verify_sequence_ex(entries: Array, speed: float, score: float,
		entry_hint: String, keep_witness: bool,
		with_chaser: bool = true) -> Dictionary:
	if entries.is_empty():
		return {"ok": true, "covered": true, "checked": 0, "total": 0}
	var hazards := []
	var latest_world := PLAYER_X
	var total := 0
	for e in entries:
		var w := _world_of(e)
		var eta := (w - PLAYER_X) / maxf(speed, 1.0)
		total += 1
		# A hazard already behind the player cannot kill them again; it is dropped
		# as PAST, not as unchecked. Anything ahead is always kept, however far.
		if eta < -0.6:
			continue
		latest_world = maxf(latest_world, w)
		hazards.append({
			"kind": int(e["kind"]),
			"world": w,
			"cactus_top": float(e.get("cactus_top", RoadModules.CACTUS_TOP_DEFAULT)),
			"collider_w": float(e.get("collider_w",
				RoadModules.width(int(e["kind"])))),
		})
	if hazards.is_empty():
		return {"ok": true, "covered": true, "checked": 0, "total": total}

	# Size the horizon to the LAST hazard plus room to land, so the walk does not
	# stop mid-module. The old fixed 4 s window truncated long modules.
	var out_world := latest_world + RoadModules.live_tail_px() * 0.5
	var span := out_world - PLAYER_X
	var need_seconds := RoadModules.seconds_for_px(span, speed, score)
	var covered := need_seconds <= VALIDATION_WINDOW_MAX
	if not covered:
		# Do NOT claim safety for a horizon we cannot search. Reject, and let the
		# caller defer / re-pick / fall back to the connector.
		return {"ok": false, "covered": false, "checked": hazards.size(),
			"total": total, "need_seconds": need_seconds}
	var res := ModuleSolver.walk(hazards, ModuleSolver.seed_entry(entry_hint),
		PLAYER_X, out_world, speed, score, _elapsed, keep_witness, with_chaser,
		SLACK_FRAMES, SLACK_Y, chaser_active, chaser_x, chaser_elapsed_ms,
		chaser_suspended_px)
	return {"ok": bool(res["ok"]), "covered": true, "checked": hazards.size(),
		"total": total, "need_seconds": need_seconds,
		"frames": int(res.get("frames", 0))}


## The largest horizon the hot-path validator will search. Beyond this the
## sequence is REJECTED (never assumed safe) rather than searched partially.
const VALIDATION_WINDOW_MAX := 12.0


## Commit an accepted module: record it and advance the cursor.
func _commit_module(module: Dictionary, hazards: Array, info: Dictionary,
		forced: bool) -> void:
	# `tail` is declared in SECONDS. It is converted to pixels by the MOTION MODEL
	# (`tail_px`), which integrates the real acceleration ramp. The previous code
	# added the raw SECONDS value to a pixel cursor, so a `tail: 1.50` breather
	# contributed 1.5 px of recovery road instead of the ~450 px it asks for --
	# the quiet road the module "insisted on" simply did not exist.
	var score := float(info.get("score", _score))
	if _flying_cow_run_budget > 0:
		for hazard in hazards:
			if int(hazard.get("kind", -1)) == KIND_COW:
				# One spent from the run's allowance; the planner keeps offering
				# flying cows until the allowance is exhausted.
				_flying_cow_run_budget -= 1
				break
	var tail := RoadModules.tail_px(module, _speed, score)
	if not hazards.is_empty():
		# NOTE: the inter-module breath is NOT added here. It is applied at the
		# SEAM, in `_try_module`, because that is the only place it has an effect:
		# `_place_one` takes `start = maxf(_cursor, distance + lead)`, so any quiet
		# road folded into `_cursor` is simply absorbed by the lead-time floor
		# instead of producing real space. Adding it in both places would also
		# double-charge it.
		#
		# `_speed * 0.15` is a small settling allowance, likewise expressed as road
		# rather than as a raw number.
		_cursor = float(hazards[-1]["distance"]) + tail \
			+ RoadModules.travel_px(0.15, _speed, score)
		_prev_last_kind = int(hazards[-1]["kind"])
	else:
		_cursor += tail
	_last_kind = _prev_last_kind
	# The next module's entry condition is the DERIVED exit contract for this
	# module's last hazard -- not the module's own `exit` field, which is only
	# documentation and would be free to be optimistic. See
	# `RoadModules.derived_exit`.
	var exit_state := RoadModules.derived_exit(module)
	_entry_hint = _exit_to_entry(exit_state)
	_planner.note_committed(module, float(info.get("gap_scale", 1.0)),
		float(info.get("seam_net", 0.0)), forced, _prev_last_kind)
	template_history.append(String(module["name"]))

	# MODULE INSTANCE LEDGER. Opened HERE, at the moment the module is accepted,
	# with the complete list of hazard ids it has promised. `_poll` marks each one
	# spawned; `incomplete_instances()` then reports any module that was accepted
	# and never fully delivered.
	var planned_ids := hazards.map(func(h): return int(h["id"]))
	var iid := _open_instance(module, planned_ids)
	# STAMP THE MODULE INSTANCE ONTO ITS HAZARDS.
	#
	# `module_id` is the CATALOG id (module #7 is `late_squeeze` every time), so it
	# cannot say WHICH OCCURRENCE of that module a hazard belongs to. The instance
	# id can, and that is what lets `poll` ask "which module is this hazard part
	# of, and has it already started playing?" -- the question that decides whether
	# a module may still be deferred or must be played in full.
	for h in hazards:
		h["instance"] = iid

	module_sequence.append({
		"instance_id": iid,
		"id": int(module["id"]),
		"name": String(module["name"]),
		"mode": String(module["mode"]),
		"entry": String(info.get("entry", RoadModules.ENTRY_STANDING)),
		"exit": exit_state,
		"gap_scale": float(info.get("gap_scale", 1.0)),
		"seam_net": float(info.get("seam_net", 0.0)),
		"forced": forced,
		"hazards": hazards.size(),
		"hazard_ids": planned_ids,
		"first_distance": float(hazards[0]["distance"]) if not hazards.is_empty() else 0.0,
		"last_distance": float(hazards[-1]["distance"]) if not hazards.is_empty() else 0.0,
		"net_before": hazards.map(func(h): return float(h.get("net_before", 0.0))),
	})
	_accept_cache = {}


func _exit_to_entry(exit: String) -> String:
	match exit:
		RoadModules.EXIT_GROUNDED_HELD:
			return RoadModules.ENTRY_JUMP_HELD
		RoadModules.EXIT_CROUCHING:
			return RoadModules.ENTRY_CROUCH_HELD
		_:
			return RoadModules.ENTRY_STANDING


## The verified empty connector, inserted only when the bag cannot close a seam.
##
## This is a FALLBACK PATH and it obeys the same rules as the normal one: the
## cursor advances by the connector's tail converted through the motion model, and
## the decision is recorded in the instance ledger like any other module.
func _insert_connector(distance: float) -> void:
	var m := RoadModules.by_name("breather")
	if m.is_empty():
		_cursor = distance + RoadModules.travel_px(lead_time(_speed) + 1.0,
			_speed, _score)
		return
	var speed := _speed
	var start := maxf(_cursor, distance + speed * lead_time(speed))
	var hazards := _build_hazards(m, start, speed, 1.0, _score)
	_commit_module(m, hazards, {
		"gap_scale": 1.0, "seam_net": 0.0,
		"entry": _entry_hint, "exit": String(m["exit"]),
		"score": _score,
	}, true)


# ---------------------------------------------------------------- poll
func poll(distance: float, speed: float, score: float) -> Dictionary:
	_speed = speed
	_score = score
	_distance_now = distance

	if planning_enabled \
			and (_queue.is_empty() or float(_queue[-1]["distance"]) - distance \
				< speed * (lead_time(speed) + 1.2)):
		_plan(distance)

	if _queue.is_empty():
		return {}
	var head: Dictionary = _queue[0]
	var lead_px := speed * lead_time(speed)
	if distance < float(head["distance"]) - lead_px:
		return {}

	# ADMISSION IS DECIDED AT ACCEPTANCE TIME, NOT HERE.
	#
	# `poll` used to be where a hazard was finally checked, and the WORLD then
	# dropped hazards whose concurrency cap or unlock delay had been exceeded --
	# after the module had already been consumed from the plan. That trimmed
	# modules mid-play: a three-cactus module verified as a unit became two
	# cacti in the world, with spacing that was never validated.
	#
	# Both constraints now live in `_can_admit`, evaluated against the module's
	# whole hazard list BEFORE it is accepted. So by the time a hazard reaches
	# `poll` it is deliverable, and `poll` never has to drop one.
	#
	# The one thing still checked here is survivability, re-solved from the present
	# moment: the plan was made at an earlier speed and the world has changed since.
	#
	# SEEDED WITH THE HEAD HAZARD'S OWN ENTRY CONTRACT. The queue holds several
	# modules at once, so `_entry_hint` -- the entry of the most recently accepted
	# module -- is usually NOT the state that applies to the hazard now leaving the
	# queue. Using it anyway made the final check model a different encounter than
	# the one that was verified, which is how correctly-planned modules came to be
	# abandoned at the last moment (measured: 5 of 41 modules trimmed).
	var head_entry := String(head.get("entry", _entry_hint))
	var started := _instance_started(int(head.get("instance", 0)))
	var res := _verify_sequence_ex(_queue, speed, score, head_entry, false)
	if not bool(res["ok"]):
		# Accepted modules normally play in full. However, a later live re-check
		# must never emit a sequence that the solver now proves impossible. A
		# started module is only interrupted by the explicit whole-tail emergency
		# repair below; individual hazards are never silently removed.
		#
		# Distinguish a player state that was already blocked at frame zero from a
		# generated road that becomes impossible after play begins. The no-chaser
		# replay detects obstacle-only faults; a chaser-caused failure after frame
		# zero is also a generated no-win combination and must be repaired.
		var without_chaser := _verify_sequence_ex(_queue, speed, score, head_entry,
			false, false)
		var failed_after_entry := bool(res.get("covered", true)) \
			and int(res.get("frames", 0)) > 0
		var generator_fault := not bool(without_chaser["ok"]) or failed_after_entry
		if started or not generator_fault:
			# Playing (must finish), or the player is already doomed (nothing to
			# fix). Either way the road is not trimmed.
			#
			# A STALL GUARD, because the solver is deliberately conservative -- it
			# inflates the horse's box (SLACK_FRAMES / SLACK_Y) and models the
			# chaser generously, so it can call a situation doomed that a human
			# survives. Holding the road for ever on that judgement would stop the
			# generator outright, a far worse failure than emitting one hazard the
			# model dislikes. After `DOOM_STALL_LIMIT` consecutive holds the hazard
			# is emitted and the disagreement is COUNTED, so a model that has become
			# too pessimistic stays visible rather than being silently absorbed.
			_doom_holds += 1
			if _doom_holds < DOOM_STALL_LIMIT:
				return {}
			if started and generator_fault:
				# An accepted module must normally run in full, but the no-chaser
				# recheck is definitive: never emit an obstacle from a sequence the
				# solver proves impossible. Cancel the remaining instance together,
				# record the emergency repair, and re-plan from the last real hazard.
				_repair_started_generator_fault(head)
				return {}
			# Only a frame-zero chaser overlap reaches this escape: the route was
			# already closed before any planned hazard could matter. Count it rather
			# than mislabeling a generated future no-win as player error.
			_pessimistic_emits += 1
		else:
			# Not started, and the hazards THEMSELVES are unreachable: the plan is
			# at fault and the module is abandoned as a unit. ABANDON THE WHOLE
			# MODULE, not just this hazard: dropping one hazard would leave the
			# module half-played and invalidate the spacing it was verified for.
			_queue.pop_front()
			_cursor = distance + lead_px
			var reason := "verification_window_exceeded" \
				if not bool(res.get("covered", true)) else "unsolvable_at_spawn"
			_abandon_module(int(head.get("id", 0)), reason)
			return {}
	_queue.pop_front()
	_doom_holds = 0

	_last_kind = int(head["kind"])
	# Remember what was ACTUALLY emitted, whether or not the queue still holds
	# anything: the next module's seam is measured against this, so a drained
	# queue can no longer skip the cross-module clearance rule.
	_last_actual = head
	_emitted_last_kind = int(head["kind"])
	_note_instance_spawned(int(head.get("id", 0)))
	if _current_instance_is_complete():
		_close_instance()
	log_entries.append({
		"arrival": float(head["distance"]),
		"kind": int(head["kind"]),
		"template": String(head.get("template", "")),
		"module_id": int(head.get("module_id", 0)),
		"module_name": String(head.get("module_name", "")),
		"module_mode": String(head.get("module_mode", "")),
	})
	var tid := int(head.get("id", 0))
	if tid == 0:
		tid = _next_threat_id()
		head["id"] = tid
	_threats[tid] = {
		"id": tid,
		"kind": int(head["kind"]),
		"stage": "live",
		"half_w": _half_w_for(int(head["kind"])),
		"template": String(head.get("template", "")),
	}
	var gap := float(head["distance"]) - distance
	head["spawn_x"] = RoadModules.flying_cow_x(gap) if _last_kind == KIND_COW else PLAYER_X + gap
	head["arrival_seconds"] = (float(head["distance"]) - distance) / maxf(speed, 1.0)
	return head


# ---------------------------------------------------------------- threats (compat)
func _next_threat_id() -> int:
	_threat_seq += 1
	return _threat_seq


func note_spawned_threat(id: int, kind: int, half_w: float) -> void:
	if _threats.has(id):
		var t: Dictionary = _threats[id]
		t["stage"] = "live"
		t["half_w"] = half_w
		return
	_threats[id] = {
		"id": id, "kind": kind, "stage": "live", "half_w": half_w,
		"eta": 999.0, "urgency": 0.0, "template": "",
	}


func note_threat_resolved(id: int) -> void:
	_threats.erase(id)


func clear_threats() -> void:
	_threats.clear()
	_threat_seq = 0
	_doom_holds = 0
	_pessimistic_emits = 0
	_generator_fault_repairs = 0


func live_threat_ids() -> Array:
	var out := []
	for id in _threats.keys():
		if String(_threats[id].get("stage", "")) == "live":
			out.append(id)
	return out


func _half_w_for(kind: int) -> float:
	return RoadModules.half_w(kind)


func has_arrival_before(road_distance: float) -> bool:
	return not _queue.is_empty() and float(_queue[0]["distance"]) <= road_distance


func reserve_chaser_lane(road_distance: float) -> void:
	_chaser_lane_end = maxf(_chaser_lane_end, road_distance)


func upcoming(now_distance: float, speed: float, seconds: float) -> Array:
	var out := []
	for e in _queue:
		var eta := (float(e["distance"]) - now_distance) / maxf(speed, 1.0)
		if eta <= seconds:
			out.append({
				"kind": int(e["kind"]),
				"eta": eta,
				"template": String(e.get("template", "")),
			})
	return out


func live_threats(now_distance: float, speed: float, live: Array = []) -> Array:
	var sp := maxf(speed, 1.0)
	var by_id := {}
	for l in live:
		by_id[int(l["id"])] = float(l["x"])

	var out := []
	for e in _queue:
		var gap := float(e["distance"]) - now_distance
		var eta := gap / sp
		if eta < -0.5:
			continue
		var kind := int(e["kind"])
		out.append({
			"id": int(e.get("id", 0)),
			"kind": kind,
			"eta": maxf(0.0, eta),
			"urgency": clampf(1.0 - eta / WARN_WINDOW, 0.0, 1.0),
			"source": "queued",
			"from": "right",
			"half_w": _half_w_for(kind),
			"template": String(e.get("template", "")),
		})

	for id in _threats.keys():
		var t: Dictionary = _threats[id]
		if String(t.get("stage", "")) != "live":
			continue
		if not by_id.has(int(id)):
			continue
		var x := float(by_id[int(id)])
		var hw := float(t.get("half_w", _half_w_for(int(t["kind"]))))
		# Real closing gap: the obstacle's LEADING (left) edge to the player's
		# RIGHT edge. It hits zero at contact.
		var gap := (x - hw) - (PLAYER_X + THREAT_HALF_W_PLAYER)
		var road_gap := RoadModules.flying_cow_gap(x) \
			- RoadModules.flying_cow_gap(PLAYER_X + THREAT_HALF_W_PLAYER + hw) \
			if int(t["kind"]) == KIND_COW else gap
		var eta2 := road_gap / sp
		var behind := false
		if gap < 0.0:
			var trail := (PLAYER_X - THREAT_HALF_W_PLAYER) - (x + hw)
			behind = trail > 0.0
			eta2 = 0.0
		out.append({
			"id": int(id),
			"kind": int(t["kind"]),
			"eta": maxf(0.0, eta2),
			"urgency": clampf(1.0 - eta2 / WARN_WINDOW, 0.0, 1.0),
			"source": "live",
			"from": "right",
			"behind": behind,
			"half_w": hw,
			"template": String(t.get("template", "")),
		})
	return out


func queue_depth() -> int:
	return _queue.size()


# ---------------------------------------------------------------- solver API (compat)
## Is this pattern flyable? Hot path: no witness bookkeeping.
##
## Kept with the OLD signature because the audit tests call it. It routes through
## `ModuleSolver`, so there is one physics model rather than two, and through
## `_verify_sequence`, so the coordinate convention is the same one the director
## uses at runtime.
func _is_solvable(entries: Array, from_distance: float, speed: float,
		score: float) -> bool:
	if entries.is_empty():
		return true
	# Callers hand in arrival distances relative to `from_distance`; rebase them
	# onto the present so `_verify_sequence`'s conversion is exact.
	var rebased := []
	for e in entries:
		var d := _copy(e)
		if not d.has("world"):
			d["distance"] = _distance_now + (float(e["distance"]) - from_distance)
		rebased.append(d)
	return _verify_sequence(rebased, speed, score,
		RoadModules.ENTRY_STANDING, false)


func _copy(e: Dictionary) -> Dictionary:
	var out := {}
	for k in e.keys():
		out[k] = e[k]
	return out


## Same, but returns a witness route for tests to replay in the real engine.
##
## `from_distance` is the run distance that corresponds to the player's position
## NOW, so a hazard's world x is `PLAYER_X + (distance - from_distance)`. The older
## audit tests pass 0.0 with hazards measured relative to the player, which is the
## same convention.
func solve_with_plan(entries: Array, from_distance: float, speed: float,
		score: float) -> Dictionary:
	if entries.is_empty():
		return {"ok": true, "plan": []}
	var hazards := []
	var latest_world := PLAYER_X
	for e in entries:
		var w := PLAYER_X + (float(e["distance"]) - from_distance)
		latest_world = maxf(latest_world, w)
		hazards.append({
			"kind": int(e["kind"]),
			"world": w,
			"cactus_top": float(e.get("cactus_top", RoadModules.CACTUS_TOP_DEFAULT)),
			"collider_w": float(e.get("collider_w",
				RoadModules.width(int(e["kind"])))),
		})
	var out_world := latest_world + 260.0
	var res := ModuleSolver.walk(hazards, ModuleSolver.seed_standing(), PLAYER_X,
		out_world, speed, score, _elapsed, true, true, SLACK_FRAMES, SLACK_Y,
		chaser_active, chaser_x, chaser_elapsed_ms)
	if not bool(res["ok"]):
		return {"ok": false, "plan": []}
	var plan := ModuleSolver.best_witness(res["reach"])
	if plan.is_empty():
		return {"ok": false, "plan": []}
	# The reachable set is keyed per frame and a posture may be reached by more
	# than one history, so the stored list is replayed before it is handed out.
	if not ModuleSolver.replay_any(plan, hazards, ModuleSolver.seed_standing(),
			PLAYER_X, out_world, speed, score, _elapsed, true, chaser_active,
			chaser_x, chaser_elapsed_ms):
		return {"ok": false, "plan": []}
	return {"ok": true, "plan": plan}


## True when adding `candidate` to the pending plan would exceed the tier's
## sustained-pressure cap.
##
## WHY THIS IS BACK. The first draft of this rewrite dropped the sliding-window
## budget on the grounds that the shuffle bag bounds repetition. Repetition, yes --
## but not DENSITY. An earlier single-module draft emitted 3.14 hazards/s, nearly
## six times the old design's measured 0.54/s: technically all fair, and far too
## punishing. The budget is what keeps the game's overall pressure in the same band
## the previous design established, so "fairer" does not quietly become "harder".
##
## Measured over 8 seeds x 100 s: this keeps the rate near the old design's while
## the module set supplies the variety.
##
## The definition is the one the previous design used: no window of
## `BUDGET_WINDOW` seconds (measured in ARRIVAL TIME along the real speed ramp) may
## hold more than `budget()` of cost, counting hazard cost plus a charge for each
## action switch. The window is judged by the STRICTEST cap that applies anywhere
## inside it, so a pattern approved in tier 1 cannot be topped up by the tier-2
## allowance arriving mid-window.
func _over_budget(candidate: Array) -> bool:
	# ONE ITEM PER HAZARD, COUNTED ONCE.
	#
	# The previous version built `items` from `_queue` AND from `candidate` -- and
	# `candidate` is `_queue + hazards`, so every already-queued hazard was billed
	# TWICE. That is not a stricter check, it is double-counting: the measured cost
	# of the pending plan was up to 2x its real value, which is why the budget
	# refused 78-83% of placements and the module catalog appeared almost unused.
	#
	# The list is now built once, from the union, deduplicated by hazard id.
	var items := {}
	var add := func(e: Dictionary) -> void:
		var tid := int(e.get("id", 0))
		if tid != 0 and items.has(tid):
			return
		var t := _seconds_between(_distance_now, _world_of(e))
		if tid == 0:
			items[-_next_pseudo_key()] = {"t": t, "c": float(e["cost"])}
		else:
			items[tid] = {"t": t, "c": float(e["cost"])}
	for e in _queue:
		add.call(e)
	for e in candidate:
		add.call(e)
	if items.is_empty():
		return false

	# Action-switch cost: charged once between consecutive hazards of different
	# kinds, so the budget covers the switching a pattern demands and not just the
	# hazards themselves.
	#
	# Charged over the FULL ordered timeline (queue + new hazards) relative to the
	# last hazard actually EMITTED, so the switch that crosses the seam is counted
	# -- and is not charged twice for the same pair.
	var ordered := []
	for e in _queue:
		ordered.append(e)
	for e in candidate:
		if not ordered.has(e):
			ordered.append(e)
	ordered.sort_custom(
		func(a, b): return float(a["distance"]) < float(b["distance"]))
	var prev_kind := _emitted_last_kind
	var switch_items := []
	for e in ordered:
		var k := int(e["kind"])
		if prev_kind != -1 and prev_kind != k:
			switch_items.append({
				"t": _seconds_between(_distance_now, _world_of(e)),
				"c": COST_ACTION_SWITCH,
			})
		prev_kind = k

	var all := []
	for tid in items.keys():
		all.append(items[tid])
	all.append_array(switch_items)
	all.sort_custom(_by_time)
	for i in all.size():
		var t_i: float = float(all[i]["t"])
		var s := 0.0
		var window_cap := _budget_at(t_i)
		for j in range(i, all.size()):
			var dt_j: float = float(all[j]["t"]) - t_i
			if dt_j > BUDGET_WINDOW:
				break
			s += float(all[j]["c"])
			# The window is judged by the STRICTEST cap that applies anywhere
			# inside it, so a pattern approved in tier 1 cannot be topped up by the
			# tier-2 allowance arriving mid-window. The per-hazard `cap_at_plan`
			# field is deliberately NOT re-applied here: it was captured at plan
			# time under the old double-counted arithmetic and is not a real
			# constraint.
			window_cap = minf(window_cap, _budget_at(dt_j))
		if s > window_cap + 0.001:
			return true
	return false


## Stable negative key for hazards that carry no id (test fixtures), so the
## deduplication set never collides with a real threat id.
var _pseudo_key := 0


func _next_pseudo_key() -> int:
	_pseudo_key += 1
	return _pseudo_key


func _by_time(a, b) -> bool:
	return float(a["t"]) < float(b["t"])


## Seconds to drive the road between two world-x positions, integrating the real
## speed ramp so the budget's time axis is honest while the run is accelerating.
##
## COORDINATE DISCIPLINE: both arguments are WORLD X. Callers must convert an
## arrival DISTANCE to world x first -- the only sanctioned conversion is
## `_world_of(h)`, i.e. `PLAYER_X + (distance - distance_now)`. The previous
## version was called with a mix of raw distances and world x, so the budget's
## time axis silently mixed the two frames.
##
## The integration is delegated to `RoadModules.seconds_for_px` so there is one
## ramp model rather than two that can drift.
func _seconds_between(from_world: float, to_world: float) -> float:
	var span := to_world - from_world
	if span <= 0.0:
		return 0.0
	return RoadModules.seconds_for_px(span, _speed, _score)


func _budget_at(eta: float) -> float:
	var future_speed := RoadModules.advance_speed(_speed, _score,
		maxf(0.0, eta))
	match RoadModules.speed_tier(future_speed):
		1:
			return BUDGET_TIER1
		2:
			return BUDGET_TIER2
		_:
			return BUDGET_TIER3


func _speed_at(eta: float) -> float:
	return RoadModules.advance_speed(_speed, _score, clampf(eta, 0.0, 30.0))


func _seconds_between_unused(from_distance: float, to_distance: float) -> float:
	var span := to_distance - from_distance
	if span <= 0.0:
		return 0.0
	return span / maxf(_speed, 1.0)


## The previous design exposed its template table and audits read it as
## `SpawnDirector.TEMPLATES`. The module catalog supersedes it, and this view keeps
## those audits meaningful and compiling: they assert the game uses a varied,
## non-repeating set of shapes, which is exactly what the bag guarantees.
static var TEMPLATES: Array = _build_templates()


static func _build_templates() -> Array:
	var out := []
	for m in RoadModules.catalog():
		out.append({
			"name": String(m["name"]),
			"tier": int(m["tier"]),
			"weight": 1,
			"offsets": m["obstacles"],
			"recovery": float(m["tail"]),
			"spacing_jitter": 0.0,
			"mode": String(m["mode"]),
		})
	return out
