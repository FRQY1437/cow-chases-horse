extends Node

func _ready() -> void:
	var hud := Hud.new()
	add_child(hud)
	await get_tree().process_frame

	hud._on_hazard_warning(Obstacle.Kind.CACTUS, 0.5, 1.0, "live")
	assert(not hud.inbound.visible, "cacti must not show a warning")
	hud._on_hazard_warning(Obstacle.Kind.FLYING_COW, 0.5, 1.0, "live")
	assert(hud.inbound.visible, "flying cows must retain their warning")
	assert(hud.inbound.text.contains("飞牛"), "the cue must identify a flying cow")
	hud._on_hazard_warning(Obstacle.Kind.FLYING_COW, 1.8, 0.0, "queued")
	assert(not hud.inbound.visible, "warnings must hide outside the cue window")

	print("HUD_WARNING_POLICY: PASS")
	get_tree().quit(0)
