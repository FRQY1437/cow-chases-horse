extends Node
## Global signal bus.
##
## Keeps gameplay nodes from having to know about each other: the player emits
## `jumped`, the FX layer listens, and so on. One place to see every cross-system
## message in the game.

## Transient, one-shot main <-> planet handoff. Mode/difficulty are session state,
## not a saved "last mode"; loading a fresh main without a handoff keeps its defaults.
var next_scene_run_context: Dictionary = {}
## This flag is separate from the origin context: returning to TITLE is not a retry.
var start_run_on_next_main_scene := false

signal game_started()
signal game_paused(paused: bool)
signal game_over(score: int, is_new_best: bool)
signal score_changed(score: int, best: int)
signal speed_changed(speed: float, tier: int)
signal distance_changed(meters: int)
signal distance_speed_tier_changed(tier: int)
signal records_changed(best_score: int, best_distance_meters: int)

signal player_jumped()
signal player_landed(impact: float)
signal player_ducked()
## Emitted when a crouch ends -- either the player released the key, or the 2s
## limit forced the horse back up. Lets the HUD clear its remaining-time readout
## without polling the player every frame.
signal player_crouch_ended()
## `reason` is one of: cactus, flying_cow, chaser.
signal player_died(reason: StringName)
## Genuine nonfatal Challenge heart loss only; immunity/cheats/fatal hits do not
## emit this. Output systems can react without treating hazard overlap as damage.
signal player_hurt(remaining_hearts: int)

signal obstacle_passed(kind: String)
signal obstacle_spawned(o)
## Emitted every frame while a hazard is inbound. `kind` is 0 for a cactus and 1
## for a flying cow; `eta` is the seconds until its leading edge meets the player's
## box, and is large (999) when nothing is imminent. `urgency` is 0..1 and drives
## the cue's opacity only. `source` is "queued" (still planned, off-screen) or
## "live" (already in the world and closing).
##
## The warning reports TYPE + DIRECTION + URGENCY. It deliberately does NOT name a
## required action: a flying cow does not by itself mean "crouch now", because the
## chaser and other hazards may demand something else at the same instant. Being
## informative is the contract; deciding for the player is not.
signal hazard_warning(kind: int, eta: float, urgency: float, source: String)
signal cow_spawned()
signal cow_distance_changed(distance: float)
signal cow_caught_player()

signal request_shake(strength: float, duration: float)
signal request_hitstop(duration: float)


func take_scene_run_context() -> Dictionary:
	# Consume by replacement, not clear(): the departing scene may still hold its
	# own snapshot while SceneTree finishes the deferred replacement.
	var context := next_scene_run_context.duplicate()
	next_scene_run_context = {}
	return context
