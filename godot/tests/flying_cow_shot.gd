extends Node
## Renders a flying cow at its real in-game altitude with the horse-head art line
## drawn for reference, so the 10 px drop can be SEEN rather than only asserted.

const DT := 1.0 / 60.0
var main: Node

func _ready() -> void:
	_run.call_deferred()

func _run() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	main.choose_mode(1)
	main._apply_state(main.State.RUNNING)
	main.set_process(false)
	main.set_physics_process(false)
	main.world.set_physics_process(false)
	main.player.set_physics_process(false)
	main.world._director.planning_enabled = false
	main.world._cow_next_at = 99999.0

	# Park a flying cow directly over the horse so the gap is obvious.
	main.world._spawn(Obstacle.Kind.FLYING_COW, main.player.position.x + 40.0)
	var cow: Obstacle = null
	for child in main.world.obstacles.get_children():
		if child is Obstacle and child.is_active():
			cow = child as Obstacle
			break
	if cow != null:
		cow.set_physics_process(false)

	# Mark the shared horse-head line and the cow's actual flight line.
	var marker := Node2D.new()
	marker.set_script(load("res://tests/flight_line_marker.gd"))
	add_child(marker)
	marker.call("setup", RoadModules.head_line(), RoadModules.GROUND_H - RoadModules.COW_UNDER)

	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	var path := "res://_verification/flying_cow_altitude.png"
	image.save_png(ProjectSettings.globalize_path(path))
	print("FLYING_COW_SHOT=%s" % path)
	print("HEAD_LINE=%.1f COW_FEET=%.1f DROP=%.1f" % [
		RoadModules.head_line(), RoadModules.GROUND_H - RoadModules.COW_UNDER,
		RoadModules.FLYING_COW_DROP])
	get_tree().quit(0)
