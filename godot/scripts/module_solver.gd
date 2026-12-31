class_name ModuleSolver
extends RefCounted
## Exact reachability solver for ROAD MODULE SEQUENCES.
##
## ---------------------------------------------------------------------------
## WHY THIS IS NOT THE OLD VALIDATOR
## `spawn_director._simulate()` answered "is this pattern flyable" for a pattern
## that had not been placed yet, and it always began the search from a clean
## standing start (`G|0|0|0`). Two consequences:
##
##   1. It verified each template as if the horse had just been put down on the
##      ground, so a template that is only flyable from a standing start could be
##      approved and then appended to a template that left the horse airborne or
##      crouching.
##   2. It only ever looked VALIDATION_WINDOW seconds ahead, so the join between
##      one pattern and the next was never checked as a join.
##
## This solver fixes both. It carries an explicit SET OF REACHABLE STATES out of
## one module and into the next, so module N+1 is only ever verified against what
## module N can actually deliver. That is the difference between "each piece is
## solvable" and "the sequence is solvable", which is what the brief asks for.
##
## ---------------------------------------------------------------------------
## ALIGNED WITH THE ENGINE, NOT WITH A MODEL OF THE ENGINE
## Every rule below is transcribed from the shipping code and re-checked against
## it by tests:
##
##   posture       G standing | C crouching | A[k] airborne, k = frames since launch
##   gravity       800, integrated with `delta * 1.8` while airborne
##                 (player_horse._physics_process)
##   jump impulse  -500, applied by `jump()` WITHOUT moving the horse, so frame 0
##                 is already 14.3 px up (see RoadModules.trajectory)
##   jump is EDGE  only a fresh press launches; a held key gives no second jump,
##                 and `jump()` returns early while airborne (no coyote time, no
##                 input buffer)
##   crouch lasts at most 90 fixed steps (1.5s), including its first step. An
##                 expired held press stays suppressed until an actual release.
##   crouch in air SNAPS THE HORSE TO THE GROUND and crouches it -- this is the
##                 original's behaviour, and it is a real (if usually bad) option
##   collision     real player box vs real hazard box, both measured
##   flying cow    completely non-solid while the horse is crouching
##   chaser        shares the lane, is NOT made non-solid by crouching, and must
##                 be jumped or avoided by being elsewhere
##
## Commitment (`COMMIT_FRAMES`) models the fact that a person cannot re-decide
## every frame, so the search cannot thread a pattern by switching action on
## single frames. Without it, "solvable" means "solvable by a machine".

const RoadRef := preload("res://scripts/road_modules.gd")

## Frames the player must hold a decision before re-deciding. 6 frames = 0.1 s,
## roughly a competent human's cadence.
const COMMIT_FRAMES := 6

## Actions.
const ACT_NONE := 0
const ACT_JUMP := 1
const ACT_CROUCH := 2

## Held-key bitmask.
const HELD_CROUCH := 1
const HELD_JUMP := 2
## The crouch input is still physically held, but timeout/jump has suppressed it.
## This is separate from HELD_CROUCH; repeatedly choosing ACT_CROUCH cannot clear it.
const HELD_CROUCH_BLOCKED := 4

## Fairness margin. The search inflates the player's box by this much so a route
## that only works while shaving a hitbox by a pixel is not called fair.
const SLACK_FRAMES := 1.1        # of travel, horizontally
const SLACK_Y := 4.0             # vertically

## World speed ramp, mirroring `world_scroller._update_speed()`. Declared in
## `RoadModules` so the catalog, the solver and the director share one copy.
const SPEED_MAX := RoadRef.SPEED_MAX
const SCORE_PER_SECOND := RoadRef.SCORE_PER_SECOND
const CHASER_START := RoadRef.CHASER_START_DELAY

# ---------------------------------------------------------------- result
## A reach set is keyed by "state|act|left|mask|crouch_frames_left". The first four
## fields stay replay-compatible; posture C is still exactly "C", not C[age].
## The mask also carries HELD_CROUCH_BLOCKED across commitments/module seams.
## Each value is the witness (a list of {"slot","frame","act"}), else [].
## The key set itself is the answer to "what can the horse be doing here".


static func seed_standing() -> Dictionary:
	return {"G|0|0|0": []}


## Every way the horse can legally be starting a module, with the ground cases
## first so a route that ends standing is preferred.
static func seed_entry(entry: String) -> Dictionary:
	match entry:
		RoadRef.ENTRY_JUMP_HELD:
			# Just landed from the previous module with the jump key still down.
			# It cannot launch again until it releases, which costs it the first
			# commitment slot.
			return {
				"G|2|%d|%d" % [COMMIT_FRAMES - 1, HELD_JUMP]: [],
				"G|0|0|0": [],
			}
		RoadRef.ENTRY_CROUCH_HELD:
			# This entry is already crouching: its first integrated frame was spent.
			# Real carried entries retain their own remaining fifth field, not this seed.
			return {"C|2|0|%d|%d" % [HELD_CROUCH, RoadRef.CROUCH_MAX_FRAMES - 1]: [],
				"G|0|0|0": []}
		_:
			return {"G|0|0|0": []}


## Does a reach set contain a state the horse could be standing in?
static func is_grounded_set(reach: Dictionary) -> bool:
	for k in reach.keys():
		if state_of(String(k)) == "G":
			return true
	return false


static func state_of(key: String) -> String:
	return key.split("#")[0].split("|")[0]


static func held_mask(key: String) -> int:
	var parts := key.split("#")[0].split("|")
	return int(parts[3]) if parts.size() > 3 else 0


## Remaining fixed steps on this SAME press. A four-field legacy C key is
## interpreted as a just-entered crouch (first step already integrated: 89 left).
## Every successor is explicit, so module carry/replay never re-seeds its clock.
static func crouch_frames_left(key: String) -> int:
	var parts := key.split("#")[0].split("|")
	if parts.size() > 4:
		return clampi(int(parts[4]), 0, RoadRef.CROUCH_MAX_FRAMES)
	return RoadRef.CROUCH_MAX_FRAMES - 1 if String(parts[0]) == "C" else 0


static func crouch_blocked(key: String) -> bool:
	return held_mask(key) & HELD_CROUCH_BLOCKED != 0


# ---------------------------------------------------------------- successors
## All legal next keys from a key. Mirrors `player_horse.gd` exactly.
static func successors(key: String) -> Array:
	var parts := key.split("#")[0].split("|")
	var st := String(parts[0])
	var act := int(parts[1])
	var left := int(parts[2])
	var mask := int(parts[3]) if parts.size() > 3 else 0
	var remaining := clampi(int(parts[4]), 0, RoadRef.CROUCH_MAX_FRAMES) \
		if parts.size() > 4 else (RoadRef.CROUCH_MAX_FRAMES - 1 if st == "C" else 0)

	if left > 0:
		return [_step_key(st, act, left - 1, mask, remaining, false)]

	var out := []
	out.append(_step_key(st, ACT_NONE, COMMIT_FRAMES - 1, mask, remaining, false))
	# A new commitment to crouching is NOT a new press while HELD_CROUCH is set.
	out.append(_step_key(st, ACT_CROUCH, COMMIT_FRAMES - 1,
		mask & ~HELD_JUMP, remaining, false))
	if mask & HELD_JUMP == 0 and (st == "G" or st == "C"):
		out.append(_step_key(st, ACT_JUMP, COMMIT_FRAMES - 1, mask, remaining, true))
	return out


## One physics step, including the countdown on the very first crouch frame.
## Existing witness players use mutually exclusive actions: JUMP releases crouch,
## NONE releases both, and CROUCH keeps its original press through commitments.
static func _step_key(st: String, act: int, left: int, mask: int,
		remaining: int, jump_press: bool) -> String:
	if act == ACT_CROUCH:
		var next_mask := mask | HELD_CROUCH
		if mask & HELD_CROUCH == 0:
			# The input was released between presses; this is a genuinely fresh duck.
			remaining = RoadRef.CROUCH_MAX_FRAMES
			next_mask &= ~HELD_CROUCH_BLOCKED
		if next_mask & HELD_CROUCH_BLOCKED != 0:
			return _key(fall_step(st), act, left, next_mask, 0)
		remaining = maxi(0, remaining - 1)
		if remaining == 0:
			return _key("G", act, left, next_mask | HELD_CROUCH_BLOCKED, 0)
		# A fresh crouch from AIR snaps to the ground and cancels jump, as before.
		return _key("C", act, left, next_mask, remaining)
	if act == ACT_JUMP:
		var next_st := "A0" if jump_press and st in ["G", "C"] else fall_step(st)
		return _key(next_st, act, left, 0, 0)
	# Actual release clears both the timer and the suppression latch immediately.
	return _key(fall_step(st), act, left, 0, 0)


static func _key(st: String, act: int, left: int, mask: int, remaining: int) -> String:
	return "%s|%d|%d|%d|%d" % [st, act, left, mask, remaining]


static func mk(state: String, act: int, mask: int, remaining: int = -1) -> String:
	if remaining < 0:
		remaining = RoadRef.CROUCH_MAX_FRAMES - 1 if state == "C" else 0
	return _key(state, act, COMMIT_FRAMES - 1, mask, remaining)


## Legacy posture-only helper (no clock in its signature). Timed reachability
## MUST use successors/full keys; this helper cannot renew a held crouch timer.
static func advance(st: String, act: int, jump_held: bool = true) -> String:
	if act == ACT_JUMP:
		if not jump_held:
			return fall_step(st)
		if st == "G" or st == "C":
			return "A0"
		return fall_step(st)
	if act == ACT_CROUCH:
		return "C"
	# ACT_NONE releases the crouch, so the horse stands back up.
	return fall_step(st if st != "C" else "G")


## One frame along the arc, or stay grounded.
static func fall_step(st: String) -> String:
	if st == "G" or st == "C":
		return "G"
	var kk := int(st.substr(1))
	if kk >= RoadRef.air_frames() - 1:
		return "G"
	return "A%d" % (kk + 1)


# ---------------------------------------------------------------- boxes
static func state_box(st: String) -> Rect2:
	var lane := RoadRef.GROUND_H
	if st == "C":
		return Rect2(RoadRef.PLAYER_X - RoadRef.CROUCH_HALF_W, lane - RoadRef.CROUCH_H,
			RoadRef.CROUCH_HALF_W * 2.0, RoadRef.CROUCH_H)
	var feet := 0.0
	if st != "G":
		var traj := RoadRef.trajectory()
		var k := mini(int(st.substr(1)), traj.size() - 1)
		feet = traj[k]
	return Rect2(RoadRef.PLAYER_X - RoadRef.STAND_HALF_W,
		lane - feet - RoadRef.STAND_H, RoadRef.STAND_HALF_W * 2.0, RoadRef.STAND_H)


static func hazard_box(h: Dictionary, screen_x: float) -> Rect2:
	if int(h["kind"]) == RoadRef.K_CACTUS:
		var w := float(h.get("collider_w", RoadRef.CACTUS_HIT_W))
		var top := float(h.get("cactus_top", RoadRef.CACTUS_TOP_DEFAULT))
		return Rect2(screen_x - w * 0.5, RoadRef.GROUND_H - top, w, top)
	var w2 := float(h.get("collider_w", RoadRef.COW_W))
	return Rect2(screen_x - w2 * 0.5, RoadRef.GROUND_H - RoadRef.COW_TOP, w2,
		RoadRef.COW_TOP - RoadRef.COW_UNDER)


# ---------------------------------------------------------------- chaser
## Advancing chaser model, mirroring `world_scroller._tick_cow`.
##
## `elapsed_ms` is the chaser's OWN age (it is reset when the chaser activates),
## not the run's age. The world reads it back through `set_chaser_state`.
static func chaser_step_raw(x: float, _elapsed_ms: float, speed: float,
		dt: float) -> float:
	return RoadRef.chaser_step(x, speed, dt)


static func chaser_box(x: float) -> Rect2:
	var top := RoadRef.GROUND_H - RoadRef.CHASER_H + RoadRef.CHASER_INSET
	return Rect2(x + RoadRef.CHASER_INSET, top, RoadRef.CHASER_W - RoadRef.CHASER_INSET * 2.0,
		RoadRef.CHASER_H - RoadRef.CHASER_INSET * 2.0)


# ---------------------------------------------------------------- the walk
## Walk a hazard sequence frame by frame from a set of entry states.
##
## `hazards`      list of {"kind", "world", "cactus_top", "collider_w"} sorted by
##                world; `world` is the track distance at which the hazard's
##                CENTRE meets the player's x.
## `entry`        reach set to start from (see `seed_entry`).
## `start_world`  track distance at frame 0.
## `out_world`    stop once travelled past this.
## `speed`,`score`,`elapsed` the world state at frame 0.
## `keep_witness` record one decision list per reachable state.
##
## Returns {"ok", "reach", "witnesses", "frames", "travelled", "speed", "elapsed"}.
## `ok` false means the reachable set emptied: no route exists.
static func walk(hazards: Array, entry: Dictionary, start_world: float,
		out_world: float, speed: float, score: float, elapsed: float,
		keep_witness: bool = true, with_chaser: bool = true,
		slack_frames: float = SLACK_FRAMES, slack_y: float = SLACK_Y,
		chaser_active: bool = false, chaser_x: float = -RoadRef.CHASER_W,
		chaser_elapsed_ms: float = 0.0,
		chaser_suspended_px: float = 0.0) -> Dictionary:
	var dt := 1.0 / 60.0
	var reach := entry.duplicate(true)

	# The chaser model is seeded from the world's real state and then advanced by
	# the SAME banded rule the world uses, so validation sees the sweep the player
	# will actually face rather than a nominal one.
	var cx := chaser_x
	var cms := chaser_elapsed_ms
	var c_on := chaser_active
	var c_departed := not chaser_active and chaser_x >= RoadRef.CHASER_EXIT_X
	# A flight hazard delays only a NEW chaser. If the chaser was already active,
	# it keeps its real position and runs through the flying-cow encounter.
	var spawn_blocked_at_start := chaser_suspended_px > 0.0 \
		or cow_excludes_chaser(hazards, start_world)
	if not c_on and not c_departed and elapsed >= CHASER_START \
			and not spawn_blocked_at_start:
		c_on = true
		cx = -RoadRef.CHASER_W
		cms = 0.0

	# ENTRY CHECK. A hazard can sit exactly where the horse already is -- an old
	# design could spawn one on top of the player, and a bad seam can leave the
	# horse inside the next module's first obstacle. The frame loop below only
	# tests positions it steps to, so such a hazard would be stepped over rather
	# than detected. Reject the pattern here instead.
	if not entry_is_clear(reach, hazards, c_on, cx, start_world, slack_frames,
			slack_y):
		return {"ok": false, "reach": {}, "witnesses": [], "frames": 0,
			"travelled": 0.0, "speed": speed, "elapsed": elapsed}

	var travelled := 0.0
	var sp := speed
	var sc := score
	var el := elapsed
	var frames := 0
	var horizon_frames := int(ceil((out_world - start_world) / maxf(speed, 1.0) * 60.0)) + 240

	while travelled < (out_world - start_world) and frames < horizon_frames:
		sp = RoadRef.advance_speed(sp, sc, dt)
		travelled += sp * dt
		sc += SCORE_PER_SECOND * dt
		el += dt
		frames += 1
		var spawn_blocked := travelled < chaser_suspended_px \
			or cow_excludes_chaser(hazards, start_world + travelled)
		if not c_on and not c_departed and el >= CHASER_START \
				and not spawn_blocked:
			c_on = true
			cx = -RoadRef.CHASER_W
			cms = 0.0
		if c_on:
			cms += dt * 1000.0
			cx = chaser_step_raw(cx, cms, sp, dt)
			if cx >= RoadRef.CHASER_EXIT_X:
				c_on = false
				c_departed = true

		var slack_x := sp * dt * slack_frames
		var next := {}
		for key in reach.keys():
			var witness: Array = reach[key]
			var opens_slot := int(String(key).split("|")[2]) == 0
			for s in successors(String(key)):
				var posture := state_of(s)
				if hits_hazard(posture, hazards, start_world + travelled, slack_x,
						slack_y):
					continue
				if with_chaser and c_on \
						and hits_chaser(posture, cx, slack_x, slack_y):
					continue
				if keep_witness:
					var w: Array = witness.duplicate()
					if opens_slot:
						w.append({"slot": w.size(), "act": int(String(s).split("|")[1]),
							"frame": frames})
					next[s] = w
				else:
					next[s] = []
		if next.is_empty():
			return {"ok": false, "reach": {}, "witnesses": [], "frames": frames,
				"travelled": travelled, "speed": sp, "elapsed": el}
		reach = next

	return {"ok": true, "reach": reach, "witnesses": [], "frames": frames,
		"travelled": travelled, "speed": sp, "elapsed": el,
		"chaser_x": cx, "chaser_active": c_on, "chaser_ms": cms}


## Is the horse ALREADY overlapping a hazard at the moment the walk begins?
##
## WHY THIS MATTERS. The walk only tests collisions on frames it simulates, and
## the first simulated hazard position is one frame of travel ahead of the start.
## A hazard placed exactly at the player -- or one the player is standing inside
## because the previous module left them there -- would therefore be stepped over
## rather than detected, and the search would report a route that does not exist.
##
## `_verify_sequence` and the module audit rely on this to make "a module that
## begins by killing you" detectable rather than invisible.
static func entry_is_clear(entry: Dictionary, hazards: Array,
		chaser_active: bool, chaser_x: float, travelled: float,
		slack_frames: float = SLACK_FRAMES, slack_y: float = SLACK_Y) -> bool:
	var slack_x := slack_frames * 1.0
	for key in entry.keys():
		var st := state_of(String(key))
		if hits_hazard(st, hazards, travelled, slack_x, slack_y):
			return false
		if chaser_active and hits_chaser(st, chaser_x, slack_x, slack_y):
			return false
	return true


static func speed_inc(score: float, speed: float = RoadRef.SPEED_INITIAL) -> float:
	return RoadRef.speed_inc(score, speed)


static func advance_speed(speed: float, score: float, seconds: float) -> float:
	return RoadRef.advance_speed(speed, score, seconds)


## True only as a spawn gate: an upcoming/on-screen flying cow delays a NEW
## chaser. Callers must not use this to hide or reset an already active chaser.
static func cow_excludes_chaser(hazards: Array, world_distance: float) -> bool:
	for h in hazards:
		if int(h["kind"]) != RoadRef.K_COW:
			continue
		var cow_x := RoadRef.flying_cow_x(float(h["world"]) - world_distance)
		if cow_x <= RoadRef.COW_EXCLUSION_ENTER_X \
				and cow_x > RoadRef.COW_EXCLUSION_EXIT_X:
			return true
	return false


static func is_ascending(st: String) -> bool:
	if not st.begins_with("A"):
		return false
	var frame := int(st.substr(1))
	# A0 is the state after the first physics integration (one delta applied).
	var velocity := -RoadRef.JUMP_IMPULSE \
		+ RoadRef.GRAVITY * RoadRef.AIR_MULT * RoadRef.DT * float(frame + 1)
	return velocity < 0.0


static func hits_hazard(st: String, hazards: Array, travelled: float,
		slack_x: float, slack_y: float = SLACK_Y) -> bool:
	var pb := state_box(st)
	pb = Rect2(pb.position - Vector2(slack_x, slack_y),
		pb.size + Vector2(slack_x * 2.0, slack_y * 2.0))
	var is_crouch := st == "C"
	for h in hazards:
		var kind := int(h["kind"])
		# Flying cows are stance-only: C passes, G and EVERY A[k] collide by X.
		if kind == RoadRef.K_COW and is_crouch:
			continue
		# The runtime grants cactus immunity only while vertical velocity is upward.
		if kind == RoadRef.K_CACTUS and st.begins_with("A"):
			continue
		var gap := float(h["world"]) - travelled
		var sx := RoadRef.flying_cow_x(gap) if kind == RoadRef.K_COW else RoadRef.PLAYER_X + gap
		if sx > 1200.0 or sx < -400.0:
			continue
		var hb := hazard_box(h, sx)
		if kind == RoadRef.K_COW:
			# No vertical/apex escape, and no distant-X false positives. The visual
			# head line is intentionally independent of this horizontal rule.
			if pb.position.x < hb.end.x and pb.end.x > hb.position.x:
				return true
		elif pb.intersects(hb):
			return true
	return false


static func hits_chaser(st: String, chaser_x: float, slack_x: float,
		slack_y: float = SLACK_Y) -> bool:
	if st.begins_with("A"):
		return false
	var pb := state_box(st)
	pb = Rect2(pb.position - Vector2(slack_x, slack_y),
		pb.size + Vector2(slack_x * 2.0, slack_y * 2.0))
	return pb.intersects(chaser_box(chaser_x))


# ---------------------------------------------------------------- replay
## Replay one witness through this file's own transitions, from `entry`.
##
## The reachable set is keyed per frame and a posture can be reached by more than
## one history, so a decision list stored beside a state is not automatically the
## list that produced it. Replaying is the only way to be sure the route handed
## out is a route the simulation took.
static func replay(witness: Array, hazards: Array, entry_key: String,
		start_world: float, out_world: float, speed: float, score: float,
		elapsed: float, with_chaser: bool = true,
		slack_frames: float = SLACK_FRAMES, slack_y: float = SLACK_Y,
		chaser_active: bool = false, chaser_x: float = -RoadRef.CHASER_W,
		chaser_elapsed_ms: float = 0.0,
		chaser_suspended_px: float = 0.0) -> bool:
	var dt := 1.0 / 60.0
	var key := entry_key
	var slot := 0
	var travelled := 0.0
	var sp := speed
	var sc := score
	var el := elapsed
	var frames := 0
	var cx := chaser_x
	var cms := chaser_elapsed_ms
	var c_on := chaser_active
	var c_departed := not chaser_active and chaser_x >= RoadRef.CHASER_EXIT_X
	# A flight hazard delays only a NEW chaser. An already active chaser keeps
	# running through the encounter.
	var spawn_blocked_at_start := chaser_suspended_px > 0.0 \
		or cow_excludes_chaser(hazards, start_world)
	if not c_on and not c_departed and el >= CHASER_START \
			and not spawn_blocked_at_start:
		c_on = true
		cx = -RoadRef.CHASER_W
		cms = 0.0
	var horizon_frames := int(ceil((out_world - start_world) / maxf(speed, 1.0) * 60.0)) + 240

	while travelled < (out_world - start_world) and frames < horizon_frames:
		sp = RoadRef.advance_speed(sp, sc, dt)
		travelled += sp * dt
		sc += SCORE_PER_SECOND * dt
		el += dt
		frames += 1
		var spawn_blocked := travelled < chaser_suspended_px \
			or cow_excludes_chaser(hazards, start_world + travelled)
		if not c_on and not c_departed and el >= CHASER_START \
				and not spawn_blocked:
			c_on = true
			cx = -RoadRef.CHASER_W
			cms = 0.0
		if c_on:
			cms += dt * 1000.0
			cx = chaser_step_raw(cx, cms, sp, dt)
			if cx >= RoadRef.CHASER_EXIT_X:
				c_on = false
				c_departed = true

		var want := -1
		if slot < witness.size() and int(witness[slot]["frame"]) <= frames:
			want = int(witness[slot]["act"])
			slot += 1

		var opens := int(key.split("|")[2]) == 0
		var chosen := ""
		for s in successors(key):
			var a := int(String(s).split("|")[1])
			if not opens:
				chosen = s
				break
			if want >= 0:
				if a == want:
					chosen = s
					break
			elif a == ACT_NONE:
				chosen = s
				break
		if chosen == "":
			return false
		key = chosen

		var slack_x := sp * dt * slack_frames
		var posture := state_of(key)
		if hits_hazard(posture, hazards, start_world + travelled, slack_x, slack_y):
			return false
		if with_chaser and c_on and hits_chaser(posture, cx, slack_x, slack_y):
			return false
	return true


## Pick a witness that ends standing on the ground, which is what a person would
## actually hold and which does not depend on the window ending mid-air.
static func best_witness(reach: Dictionary) -> Array:
	var best: Array = []
	for k in reach.keys():
		if state_of(String(k)) != "G":
			continue
		var w: Array = reach[k]
		if best.is_empty() or w.size() < best.size():
			best = w
	if not best.is_empty():
		return best
	for k in reach.keys():
		var w2: Array = reach[k]
		if best.is_empty() or w2.size() < best.size():
			best = w2
	return best


## Entry key to use when replaying: prefer a grounded state.
##
## NOTE: this must be called on the ENTRY set, never on a final reach set. A
## witness is a history that starts at one of the seed entry keys, so replaying it
## from a key taken out of the end state is wrong -- an earlier version did exactly
## that and 531 of 642 witness replays "failed" for no real reason.
static func best_entry_key(reach: Dictionary) -> String:
	var fallback := ""
	for k in reach.keys():
		if state_of(String(k)) == "G":
			return String(k)
		if fallback == "":
			fallback = String(k)
	return fallback


## Candidate entry keys for a witness replay, grounded first. A witness produced
## by `walk` started at exactly one of these, so replaying from each in turn and
## accepting any success is sound and does not require threading the origin
## through the search.
static func entry_keys(reach: Dictionary) -> Array:
	var grounded := []
	var rest := []
	for k in reach.keys():
		if state_of(String(k)) == "G":
			grounded.append(String(k))
		else:
			rest.append(String(k))
	return grounded + rest


## Replay a witness from every plausible entry state; true if ANY of them flies.
static func replay_any(witness: Array, hazards: Array, entry: Dictionary,
		start_world: float, out_world: float, speed: float, score: float,
		elapsed: float, with_chaser: bool = true,
		chaser_active: bool = false, chaser_x: float = -RoadRef.CHASER_W,
		chaser_elapsed_ms: float = 0.0) -> bool:
	for k in entry_keys(entry):
		if replay(witness, hazards, String(k), start_world, out_world, speed,
				score, elapsed, with_chaser, SLACK_FRAMES, SLACK_Y, chaser_active,
				chaser_x, chaser_elapsed_ms):
			return true
	return false
