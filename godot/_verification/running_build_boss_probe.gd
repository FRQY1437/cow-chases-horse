extends SceneTree
## Ask the RUNNING build which Boss contract it carries. Executed as a script by the
## exported executable, so it reports the packaged code, never the source tree.

func _initialize() -> void:
	call_deferred("_probe")

func _probe() -> void:
	var lines: Array[String] = []
	var boss_script: Script = load("res://scripts/nomi_boss.gd")
	if boss_script == null:
		boss_script = load("res://scripts/nomi_boss.gdc")
	lines.append("RUNNING_BUILD_BOSS_LOADED=%s" % (boss_script != null))
	if boss_script != null:
		var c := boss_script.get_script_constant_map()
		var methods: Array[String] = []
		for entry in boss_script.get_script_method_list():
			methods.append(String(entry.get("name", "")))
		lines.append("RUNNING_BUILD_HAS_NEW_CONSTANTS=%s" % (
			c.has("LOW_CONTACT_GAP") and c.has("STANCE_CONTACT_GAP")
			and c.has("RECOVERY_PHRASE_MIN") and c.has("PHASE_TRANSITION")))
		lines.append("RUNNING_BUILD_HAS_OLD_COUNTS=%s" % (
			c.has("FEATHER_COUNT") or c.has("NECK_COUNT") or c.has("DIVE_COUNT")))
		lines.append("RUNNING_BUILD_HAS_NEW_METHODS=%s" % (
			methods.has("set_plan") and methods.has("planned_contact_count")
			and methods.has("heavy_warning_state")))
		lines.append("RUNNING_BUILD_HAS_OLD_METHODS=%s" % (
			methods.has("_start_neck_charge") or methods.has("phase_attack_count")))
		lines.append("RUNNING_BUILD_BUMP_STUN=%s" % str(c.get("BUMP_STUN", -1.0)))
	var joined := "\n".join(lines)
	print(joined)
	var f := FileAccess.open("user://running_build_boss.txt", FileAccess.WRITE)
	if f != null:
		f.store_string(joined + "\n")
		f.close()
	quit(0)
