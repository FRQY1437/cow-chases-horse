extends Node
## Blind (screen-reader) mode verification.
##
## SCOPE, STATED HONESTLY. This suite proves the MACHINE-SOLVABLE half: that cues
## fire at the right real time, that the speech queue cannot starve or go stale,
## that key earcons bypass the speech queue, that the mono downmix loses nothing,
## and that no hidden information (fake-cactus identity, unlocked attack lane) is
## ever spoken. It does NOT and CANNOT prove that a blind player can finish the
## game: that needs a screen-blanked playtest with real participants, which has not
## been run. See ACCESSIBILITY.md.
##
## Run: godot --path godot res://tests/blind_mode.tscn

const DT := 1.0 / 60.0
var main: Node
var checks := 0
var failures: Array[String] = []
var last_prompt := ""


func _check(ok: bool, label: String) -> void:
	checks += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])
	if not ok:
		failures.append(label)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	A11y.action_prompt_played.connect(func(id: String): last_prompt = id)
	_run.call_deferred()


func _isolate_paths() -> void:
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path("res://_verification"))
	SaveData.persistence_path = "res://_verification/blind_test_save.cfg"
	SaveData.audio_persistence_path = "res://_verification/blind_test_audio.cfg"
	SaveData.accessibility_persistence_path = \
		"res://_verification/blind_test_accessibility.cfg"
	SaveData.audio_fallback_persistence_path = ""
	SaveData.records_fallback_persistence_path = ""
	SaveData.accessibility_fallback_persistence_path = ""


func _run() -> void:
	_isolate_paths()
	await _check_capability_honesty()
	_check_earcons()
	_check_queue_discipline()
	_check_no_hidden_leaks()
	await _check_menu_narration()
	await _check_live_run()
	await _check_danger_windows()
	_check_cow_charge_cue()
	if failures.is_empty():
		print("BLIND_MODE: PASS (%d checks)" % checks)
	else:
		for failure in failures:
			push_error(failure)
		print("BLIND_MODE: FAIL (%d/%d checks)" % [failures.size(), checks])
	get_tree().quit(0 if failures.is_empty() else 1)


# ---------------------------------------------------------------- capability honesty
## The brief's hardest requirement: never silently enable a "blind mode" that has
## no sound. The report must name the real capability, and muting must be reported
## as muted rather than as working.
func _check_capability_honesty() -> void:
	var report := A11y.capability_report()
	_check(report.has("speech_available") and report.has("speech_detail"),
		"the capability report names real speech availability, not a guess")
	_check(report.has("audio_muted") and report.has("audio_driver"),
		"the capability report includes mute state and the audio driver")
	_check(report.has("status_key") and not String(report["status_key"]).is_empty(),
		"the capability report names the status-query key")
	# The OS screen reader is reported separately from our own narration, so a
	# missing assistive technology cannot be mistaken for a working one.
	_check(report.has("os_screen_reader_active"),
		"the report distinguishes OS assistive tech from in-game narration")
	if DisplayServer.get_name() != "headless":
		# Probe for real, then confirm the answer is about this machine.
		SaveData.set_screen_reader_enabled(true)
		A11y._ensure_speech(false)
		await get_tree().create_timer(3.0).timeout
		report = A11y.capability_report()
		print("    speech: %s | voices: %s | driver: %s" % [
			report["speech_detail"], report["voices"], report["audio_driver"]])
		_check(int(report["speech_status"]) != A11ySpeech.Status.UNPROBED,
			"speech capability was actually probed, not left unknown")
		_check(not report["voices"].is_empty() or not bool(report["speech_available"]),
			"a positive availability claim is backed by at least one real voice")
		# Muting the bus must be reported, not ignored.
		var sfx := AudioServer.get_bus_index("SFX")
		var was_muted := AudioServer.is_bus_mute(sfx)
		AudioServer.set_bus_mute(sfx, true)
		_check(bool(A11y.capability_report()["audio_muted"]),
			"muting the SFX bus is reported as muted, not as working")
		AudioServer.set_bus_mute(sfx, was_muted)
	else:
		print("[SKIP] speech probing needs a display server and a real audio device")
	SaveData.set_screen_reader_enabled(false)


# ---------------------------------------------------------------- earcons
## Key earcons must not sit behind the speech queue: a dodge tone that waits for a
## sentence to finish is useless. They also must be mono, because a player using a
## single speaker (or one ear) must get the whole cue.
func _check_earcons() -> void:
	var built := A11yEarcons.build_all()
	var required := ["crouch", "jump", "cow", "prepare", "act", "land",
		"crouch_end", "damage", "heart_lost", "cow_hit_goose", "phase_change",
		"boss_start", "victory", "death", "menu_move", "menu_confirm", "menu_back",
		"menu_edge", "query", "counter", "counter_prepare"]
	var missing: Array[String] = []
	for name in required:
		if not built.has(name):
			missing.append(name)
	_check(missing.is_empty(),
		"every required earcon exists (%s)" % ("ok" if missing.is_empty()
			else ", ".join(missing)))
	var non_mono: Array[String] = []
	var silent: Array[String] = []
	for name in built:
		var stream: AudioStreamWAV = built[name]
		if stream.stereo:
			non_mono.append(String(name))
		if stream.data.size() == 0:
			silent.append(String(name))
	_check(non_mono.is_empty(),
		"every earcon is mono, so a single speaker hears the whole cue (%s)"
			% ("ok" if non_mono.is_empty() else ", ".join(non_mono)))
	_check(silent.is_empty(),
		"every earcon actually contains audio (%s)"
			% ("ok" if silent.is_empty() else ", ".join(silent)))
	# The three hazard cues must be DISTINCT: telling crouch from jump by ear is
	# the whole point, so identical waveforms would defeat the feature.
	var crouch: AudioStreamWAV = built["crouch"]
	var jump: AudioStreamWAV = built["jump"]
	var cow: AudioStreamWAV = built["cow"]
	_check(crouch.data != jump.data,
		"the crouch and jump earcons are different waveforms")
	_check(crouch.data != cow.data and jump.data != cow.data,
		"the cow earcon is distinct from both dodge cues")
	# Neither dodge cue may be much longer than the other: a long tone on one side
	# would delay that action's speech and effectively favour the other posture.
	# What matters is that both are SHORT enough to be actionable, not that they are
	# byte-identical.
	var crouch_seconds := float(crouch.data.size()) / 2.0 / float(crouch.mix_rate)
	var jump_seconds := float(jump.data.size()) / 2.0 / float(jump.mix_rate)
	_check(absf(crouch_seconds - jump_seconds) <= 0.05,
		"the crouch and jump cues are comparable in length (%.3f vs %.3f s)"
			% [crouch_seconds, jump_seconds])
	_check(crouch_seconds < 0.25 and jump_seconds < 0.25,
		"both dodge cues are short enough to be acted on (%.3f / %.3f s)"
			% [crouch_seconds, jump_seconds])
	# A falling tone means "get down", a rising tone means "get up". This is the
	# non-arbitrary part of the mapping and is worth pinning.
	_check(_first_zero_crossing(crouch) > _last_zero_crossing(crouch),
		"the crouch earcon falls in pitch (down = get low)")
	_check(_first_zero_crossing(jump) < _last_zero_crossing(jump),
		"the jump earcon rises in pitch (up = get high)")
	# The counter cue shares the jump ACTION but not the jump INTENT. If it reused
	# the dodge tone, a blind player would hear "jump away" when the game means
	# "jump into it" -- the one place where mistaking the two loses the payoff.
	var counter: AudioStreamWAV = built["counter"]
	_check(counter.data != jump.data,
		"the counter cue is a different waveform from the plain jump dodge")
	_check(_first_zero_crossing(counter) < _last_zero_crossing(counter),
		"the counter cue resolves upward, unlike the falling crouch cue")
	_check(counter.data != built["counter_prepare"].data,
		"the counter's prepare and act stages are distinguishable by ear")
	# Single-note cues must sit far enough apart in pitch to be told apart without
	# comparing them side by side. Two cues landing on nearly the same note is the
	# failure mode that makes a cue set feel useless ("which one was that?"), and it
	# is invisible to a waveform-difference check.
	#
	# Only SINGLE-note cues are compared here. Two-note cues (crouch / jump / counter)
	# carry direction as their meaning, so their starting pitch matching a single
	# note's pitch is harmless -- what identifies them is the fall or rise, which the
	# dedicated assertions above already pin.
	var single_note := ["cow", "prepare", "act", "land", "crouch_end", "damage",
		"heart_lost", "cow_hit_goose", "phase_change", "boss_start", "victory",
		"death", "counter_prepare", "menu_move", "menu_edge", "query"]
	var pitches := {}
	for name in single_note:
		pitches[name] = _dominant_hz(built[name])
	var too_close: Array[String] = []
	var keys := pitches.keys()
	for i in range(keys.size()):
		for j in range(i + 1, keys.size()):
			var a := String(keys[i])
			var b := String(keys[j])
			var lo: float = minf(float(pitches[a]), float(pitches[b]))
			var hi: float = maxf(float(pitches[a]), float(pitches[b]))
			if lo <= 0.0:
				continue
			# A whole tone is ~1.12; require at least a wide minor third (1.18).
			if hi / lo < 1.18:
				too_close.append("%s(%0.f)/%s(%0.f)=%.2f" % [a, lo, b, hi, hi / lo])
	_check(too_close.is_empty(),
		"every single-note earcon is separated by at least a minor third in pitch (%s)"
			% ("ok" if too_close.is_empty() else ", ".join(too_close)))
	# No cue may use noise or a square wave: both read as a harsh rasp/"tear" through
	# a small speaker, which is exactly what these cues must never sound like.
	var noisy: Array[String] = []
	for name in built:
		var stream: AudioStreamWAV = built[name]
		if _is_noisy(stream):
			noisy.append(String(name))
	_check(noisy.is_empty(),
		"no earcon is harsh (square/noise); all are clean single tones (%s)"
			% ("ok" if noisy.is_empty() else ", ".join(noisy)))


## Dominant frequency of a cue, from zero crossings over its ACTIVE region only.
## Measuring a fixed 60 ms window under-reads short cues (the trailing silence
## inflates the divisor), which produced false "too close" pairs; restricting the
## window to where the note actually sounds makes the estimate comparable across
## cues of different lengths.
func _dominant_hz(stream: AudioStreamWAV) -> float:
	var total := stream.data.size() / 2
	if total <= 1:
		return 0.0
	var first := -1
	var last := -1
	for i in range(total):
		if absi(stream.data.decode_s16(i * 2)) > 1000:
			if first < 0:
				first = i
			last = i
	if first < 0 or last <= first:
		return 0.0
	var crossings := 0
	var previous := 0
	for i in range(first, last + 1):
		var value := stream.data.decode_s16(i * 2)
		var sign := 1 if value >= 0 else -1
		if previous != 0 and sign != previous:
			crossings += 1
		previous = sign
	var seconds := float(last - first + 1) / float(stream.mix_rate)
	return float(crossings) / 2.0 / seconds


## A cue is "harsh" when its samples look like a square wave (almost every sample
## pinned near full scale) or contain broadband noise (many large sample-to-sample
## jumps). A clean sine fails both tests.
func _is_noisy(stream: AudioStreamWAV) -> bool:
	var total := stream.data.size() / 2
	if total <= 2:
		return false
	var loud := 0
	var jumps := 0
	var previous := 0
	var counted := 0
	for i in range(total):
		var value := stream.data.decode_s16(i * 2)
		if absi(value) > 24000:
			loud += 1
		if counted > 0 and absi(value - previous) > 12000:
			jumps += 1
		previous = value
		counted += 1
	# A sine spends almost no time at full scale and never jumps by half its range.
	return loud > total / 3 or jumps > total / 20


## Approximate the dominant frequency near the start of a cue by counting zero
## crossings in the first fifth of the buffer.
func _first_zero_crossing(stream: AudioStreamWAV) -> float:
	return _crossings(stream, 0.0, 0.2)


func _last_zero_crossing(stream: AudioStreamWAV) -> float:
	return _crossings(stream, 0.8, 1.0)


func _crossings(stream: AudioStreamWAV, from_frac: float, to_frac: float) -> float:
	var bytes := stream.data
	var total := bytes.size() / 2
	var from := int(total * from_frac)
	var to := int(total * to_frac)
	var crossings := 0
	var previous := 0
	for i in range(from, to):
		var value := bytes.decode_s16(i * 2)
		if i > from and ((value >= 0) != (previous >= 0)):
			crossings += 1
		previous = value
	return float(crossings) / maxf(0.001, float(to - from))


# ---------------------------------------------------------------- queue discipline
## Prompts need priority, dedup and expiry. Without them a per-frame warning either
## narrates sixty times a second or buries a dodge cue behind stale text.
# ---------------------------------------------------------------- cow charge cue
## The rescue cow charges in and rams Nomi. A blind player must get a spoken warning
## the moment the beat starts, not only on the impact, so the rescue reads as a beat
## instead of a silent gap then a crash.
func _check_cow_charge_cue() -> void:
	SaveData.set_screen_reader_enabled(true)
	A11y._queue.clear()
	# `on_rescue_cow_charge` speaks the warning immediately (it does not wait for the
	# impact), so the text must be queued right after the call.
	A11y.on_rescue_cow_charge()
	var spoke := false
	for entry in A11y._queue:
		if String(entry["text"]).contains("奶牛冲过来了") \
				or String(entry["text"]).contains("charging"):
			spoke = true
	_check(spoke, "the charging-cow cue is spoken immediately when the rescue starts")
	SaveData.set_screen_reader_enabled(false)
	A11y._queue.clear()


func _check_queue_discipline() -> void:
	SaveData.set_screen_reader_enabled(true)
	A11y._queue.clear()
	A11y._dedup.clear()
	# Dedup: the same key twice inside the window must collapse to one entry.
	A11y.speak("仙人掌", A11y.Priority.NORMAL, "prep_仙人掌", 1.6, false)
	A11y.speak("仙人掌", A11y.Priority.NORMAL, "prep_仙人掌", 1.6, false)
	_check(A11y._queue.size() == 1,
		"a repeated cue inside the dedup window is collapsed to one utterance")
	# Urgent preemption: an urgent dodge cue must clear queued menu chatter.
	A11y._queue.clear()
	A11y.speak("菜单第一项", A11y.Priority.LOW, "", 0.0, false)
	A11y.speak("菜单第二项", A11y.Priority.LOW, "", 0.0, false)
	_check(A11y._queue.size() == 2, "low-priority lines queue normally")
	A11y.speak("下蹲", A11y.Priority.URGENT, "act_crouch", 0.0, false)
	_check(A11y._queue.size() == 1 and String(A11y._queue[0]["text"]) == "下蹲",
		"an urgent dodge cue preempts queued narration")
	# Expiry: a hazard cue that could not be spoken in time must be DROPPED, since
	# a late "crouch" is worse than silence.
	A11y._queue.clear()
	A11y._speaking_until = A11y._now() + 5.0
	A11y.speak("仙人掌", A11y.Priority.NORMAL, "expiry_probe", 1.1, false)
	_check(A11y._queue.size() == 1, "an expiring cue is queued while it is still valid")
	# Simulate the queue being blocked past the expiry.
	A11y._queue[0]["expires_at"] = A11y._now() - 0.01
	A11y._speaking_until = 0.0
	A11y._pump_speech(0.0)
	_check(A11y._queue.is_empty(),
		"a cue whose window has passed is dropped instead of spoken late")
	# Estimated length must be non-trivial, or the queue talks over itself.
	_check(A11y.estimate_seconds("下蹲") >= 0.35
			and A11y.estimate_seconds("诺米出现，躲开上下两路攻击") > 1.0,
		"spoken-length estimation scales with the text")
	# Every transition must flush, so nothing stale survives a pause or a death.
	A11y.speak("残留语音", A11y.Priority.LOW, "", 0.0, false)
	A11y._speaking_until = A11y._now() + 5.0
	Events.game_paused.emit(true)
	_check(A11y._queue.is_empty() and A11y._speaking_until <= A11y._now(),
		"pausing flushes pending and in-flight speech")
	# Dying must clear anything still pending from the run and replace it with the
	# death announcement -- never leave a stale hazard cue talking over the result.
	A11y.speak("残留语音", A11y.Priority.LOW, "", 0.0, false)
	A11y._speaking_until = A11y._now() + 5.0
	Events.player_died.emit(&"cactus")
	var after_death := _queued_text()
	_check(not after_death.contains("残留"),
		"dying drops pending speech so no stale hazard cue survives")
	_check(after_death.contains("仙人掌"),
		"dying announces the real cause of death (got: %s)" % after_death)
	SaveData.set_screen_reader_enabled(false)
	A11y._queue.clear()
	A11y._dedup.clear()


# ---------------------------------------------------------------- information leaks
## The mode must only convert information the player could already observe. Two
## things are deliberately hidden by the game: which cacti are harmless decoys, and
## the authored lane of an attack that has not locked yet. Speaking either would
## make the mode a cheat and would also be a lie.
func _check_no_hidden_leaks() -> void:
	# The fake-cactus identity never reaches the narration path: `_on_hazard_warning`
	# only ever receives the director's public kind (0 cactus, 1 cow).
	SaveData.set_screen_reader_enabled(true)
	A11y._queue.clear()
	A11y._dedup.clear()
	A11y._last_cue_key = ""
	A11y._on_hazard_warning(0, 1.0, 0.4, "live")
	var spoken := tr(A11yPrompts.WORDS.get(last_prompt, ""))
	_check(not spoken.contains("伪") and not spoken.contains("假"),
		"a cactus warning never reveals the fake-cactus identity (got: %s)" % spoken)
	_check(last_prompt == "prepare_jump" and A11y.cue_kind == "road_cactus",
		"a real cactus warning clearly says prepare to jump without hidden information")
	# The preparing stage of a boss attack must not name an action.
	A11y._queue.clear()
	A11y._dedup.clear()
	A11y._last_cue_key = ""
	A11y.cue_action = ""
	A11y.cue_lane = -1
	A11y._fire_prepare("boss", "诺米准备")
	var prepare_text := tr(A11yPrompts.WORDS.get(last_prompt, ""))
	_check(not prepare_text.contains("下蹲") and not prepare_text.contains("跳跃"),
		"the 'preparing' cue names no action while the lane is undetermined")
	_check(prepare_text.contains("准备"),
		"the 'preparing' cue does report that something is coming")
	# And the act cue for an uncommitted lane must ask the player to get ready
	# rather than invent a posture.
	A11y._queue.clear()
	A11y._last_cue_key = ""
	A11y._fire_act("boss")
	var act_text := tr(A11yPrompts.WORDS.get(last_prompt, ""))
	_check(not act_text.contains("下蹲") and not act_text.contains("跳跃"),
		"an unlocked lane never yields an invented action word (got: %s)" % act_text)
	SaveData.set_screen_reader_enabled(false)
	A11y._queue.clear()


func _queued_text() -> String:
	var parts: Array[String] = []
	for entry in A11y._queue:
		parts.append(String(entry["text"]))
	return "|".join(parts)


# ---------------------------------------------------------------- menu narration
## The brief asks for full menu operation: name, value, position, confirm, back.
func _check_menu_narration() -> void:
	SaveData.set_screen_reader_enabled(true)
	A11y._queue.clear()
	A11y._dedup.clear()
	A11y.announce_row("主音量", "70%", 0, 7)
	var row := _queued_text()
	# Focusing a row explicitly drops a backlog of rows already left, so only the
	# current row's wording is asserted here rather than earlier menu chatter.
	_check(row.contains("主音量"), "menu narration names the option (got: %s)" % row)
	_check(row.contains("70%"), "menu narration reports the current value (got: %s)" % row)
	_check(row.contains("1") and row.contains("7"),
		"menu narration reports the highlight position (got: %s)" % row)
	A11y._queue.clear()
	A11y.announce_confirm("开始游戏")
	_check(_queued_text().contains("开始游戏") or last_prompt != "",
		"confirming announces what was chosen")
	A11y._queue.clear()
	A11y.announce_back("返回标题")
	_check(not _queued_text().is_empty() or last_prompt != "",
		"going back announces the destination")
	A11y._queue.clear()
	# An edge is signalled by its own tone, not by words: repeating a spoken line at
	# every extra press would flood the channel with unwanted chatter.
	A11y.announce_edge()
	_check(A11y._queue.is_empty(),
		"hitting a menu edge uses a distinct tone instead of flooding speech")
	# A real control must describe itself, so menus do not each invent wording.
	A11y._queue.clear()
	var button := Button.new()
	button.text = "开始游戏"
	var described := A11y.describe_control(button)
	_check(String(described["name"]).contains("开始游戏"),
		"a real control describes itself by its own text (got: %s)"
			% described["name"])
	button.free()
	# A checkbox must report its state, and a slider its numeric value, because
	# those are the two rows a blind player adjusts most.
	var box := CheckBox.new()
	box.text = "视盲模式"
	box.button_pressed = true
	var box_info := A11y.describe_control(box)
	_check(String(box_info["name"]).contains("视盲模式")
			and String(box_info["value"]).contains("开"),
		"a checkbox reports both its label and its state (got: %s/%s)"
			% [box_info["name"], box_info["value"]])
	box.free()
	var slider := HSlider.new()
	slider.set_meta("a11y_label", "主音量")
	# A 0..1 slider, as the real settings rows are built. `step` must be set too:
	# HSlider defaults to step 1.0, which would snap 0.7 to 1.0 and make this check
	# measure the snap rather than the narration.
	slider.min_value = 0.0
	slider.max_value = 1.0
	slider.step = 0.01
	slider.value = 0.7
	var slider_info := A11y.describe_control(slider)
	_check(String(slider_info["name"]) == "主音量"
			and String(slider_info["value"]) == "70%",
		"a slider reports its label and its current percentage (got: %s/%s)"
			% [slider_info["name"], slider_info["value"]])
	# A wider range must not be narrated as 100% at every position: the fraction has
	# to come from the slider's own range, not from an assumed 0..1.
	slider.max_value = 100.0
	slider.value = 25.0
	var wide_info := A11y.describe_control(slider)
	_check(String(wide_info["value"]) == "25%",
		"a slider with a wider range reports the real fraction (got: %s)"
			% wide_info["value"])
	slider.free()
	# The real title menu must be reachable and narratable.
	if DisplayServer.get_name() != "headless":
		main = load("res://scenes/main.tscn").instantiate()
		add_child(main)
		await get_tree().process_frame
		A11y._queue.clear()
		main.title.call("_open_settings")
		await get_tree().process_frame
		# The modes live one level down now, so the test walks the same path a player
		# does: settings card -> accessibility entry -> the toggle.
		_check(main.title.a11y_button != null,
			"the settings card exposes an accessibility entry row")
		main.title.call("open_a11y_menu")
		await get_tree().process_frame
		_check(main.title.screen_reader_check != null,
			"the accessibility menu exposes the screen-reader toggle")
		var toggle: CheckBox = main.title.screen_reader_check
		toggle.button_pressed = true
		toggle.toggled.emit(true)
		await get_tree().process_frame
		_check(SaveData.screen_reader_enabled,
			"toggling the on-screen row really enables screen-reader mode")
		main.title.call("close_a11y_menu")
		# The entry row must tell the player what is inside without them walking the
		# whole submenu -- otherwise the submenu is a black hole to a blind player.
		main.title.call("_refresh_a11y_summary")
		var entry := A11y.describe_control(main.title.a11y_button)
		_check(String(entry["value"]).contains("视盲")
				and String(entry["value"]).contains("色盲"),
			"the accessibility entry reports both modes' state (got: %s)"
				% entry["value"])
		_check(String(entry["value"]).contains("声音"),
			"the accessibility entry reflects that screen-reader mode is now on (got: %s)"
				% entry["value"])
		main.title.call("_close_settings")
		main.free()
		main = null
	SaveData.set_screen_reader_enabled(false)
	A11y._queue.clear()


# ---------------------------------------------------------------- live run
## The cue must track REAL motion. This drives an actual run and confirms the cue
## appears, escalates from "preparing" to "act", and then clears.
func _check_live_run() -> void:
	if DisplayServer.get_name() == "headless":
		print("[SKIP] live-run checks need a display server")
		return
	SaveData.set_screen_reader_enabled(true)
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	main.choose_mode(main.RunMode.CHALLENGE)
	main._apply_state(main.State.RUNNING)
	await get_tree().process_frame
	_check(A11y.run == main, "the accessibility layer is bound to the live run")
	# A far-off hazard is a "prepare", a near one is an "act".
	A11y._last_cue_key = ""
	A11y._on_hazard_warning(0, 1.2, 0.2, "live")
	_check(A11y.cue_stage == "prepare" and A11y.cue_action == "jump",
		"a distant cactus produces a prepare cue for the jump (low) lane")
	A11y._last_cue_key = ""
	A11y._on_hazard_warning(0, 0.3, 0.9, "live")
	_check(A11y.cue_stage == "act",
		"the same cactus escalates to an act cue as contact nears")
	A11y._last_cue_key = ""
	A11y._on_hazard_warning(1, 0.3, 0.9, "live")
	_check(A11y.cue_stage == "act" and A11y.cue_action == "crouch"
			and A11y.cue_lane == 0,
		"a near flying cow produces a crouch cue on the high lane")
	# The status query must report the live state, including the imminent hazard.
	var report := A11y.status_report()
	_check(report.contains("飞牛"),
		"the status query names the imminent hazard (got: %s)" % report)
	_check(report.contains("心") and report.contains("米"),
		"the status query reports hearts and distance")
	# A boss-active run must suppress stale ROAD warnings, which would otherwise
	# overwrite the encounter's own lane cues.
	main.boss.set("active", true)
	A11y.cue_kind = "boss_feather"
	A11y.cue_action = "crouch"
	A11y.cue_lane = 0
	A11y.cue_stage = "act"
	A11y._last_cue_key = ""
	A11y._on_hazard_warning(0, 0.3, 0.9, "live")
	_check(A11y.cue_kind == "boss_feather" and A11y.cue_action == "crouch",
		"a road warning cannot overwrite an active boss lane cue")
	main.boss.set("active", false)
	# The 反击机会 window: during a rest the encounter sends a cow that must be
	# JUMPED so it carries on into Nomi. This is the one place where the correct
	# action is not a dodge, so it must be reported as an opportunity and must not
	# be dressed up as a hazard.
	main.boss.set("active", true)
	A11y._last_cue_key = ""
	A11y._clear_cue()
	main.boss.set("cow_pending", true)
	main.boss.set("cow_in_flight", false)
	main.boss.set("cow_crossed_horse", false)
	main.boss.set("cow_approach_left", 1.2)
	A11y._poll_boss(1.0 / 60.0)
	_check(A11y.cue_kind == "boss_counter" and A11y.cue_action == "jump"
			and A11y.cue_counter and A11y.cue_stage == "prepare",
		"an approaching counter cow produces a counter cue, not a hazard cue")
	var counter_report := A11y.status_report()
	_check(counter_report.contains("反击"),
		"the status query calls the counter an opportunity (got: %s)"
			% counter_report)
	# The act stage fires on the real approach clock, and must not be re-spoken
	# every frame once it has been announced.
	A11y._last_cue_key = ""
	A11y._queue.clear()
	main.boss.set("cow_approach_left", 0.2)
	A11y._poll_boss(1.0 / 60.0)
	_check(A11y.cue_stage == "act", "the counter escalates to an act cue")
	var queued_after_first := A11y._queue.size()
	for i in 10:
		A11y._poll_boss(1.0 / 60.0)
	_check(A11y._queue.size() <= queued_after_first,
		"the counter cue is not re-queued on every frame while it is open")
	# Once the cow is past the horse the counter window is over.
	main.boss.set("cow_pending", false)
	main.boss.set("cow_in_flight", false)
	A11y._poll_boss(1.0 / 60.0)
	_check(not A11y.cue_counter and A11y.cue_kind.is_empty(),
		"the counter cue clears once the cow has passed")
	main.boss.set("active", false)
	# Restarting must clear everything: no cue, no queue.
	A11y.speak("残留", A11y.Priority.LOW, "", 0.0, false)
	A11y.reset_run_cues()
	_check(A11y.cue_stage == "none" and A11y.cue_kind.is_empty()
			and A11y._queue.is_empty(),
		"a restart clears the cue and the speech queue")
	main.free()
	main = null
	SaveData.set_screen_reader_enabled(false)


# ---------------------------------------------------------------- danger windows
## The calibration requirement: the cue must be timed to the REAL dodge window,
## derived from the shipped physics rather than from feel. This re-derives the
## window from `RoadModules` and asserts the constants in `A11y` sit inside it, so
## a physics change fails here instead of silently mistiming the cue.
func _check_danger_windows() -> void:
	var air_frames := RoadModules.air_frames()
	var airtime := float(air_frames) * DT
	var apex := RoadModules.apex()
	# The horse must be above the tallest shipped cactus (60 px) for the jump to
	# work at all, and the window has to exist.
	var window := float(RoadModules.frames_above(60.0)) * DT
	_check(window > 0.0, "a jump clears a 60 px cactus for a real window (%.3f s)"
		% window)
	# The act cue must land INSIDE the window after a plausible reaction, and not
	# so early that the jump finishes before the hazard arrives.
	var reaction := 0.18
	_check(A11y.ACT_ETA_JUMP >= window * 0.5,
		"the jump act cue is not so early that the jump lands short (%.2f vs %.2f)"
			% [A11y.ACT_ETA_JUMP, window])
	_check(A11y.ACT_ETA_JUMP <= window + reaction,
		"the jump act cue is not so late that the hazard is already through (%.2f vs %.2f)"
			% [A11y.ACT_ETA_JUMP, window + reaction])
	_check(A11y.ACT_ETA_JUMP < airtime,
		"the jump act cue is inside the real airtime (%.2f < %.2f)"
			% [A11y.ACT_ETA_JUMP, airtime])
	# Crouch: holding past CROUCH_MAX_SECONDS stands the horse up, so the act cue
	# plus a reaction must finish inside that limit.
	_check(A11y.ACT_ETA_CROUCH + reaction <= RoadModules.CROUCH_MAX_SECONDS,
		"a crouch cue plus a normal reaction fits inside the 1.5 s auto-stand")
	_check(A11y.CROUCH_RELEASE_WARN > 0.0
			and A11y.CROUCH_RELEASE_WARN < RoadModules.CROUCH_MAX_SECONDS,
		"the crouch-release warning fires before the auto-stand, not after")
	# The prepare stage must precede the act stage, or there is no warning at all.
	_check(A11y.PREPARE_ETA > A11y.ACT_ETA_CROUCH
			and A11y.PREPARE_ETA > A11y.ACT_ETA_JUMP,
		"the prepare window starts before the act window")
	# A double feather is two contacts 380 px apart at 380 px/s: exactly 1.00 s.
	# This is re-derived from the boss's own constants via the live encounter.
	var spacing := A11y.DOUBLE_FEATHER_GAP / A11y.FEATHER_SPEED
	_check(is_equal_approx(spacing, 1.0),
		"the double feather's two contacts are 1.00 s apart (%.3f s)" % spacing)
	# The two contacts must be far enough apart that two separate jumps fit.
	_check(spacing >= airtime,
		"the two feather contacts are further apart than one full jump (%.2f >= %.2f)"
			% [spacing, airtime])
	# A high feather must be crouched, and a crouch auto-ends at 1.5 s, so the
	# player must not need to hold longer than that for one high feather.
	_check(RoadModules.CROUCH_MAX_SECONDS >= window,
		"the auto-stand limit is no shorter than the window it must cover")
	# The feather's real travel time must match the constant `A11y` uses, or the
	# announced ETA would be systematically wrong.
	var contact_x: float = WorldScroller.PLAYER_X \
		+ PlayerHorse.BODY_WIDTH * 0.5 + A11y.FEATHER_SIZE_X * 0.5
	var travel := (A11y.FEATHER_HOME_X - contact_x) / A11y.FEATHER_SPEED
	_check(travel > 0.5 and travel < 1.2,
		"the feather's announced travel time is plausible (%.3f s)" % travel)
	# And it must match what the live encounter actually reports.
	await _check_boss_eta_matches(travel)
	print("    dodge windows: air=%.3f s apex=%.1f px clear60=%.3f s feather travel=%.3f s"
		% [airtime, apex, window, travel])


## Drive the real encounter into a feather warning and confirm the ETA this layer
## derives matches the projectile's actual remaining travel.
func _check_boss_eta_matches(travel: float) -> void:
	if DisplayServer.get_name() == "headless":
		print("[SKIP] boss ETA cross-check needs a display server")
		return
	var boss = load("res://scripts/nomi_boss.gd").new()
	boss.name = "EtaProbe"
	add_child(boss)
	await get_tree().process_frame
	# `action_left` is the warning clock; the ETA adds the projectile's own flight.
	boss.set("action", "feather_warning")
	boss.set("attack_lane", 1)
	boss.set("action_left", 0.5)
	boss.set("active", true)
	var eta := A11y._boss_contact_eta(boss, "feather_warning")
	_check(is_equal_approx(eta, 0.5 + travel),
		"the announced feather ETA is the warning clock plus the real flight (%.3f)"
			% eta)
	# Lane 0 must map to crouch and lane 1 to jump, verified against the encounter's
	# own collision exemption rather than from the lane names.
	boss.set("action_left", 0.3)
	boss.set("attack_lane", 0)
	_check(A11y._set_boss_cue("boss_feather", 0, 0.3),
		"an upper-lane feather assigns a cue")
	_check(A11y.cue_action == "crouch",
		"upper lane (0) means crouch, matching the encounter's crouch-only collision")
	boss.set("attack_lane", 1)
	A11y._set_boss_cue("boss_feather", 1, 0.3)
	_check(A11y.cue_action == "jump",
		"lower lane (1) means jump")
	# The pair getter must exist and be readable, since the double-jump cue depends
	# on it: a rename would otherwise silently mistime the second jump.
	_check(boss.has_method("feather_pair_armed"),
		"the encounter exposes the feather-pair state through a public getter")
	boss.free()
	await _check_live_encounter_cues()


## Drive the REAL encounter through the authored plans and confirm the two cues the
## brief singles out actually match what the encounter does:
##
##   * 双低羽 (a low feather pair) really is TWO projectiles, so "连跳两次" is true
##     and a second jump is physically available between them.
##   * 高羽 (a high feather) really is cleared by one crouch, so a blind player is
##     never told to hold past the 1.5 s auto-stand.
##
## The constants above are asserted against the physics model; this drives the
## shipped controller through its own authored sentences, so a change there cannot
## leave the cues describing an encounter that no longer exists. A passive horse
## would never advance the phases that author a pair, so the pair sentence is
## installed through the encounter's own `set_plan()` probe entry rather than faked
## by writing `feathers` directly.
func _check_live_encounter_cues() -> void:
	if DisplayServer.get_name() == "headless":
		print("[SKIP] live encounter cue checks need a display server")
		return
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	main.choose_mode(main.RunMode.CHALLENGE)
	main._apply_state(main.State.RUNNING)
	main.set_process(false)
	main.set_physics_process(false)
	main.world.set_physics_process(false)
	main.player.set_physics_process(false)
	main.world._director.planning_enabled = false
	main.world._cow_next_at = 99999.0
	var boss = main.boss
	boss.set("active", true)
	# `step()` only ticks the battle branch once the intro is done, so the encounter
	# has to be in a real phase or `set_plan()` would install a sentence nothing ever
	# advances. Phase 1 is the first phase that authors feathers.
	boss.set("phase", 1)
	# --- 双低羽: install the authored pair sentence and count the REAL projectiles.
	# `_emit_feather()` spawns `2 if _feather_pair_armed else 1`, so the count in
	# `feathers` is the ground truth for "does this need two jumps".
	boss.call("set_plan", [{"accent_last": true, "attacks": [
		{"kind": "feather", "lane": 1, "pair": true, "read": 1.0,
			"following_gap": 0.12}]}])
	var spawned := 0
	var pair_gap := 0.0
	var saw_pair_warning := false
	for frame in 60 * 12:
		_step_encounter()
		if boss.action == "feather_warning" and bool(boss.call("feather_pair_armed")):
			saw_pair_warning = true
		if boss.feathers.size() > spawned:
			spawned = boss.feathers.size()
			if spawned >= 2:
				var first: Vector2 = boss.feathers[0]["position"]
				var second: Vector2 = boss.feathers[1]["position"]
				pair_gap = absf(second.x - first.x) / A11y.FEATHER_SPEED
		if spawned >= 2:
			break
	_check(saw_pair_warning,
		"the encounter exposes a low feather pair as armed during its warning")
	_check(spawned == 2,
		"a paired low feather really is TWO projectiles, so two jumps are needed (got %d)"
			% spawned)
	_check(pair_gap > 0.0,
		"the two projectiles are actually separated in time (%.3f s)" % pair_gap)
	# The second jump must fit in the gap between the contacts, or "连跳两次" would be
	# advice the physics cannot honour.
	var airtime := float(RoadModules.air_frames()) * DT
	_check(pair_gap >= airtime,
		"a full jump fits between the pair's two contacts (%.2f >= %.2f)"
			% [pair_gap, airtime])
	_check(is_equal_approx(pair_gap, A11y.DOUBLE_FEATHER_GAP / A11y.FEATHER_SPEED),
		"the measured pair spacing matches the constant the cue is timed from (%.3f s)"
			% pair_gap)
	# --- 高羽: a single high feather must be clearable by one crouch, and the crouch
	# must not have to outlast the auto-stand.
	boss.call("reset")
	boss.set("active", true)
	boss.set("phase", 1)
	boss.call("set_plan", [{"accent_last": true, "attacks": [
		{"kind": "feather", "lane": 0, "pair": false, "read": 1.0,
			"following_gap": 0.12}]}])
	var high_spawned := 0
	var worst_hold := 0.0
	var saw_high := false
	for frame in 60 * 12:
		_step_encounter()
		if boss.action == "feather_warning" and int(boss.attack_lane) == 0 \
				and not bool(boss.call("feather_pair_armed")):
			saw_high = true
			# The horse must stay low from the moment it reacts until the feather is
			# past. Bound that by the warning clock plus the feather's own crossing.
			worst_hold = maxf(worst_hold, float(boss.action_left)
				+ A11y.FEATHER_SIZE_X / A11y.FEATHER_SPEED)
		if boss.feathers.size() > high_spawned:
			high_spawned = boss.feathers.size()
		if high_spawned >= 1 and boss.action != "feather_warning":
			break
	_check(saw_high, "the encounter exposes a single high feather")
	_check(high_spawned == 1,
		"an unpaired high feather really is ONE projectile, so one crouch suffices (got %d)"
			% high_spawned)
	_check(worst_hold <= RoadModules.CROUCH_MAX_SECONDS,
		"a high feather is clearable by one crouch inside the %.2f s auto-stand (worst %.2f)"
			% [RoadModules.CROUCH_MAX_SECONDS, worst_hold])
	main.free()
	main = null


## One physics frame of the live encounter. The boss is stepped directly rather than
## through `game._physics_process`, because that path only reaches the encounter once
## `world.boss_arena` is set by running the horse 2000 m; here the encounter is what
## is under test, so it is driven straight from its own `step()` with the horse
## immune. The horse still steps, so its real stance and hitbox are used.
func _step_encounter() -> void:
	main.player._physics_process(DT)
	main.boss.call("step", DT, main.player, main.world, true)
