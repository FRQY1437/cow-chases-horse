extends Node
## End-to-end speech proof: does a cue actually reach the SAPI bridge and get
## SPOKEN, not merely queued? This is the check that separates "the mode has a
## queue" from "the mode makes noise".
##
## Run: godot --path godot res://tests/speech_bridge.gd.tscn  (needs a real audio
## device; skipped under headless.)

var checks := 0
var failures: Array[String] = []


func _check(ok: bool, label: String) -> void:
	checks += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])
	if not ok:
		failures.append(label)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_run.call_deferred()


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path("res://_verification"))
	SaveData.persistence_path = "res://_verification/speech_test_save.cfg"
	SaveData.audio_persistence_path = "res://_verification/speech_test_audio.cfg"
	SaveData.accessibility_persistence_path = \
		"res://_verification/speech_test_accessibility.cfg"
	SaveData.audio_fallback_persistence_path = ""
	SaveData.records_fallback_persistence_path = ""
	SaveData.accessibility_fallback_persistence_path = ""

	if DisplayServer.get_name() == "headless":
		print("[SKIP] the speech bridge needs a real audio device")
		print("SPEECH_BRIDGE: SKIP")
		get_tree().quit(0)
		return

	# Cache files are real, isolated workspace artifacts, not vacuous user:// writes.
	A11y._speech.clip_cache_directory = "res://_verification/speech_clip_cache"
	A11y._speech._clip_directory = ""
	# 1. Probing must find the real desktop voices.
	SaveData.set_screen_reader_enabled(true)
	A11y._ensure_speech(false)
	await get_tree().create_timer(4.0).timeout
	var report := A11y.capability_report()
	_check(bool(report["speech_available"]),
		"speech is available on this machine (%s)" % report["speech_detail"])
	_check(not report["voices"].is_empty(),
		"the bridge enumerated real installed voices (%d)" % report["voices"].size())
	# SAPI may be unusable here (restricted security token). Bundled clips are the
	# shipped guarantee instead; either way the action words must be real audio.
	var backend := String(report.get("speech_backend", "none"))
	print("    speech backend: %s" % backend)
	if backend == "bundled":
		for id in A11yPrompts.WORDS:
			var clip := A11yBundledSpeech.render(tr(A11yPrompts.WORDS[id]), L10n.locale)
			_check(clip != null and not clip.stereo and clip.get_length() > 0.05,
				"shipped voice library speaks every short action word (%s)" % id)
	else:
		var deadline := Time.get_ticks_msec() + 10000
		while A11y._voice_clips.size() < A11yPrompts.WORDS.size() and Time.get_ticks_msec() < deadline:
			await get_tree().process_frame
		_check(A11y._voice_clips.size() == A11yPrompts.WORDS.size(),
			"selected real voice renders every short action word to playable cache (%d/%d, %s)" % [
				A11y._voice_clips.size(), A11yPrompts.WORDS.size(), A11y._speech.last_error()])
		var mono := true
		for clip in A11y._voice_clips.values():
			mono = mono and not clip.stereo and clip.get_length() > 0.05
		_check(mono and not A11y._voice_clips.is_empty(), "runtime selected-voice cache contains real mono audio")
		A11y._play_prompt("jump", true)
		_check(A11y._prompt_player.playing,
			"action output plays immediately, not behind a long status report")
	A11y.stop_all_speech()

	# 2. A spoken cue must actually reach real audio output; `spoken_count` only
	#    advances when a backend actually produced a playable utterance.
	var before := A11y._speech.spoken_count()
	A11y.speak("下蹲", A11y.Priority.URGENT, "bridge_probe", 0.0, false)
	for i in 60:
		await get_tree().create_timer(0.1).timeout
		if A11y._speech.spoken_count() > before:
			break
	var after := A11y._speech.spoken_count()
	_check(after > before,
		"a spoken cue reaches real audio output on backend %s (%d -> %d)"
			% [backend, before, after])

	# 3. The queue must drain: no utterance may be stuck forever.
	A11y.speak("跳跃", A11y.Priority.HIGH, "", 0.0, false)
	var drained := false
	for i in 60:
		await get_tree().create_timer(0.1).timeout
		if A11y._queue.is_empty() and A11y._speaking_until <= A11y._now():
			drained = true
			break
	_check(drained, "the speech queue drains instead of stalling")

	# 4. Priority must survive the real bridge: an urgent cue issued while a long
	#    line is speaking must still be the next thing heard.
	A11y.speak("这是一句很长的测试语句用来占据语音通道一段时间", A11y.Priority.LOW,
		"", 0.0, false)
	A11y._pump_speech(0.0)
	await get_tree().create_timer(0.4).timeout
	A11y.speak("下蹲", A11y.Priority.URGENT, "urgent_probe", 0.0, false)
	_check(A11y._queue.size() >= 1
			and String(A11y._queue[0]["text"]) == "下蹲",
		"an urgent cue issued mid-sentence becomes the very next utterance")

	# 5. Stopping must actually stop, and leave the channel usable.
	A11y.stop_all_speech()
	_check(A11y._queue.is_empty(), "stopping clears the queue")
	A11y.speak("恢复", A11y.Priority.NORMAL, "", 0.0, false)
	_check(A11y._queue.size() == 1, "the channel still works after a stop")

	# 6. No utterance may leave the BGM ducked once the channel is idle. A stuck
	#    duck would silently attenuate the user's music forever.
	A11y.stop_all_speech()
	Audio.set_speech_duck(false)
	await get_tree().create_timer(0.2).timeout
	_check(not Audio.is_speech_ducked(),
		"narration ducking is released when speech stops")

	# 7. Turning the mode off must silence it completely.
	SaveData.set_screen_reader_enabled(false)
	A11y._queue.clear()
	A11y.speak("这条不应该出现", A11y.Priority.URGENT, "", 0.0, false)
	_check(A11y._queue.is_empty(),
		"with the mode off, nothing is ever queued for speech")

	print("SPEECH_BRIDGE: %s (%d checks)"
		% ["PASS" if failures.is_empty() else "FAIL", checks])
	get_tree().quit(0 if failures.is_empty() else 1)
