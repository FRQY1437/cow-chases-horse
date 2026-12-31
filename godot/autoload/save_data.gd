extends Node
## Persistent player data.
##
## The original game wrote a bare integer into `.res/high_score.txt` next to the
## executable, which fails on read-only installs and loses the file when the game
## is moved. Progress uses Godot's `user://` location and high records are also
## mirrored beside the packaged executable as a fallback. Audio preferences are
## likewise mirrored there so they survive when user-data storage is unavailable.

const PATH := "user://save.cfg"
const AUDIO_PATH := "user://audio.cfg"
## Accessibility preferences live in their OWN file, not in save.cfg.
##
## `save.cfg` is written by progress checkpoints every 10 s during a run and its
## `_cfg` instance is shared with them, so mixing accessibility in would make a
## mid-run checkpoint rewrite settings the player is editing on the pause screen.
## A separate file also means the two features can be added, removed or reset
## without disturbing records, audio or display preferences.
const ACCESSIBILITY_PATH := "user://accessibility.cfg"
const AUDIO_FALLBACK_FILENAME := "cow_chase_horse_audio.cfg"
const RECORDS_FALLBACK_FILENAME := "cow_chase_horse_records.cfg"
const ACCESSIBILITY_FALLBACK_FILENAME := "cow_chase_horse_accessibility.cfg"
const WINDOWED_STARTUP_MIGRATION_KEY := "windowed_startup_migration_done"
const DEFAULT_FULLSCREEN := false

# ---------------------------------------------------------------- accessibility
## Colour-blind presets. `OFF` is the shipped look and must stay byte-identical
## to the original palette, so disabling the feature restores the old rendering.
# IDs 1–3 are the values saved by earlier builds. Keep them stable.
enum Colorblind {
	OFF, DEUTERANOPIA, TRITANOPIA, HIGH_CONTRAST, PROTANOPIA,
	ACHROMATOPSIA, PROTANOMALY, DEUTERANOMALY, TRITANOMALY, LOW_SATURATION,
}
const COLORBLIND_LABELS := [
	"关闭", "绿色盲", "蓝色盲", "高对比度", "红色盲",
	"全色盲", "红色弱", "绿色弱", "蓝色弱", "全色弱",
]
const COLORBLIND_MENU_ORDER := [
	Colorblind.OFF, Colorblind.PROTANOPIA, Colorblind.DEUTERANOPIA,
	Colorblind.TRITANOPIA, Colorblind.ACHROMATOPSIA, Colorblind.PROTANOMALY,
	Colorblind.DEUTERANOMALY, Colorblind.TRITANOMALY, Colorblind.LOW_SATURATION,
	Colorblind.HIGH_CONTRAST,
]

## Screen-reader (视盲) mode. Independent of the colour-blind preset: the
## acceptance criteria require both to be selectable at the same time.
enum ScreenReader { OFF, ON }
const SCREEN_READER_LABELS := ["关闭", "开启"]

var colorblind_mode := Colorblind.OFF
var screen_reader_enabled := false
## Chosen speech rate, exposed so a player can slow the narration down.
var speech_rate := 0
## Chosen TTS voice name; empty means "pick the best available automatically".
var speech_voice := ""
## Earcons must never be the ONLY position cue (mono requirement). This keeps the
## speech channel authoritative and the tones supplementary.
var earcons_enabled := true
## Controller feedback is limited to actual hurt/death and their test previews.
var haptics_enabled := true
var haptics_strength := 0.5
## Retired action-rumble preference. Keep legacy callers/saves compatible, but
## ignore every assignment without changing the master switch or strength.
var a11y_haptics_enabled := false:
	set(_enabled):
		a11y_haptics_enabled = false

var best_score := 0
var best_distance_meters := 0
var runs_played := 0
var total_distance := 0.0
## Hardcore is progression, not a setting: it unlocks only after a complete casual clear.
var hardcore_unlocked := false
var _planet_dialogue_orbits: Dictionary = {}
var muted := false # Compatibility mirror for saves from the old mute-only setting.
var master_volume := 0.75
var music_volume := 1.0
var sfx_volume := 1.0
## The speaker button's own mute, kept SEPARATE from `master_volume`. Zeroing the
## slider would destroy the level the player had chosen, so muting here remembers
## that level in `volume_before_mute` and restores it on unmute.
var output_muted := false
var volume_before_mute := 0.75
var fullscreen := DEFAULT_FULLSCREEN
var resolution_index := 0 # Active mode's option index, retained for callers/tests.
var fullscreen_resolution_index := 0
var windowed_resolution_index := 0
var auto_pause_on_focus_loss := true

const FULLSCREEN_RESOLUTIONS: Array[Vector2i] = [
	# Keep the original first four indices stable for existing save files.
	Vector2i(-1, -1), # Current display resolution, borderless fullscreen.
	Vector2i(1280, 720),
	Vector2i(1600, 900),
	Vector2i(1920, 1080),
	# Additional 4:3, 16:10, Full HD, QHD, ultrawide, and 4K UHD modes.
	Vector2i(1024, 768),
	Vector2i(1280, 800),
	Vector2i(1366, 768),
	Vector2i(1440, 900),
	Vector2i(1680, 1050),
	Vector2i(1920, 1200),
	Vector2i(2560, 1080),
	Vector2i(2560, 1440),
	Vector2i(2560, 1600),
	Vector2i(3440, 1440),
	Vector2i(3840, 2160),
]
const WINDOWED_RESOLUTIONS: Array[Vector2i] = [
	# Keep the original first four indices stable for existing save files.
	Vector2i(800, 600),
	Vector2i(1024, 768),
	Vector2i(1280, 720),
	Vector2i(1600, 900),
	# Window size is clamped to the selected monitor's usable desktop area.
	Vector2i(1280, 800),
	Vector2i(1366, 768),
	Vector2i(1440, 900),
	Vector2i(1680, 1050),
	Vector2i(1920, 1080),
	Vector2i(1920, 1200),
	Vector2i(2560, 1080),
	Vector2i(2560, 1440),
	Vector2i(2560, 1600),
	Vector2i(3440, 1440),
	Vector2i(3840, 2160),
]

var persistence_path := PATH
var audio_persistence_path := AUDIO_PATH
var accessibility_persistence_path := ACCESSIBILITY_PATH
var audio_fallback_persistence_path := ""
var records_fallback_persistence_path := ""
var accessibility_fallback_persistence_path := ""
var _cfg := ConfigFile.new()
var _audio_cfg := ConfigFile.new()
var _fallback_audio_cfg := ConfigFile.new()
var _records_fallback_cfg := ConfigFile.new()
var _accessibility_cfg := ConfigFile.new()
var _fallback_accessibility_cfg := ConfigFile.new()
var _audio_revision := 0
var _accessibility_revision := 0
var _save_pending := false
var _progress_dirty := false
var _last_progress_save_msec := -1
var _run_start_best_score := 0
var _run_start_best_distance_meters := 0
const PROGRESS_SAVE_INTERVAL_MSEC := 10_000


func _ready() -> void:
	var executable := OS.get_executable_path()
	if executable.get_file().to_lower() == "cow_chase_horse_godot.exe":
		if audio_fallback_persistence_path.is_empty():
			audio_fallback_persistence_path = executable.get_base_dir().path_join(
				AUDIO_FALLBACK_FILENAME)
		if records_fallback_persistence_path.is_empty():
			records_fallback_persistence_path = executable.get_base_dir().path_join(
				RECORDS_FALLBACK_FILENAME)
		if accessibility_fallback_persistence_path.is_empty():
			accessibility_fallback_persistence_path = executable.get_base_dir().path_join(
				ACCESSIBILITY_FALLBACK_FILENAME)
	load_data()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST \
			and (_save_pending or _progress_dirty):
		save_data()


func _exit_tree() -> void:
	# Retry an unsuccessful immediate save or any active-run checkpoint on shutdown.
	if _save_pending or _progress_dirty:
		save_data()


func load_data() -> void:
	# Reload into fresh ConfigFiles so a prior in-memory value cannot mask a failed
	# write or a stale on-disk music level.
	_cfg = ConfigFile.new()
	_audio_cfg = ConfigFile.new()
	_fallback_audio_cfg = ConfigFile.new()
	_records_fallback_cfg = ConfigFile.new()
	_accessibility_cfg = ConfigFile.new()
	_fallback_accessibility_cfg = ConfigFile.new()
	var has_saved_config := _cfg.load(persistence_path) == OK
	var has_audio_config := _audio_cfg.load(audio_persistence_path) == OK
	var has_accessibility_config := _accessibility_cfg.load(
		accessibility_persistence_path) == OK
	var has_records_fallback := false
	if not records_fallback_persistence_path.is_empty():
		has_records_fallback = _records_fallback_cfg.load(
			records_fallback_persistence_path) == OK
	var has_fallback_audio := false
	if not audio_fallback_persistence_path.is_empty():
		has_fallback_audio = _fallback_audio_cfg.load(
			audio_fallback_persistence_path) == OK
	var has_fallback_accessibility := false
	if not accessibility_fallback_persistence_path.is_empty():
		has_fallback_accessibility = _fallback_accessibility_cfg.load(
			accessibility_fallback_persistence_path) == OK
	var primary_revision := int(_audio_cfg.get_value("audio", "revision", 0))
	var fallback_revision := int(_fallback_audio_cfg.get_value("audio", "revision", 0))
	if has_fallback_audio and (not has_audio_config \
			or fallback_revision > primary_revision):
		_audio_cfg = _fallback_audio_cfg
		has_audio_config = true
	_audio_revision = maxi(primary_revision, fallback_revision)
	var primary_accessibility_revision := int(_accessibility_cfg.get_value(
		"accessibility", "revision", 0))
	var fallback_accessibility_revision := int(_fallback_accessibility_cfg.get_value(
		"accessibility", "revision", 0))
	if has_fallback_accessibility and (not has_accessibility_config \
			or fallback_accessibility_revision > primary_accessibility_revision):
		_accessibility_cfg = _fallback_accessibility_cfg
		has_accessibility_config = true
	_accessibility_revision = maxi(primary_accessibility_revision,
		fallback_accessibility_revision)
	var migrate_startup_to_windowed := not bool(_cfg.get_value("display",
		WINDOWED_STARTUP_MIGRATION_KEY, false))
	if has_saved_config:
		best_score = int(_cfg.get_value("progress", "best_score", 0))
		best_distance_meters = int(_cfg.get_value("progress",
			"best_distance_meters", 0))
		runs_played = int(_cfg.get_value("progress", "runs_played", 0))
		total_distance = float(_cfg.get_value("progress", "total_distance", 0.0))
		hardcore_unlocked = bool(_cfg.get_value("challenge", "hardcore_unlocked", false))
		muted = bool(_cfg.get_value("audio", "muted", false))
	else:
		best_score = 0
		best_distance_meters = 0
		runs_played = 0
		total_distance = 0.0
		hardcore_unlocked = false
		muted = false
	if has_records_fallback:
		best_score = maxi(best_score, int(_records_fallback_cfg.get_value(
			"records", "best_score", 0)))
		best_distance_meters = maxi(best_distance_meters, int(
			_records_fallback_cfg.get_value("records", "best_distance_meters", 0)))
		hardcore_unlocked = hardcore_unlocked or bool(_records_fallback_cfg.get_value(
			"challenge", "hardcore_unlocked", false))
	_planet_dialogue_orbits.clear()
	_load_planet_dialogues(_cfg)
	_load_planet_dialogues(_records_fallback_cfg)
	if not _planet_dialogue_orbits.has(CactusDialogue.STRANGER):
		_planet_dialogue_orbits.erase(CactusDialogue.FOLLOW_UP)
	master_volume = clampf(float(_audio_cfg.get_value("audio", "master_volume",
		_cfg.get_value("audio", "master_volume", 0.0 if muted else 0.75))),
		0.0, 1.0)
	music_volume = clampf(float(_audio_cfg.get_value("audio", "music_volume",
		_cfg.get_value("audio", "music_volume", 1.0))), 0.0, 1.0)
	sfx_volume = clampf(float(_audio_cfg.get_value("audio", "sfx_volume",
		_cfg.get_value("audio", "sfx_volume", 1.0))), 0.0, 1.0)
	muted = master_volume <= 0.001
	# The speaker button's mute is persistent in its own right. An old save has no
	# key for it, in which case the legacy "master at zero" state is the intent.
	output_muted = bool(_audio_cfg.get_value("audio", "output_muted", muted))
	volume_before_mute = clampf(float(_audio_cfg.get_value("audio",
		"volume_before_mute", master_volume if master_volume > 0.001 else 0.75)),
		0.0, 1.0)
	# A remembered level of zero would make "unmute" a no-op, so fall back to a
	# level the player can actually hear.
	if volume_before_mute <= 0.001:
		volume_before_mute = 0.75
	# Per-channel mutes. An older save has no keys for them: the channel is then
	# simply unmuted, because the legacy build had no way to silence one channel on
	# its own and inventing a mute would contradict the saved slider levels.
	music_muted = bool(_audio_cfg.get_value("audio", "music_muted", false))
	sfx_muted = bool(_audio_cfg.get_value("audio", "sfx_muted", false))
	master_muted = output_muted
	music_volume_before_mute = clampf(float(_audio_cfg.get_value("audio",
		"music_volume_before_mute", music_volume if music_volume > 0.001 else 1.0)),
		0.0, 1.0)
	sfx_volume_before_mute = clampf(float(_audio_cfg.get_value("audio",
		"sfx_volume_before_mute", sfx_volume if sfx_volume > 0.001 else 1.0)),
		0.0, 1.0)
	# Same anti-no-op rule as the master: restoring must always be audible.
	if music_volume_before_mute <= 0.001:
		music_volume_before_mute = 1.0
	if sfx_volume_before_mute <= 0.001:
		sfx_volume_before_mute = 1.0
	fullscreen = bool(_cfg.get_value("display", "fullscreen", DEFAULT_FULLSCREEN))
	# On upgrade, change the old implicit fullscreen default to windowed once.
	# Later explicit user choices (including fullscreen) remain persistent.
	if migrate_startup_to_windowed:
		fullscreen = false
	var legacy_resolution := int(_cfg.get_value("display", "resolution_index", 0))
	fullscreen_resolution_index = clampi(int(_cfg.get_value("display",
		"fullscreen_resolution_index", legacy_resolution)), 0,
		FULLSCREEN_RESOLUTIONS.size() - 1)
	windowed_resolution_index = clampi(int(_cfg.get_value("display",
		"windowed_resolution_index", 0)), 0, WINDOWED_RESOLUTIONS.size() - 1)
	resolution_index = fullscreen_resolution_index if fullscreen else windowed_resolution_index
	auto_pause_on_focus_loss = bool(_cfg.get_value("gameplay",
		"auto_pause_on_focus_loss", true))
	# Accessibility is read from its own ConfigFile. An absent file simply means
	# both features are off, which is the shipped default.
	colorblind_mode = clampi(int(_accessibility_cfg.get_value("accessibility",
		"colorblind_mode", Colorblind.OFF)), Colorblind.OFF, COLORBLIND_LABELS.size() - 1)
	screen_reader_enabled = bool(_accessibility_cfg.get_value("accessibility",
		"screen_reader_enabled", false))
	speech_rate = clampi(int(_accessibility_cfg.get_value("accessibility",
		"speech_rate", 0)), -10, 10)
	speech_voice = String(_accessibility_cfg.get_value("accessibility",
		"speech_voice", ""))
	earcons_enabled = bool(_accessibility_cfg.get_value("accessibility",
		"earcons_enabled", true))
	haptics_enabled = bool(_accessibility_cfg.get_value("accessibility", "haptics_enabled", true))
	haptics_strength = clampf(float(_accessibility_cfg.get_value("accessibility", "haptics_strength", 0.5)), 0.0, 1.0)
	# Read the legacy key for compatibility; the retired property's setter ignores it.
	a11y_haptics_enabled = bool(_accessibility_cfg.get_value("accessibility", "a11y_haptics_enabled", false))
	if is_instance_valid(Audio):
		Audio.set_master_volume(effective_master_volume())
		Audio.set_music_volume(music_volume)
		Audio.set_sfx_volume(sfx_volume)
	apply_resolution()
	if is_instance_valid(A11y):
		A11y.apply_persisted_settings()
	if migrate_startup_to_windowed or not has_audio_config:
		save_data()
	_run_start_best_score = best_score
	_run_start_best_distance_meters = best_distance_meters


func save_data() -> void:
	_save_pending = true
	_cfg.set_value("progress", "best_score", best_score)
	_cfg.set_value("progress", "best_distance_meters", best_distance_meters)
	_cfg.set_value("progress", "runs_played", runs_played)
	_cfg.set_value("progress", "total_distance", total_distance)
	_cfg.set_value("challenge", "hardcore_unlocked", hardcore_unlocked)
	_cfg.set_value("planet", "dialogue_orbits", _planet_dialogue_orbits)
	_cfg.set_value("audio", "muted", muted)
	_cfg.set_value("audio", "master_volume", master_volume)
	_cfg.set_value("audio", "music_volume", music_volume)
	_cfg.set_value("audio", "sfx_volume", sfx_volume)
	_cfg.set_value("display", "fullscreen", fullscreen)
	_cfg.set_value("display", "resolution_index", resolution_index)
	_cfg.set_value("display", "fullscreen_resolution_index", fullscreen_resolution_index)
	_cfg.set_value("display", "windowed_resolution_index", windowed_resolution_index)
	_cfg.set_value("display", WINDOWED_STARTUP_MIGRATION_KEY, true)
	_cfg.set_value("gameplay", "auto_pause_on_focus_loss", auto_pause_on_focus_loss)
	_audio_revision = maxi(_audio_revision + 1,
		int(Time.get_unix_time_from_system() * 1000.0))
	for audio_config in [_audio_cfg, _fallback_audio_cfg]:
		audio_config.set_value("audio", "master_volume", master_volume)
		audio_config.set_value("audio", "music_volume", music_volume)
		audio_config.set_value("audio", "sfx_volume", sfx_volume)
		audio_config.set_value("audio", "output_muted", output_muted)
		audio_config.set_value("audio", "volume_before_mute", volume_before_mute)
		audio_config.set_value("audio", "music_muted", music_muted)
		audio_config.set_value("audio", "sfx_muted", sfx_muted)
		audio_config.set_value("audio", "music_volume_before_mute",
			music_volume_before_mute)
		audio_config.set_value("audio", "sfx_volume_before_mute",
			sfx_volume_before_mute)
		audio_config.set_value("audio", "revision", _audio_revision)
	var save_error := _cfg.save(persistence_path)
	var records_fallback_error := _save_records_fallback()
	_last_progress_save_msec = Time.get_ticks_msec()
	if save_error == OK or records_fallback_error == OK:
		_progress_dirty = false
	var audio_save_error := _audio_cfg.save(audio_persistence_path)
	var fallback_save_error := ERR_UNAVAILABLE
	if not audio_fallback_persistence_path.is_empty():
		fallback_save_error = _fallback_audio_cfg.save(
			audio_fallback_persistence_path)
	var audio_saved := audio_save_error == OK or fallback_save_error == OK
	if save_error == OK and audio_saved:
		_save_pending = false
	else:
		var warning_format := "Could not save settings (main %s: %d, records fallback %s: %d, audio %s: %d, audio fallback %s: %d); "
		var warning := warning_format % [persistence_path, save_error,
			records_fallback_persistence_path, records_fallback_error,
			audio_persistence_path, audio_save_error,
			audio_fallback_persistence_path, fallback_save_error]
		push_warning(warning + "will retry on close")


## Accessibility is persisted by itself. Kept out of `save_data()` so that a
## mid-run progress checkpoint can never rewrite the player's accessibility
## choices, and so a failure to write one file cannot lose the other.
func save_accessibility() -> void:
	_accessibility_revision = maxi(_accessibility_revision + 1,
		int(Time.get_unix_time_from_system() * 1000.0))
	for config in [_accessibility_cfg, _fallback_accessibility_cfg]:
		config.set_value("accessibility", "colorblind_mode", colorblind_mode)
		config.set_value("accessibility", "screen_reader_enabled",
			screen_reader_enabled)
		config.set_value("accessibility", "speech_rate", speech_rate)
		config.set_value("accessibility", "speech_voice", speech_voice)
		config.set_value("accessibility", "earcons_enabled", earcons_enabled)
		config.set_value("accessibility", "haptics_enabled", haptics_enabled)
		config.set_value("accessibility", "haptics_strength", haptics_strength)
		config.set_value("accessibility", "a11y_haptics_enabled", a11y_haptics_enabled)
		config.set_value("accessibility", "revision", _accessibility_revision)
	var primary_error := _accessibility_cfg.save(accessibility_persistence_path)
	var fallback_error := ERR_UNAVAILABLE
	if not accessibility_fallback_persistence_path.is_empty():
		fallback_error = _fallback_accessibility_cfg.save(
			accessibility_fallback_persistence_path)
	if primary_error != OK and fallback_error != OK:
		push_warning("Could not save accessibility settings (%s: %d, %s: %d)"
			% [accessibility_persistence_path, primary_error,
				accessibility_fallback_persistence_path, fallback_error])


func set_colorblind_mode(mode: int) -> void:
	colorblind_mode = clampi(mode, Colorblind.OFF, COLORBLIND_LABELS.size() - 1)
	if is_instance_valid(A11y):
		A11y.on_colorblind_changed()
	save_accessibility()


func set_screen_reader_enabled(enabled: bool) -> void:
	screen_reader_enabled = enabled
	if is_instance_valid(A11y):
		A11y.on_screen_reader_changed()
	save_accessibility()


func set_speech_rate(rate: int) -> void:
	speech_rate = clampi(rate, -10, 10)
	if is_instance_valid(A11y):
		A11y.on_speech_settings_changed()
	save_accessibility()


func set_speech_voice(voice: String) -> void:
	speech_voice = voice
	if is_instance_valid(A11y):
		A11y.on_speech_settings_changed()
	save_accessibility()


func set_earcons_enabled(enabled: bool) -> void:
	earcons_enabled = enabled
	if is_instance_valid(A11y):
		A11y.on_earcons_changed()
	save_accessibility()


func set_haptics_enabled(enabled: bool) -> void:
	haptics_enabled = enabled
	if not enabled and is_instance_valid(Haptics):
		Haptics.stop_all()
	save_accessibility()


func set_haptics_strength(strength: float) -> void:
	haptics_strength = clampf(strength, 0.0, 1.0)
	if is_instance_valid(Haptics):
		Haptics.stop_all()
	save_accessibility()


func set_a11y_haptics_enabled(_enabled: bool) -> void:
	a11y_haptics_enabled = false
	# Retired guidance must not interrupt a real hurt/death pulse.
	save_accessibility()


func _save_records_fallback() -> Error:
	if records_fallback_persistence_path.is_empty():
		return ERR_UNAVAILABLE
	_records_fallback_cfg.set_value("records", "best_score", best_score)
	_records_fallback_cfg.set_value("records", "best_distance_meters",
		best_distance_meters)
	_records_fallback_cfg.set_value("challenge", "hardcore_unlocked", hardcore_unlocked)
	_records_fallback_cfg.set_value("planet", "dialogue_orbits", _planet_dialogue_orbits)
	return _records_fallback_cfg.save(records_fallback_persistence_path)


## Lightweight checkpoint for the run loop: persist progress only, not audio/display
## preferences. The normal full save still runs on results and on window close.
func _save_progress_checkpoint() -> void:
	_cfg.set_value("progress", "best_score", best_score)
	_cfg.set_value("progress", "best_distance_meters", best_distance_meters)
	_cfg.set_value("progress", "runs_played", runs_played)
	_cfg.set_value("progress", "total_distance", total_distance)
	_cfg.set_value("challenge", "hardcore_unlocked", hardcore_unlocked)
	_cfg.set_value("planet", "dialogue_orbits", _planet_dialogue_orbits)
	var main_error := _cfg.save(persistence_path)
	var fallback_error := _save_records_fallback()
	_last_progress_save_msec = Time.get_ticks_msec()
	if main_error == OK or fallback_error == OK:
		_progress_dirty = false
	else:
		push_warning("Could not checkpoint high score/meters; will retry on next checkpoint or close")


func _load_planet_dialogues(config: ConfigFile) -> void:
	var stored: Variant = config.get_value("planet", "dialogue_orbits", {})
	if not stored is Dictionary:
		return
	for id in stored:
		var seed_value: Variant = stored[id]
		if id is int and CactusDialogue.is_valid(id) and seed_value is int and seed_value >= 0 \
				and not _planet_dialogue_orbits.has(id):
			_planet_dialogue_orbits[id] = seed_value


func planet_dialogue_orbits() -> Dictionary:
	return _planet_dialogue_orbits.duplicate()


func has_planet_dialogue(id: int) -> bool:
	return _planet_dialogue_orbits.has(id)


func unlock_planet_dialogue(id: int) -> void:
	if not CactusDialogue.is_valid(id) or has_planet_dialogue(id):
		return
	if id == CactusDialogue.FOLLOW_UP and not has_planet_dialogue(CactusDialogue.STRANGER):
		return
	_planet_dialogue_orbits[id] = randi()
	_progress_dirty = true
	_save_progress_checkpoint()


func set_master_volume(value: float) -> void:
	master_volume = clampf(value, 0.0, 1.0)
	muted = master_volume <= 0.001
	# Moving the slider to a real level is an unmute: otherwise the player would
	# drag the slider up and still hear nothing, with the speaker icon lying to them.
	if master_volume > 0.001:
		output_muted = false
		volume_before_mute = master_volume
	_apply_output_volume()
	save_data()


## The volume that actually reaches the audio buses: the slider level, silenced
## while the speaker button is muted. Kept as ONE place so the slider, the mute
## button and the load path cannot disagree about what is audible.
func effective_master_volume() -> float:
	return 0.0 if output_muted else master_volume


func _apply_output_volume() -> void:
	if not is_instance_valid(Audio):
		return
	Audio.set_master_volume(effective_master_volume())
	Audio.set_music_volume(effective_music_volume())
	Audio.set_sfx_volume(effective_sfx_volume())


## Speaker button: mute or restore. The chosen level is remembered rather than
## zeroed, so unmuting returns the player to the volume they had set.
func toggle_output_muted() -> bool:
	if output_muted:
		output_muted = false
		if master_volume <= 0.001:
			master_volume = clampf(volume_before_mute, 0.0, 1.0)
			muted = master_volume <= 0.001
	else:
		if master_volume > 0.001:
			volume_before_mute = master_volume
		output_muted = true
	_apply_output_volume()
	save_data()
	return output_muted


## Explicit setter, used by tests and by the load path to restore an exact state.
func set_output_muted(value: bool) -> void:
	if value == output_muted:
		return
	toggle_output_muted()


func set_music_volume(value: float) -> void:
	music_volume = clampf(value, 0.0, 1.0)
	# A real level on the slider is itself an unmute for that channel, exactly like
	# the master row: otherwise the player drags it up, hears nothing, and the
	# speaker icon is lying about the state.
	if music_volume > 0.001:
		music_muted = false
		music_volume_before_mute = music_volume
	_apply_output_volume()
	save_data()


func set_sfx_volume(value: float) -> void:
	sfx_volume = clampf(value, 0.0, 1.0)
	if sfx_volume > 0.001:
		sfx_muted = false
		sfx_volume_before_mute = sfx_volume
	_apply_output_volume()
	save_data()


# ------------------------------------------------------------ per-channel mute
## THREE independent mutes, one per audio row, each remembering the level it
## silenced so restoring returns the player to exactly the volume they had set.
##
## They are deliberately separate from `output_muted`: the master speaker must be
## able to silence the whole game without also flipping the music and effects
## buttons (which would lose the distinction between "this channel is off" and
## "everything is off"), and a channel mute must not be able to un-mute the master.
##
## The audible value is always `slider level`, gated by the channel's own mute and
## by the master mute -- see `effective_*_volume()`, the single place that decides.
var master_muted := false
var music_muted := false
var sfx_muted := false
var music_volume_before_mute := 1.0
var sfx_volume_before_mute := 1.0


## Mute or restore ONE channel. Returns the new muted state.
func toggle_channel_muted(channel: String) -> bool:
	match channel:
		"master":
			return _toggle_master_muted()
		"music":
			if music_muted:
				music_muted = false
				if music_volume <= 0.001:
					music_volume = clampf(music_volume_before_mute, 0.0, 1.0)
			else:
				if music_volume > 0.001:
					music_volume_before_mute = music_volume
				music_muted = true
		"sfx":
			if sfx_muted:
				sfx_muted = false
				if sfx_volume <= 0.001:
					sfx_volume = clampf(sfx_volume_before_mute, 0.0, 1.0)
			else:
				if sfx_volume > 0.001:
					sfx_volume_before_mute = sfx_volume
				sfx_muted = true
		_:
			return false
	_apply_output_volume()
	save_data()
	return channel_muted(channel)


## The master row keeps using the ORIGINAL `output_muted` latch, so existing saves
## and the shipped speaker behave identically; `master_muted` mirrors it for the
## unified per-channel query below.
func _toggle_master_muted() -> bool:
	toggle_output_muted()
	master_muted = output_muted
	return master_muted


func channel_muted(channel: String) -> bool:
	match channel:
		"master":
			return output_muted
		"music":
			return music_muted
		"sfx":
			return sfx_muted
	return false


func set_channel_muted(channel: String, muted_now: bool) -> void:
	if channel_muted(channel) == muted_now:
		return
	toggle_channel_muted(channel)


## What each bus is actually set to. ONE place resolves slider levels against the
## three mutes, so a channel button, the master button and the sliders can never
## disagree about what is audible.
func effective_music_volume() -> float:
	return 0.0 if music_muted else music_volume


func effective_sfx_volume() -> float:
	return 0.0 if sfx_muted else sfx_volume


func set_window_mode(use_fullscreen: bool) -> void:
	fullscreen = use_fullscreen
	resolution_index = fullscreen_resolution_index if fullscreen else windowed_resolution_index
	apply_resolution()
	save_data()


func set_resolution(index: int) -> void:
	if fullscreen:
		fullscreen_resolution_index = clampi(index, 0, FULLSCREEN_RESOLUTIONS.size() - 1)
		resolution_index = fullscreen_resolution_index
	else:
		windowed_resolution_index = clampi(index, 0, WINDOWED_RESOLUTIONS.size() - 1)
		resolution_index = windowed_resolution_index
	apply_resolution()
	save_data()


func resolution_choices() -> Array[Vector2i]:
	return FULLSCREEN_RESOLUTIONS if fullscreen else WINDOWED_RESOLUTIONS


func set_auto_pause(enabled: bool) -> void:
	auto_pause_on_focus_loss = enabled
	save_data()


## Unlock progression is monotonic during normal play and is saved immediately so
## a quit from the victory results cannot lose access to Hardcore.
func unlock_hardcore() -> bool:
	if hardcore_unlocked:
		return false
	hardcore_unlocked = true
	save_data()
	return true


func apply_resolution() -> void:
	if DisplayServer.get_name() == "headless":
		return
	if fullscreen:
		var full_screen := DisplayServer.window_get_current_screen()
		var full_bounds := DisplayServer.screen_get_size(full_screen)
		var requested := FULLSCREEN_RESOLUTIONS[fullscreen_resolution_index]
		if requested.x < 0:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
			return
		var actual_full := Vector2i(mini(requested.x, full_bounds.x),
			mini(requested.y, full_bounds.y))
		# Custom resolutions use exclusive fullscreen, never a bordered window.
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_size(actual_full)
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN)
		return

	# Return to the desktop mode first so usable-area limits reflect the monitor's
	# native size, not the previous exclusive-fullscreen resolution.
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	var screen := DisplayServer.window_get_current_screen()
	var usable := DisplayServer.screen_get_usable_rect(screen)
	var requested_window := WINDOWED_RESOLUTIONS[windowed_resolution_index]
	var actual_window := Vector2i(mini(requested_window.x, usable.size.x),
		mini(requested_window.y, usable.size.y))
	DisplayServer.window_set_size(actual_window)
	DisplayServer.window_set_position(usable.position + (usable.size - actual_window) / 2)


func begin_run() -> void:
	_run_start_best_score = best_score
	_run_start_best_distance_meters = best_distance_meters


## Update record values during play and checkpoint every 10 seconds. A normal
## window close forces a final write, without stalling gameplay each second.
func update_run_records(score: int, distance: float, force_save := false) -> void:
	var changed := false
	var safe_score := maxi(score, 0)
	var distance_meters := int(floor(maxf(distance, 0.0)
		/ RoadModules.PIXELS_PER_METER))
	if safe_score > best_score:
		best_score = safe_score
		changed = true
	if distance_meters > best_distance_meters:
		best_distance_meters = distance_meters
		changed = true
	if changed:
		_progress_dirty = true
		Events.records_changed.emit(best_score, best_distance_meters)
	var now := Time.get_ticks_msec()
	if force_save:
		save_data()
	elif _progress_dirty and (_last_progress_save_msec < 0
			or now - _last_progress_save_msec >= PROGRESS_SAVE_INTERVAL_MSEC):
		_save_progress_checkpoint()


## Returns true when this run set a new score record.
func submit_run(score: int, distance: float) -> bool:
	var is_best := score > _run_start_best_score
	runs_played += 1
	total_distance += maxf(distance, 0.0)
	update_run_records(score, distance)
	save_data()
	_run_start_best_score = best_score
	_run_start_best_distance_meters = best_distance_meters
	return is_best


func reset_progress() -> void:
	best_score = 0
	best_distance_meters = 0
	runs_played = 0
	total_distance = 0.0
	hardcore_unlocked = false
	save_data()
	Events.records_changed.emit(best_score, best_distance_meters)
