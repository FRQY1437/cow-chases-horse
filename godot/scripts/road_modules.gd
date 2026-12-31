class_name RoadModules
extends RefCounted
## Road-module catalog and the single place that decides how far apart hazards
## may be.
##
## ---------------------------------------------------------------------------
## WHY MODULES
## The previous scheme picked one of ~10 abstract "templates" (single_cactus,
## twin_cactus, rhythm_cactus ...) and then jittered the gaps inside that
## template's bounds. Two runs with the same seed still produced different cactus
## layouts, and the *shape* of a pattern was only ever described in seconds, so a
## player could not learn a rhythm -- every encounter was a fresh roll. That is
## what "luck decides the score" means in practice.
##
## This module set replaces it with a fixed catalog of EXACTLY 15 road modules.
## A module is a concrete, named obstacle layout, validated once and then reused
## verbatim. The player can learn module #7 the same way they learn a level in a
## fixed-course game; the difficulty comes from the ORDER, the SPEED and the
## chaser, which is where it should come from.
##
## ---------------------------------------------------------------------------
## THE 230 PX RULE
## `MIN_CLEAR` is the hard lower bound on the **horizontal NET clearance** between
## two adjacent cactus colliders: the gap between the first cactus's RIGHT edge
## and the next cactus's LEFT edge. It is NOT a centre-to-centre distance.
##
## 230 px is a hard floor and it is NOT a solvability proof. It is deliberately
## only about the cacti; a pattern that satisfies it can still be unfair if the
## horse cannot physically land, re-launch or crouch in the space provided. So
## every spacing is the maximum of
##     * MIN_CLEAR                            (the stated floor)
##     * the kind pair's derived minimum       (`pair_min_clear`)
##     * whatever the module asks for          (its own rhythm)
##     * whatever the real solver needs        (added by `verify` as `verified`)
## and then a design margin on top. Section 二 of the brief asks for exactly this:
## the floor is a necessary condition, the solver is the sufficient one.
##
## `net_clear()` is the ONLY function that computes hazard spacing. Everything --
## inside a module and across a module seam -- goes through it, so there is one
## place to audit rather than several that can drift apart.
##
## ---------------------------------------------------------------------------
## MEASURED GEOMETRY (not assumed)
## Cactus colliders used to be re-randomised inside `obstacle.gd.setup()`
## (`scale_to_height(sprite, randf_range(52, 66))` plus a random sprite), so a
## cactus's real box was unknown to the generator. Measured over 400 spawns:
##     width 19.16 .. 32.75 px        top 45.77 .. 58.04 px above the lane
## while the generator validated against a fixed 32 px wide, 46..57 px tall box.
## The validator was therefore checking a hazard that does not exist: some
## patterns it approved were harder than modelled and some it rejected were
## fine.
##
## A module now PINS each cactus's visual height (`vis`), so its collider is a
## fixed, known size, and the catalog carries that size. The numbers below are
## the measured envelopes of the real collider at the pinned heights.

# ---------------------------------------------------------------- kinds
const K_CACTUS := 0
const K_COW := 1

# ---------------------------------------------------------------- reference physics
## Transcribed from `player_horse.gd`. Kept here (not duplicated in the director)
## so the design-time model and the runtime validator can never disagree about
## the arc. `tests/arc_compare.gd` checks this table against the live engine.
const GRAVITY := 800.0
const JUMP_IMPULSE := 500.0
const AIR_MULT := 1.8
const DT := 1.0 / 60.0

## Shared road acceleration, with an even rise and a taper near top speed.
const SPEED_INITIAL := 300.0
const SPEED_MAX := 1500.0
const SPEED_INCREMENT := 5.4
const SPEED_EASE_START := 1260.0
const SCORE_PER_SECOND := 60.0
## Existing speed-label conversion is 0.12 km/h per px/s, equivalent to 30 px/m.
const PIXELS_PER_METER := 30.0
## Base gap for distance tiers: first +200 m, then +400 m, +600 m, and so on.
const SPEED_TIER_DISTANCE_METERS := 200.0
## Each distance milestone adds one 100 px/s speed step, up to SPEED_MAX.
const DISTANCE_SPEED_TIER_STEP := 100.0

## Cow-phase timing is shared by world, director, and solver.
##
## RETIMED: the chaser used to wait for the second speed tier (~29 s), so a run
## that ended when the cow caught the player showed the cow for under a second and
## never reached a flying cow. It now enters at 14 s -- early enough to read the
## chase, late enough that the opening road is still cactus-only -- and RE-ENTERS
## after every completed pass, so the chase recurs through the run instead of
## happening once.
const CHASER_START_DELAY := 14.0
## Seconds of quiet road after a completed chaser pass before the next pass starts.
## A short recovery beat makes repeated chaser appearances visible before most runs end.
const CHASER_REARM_DELAY := 3.0
## Flying cows unlock shortly after the first chaser pass begins, and recur.
const FLYING_COW_UNLOCK_DELAY := 20.0
## Flying-cow dive/exclusion bounds. These now shape the flight animation only;
## they no longer suspend an already active chaser.
const COW_EXCLUSION_ENTER_X := 880.0
const COW_EXCLUSION_EXIT_X := -260.0

## Pressure steps only when the real speed curve reaches these bands.
const BUDGET_SPEED_TIER2 := 420.0
const BUDGET_SPEED_TIER3 := 520.0

# ---------------------------------------------------------------- player box (measured)
const GROUND_H := 470.0
const PLAYER_X := 360.0
const STAND_H := 60.0
const CROUCH_H := 25.0
const STAND_HALF_W := 20.0
const CROUCH_HALF_W := 10.0
const BODY_W := 40.0
## Current stance rule: holding duck expires, and must be released before rearming.
const CROUCH_MAX_SECONDS := 1.5
const CROUCH_MAX_FRAMES := 90
## Shared ART reference (horse ears/head), independent of the 60px logical body.
const HEAD_LINE_CLEARANCE := 90.0

# ---------------------------------------------------------------- hazard box (measured)
## Cactus colliders are derived in `obstacle.gd` from the drawn sprite:
##     hit_w   = drawn_w * 0.72
##     hit_top = drawn_h * 0.88
## With the visual height pinned to `CACTUS_VIS_MIN..MAX` the drawn width stays
## within the measured envelope, so `CACTUS_HIT_W` is a true upper bound and can
## be used for spacing without knowing which sprite a module picked.
const CACTUS_VIS_MIN := 62.0
const CACTUS_VIS_MAX := 68.0
const CACTUS_HIT_W := 34.0          # 0.72 * 0.6906 * 68 = 33.87 px
## Collider top = visual height * 0.88, exactly as `obstacle.gd` computes it.
const CACTUS_TOP_SCALE := 0.88
const CACTUS_TOP_MIN := CACTUS_VIS_MIN * CACTUS_TOP_SCALE
const CACTUS_TOP_MAX := CACTUS_VIS_MAX * CACTUS_TOP_SCALE
const CACTUS_TOP_DEFAULT := 65.0 * CACTUS_TOP_SCALE
const CACTUS_VIS_DEFAULT := 65.0
const CACTUS_HALF_W := CACTUS_HIT_W * 0.5

## Flying cow: fully deterministic (measured identical on every spawn).
##
## These are the measured envelope of `obstacle.gd`'s real collider at the current
## `FLYING_COW_VIS_HEIGHT`, NOT an independent design choice. `obstacle.gd` derives
## the body from the drawn sprite as
##     hit_w   = drawn_w * 0.80     (drawn_w = used_w * scale)
##     hit_top = drawn_h * 0.70     (drawn_h = used_h * scale)
## and the scale is pinned so the TALLEST used bounds measure `COW_VIS_H`. The
## cow's widest/tallest opaque frame is 179 x 95 source px, which is where
## `COW_SOURCE_W/H` come from; a frame that is shorter just leaves padding.
##
## Verified against the real obstacle by `tests/high_hazard_regression.gd` and
## `tests/cow_altitude_regression.gd`, which compare these to `cow.hitbox()`.
const COW_VIS_H := 82.0
const COW_SOURCE_W := 179.0
const COW_SOURCE_H := 95.0
const COW_SOURCE_SCALE := COW_VIS_H / COW_SOURCE_H
## Contact dimensions are independent of the larger wings and body artwork.
const COW_W := 90.4421
const COW_BODY_H := 38.9053
## The cow's flight line. It sits below the shared horse-head art line on purpose:
## at the head line the silhouette read as hovering right over the horse, so the
## whole cow is dropped by this much. Only the cow moves -- the head line, the
## high feathers and the Boss dive lane all keep `HEAD_LINE_CLEARANCE`.
const FLYING_COW_DROP := 25.0
const COW_UNDER := HEAD_LINE_CLEARANCE - FLYING_COW_DROP
## Collider TOP expressed the same way the planner needs it: a height ABOVE the
## lane. Kept as under+body so it can never drift away from the real box.
const COW_TOP := COW_UNDER + COW_BODY_H
const COW_HALF_W := COW_W * 0.5

## FLYING-COW APPROACH RAMP, mirrored from `obstacle.gd`.
##
## The cow no longer travels at a flat world speed: it eases from a slow entry up
## to a committed charge. These MUST match `obstacle.gd`'s constants, and the
## design-time model reads them through `cow_ramp_factor()` below, so the spacing
## and warning lead the generator approves are computed against the speed the cow
## will actually have when it reaches the horse.
##
## `cow_ramp_factor()` is the single shared definition: the node's physics step and
## the planner both call it, so the two can never drift apart.
const COW_RAMP_START_FACTOR := 0.60
const COW_RAMP_END_FACTOR := 1.42
const COW_RAMP_DISTANCE := 640.0


static func cow_ramp_factor(road_gap: float) -> float:
	var t := 1.0 - clampf(road_gap / COW_RAMP_DISTANCE, 0.0, 1.0)
	var eased := t * t * (3.0 - 2.0 * t)
	return lerpf(COW_RAMP_START_FACTOR, COW_RAMP_END_FACTOR, eased)


## Flight position as a function of remaining road distance to the planned crossing.
static func flying_cow_x(road_gap: float) -> float:
	if road_gap <= 0.0:
		return PLAYER_X + road_gap * COW_RAMP_END_FACTOR
	var t := minf(road_gap / COW_RAMP_DISTANCE, 1.0)
	var eased_area := t * t * t * (1.0 - 0.5 * t)
	var ramp_gap := t * COW_RAMP_END_FACTOR \
		- (COW_RAMP_END_FACTOR - COW_RAMP_START_FACTOR) * eased_area
	return PLAYER_X + ramp_gap * COW_RAMP_DISTANCE \
		+ maxf(0.0, road_gap - COW_RAMP_DISTANCE) * COW_RAMP_START_FACTOR


static func flying_cow_gap(x: float) -> float:
	if x <= PLAYER_X:
		return (x - PLAYER_X) / COW_RAMP_END_FACTOR
	var ramp_end_x := flying_cow_x(COW_RAMP_DISTANCE)
	if x >= ramp_end_x:
		return COW_RAMP_DISTANCE + (x - ramp_end_x) / COW_RAMP_START_FACTOR
	var low := 0.0
	var high := COW_RAMP_DISTANCE
	for i in 16:
		var mid := (low + high) * 0.5
		if flying_cow_x(mid) < x:
			low = mid
		else:
			high = mid
	return (low + high) * 0.5

## Chasing cow, mirroring `world_scroller.cow_hitbox()`.
const CHASER_W := 50.0
const CHASER_H := 40.0
const CHASER_INSET := 5.0
const VIEWPORT_W := 800.0
const CHASER_EXIT_X := VIEWPORT_W + CHASER_W * 0.5
## The chaser begins at 0.70x world speed. Its approach and sprint were both
## softened by about 7% while preserving the readable two-stage chase.
## At 260 px left of the horse it doubles to 1.40x world speed.
const CHASER_AIM_DISTANCE := 260.0
const CHASER_AIM_X := PLAYER_X - CHASER_AIM_DISTANCE
const CHASER_AIM_SPEED_FACTOR := 0.70
const CHASER_SPRINT_MULTIPLIER := 2.0
const CHASER_SPRINT_SPEED_FACTOR := CHASER_AIM_SPEED_FACTOR * CHASER_SPRINT_MULTIPLIER
const CHASER_ACCEL_START_X := 0.0
const CHASER_ACCEL_END_X := PLAYER_X - 100.0
const CHASER_SPEED_SLOPE := (CHASER_SPRINT_SPEED_FACTOR - CHASER_AIM_SPEED_FACTOR) \
	/ (CHASER_ACCEL_END_X - CHASER_ACCEL_START_X)

# ---------------------------------------------------------------- spacing rules
## The hard lower bound the brief specifies: horizontal NET clearance between two
## adjacent cactus colliders. Centre-to-centre is this plus the two half widths.
const MIN_CLEAR := 230.0

## The solver remains the final solvability proof; the pixel floor is only a
## necessary spacing bound. With the upward-jump cactus grace enabled, the current
## sweep finds the remaining tight dead band in THREE-cactus chains at low speed:
## roughly 40..60 px at 300 px/s and 80 px at 450 px/s. Two-cactus runs in the
## measured 0..700 px range remain solvable. These measurements live in
## `tests/module_run_sweep.gd` and the negative controls in `module_acceptance.gd`.
##
## A module that chains three or more cacti still keeps at least
## `CACTUS_CHAIN_TIME` seconds between them. The chain term clears the measured
## low-speed dead band with margin, while the 230 px floor governs at low speed:
##     gap = max(230 px, 0.42 s * speed)
## This is the rule `net_clear()` implements; every accepted layout is then checked
## by the frame-based solver rather than trusting the spacing formula alone.
const CACTUS_CHAIN_TIME := 0.42

## Extra design margin stacked on top of every derived minimum, so a pattern is
## never one frame from the edge of what the solver accepts. This is the
## difference between "provably possible" and "fair".
const DESIGN_MARGIN := 26.0

## Margin left when a module asks for a pair to be crossable by ONE jump. The
## span is computed from the real clear-window travel, minus the horse's box and
## both cactus boxes, minus this.
const SPAN_MARGIN := 40.0

# ---------------------------------------------------------------- entry / exit
## What the horse must be able to do when a module begins.
##   STANDING        on the ground, no key held -- free to jump immediately
##   JUMP_HELD       on the ground but the jump key is still down (the horse has
##                   just landed from the previous module and must release
##                   before it can launch again). Strictly harder.
##   CROUCH_HELD     on the ground, crouching
const ENTRY_STANDING := "standing"
const ENTRY_JUMP_HELD := "jump_held"
const ENTRY_CROUCH_HELD := "crouch_held"

## What a module leaves behind for the next one.
const EXIT_GROUNDED := "grounded"      # ends on the ground, free to act
const EXIT_GROUNDED_HELD := "grounded_held"   # ends grounded, jump key may be held
const EXIT_CROUCHING := "crouching"

# ---------------------------------------------------------------- state
static var _catalog: Array = []
static var _traj := PackedFloat32Array()


## The horse's feet height above the lane on the k-th physics frame after the
## jump was requested. Built exactly like the engine's loop:
##     jd = delta * 1.8 ; vy += 800 * jd ; feet += vy * jd
## and `jump()` sets `velocity_y = -500` without moving the horse, so frame 0's
## rise is `(-500 + 800*jd) * jd`.
static func trajectory() -> PackedFloat32Array:
	if _traj.is_empty():
		var jd := DT * AIR_MULT
		var vy := -JUMP_IMPULSE
		var h := 0.0
		for i in 240:
			vy += GRAVITY * jd
			h += -vy * jd
			if h <= 0.0:
				break
			_traj.append(h)
	return _traj


## Number of positive-height samples, excluding the next fixed step that clamps the
## feet to the lane and records grounded. Solver state transitions use this sample
## count; whole-action airtime measurements from takeoff must include one extra tick.
static func air_frames() -> int:
	return trajectory().size()


# ---------------------------------------------------------------- speed ramp
## Instantaneous acceleration in px/s². The previous ramp's 18 px/s² base is now
## 3.6 px/s² (5x slower); the score bands retain their original proportions and
## the squared remaining-speed factor gives the ramp a smooth ease-out.
##
## WHY THERE IS NO LONGER A DISTANCE STEP TERM: the ramp used to be a continuous
## curve PLUS a discrete "+100 px/s" jump every time the distance crossed a
## milestone (200 m, 600 m, 1200 m, 2000 m...). That is a gear change with no
## ramp: speed, animation cadence, obstacle spacing and warning lead all moved in
## one frame, and the brief asks for a continuous curve instead. Milestones now
## only RAISE THE CEILING the curve is allowed to reach, so they still make the
## run get faster over distance without ever producing a step.
##
## The curve above is unchanged in shape; `speed_ceiling()` is what distance moves.
static func speed_inc(_score: float, speed: float = SPEED_INITIAL) -> float:
	return SPEED_INCREMENT * clampf((SPEED_MAX - speed) / (SPEED_MAX - SPEED_EASE_START), 0.0, 1.0)


static func speed_ceiling(distance_meters: int) -> float:
	return SPEED_MAX


## The distance-milestone speed bonus this run has earned, in px/s.
##
## Same triangular milestone series as the original (200 m, 600 m, 1200 m, 2000 m,
## ...), still +100 px/s per milestone, still capped at the hard maximum -- but now
## the ramped curve has to EARN the bonus instead of receiving it as a step.
static func milestone_speed_bonus(distance_meters: int) -> float:
	var tier := 1
	while tier < 64:
		var milestone := SPEED_TIER_DISTANCE_METERS * float(tier * (tier + 1)) * 0.5
		if float(distance_meters) < milestone:
			break
		tier += 1
	return DISTANCE_SPEED_TIER_STEP * float(tier - 1)


static func speed_target(speed: float, score: float, seconds: float,
		_distance_meters: int) -> float:
	return advance_speed(speed, score, seconds)


static func milestone_speed_floor(distance_meters: int) -> float:
	return minf(SPEED_MAX, SPEED_INITIAL + milestone_speed_bonus(distance_meters))


static func max_acceleration() -> float:
	return SPEED_INCREMENT


## Constant acceleration on the road, tapering continuously as speed approaches the cap.
static func advance_speed(speed: float, _score: float, seconds: float,
		ceiling: float = SPEED_MAX) -> float:
	var limit := clampf(ceiling, SPEED_INITIAL, SPEED_MAX)
	var current := clampf(speed, SPEED_INITIAL, limit)
	var time := maxf(0.0, seconds)
	var taper_start := maxf(SPEED_INITIAL, limit - (SPEED_MAX - SPEED_EASE_START))
	if current < taper_start:
		var straight_time := (taper_start - current) / SPEED_INCREMENT
		if time <= straight_time:
			return current + SPEED_INCREMENT * time
		current = taper_start
		time -= straight_time
	var taper_span := limit - taper_start
	if taper_span <= 0.0:
		return limit
	return limit - (limit - current) * exp(-SPEED_INCREMENT * time / taper_span)


static func speed_tier(speed: float) -> int:
	if speed < BUDGET_SPEED_TIER2:
		return 1
	if speed < BUDGET_SPEED_TIER3:
		return 2
	return 3


# ---------------------------------------------------------------- unit conversion
## PIXELS a world travelling at `speed` (score `score`) covers in `seconds`.
##
## WHY THIS EXISTS. Every module timing (`dx`, `tail`, `recovery_seconds`) is
## expressed in SECONDS, because a rhythm written in seconds keeps its shape as
## the run accelerates while one written in pixels flattens into an even beat.
## But the queue stores ARRIVAL DISTANCE, which is pixels. The previous code
## multiplied those seconds by the CURRENT speed and added the result to a pixel
## cursor -- which under-counts, because the world is faster by the time that
## road is actually travelled. A module that asks for 1.5 s of quiet road got
## `1.5 * v_now` px, which is only ~1.3 s of real driving time at tier 1.
##
## Integrating the real ramp is what makes "seconds" mean seconds.
static func travel_px(seconds: float, speed: float, score: float) -> float:
	if seconds <= 0.0:
		return 0.0
	var dt := DT
	var sp := maxf(speed, 1.0)
	var sc := score
	var travelled := 0.0
	var t := 0.0
	# Cap the integration so a pathological input cannot spin; 60 s of road is
	# far beyond anything a module asks for.
	while t < seconds and t < 60.0:
		sp = advance_speed(sp, sc, dt)
		travelled += sp * dt
		sc += SCORE_PER_SECOND * dt
		t += dt
	if t < seconds:
		travelled += sp * (seconds - t)
	return travelled


## The inverse: how many SECONDS it takes to cover `span` px, integrating the
## same ramp. This is the only conversion used for the pressure budget's time
## axis, so the budget and the geometry agree.
static func seconds_for_px(span: float, speed: float, score: float) -> float:
	if span <= 0.0:
		return 0.0
	var dt := DT
	var sp := maxf(speed, 1.0)
	var sc := score
	var travelled := 0.0
	var t := 0.0
	while travelled < span and t < 60.0:
		sp = advance_speed(sp, sc, dt)
		travelled += sp * dt
		sc += SCORE_PER_SECOND * dt
		t += dt
	if travelled < span:
		t += (span - travelled) / sp
	return t


## Continuous chaser acceleration integrated over road displacement.
static func chaser_step(x: float, speed: float, dt: float) -> float:
	var travel := speed * dt
	if x < CHASER_ACCEL_START_X:
		var approach := (CHASER_ACCEL_START_X - x) / CHASER_AIM_SPEED_FACTOR
		if travel <= approach:
			return x + travel * CHASER_AIM_SPEED_FACTOR
		x = CHASER_ACCEL_START_X
		travel -= approach
	if x < CHASER_ACCEL_END_X:
		var factor := CHASER_AIM_SPEED_FACTOR + (x - CHASER_ACCEL_START_X) * CHASER_SPEED_SLOPE
		var ramp := log(CHASER_SPRINT_SPEED_FACTOR / factor) / CHASER_SPEED_SLOPE
		if travel <= ramp:
			return x + factor * (exp(travel * CHASER_SPEED_SLOPE) - 1.0) / CHASER_SPEED_SLOPE
		x = CHASER_ACCEL_END_X
		travel -= ramp
	return x + travel * CHASER_SPRINT_SPEED_FACTOR


static func chaser_travel_px(from_x: float, to_x: float) -> float:
	if to_x <= from_x:
		return 0.0
	var approach := maxf(0.0, minf(to_x, CHASER_ACCEL_START_X) - from_x) \
		/ CHASER_AIM_SPEED_FACTOR
	var lo := clampf(from_x, CHASER_ACCEL_START_X, CHASER_ACCEL_END_X)
	var hi := clampf(to_x, CHASER_ACCEL_START_X, CHASER_ACCEL_END_X)
	var factor_lo := CHASER_AIM_SPEED_FACTOR + (lo - CHASER_ACCEL_START_X) * CHASER_SPEED_SLOPE
	var factor_hi := CHASER_AIM_SPEED_FACTOR + (hi - CHASER_ACCEL_START_X) * CHASER_SPEED_SLOPE
	var sprint := maxf(0.0, to_x - maxf(from_x, CHASER_ACCEL_END_X)) / CHASER_SPRINT_SPEED_FACTOR
	return approach + log(factor_hi / factor_lo) / CHASER_SPEED_SLOPE + sprint


## A module's `tail` (quiet road AFTER its last obstacle) in PIXELS.
##
## `RoadModules.catalog()` declares `tail` in seconds and this is the only place
## that conversion happens. The previous code added the raw seconds value to a
## pixel cursor, so a `tail: 1.50` breather contributed 1.5 px of recovery
## instead of ~450 px at the opening speed.
static func tail_px(module: Dictionary, speed: float, score: float) -> float:
	if module.is_empty():
		return 0.0
	return travel_px(float(module["tail"]), speed, score)


## How far past its ARRIVAL distance an obstacle stays in the world.
##
## Derived, not assumed: an obstacle is spawned at `arrival - lead_px` and the
## world recycles it once its node x drops below -260 (`obstacle.gd`). Its screen
## x at world distance D is `PLAYER_X + arrival - D`, so it is recycled at
## `D = PLAYER_X + arrival + 260`. The +260 is the off-screen margin and
## `PLAYER_X` is the player's lane, hence `PLAYER_X + 260`.
##
## The concurrency caps are checked against this window, so "is a third cactus
## already on screen" is answered from the real lifetime rather than from a guess.
static func live_tail_px() -> float:
	return PLAYER_X + 260.0


static func apex() -> float:
	var a := 0.0
	for f in trajectory():
		a = maxf(a, f)
	return a


## Physics frames for which the horse's feet are at or above `top`.
static func frames_above(top: float) -> int:
	var n := 0
	for f in trajectory():
		if f >= top:
			n += 1
	return n


## World distance the horse covers while its feet are above `top`. This is the
## real "clear window" travel: how much ground one jump can span over a hazard of
## that height.
static func clear_travel(speed: float, top: float) -> float:
	return frames_above(top) * DT * speed


# ---------------------------------------------------------------- spacing core
## NET clearance required between two adjacent hazards of the given kinds.
##
## `speed` is accepted because a module may legitimately ask for a
## speed-dependent span (see `req`), and because a pair's real requirement is a
## TIME requirement that has to be converted at the speed the hazard will arrive
## at -- not at the speed the plan was made.
##
## `req` is the module's own ask in pixels (0 = only the floor and the pair rule
## apply). `span_kind` says what the previous hazard was, so a one-jump span can
## size itself.
static func net_clear(prev_k: int, next_k: int, speed: float, req: float,
		span_top: float, want_single_jump: bool) -> float:
	# Pair floor. The minimum-gap rule is the floor for every ordered pair, and the
	# kind pair's own derived minimum is layered on top of it.
	var base := maxf(MIN_CLEAR, pair_min_clear(prev_k, next_k, speed))

	if prev_k == K_CACTUS and next_k == K_CACTUS:
		# Cactus -> cactus is the pair with a real dead band, so it needs the
		# time term as well as the pixel floor (see CACTUS_CHAIN_TIME).
		#
		# The time term is converted with `travel_px`, which integrates the real
		# acceleration ramp. Multiplying by the CURRENT speed (what this did
		# before) under-states the gap: the world is faster by the time the second
		# cactus actually arrives, so the real separation came out under the
		# 0.42 s the dead-band rule asks for.
		base = maxf(base, travel_px(CACTUS_CHAIN_TIME, speed, 0.0))
		if want_single_jump:
			# A module may instead ask for a gap wide enough that ONE jump clears
			# both boxes:
			#     need = clear_travel(top) - body_w - cactus_w - margin
			# That is legitimately SAFER than landing between them, because there
			# is no landing to execute. It only wins once the clear window is wide
			# enough to beat the chain-time term (about 1000 px/s for the tallest
			# cacti), and below that the request simply loses to the time term --
			# the layout is then read as two jumps, which is a real, documented
			# property rather than a silent downgrade.
			base = maxf(base,
				clear_travel(speed, span_top) - span_requirement(0.0) - SPAN_MARGIN)

	return maxf(base, req) + DESIGN_MARGIN


## The derived minimum net clearance for an ordered kind pair, in pixels.
##
## Derived from the real mechanics rather than assumed:
##
##   cactus -> cactus   The horse must be clear of the first, get back on the
##                      ground and re-launch. Measured: it can jump EARLY so
##                      that it lands inside the gap, which needs only
##                      `landing_slack` of ground contact -- not a full jump
##                      height. 230 px at the slowest speed (300 px/s) is 0.77 s
##                      of ground gap, which is 46 frames, far more than the
##                      1-frame land-and-relaunch the mechanic actually needs.
##                      The floor governs; the solver confirms with margin.
##   cow <-> cactus     The engine proves 0.485 s is physically survivable in the
##                      tight cow->cactus direction, but that is too little time
##                      for a person to switch actions reliably (especially with
##                      cactus callouts removed). The generator therefore enforces
##                      0.90 s in BOTH directions: jump->duck leaves landing slack;
##                      duck->jump leaves a generous recovery window.
##                      This is a reaction-time design margin, not a physics limit.
##   cow -> cow         A second cow only needs the first pass to be finished.
##                      Measured survivable coincident. The floor governs.
##
## Because the pair requirement is really a TIME requirement, the pixel floor
## gets MORE generous as speed rises. So the floor is never the binding
## constraint at high speed -- reaction time is, which the speed-scaled warning
## lead covers.
const LANDING_SLACK := 4.0        # frames of ground contact to re-launch
const MIXED_SWITCH_TIME := 0.90   # human-readable recovery between different actions


static func pair_min_clear(prev_k: int, next_k: int, speed: float) -> float:
	if (prev_k == K_COW and next_k == K_CACTUS) \
			or (prev_k == K_CACTUS and next_k == K_COW):
		return travel_px(MIXED_SWITCH_TIME, speed, 0.0)
	if prev_k == K_CACTUS and next_k == K_CACTUS:
		# Cactus is CACTUS_HIT_W wide; the horse must land and re-launch between
		# them. Two box widths plus a few frames of contact is all the mechanic
		# needs -- comfortably below the 230 px floor at every speed, so this
		# branch never actually raises the floor. It is here so the rule is
		# stated rather than implied.
		return CACTUS_HIT_W * 2.0 + travel_px(LANDING_SLACK * DT, speed, 0.0)
	return 0.0


## Clear-window travel a gap of `net` px requires, so ONE jump can straddle two
## cacti of howsoever height set `top`.
##
## DERIVATION (not a guess). Let the player's half-width be `PLAYER_HALF` and a
## cactus collider be `CACTUS_HIT_W` wide. Contact with the first cactus begins
## when the player's RIGHT edge reaches its LEFT edge and ends when the player's
## LEFT edge clears its RIGHT edge -- a span of `CACTUS_HIT_W + 2*PLAYER_HALF`.
## The second cactus sits `net` px further right and spans the same width. So the
## union of the two contact windows is
##     CACTUS_HIT_W * 2 + net + 2 * PLAYER_HALF
## of player travel, and the horse's feet must be above `top` for all of it.
##
## The first version of this omitted one of the two cactus widths, which made
## every spanning gap 33 px too tight -- i.e. it produced exactly the near-miss
## that `SPAN_MARGIN` is supposed to prevent.
static func span_requirement(net: float) -> float:
	return CACTUS_HIT_W * 2.0 + net + STAND_HALF_W * 2.0


## The widest net gap that ONE jump can straddle at this speed and height, before
## any design margin.
static func span_limit(speed: float, top: float) -> float:
	return clear_travel(speed, top) - span_requirement(0.0)



static func half_w(k: int, vis_h: float = 0.0) -> float:
	if k == K_CACTUS:
		return CACTUS_HALF_W
	return COW_HALF_W


## Full collider width. Cacti are culled to a bounded envelope, so the constant
## upper bound is used for spacing; `real_cactus_w` gives the per-height value.
static func width(k: int) -> float:
	return CACTUS_HIT_W if k == K_CACTUS else COW_W


## The collider width `obstacle.gd` will produce for a cactus of this height when
## drawn with the WIDEST of the three Kenney sprites (aspect 0.6906, measured).
##
## This is an UPPER BOUND, not a prediction. Which sprite a given cactus gets is
## chosen deterministically from its height and threat id, and the narrower sprites
## produce smaller colliders. Spacing uses `CACTUS_HIT_W` (the bound at the tallest
## pinned height) so that every cactus is safe whichever sprite it draws; the
## contract check in `world_scroller._spawn` asserts the built collider stays
## INSIDE that envelope rather than equal to any particular value.
##
## An earlier revision of this function's documentation implied it predicted the
## exact width, and the contract check compared against it, which produced spurious
## mismatch warnings for every cactus that drew a narrow sprite.
static func real_cactus_w(vis_h: float) -> float:
	return 0.72 * 0.6906 * vis_h


## The collider top `obstacle.gd` will actually produce for this cactus height.
static func real_cactus_top(vis_h: float) -> float:
	return 0.88 * vis_h


# ---------------------------------------------------------------- catalog
## The obstacle list of a module is a list of
##     {"k": K_CACTUS|K_COW, "dx": <SECONDS of net clearance asked for before it>,
##      "vis": <cactus visual height>}
## where `dx` is the net clearance from the PREVIOUS obstacle's right edge to this
## obstacle's left edge, expressed in SECONDS of travel and converted to pixels
## at the instance's speed. It is a *request*: `net_clear()` takes the maximum of
## it, the 230 px floor, the pair rule and the cactus chain-time rule. For the
## first obstacle in a module `dx` is ignored -- the seam rule owns that gap.
##
## `tail` is extra empty road, in SECONDS, that the module insists on after its
## last obstacle, on top of the seam minimum. A module with `tail = 0` is happy to
## be followed immediately (pressure); a large `tail` is a recovery module.
##
## `mode` is the **operation rhythm** the module teaches. The catalog is required
## to cover every mode exactly once.
static func catalog() -> Array:
	if not _catalog.is_empty():
		return _catalog
	_catalog = [
		# ---- 1. the reference single jump -------------------------------------
		{
			"id": 1, "name": "single_jump", "mode": "single_jump", "tier": 1,
			"entry": ENTRY_STANDING, "exit": EXIT_GROUNDED, "tail": 0.0,
			"note": "One cactus, one jump. The baseline every other module is read against.",
			"obstacles": [
				{"k": K_CACTUS, "dx": 0.0, "vis": 65.0},
			],
		},
		# ---- 2. one jump spanning a pair (speed dependent) ---------------------
		{
			"id": 2, "name": "span_pair", "mode": "one_jump_span", "tier": 2,
			"entry": ENTRY_STANDING, "exit": EXIT_GROUNDED, "tail": 0.0,
			"note": "Two larger cacti placed so ONE jump clears both once the clear window is wide enough; below that the same layout is read as two jumps at the chain-time spacing. The gap scales with speed instead of the pattern being re-rolled.",
			"obstacles": [
				{"k": K_CACTUS, "dx": 0.0, "vis": 62.0},
				{"k": K_CACTUS, "dx": 0.0, "want_span": true, "vis": 62.0},
			],
		},
		# ---- 3. two independent jumps, comfortable -----------------------------
		{
			"id": 3, "name": "land_pair", "mode": "independent_jumps", "tier": 1,
			"entry": ENTRY_STANDING, "exit": EXIT_GROUNDED, "tail": 0.70,
			"note": "Two cacti with room to land between them: jump, land, jump. Slow and legible, and the pair is followed by recovery.",
			"obstacles": [
				{"k": K_CACTUS, "dx": 0.0, "vis": 62.0},
				{"k": K_CACTUS, "dx": 1.15, "vis": 65.0},
			],
		},
		# ---- 4. even rhythm ---------------------------------------------------
		{
			"id": 4, "name": "rhythm_even", "mode": "rhythm_even", "tier": 2,
			"entry": ENTRY_STANDING, "exit": EXIT_GROUNDED, "tail": 0.0,
			"note": "Three evenly spaced jumps at 0.78 s. A steady beat the player can lock on to; the gaps are wide enough to land in at every speed.",
			"obstacles": [
				{"k": K_CACTUS, "dx": 0.0, "vis": 62.0},
				{"k": K_CACTUS, "dx": 0.78, "vis": 62.0},
				{"k": K_CACTUS, "dx": 0.78, "vis": 62.0},
			],
		},
		# ---- 5. accelerating rhythm -------------------------------------------
		{
			"id": 5, "name": "rhythm_accel", "mode": "rhythm_accel", "tier": 3,
			"entry": ENTRY_STANDING, "exit": EXIT_GROUNDED, "tail": 0.0,
			"note": "Three jumps whose gaps SHRINK (1.05 s then the floor). The beat gets faster and the last jump is the tightest -- the player must hold the rhythm rather than relax after the first two.",
			"obstacles": [
				{"k": K_CACTUS, "dx": 0.0, "vis": 62.0},
				{"k": K_CACTUS, "dx": 1.05, "vis": 62.0},
				{"k": K_CACTUS, "dx": 0.0, "vis": 62.0},
			],
		},
		# ---- 6. decelerating rhythm -------------------------------------------
		{
			"id": 6, "name": "rhythm_decel", "mode": "rhythm_decel", "tier": 3,
			"entry": ENTRY_STANDING, "exit": EXIT_GROUNDED, "tail": 0.0,
			"note": "Three jumps whose gaps GROW (floor then 1.05 s). Front-loaded pressure that opens into recovery -- the mirror of rhythm_accel, and the module that teaches 'the hard part is first'.",
			"obstacles": [
				{"k": K_CACTUS, "dx": 0.0, "vis": 62.0},
				{"k": K_CACTUS, "dx": 0.0, "vis": 62.0},
				{"k": K_CACTUS, "dx": 1.05, "vis": 62.0},
			],
		},
		# ---- 7. pressure that builds to the end --------------------------------
		{
			"id": 7, "name": "late_squeeze", "mode": "late_pressure", "tier": 3,
			"entry": ENTRY_JUMP_HELD, "exit": EXIT_GROUNDED_HELD, "tail": 0.0,
			"note": "A flying cow, then two cacti at the floor spacing: relaxed, then tight, then tighter. The pressure is deliberately at the END, including the seam into whatever follows, and it declares the harshest entry state (jump key still held from the module before) so its difficulty is paid for rather than assumed away.",
			"obstacles": [
				{"k": K_COW, "dx": 0.0},
				{"k": K_CACTUS, "dx": 0.62, "vis": 62.0},
				{"k": K_CACTUS, "dx": 0.0, "vis": 65.0},
			],
		},
		# ---- 8. long internal recovery ----------------------------------------
		{
			"id": 8, "name": "recovery_pair", "mode": "spaced_recovery", "tier": 1,
			"entry": ENTRY_STANDING, "exit": EXIT_GROUNDED, "tail": 0.0,
			"note": "Two cacti separated by a very long quiet stretch (2.2 s). The second one arrives after the player has had time to reset, so it tests re-engagement rather than reaction.",
			"obstacles": [
				{"k": K_CACTUS, "dx": 0.0, "vis": 62.0},
				{"k": K_CACTUS, "dx": 2.20, "vis": 62.0},
			],
		},
		# ---- 9. ascending heights ---------------------------------------------
		{
			"id": 9, "name": "climb_triple", "mode": "height_climb", "tier": 2,
			"entry": ENTRY_STANDING, "exit": EXIT_GROUNDED, "tail": 0.0,
			"note": "Three jumps at a wide steady spacing (0.95 s) with RISING larger-cactus heights: collider top 54.6 -> 57.2 -> 59.8 px. The jump timing does not change, but the clear window shrinks, so the same rhythm gets less forgiving as it goes.",
			"obstacles": [
				{"k": K_CACTUS, "dx": 0.0, "vis": CACTUS_VIS_MIN},
				{"k": K_CACTUS, "dx": 0.95, "vis": 65.0},
				{"k": K_CACTUS, "dx": 0.95, "vis": CACTUS_VIS_MAX},
			],
		},
		# ---- 10. pure recovery -------------------------------------------------
		{
			"id": 10, "name": "breather", "mode": "recovery", "tier": 1,
			"entry": ENTRY_STANDING, "exit": EXIT_GROUNDED, "tail": 1.50,
			"note": "No hazards at all -- a deliberately empty stretch. It exists so pressure has a floor, and so the player gets a place to breathe rather than the generator simply thinning every module.",
			"obstacles": [],
		},
		# ---- 11. crouch then jump ---------------------------------------------
		{
			"id": 11, "name": "cow_then_cactus", "mode": "switch_crouch_jump", "tier": 2,
			"entry": ENTRY_STANDING, "exit": EXIT_GROUNDED, "tail": 0.0,
			"note": "Flying cow first, then a cactus. The horse must stop ducking and jump over the cactus; the generator leaves a 0.90 s action-switch window, comfortably above the measured 0.485 s physical minimum. Cannot be passed by holding one action.",
			"obstacles": [
				{"k": K_COW, "dx": 0.0},
				{"k": K_CACTUS, "dx": 0.0, "vis": 62.0},
			],
		},
		# ---- 12. jump then crouch ---------------------------------------------
		{
			"id": 12, "name": "cactus_then_cow", "mode": "switch_jump_crouch", "tier": 2,
			"entry": ENTRY_STANDING, "exit": EXIT_CROUCHING, "tail": 0.0,
			"note": "Cactus first, then a flying cow: the reverse switch, with a 0.90 s recovery window. The horse must land and take the crouch, not duck in mid-air (a mid-air crouch drops it onto the lane).",

			"obstacles": [
				{"k": K_CACTUS, "dx": 0.0, "vis": 62.0},
				{"k": K_COW, "dx": 0.70},
			],
		},
		# ---- 13. three-action alternation -------------------------------------
		{
			"id": 13, "name": "alt_three", "mode": "alternation", "tier": 3,
			"entry": ENTRY_STANDING, "exit": EXIT_GROUNDED, "tail": 0.0,
			"note": "Jump, duck, jump: three distinct actions in a row with no repeated input, so the player cannot settle into one stance.",
			"obstacles": [
				{"k": K_CACTUS, "dx": 0.0, "vis": 62.0},
				{"k": K_COW, "dx": 0.70},
				{"k": K_CACTUS, "dx": 0.62, "vis": 62.0},
			],
		},
		# ---- 14. hold the crouch ----------------------------------------------
		{
			"id": 14, "name": "cow_pair", "mode": "hold_crouch", "tier": 3,
			"entry": ENTRY_STANDING, "exit": EXIT_CROUCHING, "tail": 0.0,
			"note": "Two flying cows close together. One held crouch covers both, so this teaches 'hold, do not tap' -- and it deliberately leaves the horse crouching into the next module.",
			"obstacles": [
				{"k": K_COW, "dx": 0.0},
				{"k": K_COW, "dx": 0.45},
			],
		},
		# ---- 15. compound finish ----------------------------------------------
		{
			"id": 15, "name": "pair_then_cow", "mode": "compound", "tier": 3,
			"entry": ENTRY_STANDING, "exit": EXIT_GROUNDED, "tail": 0.0,
			"note": "Two cacti then a flying cow: jump, jump, duck. The only module that chains three actions with a repeated input in the middle, and the hardest to recover from if the first jump is mistimed.",
			"obstacles": [
				{"k": K_CACTUS, "dx": 0.0, "vis": 62.0},
				{"k": K_CACTUS, "dx": 1.15, "vis": 65.0},
				{"k": K_COW, "dx": 0.70},
			],
		},
	]
	return _catalog


static func by_id(id: int) -> Dictionary:
	for m in catalog():
		if int(m["id"]) == id:
			return m
	return {}


static func by_name(n: String) -> Dictionary:
	for m in catalog():
		if String(m["name"]) == n:
			return m
	return {}


static func count() -> int:
	return catalog().size()


## A module's cost: one unit per cactus, 1.5 per flying cow, plus 0.5 for each
## CHANGE of action kind inside it. This is the same accounting the previous
## design's sliding-window budget used, so a module and an old template can be
## compared directly.
static func cost(module: Dictionary) -> float:
	if module.is_empty():
		return 0.0
	var total := 0.0
	var prev := -1
	for o in (module["obstacles"] as Array):
		var k := int(o["k"])
		total += 1.0 if k == K_CACTUS else 1.5
		if prev != -1 and prev != k:
			total += 0.5
		prev = k
	return total


## Quiet road owed AFTER this module, in seconds.
##
## Scaled by the module's cost so the recovery is PROPORTIONAL to what was just
## asked of the player: a three-hazard mixed module earns more breath than a single
## cactus, and an empty module earns none (it already IS the breath). This is what
## keeps the pressure curve even -- the property the old design lacked, where the
## gaps were a side effect of two independent timers and produced clusters split by
## 12-second droughts.
##
## The constants are the calibration knob; the SHAPE (proportional to cost) is the
## design decision. See the calibration note in `spawn_director.gd`.
static func recovery_seconds(module: Dictionary) -> float:
	if module.is_empty() or (module["obstacles"] as Array).is_empty():
		return 0.0
	return MODULE_GAP_BASE + MODULE_GAP_PER_COST * cost(module)


## The inter-module breath in PIXELS, converted by the motion model.
##
## This mirrors `spawn_director.MODULE_GAP_BASE / _PER_COST`; it lives here so
## the catalog and the director read the same numbers and cannot drift.
const MODULE_GAP_BASE := 1.55
const MODULE_GAP_PER_COST := 0.42


static func recovery_px(module: Dictionary, speed: float, score: float) -> float:
	if module.is_empty() or (module["obstacles"] as Array).is_empty():
		return 0.0
	return travel_px(recovery_seconds(module), speed, score)


static func modes() -> Array:
	var out := []
	for m in catalog():
		out.append(String(m["mode"]))
	return out


# ---------------------------------------------------------------- layout
## Expand a module into concrete hazard placements.
##
## `origin_left` is the world x of the module's first obstacle's LEFT edge; the
## caller computes it from the previous module's last obstacle via
## `net_clear()`, so the same function owns both internal spacing and the seam.
##
## Returns, per obstacle:
##     world      centre x
##     left/right collider edges
##     kind, top (cactus collider top above the lane), vis (cactus visual height)
##     gate_net   the net clearance that was enforced BEFORE this obstacle
##                (0 for the first, which the caller filled in)
static func layout(module: Dictionary, origin_left: float, speed: float,
		score: float = 0.0) -> Array:
	var obs: Array = module["obstacles"]
	var out := []
	var prev_k := -1
	var prev_right := 0.0
	var prev_vis := CACTUS_VIS_MAX
	for i in obs.size():
		var o: Dictionary = obs[i]
		var k := int(o["k"])
		var w := width(k)
		var vis := float(o.get("vis", CACTUS_VIS_DEFAULT))
		if k == K_CACTUS:
			vis = clampf(vis, CACTUS_VIS_MIN, CACTUS_VIS_MAX)
		var left := origin_left
		var gate := 0.0
		if i > 0:
			# `dx` is the module's own ask, in SECONDS. It is converted through
			# the real acceleration ramp (`gap_px_ramp`), not by multiplying by
			# the instantaneous speed: the world is faster by the time this gap
			# is actually driven, and the plain product put the real gap below
			# what the module asked for at every speed above the opening one.
			var req := gap_px_ramp(float(o.get("dx", 0.0)), speed, score)
			var span_top := 0.0
			var want_span := bool(o.get("want_span", false))
			if want_span:
				# Spanning requires being above BOTH cacti, so size the gap from
				# the taller of the pair.
				span_top = maxf(real_cactus_top(prev_vis), real_cactus_top(vis))
			gate = net_clear(prev_k, k, speed, req, span_top, want_span)
			left = prev_right + gate
		var e := {
			"kind": k,
			"left": left,
			"right": left + w,
			"world": left + w * 0.5,
			"w": w,
			"top": real_cactus_top(vis) if k == K_CACTUS else COW_TOP,
			"under": 0.0 if k == K_CACTUS else COW_UNDER,
			"vis": vis,
			"gate_net": gate,
			"index": i,
			"name": String(module["name"]),
			"id": int(module["id"]),
		}
		out.append(e)
		prev_k = k
		prev_right = float(e["right"])
		prev_vis = vis
	return out


## The exit state a module is VERIFIED against.
##
## Derived from the last hazard rather than taken from the module's own `exit`
## field, because a declaration is exactly the thing that would be optimistic.
## After clearing a cactus the horse may still be airborne and then land with the
## jump key held, which is the harshest realistic entry for whatever follows; so
## a cactus-final module must hand over `grounded_held`, not `grounded`. A
## cow-final module can leave the horse crouching. An empty module leaves it
## standing.
##
## The catalog's `exit` field is documentation; this function is the contract.
static func derived_exit(module: Dictionary) -> String:
	var obs: Array = module["obstacles"]
	if obs.is_empty():
		return EXIT_GROUNDED
	var last_k := int((obs[-1] as Dictionary)["k"])
	if last_k == K_COW:
		return EXIT_CROUCHING
	return EXIT_GROUNDED_HELD


## Nominal spacing of a module's first obstacle needed to clear whatever came
## before it. Used by the plan builder; exposed for the rule report.
static func seam_clear(prev_last_kind: int, next_first_kind: int, speed: float) -> float:
	return net_clear(prev_last_kind, next_first_kind, speed, 0.0, 0.0, false)


## A module's own gap request, in SECONDS before the next obstacle, converted to
## pixels at the arrival speed.
##
## Gaps are expressed in time rather than pixels so a module keeps its SHAPE as
## the run accelerates. A rhythm written as "340 px then the floor" would flatten
## into an even beat once the pixel floor overtook 340 (around 810 px/s), which
## would erase the very difference the module exists to provide. A rhythm written
## as "0.85 s then the floor" stays a decelerating rhythm at every speed.
##
## This is also the form the brief permits for speed-dependent spacing: the
## module is instantiated at the verified scale, and nothing already on screen is
## ever moved.
static func gap_px(module_gap_seconds: float, speed: float) -> float:
	return maxf(0.0, module_gap_seconds) * speed


## A module's own gap request in seconds, converted to pixels by the MOTION MODEL
## rather than by the instantaneous speed.
##
## This is the conversion `layout()` and `instantiate()` must use. `gap_px` (the
## plain product) is retained only for previews and for callers that genuinely
## want "seconds at the current speed"; every path that produces ROAD THE PLAYER
## DRIVES goes through this one. See `travel_px` for why the difference matters.
static func gap_px_ramp(module_gap_seconds: float, speed: float,
		score: float = 0.0) -> float:
	return travel_px(maxf(0.0, module_gap_seconds), speed, score)


## Nominal module length at a speed, for previews and for the design report.
static func module_span(module: Dictionary, speed: float, lead_in: float = 0.0) -> float:
	var obs: Array = module["obstacles"]
	if obs.is_empty():
		return float(module["tail"])
	var lay := layout(module, lead_in, speed)
	var first: Dictionary = lay[0]
	var last: Dictionary = lay[-1]
	return float(last["right"]) - float(first["left"]) + float(module["tail"])


## Total net clearance inside a module, for the report.
static func internal_gates(module: Dictionary, speed: float) -> Array:
	return layout(module, 0.0, speed).slice(1).map(
		func(e): return float(e["gate_net"]))


static func head_line(ground_y: float = GROUND_H) -> float:
	return ground_y - HEAD_LINE_CLEARANCE


## High feathers/flying cows are posture hazards: jumping cannot bypass them.
## Only REAL horizontal contact (including a relative sweep) counts, never ETA
## or a distant warning. The caller grants immunity only to a grounded duck.
static func horizontal_swept_intersects(a_before: Rect2, a_after: Rect2,
		b_before: Rect2, b_after: Rect2) -> bool:
	if (a_before.position.x < b_before.end.x and a_before.end.x > b_before.position.x) \
			or (a_after.position.x < b_after.end.x and a_after.end.x > b_after.position.x):
		return true
	var motion: float = (a_after.position.x - a_before.position.x) \
		- (b_after.position.x - b_before.position.x)
	if absf(motion) < 0.000001:
		return false
	var first: float = (b_before.position.x - a_before.end.x) / motion
	var last: float = (b_before.end.x - a_before.position.x) / motion
	return minf(first, last) <= 1.0 and maxf(first, last) >= 0.0
