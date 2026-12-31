extends Node
## Deterministic FAKE motor backend: this suite does NOT verify physical vibration
## and must never buzz a connected pad. Gameplay damage integration is real.
class FakeBackend extends RefCounted:
	var connected := true
	var available := true
	var device := 64
	var slot := 2
	var commands: Array = []
	var fail_start := false
	func capability_report() -> Dictionary:
		return {"connected": connected, "available": connected and available, "device": device,
			"native_slot": slot, "backend": "fake_xinput", "physical": false}
	func start(target: Dictionary, weak: float, strong: float, duration_ms: int) -> bool:
		commands.append({"kind": "start", "target": target.duplicate(),
			"weak": weak, "strong": strong, "duration_ms": duration_ms})
		return not fail_start
	func stop(target: Dictionary) -> void:
		commands.append({"kind": "stop", "target": target.duplicate()})

class FakeNativeBridge extends RefCounted:
	var states: Array = []
	var slots_written: Array[int] = []
	func poll() -> String:
		return JSON.stringify({"states": states, "vibration_available": true})
	func vibrate(slot: int, _weak: float, _strong: float, _duration: int) -> int:
		slots_written.append(slot)
		return 0
	func stop_all() -> int:
		return 0

var fake := FakeBackend.new()
var failures: Array[String] = []
var checks := 0
var emitted: Array = []
var hurt_hearts: Array[int] = []
var main: Node
var _original: Dictionary = {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	checks += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])
	if not ok:
		failures.append(label)


func _reset() -> void:
	Haptics.stop_all()
	fake.commands.clear()
	fake.connected = true
	fake.available = true
	fake.device = 64
	fake.slot = 2
	fake.fail_start = false
	emitted.clear()
	Haptics._history.clear()
	Haptics._focused = true
	Haptics._paused = false
	SaveData.haptics_enabled = true
	SaveData.haptics_strength = 0.5
	SaveData.screen_reader_enabled = false
	SaveData.a11y_haptics_enabled = false
	get_tree().paused = false
	Engine.time_scale = 1.0
	# Exercise the ONLY production reset event, rather than clearing death by stop.
	Events.game_started.emit()


func _starts() -> Array:
	return fake.commands.filter(func(command: Dictionary): return command.kind == "start")


func _pulse_matches(pulse: Vector3, weak: float, strong: float, duration_ms: int) -> bool:
	return is_equal_approx(pulse.x, weak) and is_equal_approx(pulse.y, strong) \
		and int(pulse.z) == duration_ms


func _finish_pattern() -> void:
	# Simulate a stalled main loop without sleeping or sending physical output.
	Haptics._deadline_ms = Time.get_ticks_msec() - 500
	Haptics._pattern_deadline_ms = Time.get_ticks_msec() - 1
	Haptics._process(0.0)


func _wait(seconds: float) -> void:
	# Headless simulated frame time can outrun real wall time. Test the clock
	# the production pulse deadlines actually use, including time_scale == 0.
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < until:
		await get_tree().process_frame


func _test_parameters_and_actions() -> void:
	_reset()
	_check(Haptics.PATTERNS.size() == 2 and Haptics.PATTERNS.has("hurt")
		and Haptics.PATTERNS.has("death"), "only hurt/death patterns exist")
	_check(Haptics.MAX_AMPLITUDE == 0.4 and Haptics.MAX_PATTERN_MS == 300,
		"per-motor .4 and total 300ms safety limits are unchanged")
	var raw_hurt: Array = Haptics.PATTERNS.hurt
	var raw_death: Array = Haptics.PATTERNS.death
	_check(raw_hurt.size() == 1 and _pulse_matches(raw_hurt[0], 0.20, 0.40, 70),
		"raw hurt is (.20 weak, .40 strong, 70ms), not pre-halved")
	_check(raw_death.size() == 3 and _pulse_matches(raw_death[0], 0.40, 0.80, 100)
		and _pulse_matches(raw_death[1], 0.0, 0.0, 70)
		and _pulse_matches(raw_death[2], 0.40, 0.80, 130),
		"raw death is 100ms + silent 70ms + 130ms, total 300ms")
	_check(not Haptics.capability_report().physical, "fake backend is explicitly nonphysical")
	_check(Haptics.capability_report().native_slot == 2, "diagnostics retain real-style slot, not routing id64")
	Events.player_hurt.emit(2)
	var starts: Array = _starts()
	_check(emitted.size() == 1 and emitted[0].name == "hurt", "actual damage emits hurt without action cues")
	_check(starts.size() == 1 and is_equal_approx(starts[0].weak, 0.10)
		and is_equal_approx(starts[0].strong, 0.20) and starts[0].duration_ms == 70,
		"default hurt output is weak high-frequency .10 / strong low-frequency .20 for 70ms")
	_check(starts.size() == 1 and starts[0].target.native_slot == 2, "only selected slot receives the pulse")
	Events.player_died.emit(&"parameters")
	var history: Array = Haptics.diagnostic_history()
	_check(history.size() == 2 and history[-1].name == "death" and history[-1].total_ms == 300
		and _pulse_matches(history[-1].pulses[0], 0.20, 0.40, 100)
		and _pulse_matches(history[-1].pulses[1], 0.0, 0.0, 70)
		and _pulse_matches(history[-1].pulses[2], 0.20, 0.40, 130),
		"default death has two exact .20 weak / .40 strong pulses and a silent 70ms gap")
	_check(_starts().size() == 2 and _starts()[-1].duration_ms == 100,
		"death first motor pulse is exactly 100ms")
	# Move to the silent gap without allowing a catch-up burst.
	Haptics._deadline_ms = Time.get_ticks_msec() - 1
	Haptics._pattern_deadline_ms = Time.get_ticks_msec() + 199
	Haptics._process(0.0)
	_check(Haptics._step == 1 and _starts().size() == 2 and fake.commands[-1].kind == "stop",
		"silent death gap stops motors instead of issuing a zero-amplitude start")
	Haptics._deadline_ms = Time.get_ticks_msec() - 1
	Haptics._pattern_deadline_ms = Time.get_ticks_msec() + 129
	Haptics._process(0.0)
	starts = _starts()
	_check(starts.size() == 3 and is_equal_approx(starts[-1].weak, 0.20)
		and is_equal_approx(starts[-1].strong, 0.40)
		and starts[-1].duration_ms > 0 and starts[-1].duration_ms <= 130,
		"death second motor pulse keeps default amplitudes and only its remaining <=130ms")
	Haptics.stop_all()
	_check(fake.commands[-1].kind == "stop" and Haptics.capability_report().active_pattern == "",
		"stop_all clears output and every pending step")

	for strength in [1.0, 99.0]:
		_reset()
		SaveData.haptics_strength = strength
		_check(Haptics.preview("hurt") and _pulse_matches(Haptics._steps[0], 0.20, 0.40, 70),
			"strength %s clamps hurt safely without double scaling" % strength)
		Haptics.stop_all()
		_check(Haptics.preview("death") and _pulse_matches(Haptics._steps[0], 0.40, 0.40, 100)
			and _pulse_matches(Haptics._steps[2], 0.40, 0.40, 130),
			"strength %s caps EACH death motor at .4" % strength)
		for entry in Haptics.diagnostic_history():
			var safe: bool = entry.total_ms <= Haptics.MAX_PATTERN_MS
			for pulse in entry.pulses:
				# Vector3 stores float32: .4 can read back as .40000000596.
				# This tiny TEST-ONLY tolerance does not change the production cap.
				safe = safe and pulse.x <= Haptics.MAX_AMPLITUDE + 0.0000001 \
					and pulse.y <= Haptics.MAX_AMPLITUDE + 0.0000001
			_check(safe, "scaled %s diagnostics respect both motor and duration ceilings" % entry.name)
	for strength in [0.0, -1.0]:
		_reset()
		SaveData.haptics_strength = strength
		Events.player_hurt.emit(2)
		Events.player_died.emit(&"zero_strength")
		_check(not Haptics.preview("hurt") and not Haptics.preview("death") and _starts().is_empty(),
			"strength %s suppresses hurt, death and both previews" % strength)
	_reset()
	SaveData.haptics_strength = NAN
	_check(Haptics.preview("hurt") and _pulse_matches(Haptics._steps[0], 0.10, 0.20, 70),
		"nonfinite strength safely falls back to .5 exactly once")

	var actions := ["jump", "crouch", "counter", "release", "again", "menu", "running",
		"landing", "land", "duck", "ui_accept", "unknown", ""]
	for reader in [false, true]:
		for legacy_enabled in [false, true]:
			_reset()
			SaveData.screen_reader_enabled = reader
			SaveData.a11y_haptics_enabled = legacy_enabled
			var all_rejected: bool = not Haptics.cue("hurt") and not Haptics.cue("death")
			for action in actions:
				all_rejected = not Haptics.cue(action) and not Haptics.preview(action) and all_rejected
			_check(all_rejected and _starts().is_empty() and Haptics.diagnostic_history().is_empty(),
				"ALL cue/action previews rejected with reader=%s legacy opt-in=%s" % [reader, legacy_enabled])
			_check(not Haptics.capability_report().action_cues_enabled,
				"capability always reports action_cues_enabled=false, regardless of old settings")
	_reset()
	SaveData.screen_reader_enabled = true
	SaveData.a11y_haptics_enabled = true
	Events.player_jumped.emit()
	Events.player_ducked.emit()
	Events.player_landed.emit(1.0)
	Events.player_crouch_ended.emit()
	_check(_starts().is_empty(), "real jump/crouch/landing/release remain silent with legacy opt-in settings")
	_check(Haptics.preview("hurt"), "hurt preview is supported")
	_check(Haptics.preview("death"), "death preview is supported")
	_check(Haptics.diagnostic_history()[-1].preview, "preview diagnostics stay distinguished from gameplay")


func _test_hurt_cooldown() -> void:
	_reset()
	_check(Haptics.HURT_COOLDOWN_MS == 350, "ordinary hurt has independent 350ms wall-clock cooldown")
	Events.player_hurt.emit(2)
	var last: int = Haptics._last_hurt_ms
	var deadline: int = Haptics._pattern_deadline_ms
	var commands := fake.commands.size()
	for _repeat in range(12):
		Events.player_hurt.emit(1)
	_check(emitted.size() == 1 and fake.commands.size() == commands
		and Haptics._last_hurt_ms == last and Haptics._pattern_deadline_ms == deadline,
		"rapid repeated hurts are ignored, never queued, restarted or cooldown/deadline-extended")
	Haptics._last_hurt_ms = Time.get_ticks_msec() - 340
	last = Haptics._last_hurt_ms
	Events.player_hurt.emit(1)
	_check(emitted.size() == 1 and Haptics._last_hurt_ms == last
		and Haptics._pattern_deadline_ms == deadline, "340ms is still inside cooldown; ignored hit does not extend it")
	# Exact inclusive boundary: no sleeps or dependence on headless frame delta.
	Haptics._last_hurt_ms = Time.get_ticks_msec() - 350
	Engine.time_scale = 0.0
	Events.player_hurt.emit(1)
	_check(emitted.size() == 2 and emitted[-1].name == "hurt"
		and Haptics._last_hurt_ms > last, "350ms boundary accepts hurt, even under time_scale zero")
	Engine.time_scale = 1.0
	Haptics.stop_all()
	Events.player_hurt.emit(1)
	_check(emitted.size() == 2, "explicit stop does not reset ordinary hurt cooldown")
	Haptics._process(0.0)
	_check(_starts().size() == 2 and Haptics.capability_report().active_pattern == "",
		"stopped cooldown rejection is never replayed by later process")
	Haptics._last_hurt_ms = Time.get_ticks_msec() - 350
	Events.player_hurt.emit(1)
	_check(emitted.size() == 3, "fresh damage after cooldown starts one new pulse, not a backlog")


func _set_blocker(reason: String, blocked: bool) -> void:
	match reason:
		"disabled": SaveData.haptics_enabled = not blocked
		"zero_strength": SaveData.haptics_strength = 0.0 if blocked else 0.5
		"disconnected": fake.connected = not blocked
		"unavailable": fake.available = not blocked
		"focus": Haptics._focused = not blocked
		"pause": Haptics._paused = blocked
		"tree_pause": get_tree().paused = blocked
		"backend_failed": fake.fail_start = blocked


func _test_rejected_hurt_and_consumed_death() -> void:
	for reason in ["disabled", "zero_strength", "disconnected", "unavailable", "focus",
			"pause", "tree_pause", "backend_failed"]:
		_reset()
		var last: int = Haptics._last_hurt_ms
		_set_blocker(reason, true)
		Events.player_hurt.emit(2)
		_check(emitted.is_empty() and Haptics._last_hurt_ms == last,
			"%s hurt rejection/failure does not consume successful-start cooldown" % reason)
		if reason not in ["pause", "tree_pause"]:
			_check(not Haptics.preview("hurt") and not Haptics.preview("death")
				and emitted.is_empty() and Haptics._last_hurt_ms == last,
				"%s also suppresses BOTH settings previews without consuming cooldown" % reason)
		_set_blocker(reason, false)
		Events.player_hurt.emit(2)
		_check(emitted.size() == 1 and emitted[0].name == "hurt" and Haptics._last_hurt_ms >= 0,
			"%s recovery permits fresh hurt immediately, not a delayed old hurt" % reason)

		_reset()
		_set_blocker(reason, true)
		Events.player_died.emit(&"first_death_blocked")
		_check(Haptics._death_consumed and emitted.is_empty(),
			"first death consumes per-run latch even when %s" % reason)
		_set_blocker(reason, false)
		var attempts := _starts().size()
		Haptics._process(0.0)
		Events.player_died.emit(&"must_not_replay")
		Events.player_hurt.emit(1)
		_check(emitted.is_empty() and _starts().size() == attempts,
			"%s recovery neither replays death nor permits ordinary post-death hurt" % reason)
		Events.game_started.emit()
		Events.player_died.emit(&"new_run")
		_check(emitted.size() == 1 and emitted[0].name == "death",
			"only game_started unlocks fresh death after %s" % reason)


func _test_priority_and_preview_isolation() -> void:
	_reset()
	var untouched: int = Haptics._last_hurt_ms
	_check(Haptics.preview("hurt") and Haptics._last_hurt_ms == untouched and not Haptics._death_consumed,
		"hurt preview consumes neither normal hurt cooldown nor death latch")
	Events.player_hurt.emit(2)
	_check(emitted.size() == 2 and not Haptics._preview, "normal hurt immediately replaces hurt preview without cooldown pollution")
	var last: int = Haptics._last_hurt_ms
	_check(Haptics.preview("death") and Haptics._last_hurt_ms == last and not Haptics._death_consumed,
		"death preview does not consume gameplay cooldown or death latch")
	Events.player_died.emit(&"real_death_over_preview")
	_check(emitted.size() == 4 and emitted[-1].name == "death" and not Haptics._preview
		and Haptics._death_consumed, "real death MUST preempt actively playing death preview")
	var deadline: int = Haptics._pattern_deadline_ms
	Events.player_hurt.emit(1)
	Events.player_died.emit(&"duplicate_active")
	_check(not Haptics.preview("hurt") and not Haptics.preview("death")
		and not Haptics._start("hurt", false) and emitted.size() == 4
		and Haptics._pattern_deadline_ms == deadline,
		"real death cannot be stolen/restarted by hurt, another death, or either settings preview")
	_finish_pattern()
	Events.player_died.emit(&"duplicate_finished")
	Haptics._last_hurt_ms = Time.get_ticks_msec() - 350
	Events.player_hurt.emit(1)
	_check(emitted.size() == 4 and Haptics._death_consumed and Haptics.capability_report().active_pattern == "",
		"completed death stays consumed and blocks ordinary hurt even outside hurt cooldown")
	last = Haptics._last_hurt_ms
	_check(Haptics.preview("hurt") and Haptics.preview("death")
		and Haptics._last_hurt_ms == last and Haptics._death_consumed,
		"settings previews remain usable after death without clearing either gameplay guard")
	Events.player_died.emit(&"preview_cannot_unlock")
	_check(emitted.size() == 6 and Haptics._preview, "post-death preview cannot unlock a second real death")
	Events.game_started.emit()
	_check(Haptics.capability_report().active_pattern == "" and not Haptics._death_consumed,
		"new run stops previews and resets the per-run death latch")
	Events.player_died.emit(&"fresh_death")
	_check(emitted.size() == 7 and not Haptics._preview, "new run can emit a fresh real death")

	_reset()
	Events.player_hurt.emit(2)
	last = Haptics._last_hurt_ms
	Events.player_died.emit(&"death_over_hurt")
	_check(emitted.size() == 2 and emitted[-1].name == "death" and Haptics._last_hurt_ms == last,
		"death preempts active hurt immediately without waiting for 350ms cooldown")
	Events.game_over.emit(0, false)
	_check(Haptics.capability_report().active_pattern == "death",
		"synchronous settlement does not truncate 300ms real death sequence")
	Engine.time_scale = 0.0
	await _wait(0.32)
	Engine.time_scale = 1.0
	_check(Haptics.capability_report().active_pattern == "" and fake.commands[-1].kind == "stop",
		"real death finishes within wall-clock safety limit under time_scale zero")
	_check(_starts().size() <= 3, "late frames never produce an unbounded death catch-up burst")
	var count := emitted.size()
	Events.player_died.emit(&"after_natural_finish")
	_check(emitted.size() == count, "duplicate death remains silent after natural sequence completion")


func _cancel_at(reason: String) -> void:
	match reason:
		"explicit": Haptics.stop_all()
		"pause": Events.game_paused.emit(true)
		"tree_pause":
			get_tree().paused = true
			Haptics._process(0.0)
		"disabled", "zero_strength", "disconnected", "unavailable":
			_set_blocker(reason, true)
			Haptics._process(0.0)
		"slot_switch":
			fake.slot = 3
			Haptics._process(0.0)
		"device_switch":
			fake.device = 65
			Haptics._process(0.0)
		"target_signal": PadInput.haptics_target_changed.emit()
		"window_focus": Haptics._notification(NOTIFICATION_WM_WINDOW_FOCUS_OUT)
		"application_focus": Haptics._notification(NOTIFICATION_APPLICATION_FOCUS_OUT)
		"context_boundary": Haptics._check_boundary()
		"shutdown": Haptics._notification(NOTIFICATION_WM_CLOSE_REQUEST)
		"exit_tree": Haptics._exit_tree()


func _restore_after_cancel() -> void:
	fake.connected = true
	fake.available = true
	fake.device = 64
	fake.slot = 2
	SaveData.haptics_enabled = true
	SaveData.haptics_strength = 0.5
	Events.game_paused.emit(false)
	get_tree().paused = false
	Haptics._notification(NOTIFICATION_WM_WINDOW_FOCUS_IN)
	Haptics._notification(NOTIFICATION_APPLICATION_FOCUS_IN)


func _test_stop_boundaries() -> void:
	for reason in ["explicit", "pause", "tree_pause", "disabled", "zero_strength", "disconnected",
			"unavailable", "slot_switch", "device_switch", "target_signal", "window_focus",
			"application_focus", "context_boundary", "shutdown", "exit_tree"]:
		_reset()
		Events.player_hurt.emit(2)
		var last: int = Haptics._last_hurt_ms
		_cancel_at(reason)
		_check(Haptics.capability_report().active_pattern == "" and Haptics._steps.is_empty()
			and fake.commands[-1].kind == "stop" and Haptics._last_hurt_ms == last,
			"%s cancels hurt and pending steps WITHOUT resetting cooldown" % reason)
		_restore_after_cancel()
		var attempts := _starts().size()
		Haptics._process(0.0)
		_check(_starts().size() == attempts, "%s recovery never replays cancelled hurt" % reason)

		_reset()
		Events.player_died.emit(&"cancel_death")
		_cancel_at(reason)
		_check(Haptics.capability_report().active_pattern == "" and Haptics._steps.is_empty()
			and fake.commands[-1].kind == "stop" and Haptics._death_consumed,
			"%s cancels death WITHOUT resetting per-run consumption" % reason)
		if reason in ["slot_switch", "device_switch"]:
			_check(fake.commands[-1].target.native_slot == 2 and fake.commands[-1].target.device == 64,
				"%s stops only previous target, never transfers pending death" % reason)
		_restore_after_cancel()
		attempts = _starts().size()
		Haptics._process(0.0)
		Events.player_died.emit(&"cancelled_no_replay")
		Events.player_hurt.emit(1)
		_check(_starts().size() == attempts and emitted.size() == 1,
			"%s recovery/enable/reconnect does not replay death or allow post-death hurt" % reason)

	_reset()
	Events.game_paused.emit(true)
	_check(Haptics.preview("hurt") and Haptics.preview("death"), "intentional hurt/death settings previews are allowed while paused")
	Haptics._notification(NOTIFICATION_APPLICATION_FOCUS_OUT)
	_check(Haptics.capability_report().active_pattern == "" and not Haptics.preview("hurt")
		and not Haptics.preview("death"), "focus loss also cancels/suppresses both intentional previews")
	Haptics._notification(NOTIFICATION_APPLICATION_FOCUS_IN)
	_check(Haptics.capability_report().active_pattern == "" and Haptics.preview("hurt"),
		"focus regain permits fresh intentional preview but never replays stopped preview")
	_reset()
	Haptics.preview("death")
	_finish_pattern()
	_check(_starts().size() == 1 and Haptics.capability_report().active_pattern == "",
		"fully expired late-frame death steps are discarded, not emitted as a catch-up burst")
	_reset()
	Haptics.preview("death")
	fake.fail_start = true
	Haptics._deadline_ms = Time.get_ticks_msec() - 80
	Haptics._pattern_deadline_ms = Time.get_ticks_msec() + 120
	Haptics._process(0.0)
	_check(Haptics.capability_report().active_pattern == "" and Haptics._steps.is_empty(),
		"backend failure on a later death pulse cancels every remaining step")


func _test_native_slot_routing() -> void:
	if not Input.get_connected_joypads().is_empty():
		print("[SKIP] fake native slot routing: real SDL devices are authoritative")
		return
	var original_bridge: Object = PadInput._native_bridge
	var native := FakeNativeBridge.new()
	PadInput._native_bridge = native
	PadInput._deactivate_native()
	native.states = [{"index": 1, "connected": true, "buttons": 0},
		{"index": 3, "connected": true, "buttons": 0}]
	PadInput._poll_native_fallback()
	_check(not PadInput.haptics_target().connected, "connected idle native pads do not select a phantom active motor")
	native.states[1].buttons = PadInput.XINPUT_A
	PadInput._poll_native_fallback()
	_check(PadInput.haptics_target().native_slot == 3, "latest active native pad wins over first connected slot")
	_check(not Haptics.capability_report().physical, "fake native bridge diagnostics do not claim physical output")
	_check(Haptics.preview("hurt") and native.slots_written == [3],
		"FAKE native motor dispatch uses actual slot3, never Godot id64")
	native.states[0].buttons = PadInput.XINPUT_B
	PadInput._poll_native_fallback()
	_check(Haptics.capability_report().active_pattern == "" and native.slots_written == [3, 3],
		"native device switch first stops old slot")
	_check(Haptics.preview("hurt") and native.slots_written[-1] == 1,
		"next intentional pulse targets only newly active slot1")
	Haptics.stop_all()
	native.states[0].lx = 25000
	PadInput._poll_native_fallback()
	PadInput._set_device(false)
	PadInput._poll_native_fallback()
	_check(not PadInput.haptics_target().connected, "unchanged held native stick cannot reclaim keyboard haptics")
	native.states = []
	PadInput._poll_native_fallback()
	_check(not PadInput.haptics_target().connected, "native disconnect clears hardware output target")
	PadInput._native_bridge = original_bridge
	PadInput._native_vibration_available = false


func _test_hardware_contract() -> void:
	# Never call a valid physical start: diagnostics plus ONLY an INVALID native
	# slot. Native slot dispatch itself is covered with the explicit fake bridge.
	_reset()
	Haptics._test_backend = null
	PadInput._set_device(true, 9876)
	_check(not PadInput.haptics_target().connected and not Haptics.preview("hurt"),
		"phantom injected Godot device cannot become vibration target")
	PadInput._native_dispatching = false
	PadInput._set_device(true, PadInput.NATIVE_DEVICE)
	_check(not PadInput.haptics_target().connected, "injected routing id64 is not a physical controller")
	if ClassDB.class_exists("XInputBridge"):
		var bridge: Object = ClassDB.instantiate("XInputBridge")
		var state: Variant = JSON.parse_string(String(bridge.call("poll")))
		_check(bridge.has_method("vibrate") and bridge.has_method("stop_all"), "compiled native bridge exposes motor/stop APIs")
		_check(state is Dictionary and state.has("vibration_available") and int(state.version) == 2,
			"native capability distinguishes polling from vibration support")
		_check(int(bridge.call("vibrate", 64, 0.1, 0.1, 45)) != 0,
			"native rejects routing id64 instead of pretending it is an XInput slot")
		bridge = null
	else:
		_check(OS.get_name() != "Windows", "Windows native bridge is loaded for ABI regression")
	_test_native_slot_routing()
	Haptics._test_backend = fake


func _test_real_damage_and_contexts() -> void:
	# Real Challenge damage source: nonfatal hurt once; immunity/cheat misses
	# silent; fatal hit only death. Physics is not changed or stepped by the test.
	SaveData.auto_pause_on_focus_loss = false
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	main.choose_mode(main.RunMode.CHALLENGE)
	main._apply_state(main.State.RUNNING)
	main.set_process(false)
	main.set_physics_process(false)
	main.world.set_physics_process(false)
	main.player.set_physics_process(false)
	await get_tree().process_frame
	_reset()
	hurt_hearts.clear()
	main.hearts = 3
	main.hurt_left = 0.0
	_check(main._challenge_damage(&"haptics_probe") and hurt_hearts == [2],
		"real nonfatal heart loss emits player_hurt(remaining_hearts)")
	_check(emitted.size() == 1 and emitted[0].name == "hurt", "real damage drives one ordinary hurt pattern")
	main._challenge_damage(&"haptics_probe")
	_check(hurt_hearts.size() == 1 and emitted.size() == 1, "invulnerable overlap cannot duplicate damage output")
	main.hurt_left = 0.0
	main.invincible_mode = true
	main._challenge_damage(&"haptics_probe")
	_check(hurt_hearts.size() == 1 and emitted.size() == 1, "invincibility rejects damage and source signal")
	main.invincible_mode = false
	# Leave hurt actively playing: the fatal real hit must replace it, not stack.
	main.hearts = 1
	main.hurt_left = 0.0
	main._challenge_damage(&"haptics_probe")
	_check(hurt_hearts.size() == 1 and emitted.size() == 2 and emitted[-1].name == "death"
		and _starts().size() == 2 and Haptics._death_consumed,
		"actual fatal heart loss emits ONLY death, replacing hurt without an extra hurt pulse")
	await get_tree().process_frame
	_check(Haptics.capability_report().active_pattern == "death", "real death-freeze quarantine preserves death sequence")
	main._finish_death_beat()
	await get_tree().process_frame
	_check(Haptics.capability_report().active_pattern == "death", "early real results transition preserves 300ms death sequence")
	Haptics._on_player_died(&"duplicate_results")
	_check(emitted.size() == 2, "duplicate real results death signal cannot start another sequence")
	main._apply_state(main.State.TITLE)
	await get_tree().process_frame
	_check(Haptics.capability_report().active_pattern == "" and Haptics._death_consumed,
		"return to title stops death but does not reset run latch")

	# Inspect every actual gameplay context through the existing boundary API.
	# State assignment is test metadata only: never simulate gameplay/physics here.
	for context in main.State:
		_reset()
		main.state = main.State[context]
		Haptics._on_player_died(&"boundary_probe")
		Haptics._check_boundary()
		var preserves_death: bool = context in ["DEATH_FREEZE", "GAME_OVER"]
		_check((Haptics.capability_report().active_pattern == "death") == preserves_death
			and Haptics._death_consumed, "%s boundary %s death while preserving consumption" %
			[context, "preserves" if preserves_death else "cancels"])
		Haptics.stop_all()
		Haptics.preview("hurt")
		Haptics._check_boundary()
		_check(Haptics.capability_report().active_pattern == "", "%s boundary cancels ordinary hurt preview" % context)
	main.state = main.State.TITLE
	_check(Haptics.preview("death"), "death preview can start after consumed run for settings test")
	PadInput.unbind(main)
	await get_tree().process_frame
	_check(Haptics.capability_report().active_pattern == "", "scene/menu owner exit cancels all pending preview steps")
	main.queue_free()
	await get_tree().process_frame


func _run() -> void:
	_original = {"enabled": SaveData.haptics_enabled, "strength": SaveData.haptics_strength,
		"reader": SaveData.screen_reader_enabled, "a11y": SaveData.a11y_haptics_enabled,
		"progress_path": SaveData.persistence_path, "audio_path": SaveData.audio_persistence_path,
		"records_fallback": SaveData.records_fallback_persistence_path,
		"audio_fallback": SaveData.audio_fallback_persistence_path,
		"accessibility_path": SaveData.accessibility_persistence_path,
		"accessibility_fallback": SaveData.accessibility_fallback_persistence_path,
		"auto_pause": SaveData.auto_pause_on_focus_loss,
		"pad_physics": PadInput.is_physics_processing()}
	var test_dir := "res://_verification/haptics_%d_%d" % [OS.get_process_id(), Time.get_ticks_msec()]
	# An external compiled-package runner can supply a writable absolute directory
	# because production res:// is read-only. Defaults remain source-suite friendly.
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--test-output="):
			test_dir = argument.trim_prefix("--test-output=")
	_check(DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(test_dir)) == OK,
		"isolated test persistence directory is writable")
	SaveData.persistence_path = test_dir.path_join("save.cfg")
	SaveData.audio_persistence_path = test_dir.path_join("audio.cfg")
	SaveData.records_fallback_persistence_path = test_dir.path_join("records.cfg")
	SaveData.audio_fallback_persistence_path = test_dir.path_join("audio_fallback.cfg")
	SaveData.accessibility_persistence_path = test_dir.path_join("accessibility.cfg")
	SaveData.accessibility_fallback_persistence_path = test_dir.path_join("accessibility_fallback.cfg")
	PadInput.set_physics_process(false)
	Haptics.stop_all()
	Haptics._test_backend = fake
	Haptics.pattern_emitted.connect(func(name: String, target: Dictionary, pulses: Array):
		emitted.append({"name": name, "target": target, "pulses": pulses}))
	Events.player_hurt.connect(func(hearts: int): hurt_hearts.append(hearts))
	print("HAPTICS_TEST_BACKEND=fake; PHYSICAL_MOTOR_VERIFICATION=false")
	_test_parameters_and_actions()
	_test_hurt_cooldown()
	_test_rejected_hurt_and_consumed_death()
	await _test_priority_and_preview_isolation()
	_test_stop_boundaries()
	_test_hardware_contract()
	await _test_real_damage_and_contexts()

	Haptics.stop_all()
	Haptics._test_backend = null
	SaveData.haptics_enabled = _original.enabled
	SaveData.haptics_strength = _original.strength
	SaveData.screen_reader_enabled = _original.reader
	SaveData.a11y_haptics_enabled = _original.a11y
	SaveData.persistence_path = _original.progress_path
	SaveData.audio_persistence_path = _original.audio_path
	SaveData.records_fallback_persistence_path = _original.records_fallback
	SaveData.audio_fallback_persistence_path = _original.audio_fallback
	SaveData.accessibility_persistence_path = _original.accessibility_path
	SaveData.accessibility_fallback_persistence_path = _original.accessibility_fallback
	# Do not retry startup's unavailable user:// writes or persist test progress
	# into a real player's files when autoloads shut down.
	SaveData._save_pending = false
	SaveData._progress_dirty = false
	SaveData.auto_pause_on_focus_loss = _original.auto_pause
	PadInput.set_physics_process(_original.pad_physics)
	Engine.time_scale = 1.0
	get_tree().paused = false
	print("HAPTICS_REGRESSION checks=%d failures=%d physical_verified=false" % [checks, failures.size()])
	print("HAPTICS_REGRESSION: %s" % ["PASS" if failures.is_empty() else "FAIL"])
	get_tree().quit(0 if failures.is_empty() else 1)
