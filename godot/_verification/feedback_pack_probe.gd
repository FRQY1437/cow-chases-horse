extends SceneTree
## Run external assertions against an actual compiled game pack. The first user
## argument selects the suite; subsequent --test-output args remain visible to it.
## Haptics suites use an explicit fake motor backend, not a physical controller.

func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		push_error("Expected external feedback regression script path")
		quit(2)
		return
	var suite := load(args[0]) as Script
	if suite == null:
		push_error("Could not load external feedback regression")
		quit(2)
		return
	root.add_child(suite.new())
