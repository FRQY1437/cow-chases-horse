extends SceneTree
## Probe whether the accessibility autoload is actually live in a packed build.
##
## The external-suite harness (`--script` + a suite loaded from disk) runs the
## test script outside the packed scene tree, so narration state read there can
## be empty for harness reasons rather than build reasons. This probe reports the
## raw facts so a packed failure can be attributed instead of guessed at.


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	print("PROBE_AUTOLOAD_A11Y=%s" % root.has_node("A11y"))
	var a11y: Node = root.get_node_or_null("A11y")
	if a11y == null:
		print("PROBE_RESULT=NO_AUTOLOAD")
		quit(1)
		return
	print("PROBE_HAS_DESCRIBE=%s" % a11y.has_method("describe_control"))
	print("PROBE_HAS_ANNOUNCE=%s" % a11y.has_method("announce"))
	var speech: Node = a11y.get("speech") if a11y.get("speech") != null else null
	if speech != null:
		print("PROBE_SPEECH_STATUS=%s" % speech.get("status"))
		print("PROBE_SPEECH_DETAIL=%s" % speech.call("detail"))
		print("PROBE_SPEECH_AVAILABLE=%s" % speech.call("is_available"))
		print("PROBE_BRIDGE_PATH=%s" % speech.call("bridge_path"))
	# Exercise a real announcement so an empty queue cannot be mistaken for a
	# broken accessibility layer.
	a11y.call("announce", "测试播报", 1)
	print("PROBE_RESULT=OK")
	quit(0)
