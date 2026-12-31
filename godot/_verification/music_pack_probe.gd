extends SceneTree
## Run the external music assertions against the scripts/resources mounted from
## an actual exported PCK. The test itself is deliberately excluded from exports.


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		push_error("Expected absolute path to the external music_regression.gd")
		quit(2)
		return
	var suite := load(args[0]) as Script
	if suite == null:
		push_error("Could not load the external music regression")
		quit(2)
		return
	var tests: Node = suite.new()
	root.add_child(tests)
