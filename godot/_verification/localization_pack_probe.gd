extends SceneTree
## Run external assertions against the real compiled pack, never source UI.
func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		push_error("Expected external localization_regression.gd path")
		quit(2)
		return
	var script := load(args[0]) as Script
	if script == null:
		quit(2)
		return
	root.add_child(script.new())
