extends SceneTree
func _initialize() -> void:
	var popup := PopupMenu.new()
	popup.max_size = Vector2i(0, 160)
	print("L10N_POPUP_MAX_SIZE=" + str(popup.max_size))
	print("PACK_SUPPORTS_EXE=" + str(ProjectSettings.get_setting("application/config/name", "")))
	for info in popup.get_property_list():
		if String(info.name).contains("max") or String(info.name).contains("scroll") or String(info.name).contains("min"):
			print("POPUP_PROPERTY=%s VALUE=%s" % [info.name, popup.get(info.name)])
	for info in popup.get_method_list():
		if String(info.name).contains("height") or String(info.name).contains("scroll"):
			print("POPUP_METHOD=" + str(info))
	print("PACK_ROOT=" + ProjectSettings.globalize_path("res://"))
	print("PACK_RAW=" + str(FileAccess.file_exists("res://autoload/a11y.gd")))
	print("PACK_COMPILED=" + str(FileAccess.file_exists("res://autoload/a11y.gdc")))
	print("PACK_REMAP=" + str(FileAccess.file_exists("res://autoload/a11y.gd.remap")))
	popup.free()
	quit()
