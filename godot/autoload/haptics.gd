extends Node
## Short, low-amplitude output only; never modifies input, physics or time_scale.
## Only hurt/death have motor output; legacy action cues are always rejected.
## preview() accepts only those two patterns without consuming gameplay cooldown
## or the per-run death latch. Enable/strength, connection and focus still apply,
## including intentional settings previews while paused.
signal pattern_emitted(name: String, target: Dictionary, pulses: Array)
signal pulse_emitted(name: String, weak: float, strong: float, duration_ms: int, target: Dictionary)
signal pattern_stopped(name: String, reason: String)

const MAX_AMPLITUDE := 0.4
const MAX_PATTERN_MS := 300
const HURT_COOLDOWN_MS := 350
# Vector3(weak/high-frequency motor, strong/low-frequency motor, real-time ms).
# Scale raw values ONCE by strength, then cap each motor at MAX_AMPLITUDE.
# Zero-amplitude entries are silent gaps, not another queued effect.
const PATTERNS := {
	"hurt": [Vector3(0.20, 0.40, 70)],
	"death": [Vector3(0.40, 0.80, 100), Vector3(0, 0, 70), Vector3(0.40, 0.80, 130)],
}
var _pattern := ""
var _target: Dictionary = {}
var _steps: Array = []
var _step := 0
var _deadline_ms := 0
var _pattern_deadline_ms := 0
var _last_hurt_ms := -HURT_COOLDOWN_MS
# Consumed by the FIRST real death event, even if output is unavailable/disabled.
# Stopping, reconnecting and previewing must never clear this per-run latch.
var _death_consumed := false
var _focused := true
var _paused := false
var _preview := false
var _history: Array = []
# Explicit test seam, never populated by production or controller event injection.
# A fake backend must report physical=false; diagnostics retain that distinction.
var _test_backend: Object = null


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	Events.player_hurt.connect(_on_player_hurt)
	Events.player_died.connect(_on_player_died)
	Events.game_paused.connect(_on_game_paused)
	Events.game_started.connect(_on_game_started)
	Events.game_over.connect(_on_game_over)
	PadInput.haptics_target_changed.connect(func(): _stop("device_switch"))
	PadInput.input_boundary.connect(_on_input_boundary)


func cue(_action: String) -> bool:
	# Compatibility API only: even an old opt-in save cannot enable action rumble.
	return false


func preview(name: String) -> bool:
	return _start(name, true)


func stop_all() -> void:
	_stop("explicit")


func capability_report() -> Dictionary:
	var report := _get_target().duplicate(true)
	report["enabled"] = SaveData.haptics_enabled
	report["strength"] = _strength()
	report["action_cues_enabled"] = false
	report["active_pattern"] = _pattern
	report["focused"] = _focused
	report["physical_response_verified"] = false
	report["note"] = "API available; physical motor response not verified" if bool(report.get("available", false)) \
		else "No active connected vibration backend"
	return report


func diagnostic_history() -> Array:
	return _history.duplicate(true)


func _strength() -> float:
	var value := float(SaveData.haptics_strength)
	return clampf(value, 0.0, 1.0) if is_finite(value) else 0.5


func _get_target() -> Dictionary:
	if is_instance_valid(_test_backend):
		var report: Dictionary = _test_backend.call("capability_report")
		report["physical"] = false
		return report
	return PadInput.haptics_target()


func _same_target(a: Dictionary, b: Dictionary) -> bool:
	return a.get("backend", "none") == b.get("backend", "none") \
		and a.get("device", -1) == b.get("device", -1) \
		and a.get("native_slot", -1) == b.get("native_slot", -1)


func _start(name: String, intentional: bool) -> bool:
	if not PATTERNS.has(name) or not SaveData.haptics_enabled or _strength() <= 0.0 \
			or not _focused or (not intentional and (_paused or get_tree().paused)):
		return false
	var target := _get_target()
	if not bool(target.get("connected", false)) or not bool(target.get("available", false)):
		return false
	# A REAL death cannot be replaced by hurt or settings previews. A death
	# preview is not a real death: the first actual death must be able to take over.
	if _pattern == "death" and not _preview:
		return false
	_stop("replaced")
	_pattern = name
	_target = target.duplicate(true)
	_preview = intentional
	_steps = []
	var strength := _strength()
	var total := 0
	for raw in PATTERNS[name]:
		var pulse: Vector3 = raw
		var duration := mini(int(pulse.z), MAX_PATTERN_MS - total)
		if duration <= 0:
			break
		_steps.append(Vector3(minf(MAX_AMPLITUDE, pulse.x * strength),
			minf(MAX_AMPLITUDE, pulse.y * strength), duration))
		total += duration
	_step = 0
	_pattern_deadline_ms = Time.get_ticks_msec() + total
	if not _emit_step(Time.get_ticks_msec()):
		_stop("backend_failed")
		return false
	var entry := {"name": name, "target": _target.duplicate(true),
		"pulses": _steps.duplicate(), "total_ms": total, "preview": intentional}
	_history.append(entry)
	if _history.size() > 32:
		_history.pop_front()
	pattern_emitted.emit(name, _target.duplicate(true), _steps.duplicate())
	return true


func _emit_step(now: int) -> bool:
	var pulse: Vector3 = _steps[_step]
	_deadline_ms = now + int(pulse.z)
	if pulse.x == 0.0 and pulse.y == 0.0:
		_backend_stop()
		return true
	var ok := false
	if is_instance_valid(_test_backend):
		ok = bool(_test_backend.call("start", _target, pulse.x, pulse.y, int(pulse.z)))
	else:
		ok = PadInput.haptics_start(_target, pulse.x, pulse.y, int(pulse.z))
	if ok:
		pulse_emitted.emit(_pattern, pulse.x, pulse.y, int(pulse.z), _target.duplicate(true))
	return ok


func _backend_stop() -> void:
	if _target.is_empty():
		return
	if is_instance_valid(_test_backend):
		_test_backend.call("stop", _target)
	else:
		PadInput.haptics_stop(_target)


func _stop(reason: String) -> void:
	_backend_stop()
	var previous := _pattern
	_pattern = ""
	_target = {}
	_steps = []
	_step = 0
	_deadline_ms = 0
	_pattern_deadline_ms = 0
	_preview = false
	if not previous.is_empty():
		pattern_stopped.emit(previous, reason)


func _process(_delta: float) -> void:
	if _pattern.is_empty():
		return
	var current := _get_target()
	if not SaveData.haptics_enabled or _strength() <= 0.0:
		_stop("disabled")
		return
	if not bool(current.get("connected", false)) or not bool(current.get("available", false)) \
			or not _same_target(current, _target):
		_stop("disconnected")
		return
	if not _preview and (_paused or get_tree().paused):
		_stop("pause")
		return
	# Absolute wall-clock deadlines: neither delta, time_scale nor hitstop matter.
	# A late frame skips stale pulses instead of extending/playing a catch-up burst.
	var now := Time.get_ticks_msec()
	if now >= _pattern_deadline_ms:
		_stop("finished")
		return
	if now < _deadline_ms:
		return
	_backend_stop()
	_step += 1
	while _step < _steps.size() and now >= _deadline_ms + int((_steps[_step] as Vector3).z):
		_deadline_ms += int((_steps[_step] as Vector3).z)
		_step += 1
	if _step >= _steps.size():
		_stop("finished")
		return
	# Remaining real-time part of the next step only; never extend the pattern.
	var pulse: Vector3 = _steps[_step]
	var end := _deadline_ms + int(pulse.z)
	pulse.z = mini(end, _pattern_deadline_ms) - now
	_steps[_step] = pulse
	if not _emit_step(now):
		_stop("backend_failed")


func _on_player_hurt(_remaining_hearts: int) -> void:
	if _death_consumed:
		return
	var now := Time.get_ticks_msec()
	if now - _last_hurt_ms < HURT_COOLDOWN_MS:
		return
	if _start("hurt", false):
		# Rejected/failed/preview output never advances or extends this cooldown.
		_last_hurt_ms = now


func _on_player_died(_reason: StringName) -> void:
	if _death_consumed:
		return
	_death_consumed = true
	_start("death", false)


func _on_game_started() -> void:
	_stop("new_run")
	_death_consumed = false
	_last_hurt_ms = -HURT_COOLDOWN_MS


func _on_game_paused(paused: bool) -> void:
	_paused = paused
	if paused:
		_stop("pause")


func _on_game_over(_score: int, _new_best: bool) -> void:
	# The results event can be synchronous with death. Let its <=300 ms pattern
	# finish; never cut it short simply because presentation advanced quickly.
	if _pattern != "death":
		_stop("game_over")


func _on_input_boundary() -> void:
	# Game calls quarantine BEFORE assigning its next state.
	_check_boundary.call_deferred()


func _check_boundary() -> void:
	if _pattern.is_empty():
		return
	var context := PadInput.haptics_context_name()
	if _pattern == "death" and context in ["DEATH_FREEZE", "GAME_OVER"]:
		return
	_stop("context_boundary")


func _notification(what: int) -> void:
	if what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_FOCUS_OUT]:
		_focused = false
		_stop("focus_loss")
	elif what in [NOTIFICATION_WM_WINDOW_FOCUS_IN, NOTIFICATION_APPLICATION_FOCUS_IN]:
		_focused = true
	elif what == NOTIFICATION_WM_CLOSE_REQUEST:
		_stop("shutdown")


func _exit_tree() -> void:
	_stop("shutdown")
