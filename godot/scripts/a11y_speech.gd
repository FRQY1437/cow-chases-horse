class_name A11ySpeech
extends Node
## Out-of-process speech output.
##
## WHY THIS IS NOT `DisplayServer.tts_speak`.
##
## Godot 4.7 implements Windows TTS with the WinRT
## `Windows.Media.SpeechSynthesis` API. On a host without the OneCore voice pack
## that API throws `winrt::hresult_error` inside engine code, and the exception is
## unhandled: `terminate called after throwing an instance of 'winrt::hresult_error'`
## and the whole game process dies with exit code 3. This was reproduced on the
## development machine (no `C:\Windows\Speech\OneCore\TTS\Voices`), and it happens
## even with no voice enumeration and even inside a bare `SceneTree` script.
##
## A crash on the very first line of narration is the worst possible failure for a
## blind-mode feature, so the engine API is never called. Speech instead runs in a
## child PowerShell process driving SAPI5 `System.Speech`, which uses the desktop
## voices that are actually installed (`Microsoft Huihui Desktop` here). The game
## talks to it over a pipe and a crash in the child cannot take the game down.
##
## `GodotTts` below is kept only as a capability probe: `godot_tts_usable()` reports
## what the engine thinks, and it is deliberately never used to speak.

signal availability_changed(available: bool, detail: String)
signal clip_ready(id: String, path: String)
signal utterance_started(duration: float)
var _speaker: AudioStreamPlayer
var _utterance_serial := 0
var _active_utterance := -1
var _bundled_mode := false
var _bundled_locale := ""

## An actually working output channel, not merely a launched child. A SAPI child
## can greet us and still fail its first render; calling that "ready" would make
## blind mode look functional while producing no sound.
func backend_name() -> String:
	if _bundled_mode:
		return "bundled"
	if _stdio != null and status == Status.READY and not _handshake.is_empty():
		return "sapi_file" if _spoken_count > 0 else "sapi_pending"
	return "none"


func is_working() -> bool:
	return backend_name() in ["bundled", "sapi_file"]


## Offline narration is never automatic: a working desktop voice is the player's
## choice. It is only used when system speech is genuinely unusable, or chosen.
func _enable_bundled() -> bool:
	# Only zh_CN/en ship clips. Another locale falling back still narrates
	# (English, then Chinese) rather than leaving a blind player with silence.
	var candidates := [L10n.locale, "en", "zh_CN"]
	for locale in candidates:
		if not A11yBundledSpeech.available(locale):
			continue
		_bundled_mode = true
		_bundled_locale = locale
		active_voice = bundled_voice_name()
		voices.assign([active_voice])
		status = Status.READY
		status_detail = active_voice
		availability_changed.emit(true, detail())
		return true
	return false
var _volume := -1
var _requested_clips: Dictionary = {}
var _clip_directory := ""
## Tests may isolate the cache; fallback never changes saved player preferences.
var clip_cache_directory := "user://a11y_voice_cache"

## A line-oriented protocol, documented in `native/tts_bridge.ps1`.
const BRIDGE_SCRIPT := "res://native/tts_bridge.ps1"
const BRIDGE_FILENAME := "tts_bridge.ps1"

enum Status { UNPROBED, PROBING, READY, NO_VOICE, FAILED }

var status := Status.UNPROBED
var status_detail := ""
## Voice names reported by the bridge, best-first.
var voices: Array[String] = []
var active_voice := ""
var rate := 0

var _stdio: FileAccess = null
var _pid := -1
var _ready_deadline := 0.0
var _handshake := ""
var _poll_buffer := ""
var _spoken_count := 0
var _last_error := ""
## Resolved absolute path to the bridge script, cached after first lookup.
var _bridge_cache := ""


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_speaker = AudioStreamPlayer.new()
	_speaker.bus = "SFX"
	_speaker.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_speaker)


## "Bundled" is a real, shipped voice for the current locale; "system" means the
## SAPI bridge is actually speaking. Reporting which one is in use prevents a
## settings row from looking identical whether or not it can produce sound.
func speech_backend() -> String:
	return "bundled" if _bundled_mode else "system"


## Whether narration can actually be produced right now. Blind mode must refuse to
## turn itself on when this is false, rather than presenting a silent "screen
## reader" that helps nobody.
func is_available() -> bool:
	return status == Status.READY


func detail() -> String:
	if status == Status.READY:
		return tr("已就绪") if active_voice.is_empty() else active_voice
	# Cache the source, not a translation, so switching language refreshes failures too.
	return tr(status_detail)


## Number of utterances handed to the bridge. Used by the tests to prove that a
## cue actually reached the speech layer instead of being swallowed by the queue.
func spoken_count() -> int:
	return _spoken_count


# ---------------------------------------------------------------- bridge path
## Resolve `native/tts_bridge.ps1` to a path PowerShell can actually execute.
##
## WHY THIS IS NOT JUST `globalize_path()`: in an exported build `res://` lives
## inside the `.pck`, so the globalized path points at a file that does not exist
## on disk and `powershell -File` fails. That silently reduced a shipped build to
## "语音不可用" -- blind mode looked present but never spoke.
##
## Resolution order:
##   1. beside the executable, which is how `build_package.ps1` ships it (same
##      approach as the native XInput bridge, which must also be a real file);
##   2. `native/` beside the executable, for a copied-in-folder layout;
##   3. the source tree, when running from source;
##   4. last resort: read it out of the pack and drop it in `user://`, so a bare
##      exe+pck pair still speaks instead of failing.
func bridge_path() -> String:
	if not _bridge_cache.is_empty() and FileAccess.file_exists(_bridge_cache):
		return _bridge_cache

	var exe_dir := OS.get_executable_path().get_base_dir()
	var beside: Array[String] = [
		exe_dir.path_join(BRIDGE_FILENAME),
		exe_dir.path_join("native").path_join(BRIDGE_FILENAME),
	]
	for path in beside:
		if FileAccess.file_exists(path):
			_bridge_cache = path
			return _bridge_cache

	# Running from source: the project file is a real file on disk.
	var source := ProjectSettings.globalize_path(BRIDGE_SCRIPT)
	if FileAccess.file_exists(source):
		_bridge_cache = source
		return _bridge_cache

	# Exported with no copy beside the exe: unpack our own script once.
	var packed := FileAccess.open(BRIDGE_SCRIPT, FileAccess.READ)
	if packed == null:
		return ""
	var body := packed.get_as_text()
	packed.close()
	var target := ProjectSettings.globalize_path("user://").path_join(BRIDGE_FILENAME)
	var out := FileAccess.open(target, FileAccess.WRITE)
	if out == null:
		return ""
	out.store_string(body)
	out.close()
	_bridge_cache = target
	return _bridge_cache


# ---------------------------------------------------------------- probing
## Enumerate the SAPI voices by running the bridge once in "list" mode. This is
## deliberately a SEPARATE short-lived process: enumerating voices must not risk
## the long-lived speaking process, and a probe failure must be reportable.
func probe(voice_preference := "", requested_rate := 0) -> bool:
	status = Status.PROBING
	status_detail = "正在检测语音…"
	var output: Array = []
	var script_path := bridge_path()
	if script_path.is_empty():
		status = Status.FAILED
		status_detail = "找不到语音桥脚本"
		availability_changed.emit(false, detail())
		return false
	var args := ["-NoProfile", "-ExecutionPolicy", "Bypass",
		"-File", script_path, "-ListVoices"]
	var exit_code := OS.execute("powershell", args, output, true)
	if exit_code != 0 or output.is_empty():
		status = Status.FAILED
		status_detail = "无法启动语音进程"
		availability_changed.emit(false, detail())
		return false
	var raw := "\n".join(output)
	voices.clear()
	for line in raw.split("\n"):
		var trimmed := String(line).strip_edges()
		if trimmed.begins_with("VOICE\t"):
			voices.append(trimmed.substr(6))
	if voices.is_empty():
		status = Status.NO_VOICE
		status_detail = "系统未安装语音库"
		availability_changed.emit(false, detail())
		# Nothing installed: shipped narration is better than a silent mode.
		return _enable_bundled()
	# Only select installed voices: another locale must never require a voice pack.
	active_voice = preferred_voice(voice_preference)
	rate = requested_rate
	status = Status.READY
	status_detail = active_voice
	availability_changed.emit(true, detail())
	return true


## Start the long-lived speaking process. Safe to call repeatedly.
func start() -> bool:
	if _bundled_mode:
		return status == Status.READY
	if _stdio != null:
		return true
	if status != Status.READY and not probe(active_voice, rate):
		# A SAPI machine that refuses at runtime (no voice pack, restricted
		# security token) still gets narration instead of a silent blind mode.
		if not _enable_bundled():
			return false
		return true
	var script_path := bridge_path()
	if script_path.is_empty():
		status = Status.FAILED
		status_detail = "找不到语音桥脚本"
		availability_changed.emit(false, detail())
		return false
	var args := ["-NoProfile", "-ExecutionPolicy", "Bypass",
		"-File", script_path,
		"-VoiceEncoded", Marshalls.utf8_to_base64(active_voice), "-Rate", str(rate)]
	var result := OS.execute_with_pipe("powershell", args, false)
	if result.is_empty():
		status = Status.FAILED
		status_detail = "无法建立语音管道"
		availability_changed.emit(false, detail())
		return false
	_stdio = result.get("stdio") as FileAccess
	_pid = int(result.get("pid", -1))
	if _stdio == null:
		status = Status.FAILED
		status_detail = "语音管道不可用"
		availability_changed.emit(false, detail())
		return false
	_ready_deadline = _now() + 5.0
	_handshake = ""
	_poll_buffer = ""
	_requested_clips.clear()
	_volume = -1
	return true


## Non-blocking. Called every frame by `A11y`. `FileAccess.get_line()` on an
## `OS.execute_with_pipe` stream returns "" immediately rather than blocking (this
## was verified on this engine build), so polling here cannot stall the game loop.
func poll() -> void:
	if _stdio == null:
		return
	# Drain whatever the child has produced without waiting for it.
	var guard := 0
	while guard < 32 and _stdio != null:
		guard += 1
		var line := _stdio.get_line()
		if line.is_empty():
			break
		_handle_reply(line)
	if _handshake.is_empty() and _now() > _ready_deadline:
		# The child never greeted us. Treat it as unusable rather than pretending.
		_last_error = "语音进程无响应"
		stop()
		_enable_bundled()


func _handle_reply(line: String) -> void:
	if _handshake.is_empty():
		if line.begins_with("OK\tready"):
			_handshake = line
		elif line.begins_with("ERR"):
			_last_error = line
			stop()
		return
	if line.begins_with("ERR"):
		_last_error = line
		# A child that cannot actually select/speak must not be reported as
		# working; fall back to the shipped narration so blind mode is not silent.
		if line.begins_with("ERR\tvoice") or line.begins_with("ERR\tinit") \
				or line.begins_with("ERR\tsay"):
			stop()
			_enable_bundled()
	elif line.begins_with("SPOKEN\t"):
		var parts := line.split("\t")
		if parts.size() < 3 or int(parts[1]) != _active_utterance:
			return # A stale render for an already cancelled line stays silent.
		_active_utterance = -1
		var clip := A11yPrompts.trim_wav(AudioStreamWAV.load_from_file(parts[2]))
		if clip == null or clip.get_length() <= 0.0:
			return
		_speaker.stream = clip
		_speaker.play()
		_spoken_count += 1
		utterance_started.emit(clip.get_length())
	elif line.begins_with("CLIP\t"):
		var parts := line.split("\t")
		if parts.size() >= 3:
			clip_ready.emit(parts[1], parts[2])


func request_clip(id: String, text: String) -> void:
	if _stdio == null or _requested_clips.has(id):
		return
	var folder := _writable_clip_directory()
	if folder.is_empty():
		return
	_requested_clips[id] = true
	var fingerprint := (active_voice + str(rate) + text).sha256_text()
	var path := folder.path_join(fingerprint + ".wav")
	if FileAccess.file_exists(path):
		clip_ready.emit(id, path)
		return
	_stdio.store_line("CACHE\t%s\t%s\t%s" % [id, path, text.replace("\t", " ").replace("\n", " ")])
	_stdio.flush()


func _writable_clip_directory() -> String:
	if not _clip_directory.is_empty():
		return _clip_directory
	# Like saved preferences, cache must survive an unavailable AppData directory.
	# Probe a real write/read path before asking the child to render there.
	var candidates := [ProjectSettings.globalize_path(clip_cache_directory),
		OS.get_executable_path().get_base_dir().path_join(".a11y_voice_cache")]
	for folder in candidates:
		if DirAccess.make_dir_recursive_absolute(folder) != OK:
			continue
		var probe_path: String = String(folder).path_join("write_probe.tmp")
		var probe := FileAccess.open(probe_path, FileAccess.WRITE)
		if probe == null:
			continue
		probe.close()
		DirAccess.remove_absolute(probe_path)
		_clip_directory = folder
		return folder
	return ""


## Kept for diagnostics. Playback now uses Godot's Master/SFX buses exactly once,
## instead of bypassing mute or applying those gains twice to a rendered file.
func set_volume(value: int) -> void:
	_volume = clampi(value, 0, 100)


# ---------------------------------------------------------------- speaking
## Send an utterance. Returns false when the bridge is not running, so the caller
## can fall back to an earcon instead of silently losing the message.
func say(text: String, priority := 0) -> bool:
	if text.strip_edges().is_empty():
		return false
	if _bundled_mode:
		var bundled := A11yBundledSpeech.render(text, _bundled_locale)
		if bundled == null:
			# Not in the closed vocabulary: give up rather than invent words.
			return false
		_speaker.stream = bundled
		_speaker.play()
		_spoken_count += 1
		utterance_started.emit(bundled.get_length())
		return true
	if _stdio == null:
		return false
	# Tabs and newlines would break the line protocol.
	var safe := text.replace("\t", " ").replace("\n", " ").strip_edges()
	var folder := _writable_clip_directory()
	if folder.is_empty():
		return false
	_utterance_serial += 1
	_active_utterance = _utterance_serial
	# Bounded rolling scratch files: the player holds PCM in memory after loading.
	var path := folder.path_join("utterance_%d_%d.wav" % [OS.get_process_id(), _utterance_serial % 8])
	_stdio.store_line("SAY\t%d\t%s\t%d\t%s" % [priority, safe, _active_utterance, path])
	_stdio.flush()
	return true


func is_speaking_now() -> bool:
	return _speaker != null and _speaker.playing


func stop_speaking() -> void:
	# Late acknowledgements must not resurrect a cancelled line.
	_active_utterance = -1
	if _speaker != null:
		_speaker.stop()
	if _stdio == null:
		return
	_stdio.store_line("STOP")
	_stdio.flush()


func set_rate(new_rate: int) -> void:
	# Shipped clips are recorded at rate 0; the slider must not silently imply a
	# speed change that never happens.
	if _bundled_mode:
		rate = 0
		return
	rate = clampi(new_rate, -10, 10)
	# Rate is a constructor argument, so it needs a fresh process.
	if _stdio != null:
		restart()


func bundled_voice_name() -> String:
	return "内置中文语音" if L10n.locale == "zh_CN" else "内置英文语音"


## Explicitly choose the shipped narration: no child process, no system voices.
func use_bundled_voice() -> bool:
	stop()
	return _enable_bundled()


func preferred_voice(voice_preference := "") -> String:
	# Shipped narration is a single fixed voice of its own locale; never let a
	# hint-based substitution rewrite it into a system voice name.
	if _bundled_mode:
		return active_voice
	if not voice_preference.is_empty() and voice_preference == bundled_voice_name():
		return voice_preference
	if voices.is_empty():
		return ""
	if not voice_preference.is_empty() and voices.has(voice_preference):
		return voice_preference
	# The bridge reports names, not culture tags. Match common SAPI names without
	# changing its protocol, and fall back to any installed voice when unmatched.
	var hints: Array = {
		"zh_CN": ["chinese", "mandarin", "huihui", "yaoyao", "kangkang", "中文", "汉语"],
		"en": ["english", "david", "zira", "mark", "hazel", "george", "susan"],
		"ja": ["japanese", "haruka", "ichiro", "sayaka", "日本語"],
		"es": ["spanish", "helena", "sabina", "pablo", "laura", "español"],
		"ru": ["russian", "irina", "pavel", "русский"],
		"ko": ["korean", "heami", "한국어"],
	}.get(L10n.locale, [])
	for name in voices:
		var lower_name := name.to_lower()
		for hint in hints:
			if lower_name.contains(String(hint)):
				return name
	return voices[0]


func set_voice(voice: String) -> void:
	if voice == bundled_voice_name():
		if not _bundled_mode:
			use_bundled_voice()
		return
	if _bundled_mode:
		# Choosing a real desktop voice leaves shipped narration behind.
		_bundled_mode = false
		start()
		return
	var selected := preferred_voice(voice)
	if selected.is_empty() or selected == active_voice:
		return
	active_voice = selected
	if status == Status.READY:
		status_detail = active_voice
	if _stdio != null:
		restart()


func restart() -> void:
	stop()
	start()


func stop() -> void:
	stop_speaking()
	if _stdio == null:
		return
	_stdio.store_line("QUIT")
	_stdio.flush()
	_stdio = null
	if _pid > 0:
		# The child may still be tearing down; give it a moment, then insist.
		var deadline := _now() + 0.35
		while OS.is_process_running(_pid) and _now() < deadline:
			OS.delay_msec(10)
		if OS.is_process_running(_pid):
			OS.kill(_pid)
	_pid = -1
	if status == Status.READY:
		availability_changed.emit(true, detail())


func last_error() -> String:
	return tr(_last_error)


func _now() -> float:
	return float(Time.get_ticks_msec()) / 1000.0


func _exit_tree() -> void:
	stop()


## The engine's own TTS. NEVER used to speak on this platform -- see the class
## comment. Kept as a capability probe so the report can state what the engine
## claims, and so a future engine version with a working backend can be detected
## rather than assumed.
class GodotTts:
	static func available() -> bool:
		if not DisplayServer.has_method("tts_get_voices"):
			return false
		return DisplayServer.tts_get_voices().size() > 0

	static func voice_count() -> int:
		if not DisplayServer.has_method("tts_get_voices"):
			return -1
		return DisplayServer.tts_get_voices().size()

	## Whether it is SAFE to call `tts_speak`. Always false on Windows in this
	## engine build: the call aborts the process when the OneCore voice pack is
	## missing, which cannot be detected without calling it.
	static func safe_to_speak() -> bool:
		return OS.get_name() != "Windows"
