extends SceneTree
## List every path inside a mounted PCK, so packaging exclusions are verified from
## the pack's own index instead of from the source tree beside it.

func _initialize() -> void:
	call_deferred("_list")

func _list() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		push_error("usage: --script pck_list.gd -- <pck>")
		quit(1)
		return
	var pack_path := args[0]
	if not ProjectSettings.load_resource_pack(pack_path, false):
		push_error("cannot mount %s" % pack_path)
		quit(1)
		return
	var names: Array[String] = []
	for entry in ProjectSettings.get_setting("application/config/name", ""):
		pass
	# The pack's own file list is only reachable through DirAccess on res://.
	var dir := DirAccess.open("res://")
	var stack: Array[String] = ["res://"]
	while not stack.is_empty():
		var current: String = stack.pop_back()
		var handle := DirAccess.open(current)
		if handle == null:
			continue
		handle.list_dir_begin()
		var name := handle.get_next()
		while name != "":
			if name.begins_with("."):
				name = handle.get_next()
				continue
			var full := current.path_join(name) if current != "res://" else "res://" + name
			if handle.current_is_dir():
				stack.append(full)
			else:
				names.append(full)
			name = handle.get_next()
		handle.list_dir_end()
	names.sort()
	var yk := 0
	for path in names:
		if path.begins_with("res://YY/"):
			yk += 1
			print("PACK_YY_PATH %s" % path)
	print("PACK_FILE_COUNT=%d" % names.size())
	print("PACK_YY_COUNT=%d" % yk)
	print("PACK_YY_EXCLUDED=%s" % (yk == 0))
	print("PACK_HAS_BOSS=%s" % names.has("res://scripts/nomi_boss.gd"))
	print("PACK_HAS_BOSS_GDC=%s" % names.has("res://scripts/nomi_boss.gdc"))
	print("PACK_HAS_TESTS=%s" % names.any(func(p: String): return p.begins_with("res://tests/")))
	quit(0)
