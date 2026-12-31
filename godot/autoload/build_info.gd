extends Node
## Build identity for the RUNNING executable.
##
## WHY THIS EXISTS.
## Two different builds shipped side by side: the `exe`/`pck` at the project root
## were still the OLD template generator while the 15-module generator only existed
## under `_package/module_spawn/`. Nothing on screen said which one was running, so
## a build could be verified as correct and a completely different executable could
## be the one actually played.
##
## The title screen now prints the build id and the generator version, both read
## from code that is compiled into the PCK that is really loaded -- so the answer
## cannot be a stale constant left behind in a file that was never exported.
##
## Both fields come from `BuildStamp`, which `build_package.ps1` rewrites on every
## export. If the stamp is unreachable the build reports itself as a dev build
## instead of silently claiming to be a release.

var build_id := ""
var build_time := ""
var spawn_version := ""
var packaged := false
var stamp_sha := ""


func _ready() -> void:
	_read_stamp()


func _read_stamp() -> void:
	# `BuildStamp` is a generated SCRIPT rather than a data file precisely so it is
	# always inside the PCK. Reachability is checked, not assumed: "dev build" must
	# mean the stamp really is absent, not that it failed to load.
	# Release exports can store compiled scripts as .gdc plus a .gd.remap file,
	# with the original .gd path no longer present as a physical PCK entry. Treat
	# either representation as proof the generated stamp shipped.
	var has_stamp := FileAccess.file_exists("res://scripts/build_stamp.gd") \
		or FileAccess.file_exists("res://scripts/build_stamp.gd.remap") \
		or FileAccess.file_exists("res://scripts/build_stamp.gdc")
	if not has_stamp:
		packaged = false
		build_id = "dev"
		spawn_version = "unknown"
		return
	packaged = true
	build_id = BuildStamp.BUILD_ID
	build_time = BuildStamp.BUILD_TIME
	spawn_version = BuildStamp.SPAWN_VERSION
	stamp_sha = String(Marshalls.utf8_to_base64(
		(build_id + build_time + spawn_version).sha256_text())).substr(0, 12)


## One-line identity, for the title screen and for the verification logs.
func label() -> String:
	if not packaged:
		return "dev build / %s" % spawn_version
	return "%s / %s" % [build_id, spawn_version]


## Multi-line detail.
func detail() -> Array:
	var out := []
	out.append("build     : %s" % (build_id if build_id != "" else "unknown"))
	out.append("generator : %s" % spawn_version)
	if build_time != "":
		out.append("built     : %s" % build_time)
	out.append("stamp     : %s" % (stamp_sha if packaged else "not packaged"))
	return out
