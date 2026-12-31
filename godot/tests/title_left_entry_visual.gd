extends Node
## Captures title placement, the Start animation and the return layout with OpenGL.

const MAIN_SCENE := preload("res://scenes/main.tscn")
const OUTPUT_DIR := "res://_verification/title_left_entry_visual"


func _ready() -> void:
	_run.call_deferred()


func _capture(name: String) -> bool:
	await RenderingServer.frame_post_draw
	var frame := get_viewport().get_texture().get_image()
	return not frame.is_empty() and frame.save_png(OUTPUT_DIR.path_join(name + ".png")) == OK


func _run() -> void:
	if DisplayServer.get_name() == "headless":
		get_tree().quit(1)
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUTPUT_DIR))
	var main := MAIN_SCENE.instantiate()
	add_child(main)
	await get_tree().process_frame
	var title: Node = main.title
	await get_tree().create_timer(0.3).timeout
	
	var ok: bool = title.cow.position.x <= 20.0 and title.horse.position.x > 400.0
	ok = await _capture("title-idle") and ok
	title.start_button.pressed.emit()
	await get_tree().create_timer(0.35).timeout
	ok = await _capture("title-exit") and ok and not title.mode_overlay.visible
	await get_tree().create_timer(0.6).timeout
	ok = await _capture("title-mode-selection") and ok and title.mode_overlay.visible
	title.mode_back_button.pressed.emit()
	ok = await _capture("title-return") and ok and title._intro == title.Intro.IDLE
	print("TITLE_LEFT_ENTRY_VISUAL: %s" % ("PASS" if ok else "FAIL"))
	get_tree().quit(0 if ok else 1)
