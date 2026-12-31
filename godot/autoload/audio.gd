extends Node
## Audio manager: one music player plus a small pool of SFX players.
##
## Replaces the original game's SoundManager (which hand-rolled silent-sound
## fallbacks); here missing streams are simply no-ops, and volume is applied
## through AudioServer buses so it can be changed at runtime.

const SFX_POOL := 8
const MUSIC_FADE := 0.6 # Pause duck/unduck only; track changes are much shorter.
const MUSIC_VOLUME_DB := -12.0
const MUSIC_SWITCH_FADE_OUT := 0.10
const MUSIC_SWITCH_FADE_IN := 0.12

## The goose's roar. Synthesised rather than shipped, for the same reason the
## accessibility earcons are (`a11y_earcons.gd`): the cue stays auditable in one
## file and adds no binary asset. It is a descending saw with a noise rasp, which
## is what makes it read as a bird's honk instead of a musical note.
##
## It is deliberately a NEW name (`honk`) and not a revival of the removed shout
## cue: the 1900 m story beat now has an explicit audible anchor for the input
## lock's release, and nothing else in the game plays this.
const HONK_MIX_RATE := 22050
const HONK_SECONDS := 0.42
const HONK_F_START := 430.0
const HONK_F_END := 190.0

var _music: AudioStreamPlayer
var _sfx: Array[AudioStreamPlayer] = []
var _sfx_index := 0
var _cue_focus := false
var _sfx_base_levels: Dictionary = {}

## Only ordinary game sounds are softened; cue/voice players retain their own level.
func set_cue_focus(active: bool) -> void:
	if _cue_focus == active:
		return
	_cue_focus = active
	for player in _sfx:
		player.volume_db = float(_sfx_base_levels.get(player.get_instance_id(), 0.0)) + (-12.0 if active else 0.0)
	if _wind != null:
		_wind.volume_db = WIND_VOLUME_DB + (-12.0 if active else 0.0)

var _streams := {
	"jump": preload("res://assets/audio/jump.wav"),
	"land": preload("res://assets/audio/land.wav"),
	"charge": preload("res://assets/audio/charge.wav"),
}
## Populated in `_ready()` from `_build_honk()`. Kept out of `_streams` so that
## dictionary stays a literal catalog of shipped files, and so nothing can preload
## a generated stream before the class is ready.
var _honk_stream: AudioStreamWAV


## Render the goose's roar: a descending saw with an amplitude rasp and a noise
## layer, MONO like every other generated cue in this project.
func _build_honk() -> AudioStreamWAV:
	var frames := int(round(HONK_SECONDS * HONK_MIX_RATE)) + 240
	var data := PackedByteArray()
	data.resize(frames * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261007
	var phase := 0.0
	var total := float(frames)
	for i in frames:
		var t := float(i) / HONK_MIX_RATE
		var progress := float(i) / total
		var freq := lerpf(HONK_F_START, HONK_F_END, progress)
		phase += TAU * freq / HONK_MIX_RATE
		# Saw-ish body plus a rasp that deepens as the call falls away.
		var saw := fmod(phase, TAU) / PI - 1.0
		var tone := saw * 0.55 + sin(phase * 2.0) * 0.20
		var rasp := rng.randf_range(-1.0, 1.0) * (0.10 + 0.16 * progress)
		# Fast attack, gentle decay: a honk starts abruptly and tapers.
		var env := clampf(t / 0.012, 0.0, 1.0) * pow(1.0 - progress, 0.6)
		var value := (tone + rasp) * env
		data.encode_s16(i * 2, int(clampf(value, -1.0, 1.0) * 30000.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = HONK_MIX_RATE
	wav.stereo = false
	wav.data = data
	return wav## The 1900 m approach ambience. A DEDICATED looping player, not a music track:
## the road BGM is fully stopped by then, and folding wind into the music player
## would make an ambience able to fight the pause halt, the road fade and the Boss
## track switch that all own that player.
const WIND_VOLUME_DB := -16.0
var _wind: AudioStreamPlayer
# Keep _music and _music_stream available to existing settings regression probes.
# WAV import settings provide native forward loops; no finished-signal restarts.
var _music_stream: AudioStream
var _music_tracks: Dictionary = {}
## The Boss fight is scored by ONE theme from the goose impact to the rescue, so every
## combat stage resolves to the same track. Kept as a stage set (rather than dropping
## the argument) because the encounter's public contract and the packaged probes still
## speak in stages, and an out-of-range stage must stay a no-op exactly as before.
const NOMI_STAGES := [1, 2, 3]
var _music_target_track: StringName = &""
var _music_active_track: StringName = &""
var _music_change_serial := 0
var _music_level_change_serial := 0
var _music_switch_tween: Tween
var _music_level_tween: Tween
var _music_level_target_db := MUSIC_VOLUME_DB

# Independent level and transition envelopes prevent duck/unduck from fighting
# a track-switch tween over the player's volume_db property.
var _music_level_db := MUSIC_VOLUME_DB:
	set(value):
		_music_level_db = value
		_update_music_gain()
var _music_transition_gain := 1.0:
	set(value):
		_music_transition_gain = value
		_update_music_gain()

## A THIRD independent factor, for the accessibility speech channel only.
##
## Why not reuse `duck_music()`: that drives `_music_level_db`, which is the same
## value the game's own pause duck and the player's music slider resolve through.
## Narration dipping the music would then silently cancel a pause duck, and a
## pause unduck would cancel the narration dip. Folding a separate offset into the
## final gain leaves both existing behaviours exactly as they were.
const SPEECH_DUCK_DB := -6.0
var _speech_duck := false:
	set(value):
		if _speech_duck == value:
			return
		_speech_duck = value
		_update_music_gain()

## Authored road fade, a FOURTH independent factor and separate for the same reason
## as `_speech_duck`: the challenge road BGM ramps down across 1800->1900 m, and
## folding that into `_music_level_db` would let a pause duck/unduck silently cancel
## the authored fade (and the fade would cancel the pause duck). Multiplied into the
## switch gain, so it composes with track changes instead of fighting them.
var _road_fade_gain := 1.0:
	set(value):
		var clamped := clampf(value, 0.0, 1.0)
		if is_equal_approx(_road_fade_gain, clamped):
			return
		_road_fade_gain = clamped
		_update_music_gain()

## Menu/pause hold. The pause screen must leave the music COMPLETELY stopped, not
## merely quiet: a duck to -22 dB is still audible, and the player asked for silence.
## This HALTS the stream (`stream_paused`) as well as muting it, so there is no audio
## output at all while the game is paused, and clearing it resumes from the exact
## playback position rather than restarting the track.
##
## It is a separate latch from `_music_level_db` (duck) for the same reason the road
## fade and speech dip are separate: clearing the pause must not depend on, or
## clobber, whatever the pause screen's own settings are doing.
var _menu_halt := false
## Independent silence gates: narration/preview never rewrite the user's volume.
var _accessibility_halt := false
var _preview_halt := false
## The title screen shares the in-game `normal` track, so the accessibility music
## silence is gated on context: blind mode silences MUSIC DURING A RUN, but the
## TITLE (main menu) music keeps playing. `_title_mode` is set by the music entry
## points so a run starting or ending flips the gate correctly.
var _title_mode := false

func set_accessibility_halt(active: bool) -> void:
	_accessibility_halt = active
	# Blind mode FORCES the in-game music off. We pause the stream (not merely duck
	# it) and pin the gain to -80 dB in `_update_music_gain`, so no buffered audio
	# leaks through and nothing short of switching the mode off (or returning to the
	# title) can bring it back. Any stray `play()` from a track switch is re-paused
	# immediately by `_apply_music_halt`. The title screen is exempt (see `_title_mode`).
	_apply_music_halt()

func set_preview_halt(active: bool) -> void:
	_preview_halt = active
	_apply_music_halt()

func is_accessibility_halted() -> bool:
	return _accessibility_halt

## True when the accessibility force-off applies to the CURRENT context: blind mode is
## on and we are not on the title screen. The title is exempt so menu music keeps
## playing; everything else (road, Boss, countdown) must be completely silent.
func _accessibility_music_off() -> bool:
	return _accessibility_halt and not _title_mode


func _apply_music_halt() -> void:
	if _music != null:
		# The blind-mode halt is UNCONDITIONAL: it must not depend on `_music.playing`,
		# because halting before a `play()` (the normal order in `_start_music_track`)
		# would otherwise record `false` and let the following `play()` run audibly.
		# Nothing but switching the mode off or returning to the title can clear it.
		# `_start_music_track` additionally refuses to `play()` at all under this halt,
		# so both the stream state and the gain agree that there is no audio.
		_music.stream_paused = _menu_halt or _preview_halt or _accessibility_music_off()
	_update_music_gain()

var _pitch_jitter := {
	"jump": 0.06,
	"land": 0.10,
	"score": 0.05,
	"hit": 0.0,
	"button": 0.03,
	"charge": 0.0,
}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_ensure_bus("Music")
	_ensure_bus("SFX")
	for sound_name in ["hit", "score", "button"]:
		_streams[sound_name] = _load_optional_stream("res://assets/audio/%s.ogg" % sound_name)
	_music_stream = _load_optional_stream("res://assets/audio/music_normal.wav")
	_music_tracks = {
		&"normal": _music_stream,
		&"nomi": _load_optional_stream("res://assets/audio/music_nomi.wav"),
	}

	# Generated last, so it is available to `play_sfx` for the whole session but is
	# never depended on during preload.
	_honk_stream = _build_honk()
	_streams["honk"] = _honk_stream

	_music = AudioStreamPlayer.new()
	_music.stream = _music_stream
	_music.bus = "Music"
	_music.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_music)
	_update_music_gain()

	# Approach ambience runs on the SFX bus so the player's "music" slider does not
	# silence the wind, and on its own player so nothing else can suspend it.
	_wind = AudioStreamPlayer.new()
	_wind.stream = preload("res://assets/audio/wind_loop.wav")
	_wind.bus = "SFX"
	_wind.volume_db = WIND_VOLUME_DB
	_wind.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_wind)

	for i in SFX_POOL:
		var p := AudioStreamPlayer.new()
		p.bus = "SFX"
		add_child(p)
		_sfx.append(p)


func _load_optional_stream(path: String) -> AudioStream:
	if ResourceLoader.exists(path):
		return load(path) as AudioStream
	return null


func _ensure_bus(bus_name: String) -> int:
	var idx := AudioServer.get_bus_index(bus_name)
	if idx < 0:
		idx = AudioServer.bus_count
		AudioServer.add_bus(idx)
		AudioServer.set_bus_name(idx, bus_name)
	AudioServer.set_bus_send(idx, "Master")
	return idx


func play_sfx(name: StringName, volume_db := 0.0) -> void:
	if not _streams.has(name):
		return
	var stream: AudioStream = _streams[name]
	if stream == null:
		return
	var p := _sfx[_sfx_index]
	_sfx_index = (_sfx_index + 1) % SFX_POOL
	p.stream = stream
	_sfx_base_levels[p.get_instance_id()] = volume_db
	p.volume_db = volume_db + (-12.0 if _cue_focus else 0.0)
	var jitter: float = _pitch_jitter.get(name, 0.0)
	p.pitch_scale = 1.0 + randf_range(-jitter, jitter)
	p.play()


func play_music() -> void:
	# A run is in-game music, so it is NOT exempt from the blind-mode silence.
	_title_mode = false
	# Explicit normal selection, including when returning from a Boss run.
	_select_music(&"normal")
	# The title and a run share the `normal` track, so this call is often the
	# idempotent path that keeps the menu song playing straight through. That is
	# exactly where the blind-mode halt used to leak: no track change meant no
	# re-apply, and the menu BGM kept sounding for the whole run. Re-assert it here,
	# unconditionally, after the selection has settled.
	_apply_music_halt()


## The title screen plays the SAME track as a run, so the song a player hears in the
## menu keeps going -- same stream, same playback position -- the moment a run starts
## instead of restarting from zero. `_select_music` is idempotent, which is what makes
## that continuity true; this entry point exists to make the title's own bookkeeping
## explicit rather than to introduce a second track.
func play_title_music() -> void:
	# The title is exempt from the blind-mode music silence, so the main menu keeps
	# its music while a run does not. It must be set BEFORE selecting, so the gate in
	# `_apply_music_halt` reads the right context even when the track is idempotent.
	_title_mode = true
	# The pause state must be released BEFORE selecting, and not merely as tidiness:
	# a title reached from the pause menu inherits both the -22 dB pause duck and the
	# `stream_paused` halt, and the halt outlives `stop()`. Because the normal track
	# is often already the selected one, `_select_music` would then be idempotent and
	# return early, leaving the menu silent. Releasing the pause first makes the title
	# audible on every entry path (boot, results screen, pause menu, planet return).
	unduck_music()
	# A title reached from the challenge approach inherits the authored 1800->1900 m
	# road fade, which would otherwise start the menu song at a fraction of its volume.
	set_road_fade(1.0)
	_select_music(&"normal")
	# The title is exempt, so this clears any halt left over from a run (and keeps
	# the menu audible on the idempotent path where the track never changed).
	_apply_music_halt()


func play_nomi_music(phase: int) -> void:
	# The Boss fight is in-game music, so it is NOT exempt from the blind-mode silence.
	_title_mode = false
	# ONE track for the whole encounter: stages 1..3 all resolve to the same stream, so
	# a phase change never restarts, fades out or interrupts the music -- it keeps
	# playing straight through the transitions. `_select_music` is idempotent, which is
	# what makes that continuous playback true even across stage edges.
	#
	# Invalid phases leave the current request alone rather than guessing a track, as
	# before.
	if NOMI_STAGES.has(phase):
		_select_music(&"nomi")
	# Re-assert the halt after the selection: the Boss theme must stay silent under
	# blind mode even on the idempotent path where the same track is re-selected.
	_apply_music_halt()


func get_music_track() -> StringName:
	# The requested target is visible immediately, even during the short fade-out.
	return _music_target_track


func stop_music() -> void:
	# Music fully stopped is no longer a title context.
	_title_mode = false
	# Invalidate callbacks BEFORE killing a tween: old switches cannot revive BGM.
	_music_change_serial += 1
	_cancel_music_switch()
	_music_target_track = &""
	_music_active_track = &""
	_music.stop()
	_music_transition_gain = 1.0
	# Stopping is a clean slate: a later track must never inherit an authored fade
	# (the challenge road fade reaches 0 right before the Boss theme starts).
	_road_fade_gain = 1.0
	# ...nor inherit the pause HALT. `stream_paused` outlives `stop()`, so a track
	# started after a halt without clearing this would play silently for good.
	set_menu_halt(false)


func _select_music(track: StringName) -> void:
	if not _music_tracks.has(track):
		return
	# Repeated selections during playback OR a pending switch are idempotent.
	if track == _music_target_track \
			and (_music.playing or _music_switch_tween != null):
		return
	_music_target_track = track
	_music_change_serial += 1
	var serial := _music_change_serial
	_cancel_music_switch()
	if not _music.playing:
		_start_music_track(track, serial, false)
	elif track == _music_active_track:
		# A -> B -> A during fade-out keeps A's playback position, just recovers gain.
		_fade_music_switch_in(serial)
	else:
		_music_switch_tween = _new_music_tween()
		_music_switch_tween.tween_property(self, "_music_transition_gain", 0.0,
			MUSIC_SWITCH_FADE_OUT)
		_music_switch_tween.tween_callback(_commit_music_switch.bind(track, serial))


func _commit_music_switch(track: StringName, serial: int) -> void:
	if serial != _music_change_serial or track != _music_target_track:
		return
	_music_switch_tween = null
	_start_music_track(track, serial, true)


func _start_music_track(track: StringName, serial: int, fade_in: bool) -> void:
	if serial != _music_change_serial or track != _music_target_track:
		return
	# Stop before replacing the stream: exactly one player, never overlapping BGM.
	_music.stop()
	_music.stream = _music_tracks[track]
	_music_active_track = track
	# `stream_paused` survives `stop()`, so clear the previous menu pause before
	# starting the selected track. The accessibility gate is re-applied below.
	set_menu_halt(false)
	_music_transition_gain = 0.0 if fade_in else 1.0
	# The decisive guard: under the blind-mode force-off the stream is never started
	# at all. Merely pausing after `play()` leaves a window -- and on some paths the
	# re-pause was skipped entirely -- so the BGM leaked. Not starting it is airtight.
	if _accessibility_music_off():
		# Never started, so `stop()` already left `playing == false`; flag the halt
		# explicitly anyway so the stream state is unambiguous (stopped AND halted)
		# rather than a bare "never began" that reads the same as "finished".
		_music.stream_paused = true
	elif _music.stream != null:
		_music.play()
	_apply_music_halt()
	if fade_in and not _accessibility_music_off():
		_fade_music_switch_in(serial)


func _fade_music_switch_in(serial: int) -> void:
	_music_switch_tween = _new_music_tween()
	_music_switch_tween.tween_property(self, "_music_transition_gain", 1.0,
		MUSIC_SWITCH_FADE_IN)
	_music_switch_tween.tween_callback(_finish_music_switch.bind(serial))


func _finish_music_switch(serial: int) -> void:
	if serial == _music_change_serial:
		_music_switch_tween = null


func _cancel_music_switch() -> void:
	if _music_switch_tween != null:
		_music_switch_tween.kill()
		_music_switch_tween = null


func _new_music_tween() -> Tween:
	var tween := create_tween()
	tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tween.set_ignore_time_scale(true)
	return tween


func _update_music_gain() -> void:
	if _music == null:
		return
	var combined_transition := _music_transition_gain * _road_fade_gain
	var gain := -80.0 if combined_transition <= 0.0001 else \
		maxf(-80.0, _music_level_db + linear_to_db(combined_transition))
	if _speech_duck and gain > -80.0:
		# Relative dip, never an absolute level: the player's own volume and the
		# pause duck both survive underneath it.
		gain = maxf(-80.0, gain + SPEECH_DUCK_DB)
	# Blind mode pins the in-game gain to -80 dB (silent), but the TITLE screen keeps
	# its music, so the accessibility backstop is skipped while `_title_mode` is set.
	_music.volume_db = -80.0 if _accessibility_music_off() or _preview_halt else gain


## Full stop for menu/pause states. Idempotent. Uses `stream_paused` (halt) rather
## than `stop()`, so resuming continues the same track at the same position instead
## of restarting it, and the current selection is deliberately preserved for the
## tests and for a resume that immediately undoes the halt.
func set_menu_halt(active: bool) -> void:
	_menu_halt = active
	# Reassert after stop/play and track switches; no caller can clear the other gates.
	_apply_music_halt()


func is_menu_halted() -> bool:
	return _menu_halt


## Start the 1900 m approach wind bed. Idempotent, so the per-step caller can call
## it every frame. It loops for as long as the approach lasts and is stopped by
## `stop_wind()` when the goose is hit (the Boss track takes over the scene).
##
## `stream_paused` OUTLIVES `stop()`, so it must be cleared here. Sequence that
## stranded it before this guard: pause during the 1900 m stretch (wind halted) ->
## leave to the title or end the run while still halted (`stop_wind()` does NOT reset
## the flag) -> the next run's wind started with the stream still paused, i.e. SILENT
## for the entire final 100 m. That is exactly the silence this ambience replaced, and
## it would have looked like the wind feature simply not working on a second run.
func start_wind() -> void:
	if _wind == null:
		return
	_wind.stream_paused = false
	if not _wind.playing:
		_wind.play()


func stop_wind() -> void:
	if _wind == null:
		return
	_wind.stop()
	# Clean slate, matching `stop_music()`: a later start must not inherit the halt.
	_wind.stream_paused = false


func is_wind_playing() -> bool:
	return _wind != null and _wind.playing


## Halt the ambience for a paused menu, matching `set_menu_halt` for the music: a
## pause must be silent, and `stream_paused` keeps the loop's position so resuming
## does not restart the gust pattern.
func set_wind_paused(paused: bool) -> void:
	if _wind != null:
		_wind.stream_paused = paused


## Authored road fade for the challenge approach. `gain` is a LINEAR scale on top
## of whatever else is happening (pause duck, speech dip, track switch), so this can
## never cancel or be cancelled by them. Idempotent, and it never selects, restarts
## or stops a track -- the caller owns the stop at the end of the ramp.
func set_road_fade(gain: float) -> void:
	_road_fade_gain = gain


func road_fade() -> float:
	return _road_fade_gain


## Short relative dip so spoken cues sit above the BGM. Idempotent, and it never
## restarts, re-selects or stops the track -- an accessibility cue must not be
## able to disturb music behaviour.
func set_speech_duck(active: bool) -> void:
	_speech_duck = active


func is_speech_ducked() -> bool:
	return _speech_duck


func duck_music(to_db: float = -22.0) -> void:
	_fade_music_level(to_db)


## Restore the normal music level. Also releases the menu/pause halt, because every
## caller of this means "we are leaving a stopped/menu state" -- keeping the two in
## one place means no resume path can forget to restart the halted stream.
func unduck_music() -> void:
	set_menu_halt(false)
	# Leaving a menu also un-halts the ambience, for the same reason the two are
	# coupled here: no resume path can then forget one of them.
	set_wind_paused(false)
	_fade_music_level(MUSIC_VOLUME_DB)


func _fade_music_level(to_db: float) -> void:
	if is_equal_approx(_music_level_target_db, to_db) \
			and (_music_level_tween != null or is_equal_approx(_music_level_db, to_db)):
		return
	_music_level_target_db = to_db
	_music_level_change_serial += 1
	if _music_level_tween != null:
		_music_level_tween.kill()
		_music_level_tween = null
	_music_level_tween = _new_music_tween()
	_music_level_tween.tween_property(self, "_music_level_db", to_db, MUSIC_FADE)
	_music_level_tween.tween_callback(_finish_music_level_fade.bind(_music_level_change_serial))


func _finish_music_level_fade(serial: int) -> void:
	if serial == _music_level_change_serial:
		_music_level_tween = null


func set_master_volume(linear: float) -> void:
	_set_bus_volume("Master", linear)


func set_music_volume(linear: float) -> void:
	_set_bus_volume("Music", linear)


func set_sfx_volume(linear: float) -> void:
	_set_bus_volume("SFX", linear)


func _set_bus_volume(bus_name: String, linear: float) -> void:
	var idx := AudioServer.get_bus_index(bus_name)
	if idx < 0:
		return
	var value := clampf(linear, 0.0, 1.0)
	# Avoid -INF from linear_to_db(0); -80 dB is effectively silent and portable.
	AudioServer.set_bus_volume_db(idx, -80.0 if value <= 0.001 else linear_to_db(value))
