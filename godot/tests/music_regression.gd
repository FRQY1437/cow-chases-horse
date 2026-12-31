extends Node
## Real Audio + Game + NOMI integration. Combat edges are driven directly through
## the shipped encounter/state machine; only short audio fades use wall-clock waits.
## Run after import: Godot --headless --path godot res://tests/music_regression.tscn

const MAIN_SCENE := "res://scenes/main.tscn"
const BOSS_SCRIPT := "res://scripts/nomi_boss.gd"
const DT := 1.0 / 60.0
const TRACK_PATHS := {
	&"normal": "res://assets/audio/music_normal.wav",
	&"nomi": "res://assets/audio/music_nomi.wav",
}
const TRACK_LOOP_FRAMES := {
	&"normal": 5730750,
	&"nomi": 13212956,
}
## The stage number that selects each track. The Boss encounter is scored by ONE theme,
## so every combat stage (1/2/3) resolves to `nomi` and a phase change must therefore
## leave the running stream completely untouched.
const TRACK_STAGES := {
	&"normal": 0,
	&"nomi": 1,
}
const BOSS_STAGES := [1, 2, 3]
const PLAYBACK_MARKER := 4.0

var main: Node
var _passed := 0
var _failed := 0
var _done := false
var _phase_edges: Array[int] = []
var _scene_exit_audio: Array[Dictionary] = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_run.call_deferred()


func _check(label: String, condition: bool, detail: String = "") -> void:
	if condition:
		_passed += 1
		print("  PASS  ", label, "  ", detail)
	else:
		_failed += 1
		push_error("  FAIL  %s  %s" % [label, detail])


func _wait(seconds: float) -> void:
	# Death hitstop and tree pause must not stall the test or the audio fades.
	await get_tree().create_timer(seconds, true, false, true).timeout


func _settle_music() -> void:
	await _wait(Audio.MUSIC_SWITCH_FADE_OUT + Audio.MUSIC_SWITCH_FADE_IN + 0.05)


func _check_track(track: StringName, label: String) -> void:
	var stream: AudioStream = Audio._music.stream
	var path := stream.resource_path if stream != null else ""
	_check(label, Audio.get_music_track() == track and Audio._music.playing
		and path == String(TRACK_PATHS.get(track, "")),
		"target=%s stream=%s playing=%s" % [Audio.get_music_track(), path, Audio._music.playing])


func _check_stopped(label: String) -> void:
	_check(label, Audio.get_music_track() == &"" and not Audio._music.playing,
		"target=%s playing=%s" % [Audio.get_music_track(), Audio._music.playing])


func _seed_playback() -> float:
	# Stream identity alone cannot detect a same-stream play() restart. Seek well
	# away from zero and require the real player's position to retain that marker.
	Audio._music.seek(PLAYBACK_MARKER)
	await _wait(0.04)
	var position := Audio._music.get_playback_position()
	_check("real player accepts nonzero playback marker",
		Audio._music.playing and position >= PLAYBACK_MARKER - 0.1,
		"position=%.3f" % position)
	return position


func _check_uninterrupted(track: StringName, stream: AudioStream, marker: float,
		label: String) -> void:
	var position := Audio._music.get_playback_position()
	_check(label, Audio.get_music_track() == track and Audio._music.playing
		and Audio._music.stream == stream and marker >= PLAYBACK_MARKER - 0.1
		and position + 0.03 >= marker,
		"before=%.3f after=%.3f target=%s" % [marker, position, Audio.get_music_track()])


func _hold_automatic_simulation() -> void:
	main.set_process(false)
	main.set_physics_process(false)
	main.world.set_physics_process(false)
	main.player.set_physics_process(false)


func _on_phase_edge(new_phase: int) -> void:
	_phase_edges.append(new_phase)


func _record_scene_exit_audio() -> void:
	_scene_exit_audio.append({"track": Audio.get_music_track(), "playing": Audio._music.playing})


func _mount_main() -> bool:
	var packed := load(MAIN_SCENE) as PackedScene
	if packed == null:
		_check("real main scene loads", false)
		return false
	main = packed.instantiate()
	get_tree().root.add_child(main)
	# The regression node stays a root sibling when the real ascension scene is
	# replaced. This also works from an external SceneTree wrapper on an export PCK.
	get_tree().current_scene = main
	main.boss.connect("phase_changed", _on_phase_edge)
	main.tree_exited.connect(_record_scene_exit_audio)
	_hold_automatic_simulation()
	return true


func _new_run(mode: int = 1) -> void:
	Input.action_release("jump")
	Input.action_release("crouch")
	_phase_edges.clear()
	main.choose_mode(mode)
	_hold_automatic_simulation()
	_check("new-run reset is not a combat-stage edge", _phase_edges.is_empty())
	main._apply_state(main.State.RUNNING)
	_hold_automatic_simulation()


## Drive the REAL 1800->1900 m music fade and then the 2000 m arena entry, so the
## test models the shipped staging instead of jumping past it. Once the road BGM is
## gone the approach is scored with WIND, and the Boss track still belongs to the
## goose-impact beat rather than to the boundary crossing.
func _arena() -> void:
	_new_run(1)
	_check("the approach wind is not running before the stretch",
		not Audio.is_wind_playing())
	main.world.distance = WorldScroller.CHALLENGE_MUSIC_FADE_START_METERS \
		* WorldScroller.PIXELS_PER_METER
	main._tick_challenge_music()
	_check("at 1800 m the road BGM is still at full volume",
		is_equal_approx(main._road_music_fade, 1.0) and not main._road_music_silenced
		and Audio.get_music_track() == &"normal" and Audio._music.playing
		and not Audio.is_wind_playing())
	# Mid-window the track must be AUDIBLY quieter but still the same running track:
	# this is the "音量越来越低" requirement, not a step to silence.
	main.world.distance = 1850.0 * WorldScroller.PIXELS_PER_METER
	main._tick_challenge_music()
	_check("halfway through the window the road BGM is attenuated, not stopped",
		main._road_music_fade < 1.0 and main._road_music_fade > 0.0
		and not main._road_music_silenced
		and Audio.get_music_track() == &"normal" and Audio._music.playing
		and is_equal_approx(Audio.road_fade(), main._road_music_fade),
		"gain=%.3f player_db=%.1f" % [main._road_music_fade, Audio._music.volume_db])
	main.world.distance = WorldScroller.CHALLENGE_QUIET_METERS \
		* WorldScroller.PIXELS_PER_METER
	main._tick_challenge_music()
	_check("reaching 1900 m takes the road BGM to zero volume",
		is_zero_approx(main._road_music_fade) and main._road_music_silenced
		and Audio.get_music_track() == &"" and not Audio._music.playing)
	# 1900 m is not silence for its own sake: the music hands over to the wind bed.
	_check("1900 m hands the approach over to the wind bed",
		Audio.is_wind_playing() and not Audio._wind.stream_paused
		and Audio._wind.bus == &"SFX",
		"wind=%s" % Audio.is_wind_playing())
	# The stream must genuinely LOOP: a one-shot wind would leave the whole final
	# 100 m silent after 7 s, which is exactly the silence this change removed.
	var wind: AudioStreamWAV = Audio._wind.stream
	_check("the wind stream is an endless forward loop",
		wind != null and int(wind.loop_mode) == int(AudioStreamWAV.LOOP_FORWARD)
		and wind.loop_begin == 0 and wind.loop_end > 0
		and is_equal_approx(wind.get_length(), float(wind.loop_end) / float(wind.mix_rate)),
		"loop_mode=%d begin=%d end=%d length=%.3f" % [
			wind.loop_mode, wind.loop_begin, wind.loop_end, wind.get_length()])
	# The stop is a latch: re-ticking must not restart anything.
	main._tick_challenge_music()
	_check("the 1900 m stop is a one-shot latch",
		Audio.get_music_track() == &"" and not Audio._music.playing
		and Audio.is_wind_playing())
	main.world.distance = 2000.0 * WorldScroller.PIXELS_PER_METER
	main._tick_challenge_progress()
	_check("real 2000m entrance starts the sleeping-goose intro still silent",
		main.world.boss_arena and main.boss.phase == 0 and main.boss.active
		and Audio.get_music_track() == &"" and not Audio._music.playing
		and _phase_edges.is_empty())
	_check("music staging trace records only the wind so far",
		main.challenge_music_events == ["wind_1900"])
	_check("the wind carries the arena approach right up to the impact",
		Audio.is_wind_playing())


## The horse rams the sleeping goose awake. The goose shouts, and only THEN does the
## Boss track start -- the shout is the authored beat, not an ornament under it.
func _wake_goose() -> void:
	var phase_edges_before := _phase_edges.size()
	main.boss.step(float(main.boss.action_left), main.player, main.world, true)
	_check("the goose-impact beat stops the wind and queues the Boss track",
		main.boss.intro_bumped and main._goose_awakened
		and not Audio.is_wind_playing()
		and _phase_edges.size() == phase_edges_before
		and main.challenge_music_events == ["wind_1900", "goose_awakened"])
	# The impact owns this beat: the fight music must NOT already be playing over it.
	_check("the impact holds the beat before any Boss music",
		Audio.get_music_track() == &"" and not Audio._music.playing
		and main._boss_music_pending)
	_check("the Boss theme never inherits the authored road fade",
		is_equal_approx(main._road_music_fade, 1.0)
		and is_equal_approx(Audio.road_fade(), 1.0))


## The Boss track arrives once the shout has had its moment. This is the half of the
## beat that the state machine cannot show synchronously, so it waits real time.
func _let_shout_finish() -> void:
	await _wait(main.GOOSE_SHOUT_LEAD + 0.25)
	_check("the Boss track starts right after the shout",
		not main._boss_music_pending and Audio.get_music_track() == &"nomi"
		and Audio._music.playing,
		"pending=%s target=%s" % [main._boss_music_pending, Audio.get_music_track()])


func _finish_intro() -> void:
	# Consume the REMAINING authored intro beats until phase one begins, so the
	# helper is correct whether or not `_wake_goose()` already took the first beat.
	for _beat in 8:
		if main.boss.phase != 0:
			return
		main.boss.step(float(main.boss.action_left), main.player, main.world, true)


func _advance_combat_stage() -> void:
	# Exercise the real second-cow -> knock-back -> recover -> short transition path.
	for _hit in 2:
		main.boss._finish_cow(true)
		main.boss._tick_bump(main.boss.BUMP_STUN)
		main.boss._tick_action(main.boss.BUMP_RECOVER, Rect2(), Rect2(), true)
	main.boss._tick_action(main.boss.PHASE_TRANSITION, Rect2(), Rect2(), true)


func _pause_keeps_track(track: StringName) -> void:
	await _settle_music()
	var stream: AudioStream = Audio._music.stream
	var marker: float = await _seed_playback()
	main._apply_state(main.State.PAUSED)
	_hold_automatic_simulation()
	# Pausing must leave the music COMPLETELY stopped, not merely quiet. The player
	# asked for this explicitly: a -22 dB duck is still audible in a quiet room.
	_check("%s pause halts the stream outright" % track,
		get_tree().paused and Audio.is_menu_halted() and Audio._music.stream_paused,
		"halted=%s stream_paused=%s" % [Audio.is_menu_halted(), Audio._music.stream_paused])
	# The selection survives the halt, so a resume returns to the SAME song instead
	# of silently falling back to the normal track.
	_check("%s pause retains player and target" % track, Audio.get_music_track() == track)
	main._on_pause_resume_requested()
	_hold_automatic_simulation()
	_check("resume continues RUNNING", main.state == main.State.RUNNING and not get_tree().paused)
	_check("resume releases the halt",
		not Audio.is_menu_halted() and not Audio._music.stream_paused)
	_check_uninterrupted(track, stream, marker, "%s resume never selects normal/restarts" % track)
	await _wait(Audio.MUSIC_FADE + 0.05)
	_check_uninterrupted(track, stream, marker, "%s resume has no delayed restart" % track)
	_check("resume still unducks the existing Music player",
		is_equal_approx(Audio._music.volume_db, -12.0))


func _test_signal_contract() -> void:
	var encounter_script := load(BOSS_SCRIPT) as Script
	var isolated := encounter_script.new() as Node2D
	var edges: Array[int] = []
	isolated.connect("phase_changed", func(new_phase: int): edges.append(new_phase))
	var typed_signal := false
	for declaration in isolated.get_signal_list():
		if String(declaration["name"]) == "phase_changed":
			var arguments: Array = declaration["args"]
			typed_signal = arguments.size() == 1 and int(arguments[0]["type"]) == TYPE_INT
	_check("NOMI exports one typed integer phase_changed argument", typed_signal)
	isolated.reset()
	isolated.begin_intro()
	_check("reset and phase-0 intro emit no combat-stage edge", edges.is_empty())
	isolated._enter_phase(1)
	isolated._enter_phase(1)
	isolated._enter_phase(2)
	isolated._enter_phase(2)
	isolated._enter_phase(3)
	isolated._enter_phase(3)
	_check("only genuine stage changes emit, including repeated stage calls", edges == [1, 2, 3])
	for _substage in 2:
		isolated._finish_cow(true)
		isolated._tick_bump(isolated.BUMP_STUN)
		isolated._tick_action(isolated.BUMP_RECOVER, Rect2(), Rect2(), true)
	_check("phase-three subphases emit no combat-stage edge",
		isolated.subphase == 3 and edges == [1, 2, 3])
	isolated.reset()
	_check("post-fight reset does not masquerade as stage zero", edges == [1, 2, 3])
	isolated.free()


func _test_audio_targets() -> void:
	Audio.stop_music()
	for track in TRACK_PATHS:
		if track == &"normal":
			Audio.play_music()
		else:
			Audio.play_nomi_music(TRACK_STAGES[track])
		_check("requested target is visible before fades finish", Audio.get_music_track() == track)
		await _settle_music()
		_check_track(track, "%s selects its canonical WAV, not the old procedural OGG" % track)
		var wave := Audio._music.stream as AudioStreamWAV
		_check("%s imported playback is stereo QOA/44100 with exact forward-loop frames" % track,
			wave != null and wave.format == AudioStreamWAV.FORMAT_QOA
			and wave.mix_rate == 44100 and wave.stereo
			and wave.loop_mode == AudioStreamWAV.LOOP_FORWARD and wave.loop_begin == 0
			and wave.loop_end == int(TRACK_LOOP_FRAMES[track]))
		if wave != null:
			Audio._music.seek(wave.get_length() - 0.05)
			await _wait(0.2)
			var wrapped_position := Audio._music.get_playback_position()
			# The first mixer callback after seek can be delayed by font/resource
			# loading in an exported headless build. Bound the wait for an ACTUAL
			# wrap; retain the same playing/near-beginning assertions below.
			var wrap_deadline := Time.get_ticks_msec() + 800
			while wrapped_position >= 0.5 and Time.get_ticks_msec() < wrap_deadline:
				await _wait(0.05)
				wrapped_position = Audio._music.get_playback_position()
			_check("%s native loop crosses its end and continues near the beginning" % track,
				Audio._music.playing and wrapped_position >= 0.0 and wrapped_position < 0.5,
				"wrapped_position=%.3f" % wrapped_position)
		var stream: AudioStream = Audio._music.stream
		var marker: float = await _seed_playback()
		for _repeat in 3:
			if track == &"normal":
				Audio.play_music()
			else:
				Audio.play_nomi_music(TRACK_STAGES[track])
		_check_uninterrupted(track, stream, marker, "%s repeated request is immediately idempotent" % track)
		await _settle_music()
		_check_uninterrupted(track, stream, marker, "%s repeated request never restarts later" % track)
	Audio.play_music()
	_check("play_music explicitly restores normal after a Boss track", Audio.get_music_track() == &"normal")
	await _settle_music()
	_check_track(&"normal", "normal playback returns to its authored resource")
	# Every combat stage selects the SAME theme: a stage edge must not swap, restart or
	# fade the running Boss stream, it just keeps playing.
	Audio.play_nomi_music(1)
	await _settle_music()
	var boss_stream: AudioStream = Audio._music.stream
	var boss_marker: float = await _seed_playback()
	for stage in BOSS_STAGES:
		Audio.play_nomi_music(stage)
		_check("stage %d selects the single Boss theme" % stage,
			Audio.get_music_track() == &"nomi")
		_check_uninterrupted(&"nomi", boss_stream, boss_marker,
			"stage %d never restarts or fades the continuous Boss theme" % stage)
	await _settle_music()
	_check_track(&"nomi", "all combat stages share one physical Boss stream")
	# The stage argument still rejects out-of-range values instead of guessing a track.
	Audio.play_nomi_music(4)
	_check("an invalid stage leaves the current request alone",
		Audio.get_music_track() == &"nomi")
	Audio.stop_music()
	_check_stopped("stop immediately clears the Boss theme")
	await _wait(Audio.MUSIC_FADE + 0.05)
	_check_stopped("cancelled switch tweens cannot resurrect playback")


func _test_switch_races() -> void:
	Audio.play_music()
	await _settle_music()
	var stream: AudioStream = Audio._music.stream
	var marker: float = await _seed_playback()
	Audio.play_nomi_music(2)
	await _wait(Audio.MUSIC_SWITCH_FADE_OUT * 0.4)
	_check("A -> B is still fading the original physical A stream",
		Audio.get_music_track() == &"nomi" and Audio._music.stream == stream)
	Audio.play_music()
	_check_uninterrupted(&"normal", stream, marker, "A -> B -> A during fade-out never restarts A")
	await _settle_music()
	_check_uninterrupted(&"normal", stream, marker, "cancelled B cannot replace/restart A later")
	Engine.time_scale = 0.0
	Audio.play_nomi_music(1)
	await _settle_music()
	_check_track(&"nomi", "track fades complete during global zero-time hitstop")
	Audio.duck_music()
	await _wait(Audio.MUSIC_FADE + 0.05)
	_check("duck also completes during global zero-time hitstop",
		is_equal_approx(Audio._music.volume_db, -22.0))
	Audio.play_nomi_music(2)
	Audio.play_nomi_music(3)
	Audio.stop_music()
	_check_stopped("zero-time stop immediately cancels outstanding stage switches")
	await _wait(Audio.MUSIC_FADE + 0.05)
	_check_stopped("zero-time callbacks cannot resurrect a stopped track")
	Engine.time_scale = 1.0
	Audio.unduck_music()
	Audio.play_music()
	await _wait(Audio.MUSIC_FADE + 0.05)
	stream = Audio._music.stream
	marker = await _seed_playback()
	Audio.duck_music(-25.0)
	await _wait(0.05)
	Audio.unduck_music()
	await _wait(Audio.MUSIC_FADE + 0.05)
	_check("rapid duck -> unduck settles at the last requested -12dB",
		is_equal_approx(Audio._music.volume_db, -12.0))
	_check_uninterrupted(&"normal", stream, marker, "competing level fades do not restart normal playback")
	Audio.stop_music()


func _test_game_stages() -> void:
	# The menu now plays the normal track, and starting a run selects that SAME track,
	# so the song a player hears on the title screen keeps going instead of restarting.
	# The playback marker is what proves it: stream identity alone cannot tell a
	# continued play() from a same-stream restart.
	_check_track(&"normal", "TITLE owns the normal track from boot")
	var title_stream: AudioStream = Audio._music.stream
	var title_marker: float = await _seed_playback()
	_new_run(0)
	_check_uninterrupted(&"normal", title_stream, title_marker,
		"starting a run continues the title song instead of restarting it")
	await _pause_keeps_track(&"normal")
	_arena()
	# The approach has no road BGM, and a pause resume must not undo that handover
	# to the wind bed.
	main._apply_state(main.State.PAUSED)
	# A pause inside the wind stretch must silence the ambience too.
	_check("pause halts the approach wind as well",
		Audio.is_menu_halted() and Audio._wind.stream_paused)
	main._on_pause_resume_requested()
	_hold_automatic_simulation()
	_check("resuming a pause inside the 1800-2000 m stretch keeps the road BGM silent",
		main.state == main.State.RUNNING and Audio.get_music_track() == &""
		and not Audio._music.playing)
	_check("resuming restores the wind but never a road track",
		Audio.is_wind_playing() and not Audio._wind.stream_paused)
	_wake_goose()
	await _let_shout_finish()
	await _pause_keeps_track(&"nomi") # Includes resume once the fight has begun.
	var stream: AudioStream = Audio._music.stream
	var marker: float = await _seed_playback()
	_finish_intro()
	_check("real intro completion emits phase one exactly once", main.boss.phase == 1 and _phase_edges == [1])
	_check_uninterrupted(&"nomi", stream, marker, "intro -> phase one keeps the SAME Boss song playing")
	main.boss._enter_phase(1)
	_check("duplicate phase-one entry emits no extra edge", _phase_edges == [1])
	await _settle_music()
	_check_uninterrupted(&"nomi", stream, marker, "duplicate stage call has no delayed audio restart")
	_advance_combat_stage()
	_check("real phase-two edge keeps the one Boss theme",
		main.boss.phase == 2 and _phase_edges == [1, 2] and Audio.get_music_track() == &"nomi")
	# The player asked for the music to run straight through the stage changes: the
	# SAME physical stream must survive the transition with its position advancing.
	_check_uninterrupted(&"nomi", stream, marker, "phase one -> phase two never stops or restarts the BGM")
	await _pause_keeps_track(&"nomi")
	_advance_combat_stage()
	_check("real phase-three edge keeps the one Boss theme",
		main.boss.phase == 3 and _phase_edges == [1, 2, 3] and Audio.get_music_track() == &"nomi")
	_check_uninterrupted(&"nomi", stream, marker, "phase two -> phase three never stops or restarts the BGM")
	await _pause_keeps_track(&"nomi")
	stream = Audio._music.stream
	marker = await _seed_playback()
	for expected_subphase in [2, 3]:
		main.boss._finish_cow(true)
		main.boss._tick_bump(main.boss.BUMP_STUN)
		main.boss._tick_action(main.boss.BUMP_RECOVER, Rect2(), Rect2(), true)
		_check("real phase-three bump advances only its subphase", main.boss.subphase == expected_subphase)
		_check_uninterrupted(&"nomi", stream, marker, "3-%d keeps the same Boss playback" % expected_subphase)
	await _settle_music()
	_check("all three subphases keep exactly the same stage-edge trace", _phase_edges == [1, 2, 3])
	_check_uninterrupted(&"nomi", stream, marker, "subphase progression has no delayed restart")
	main._apply_state(main.State.PAUSED)
	main.start_run()
	_hold_automatic_simulation()
	_check("restart from a paused Boss clears arena and restores normal during countdown",
		main.state == main.State.COUNTDOWN and not get_tree().paused
		and not main.world.boss_arena and main.boss.phase == 0 and not main.boss.active
		and Audio.get_music_track() == &"normal" and _phase_edges == [1, 2, 3])
	await _settle_music()
	_check_track(&"normal", "restarted countdown cannot leave a Boss WAV running")
	marker = await _seed_playback()
	stream = Audio._music.stream
	main._apply_state(main.State.PAUSED)
	main._on_pause_resume_requested()
	_hold_automatic_simulation()
	_check("countdown pause resumes countdown, not a live fight", main.state == main.State.COUNTDOWN)
	_check_uninterrupted(&"normal", stream, marker, "countdown pause/resume retains normal player")
	await _wait(Audio.MUSIC_FADE + 0.05)
	_check("countdown resume also clears pause duck", is_equal_approx(Audio._music.volume_db, -12.0))


func _test_music_bus() -> void:
	var music_bus := AudioServer.get_bus_index("Music")
	var sfx_bus := AudioServer.get_bus_index("SFX")
	var master_bus := AudioServer.get_bus_index("Master")
	var saved_music := AudioServer.get_bus_volume_db(music_bus)
	var saved_sfx := AudioServer.get_bus_volume_db(sfx_bus)
	var saved_master := AudioServer.get_bus_volume_db(master_bus)
	Audio.set_music_volume(0.31)
	_check("Music volume changes independently of SFX and Master",
		is_equal_approx(AudioServer.get_bus_volume_db(music_bus), linear_to_db(0.31))
		and is_equal_approx(AudioServer.get_bus_volume_db(sfx_bus), saved_sfx)
		and is_equal_approx(AudioServer.get_bus_volume_db(master_bus), saved_master))
	Audio.play_nomi_music(2)
	await _settle_music()
	Audio.play_sfx(&"jump")
	var sfx_player: AudioStreamPlayer = Audio._sfx[(Audio._sfx_index - 1 + Audio.SFX_POOL) % Audio.SFX_POOL]
	_check("switched BGM stays on Music; jump SFX stays on SFX",
		Audio._music.bus == &"Music" and sfx_player.bus == &"SFX"
		and AudioServer.get_bus_send(music_bus) == &"Master"
		and AudioServer.get_bus_send(sfx_bus) == &"Master"
		and is_equal_approx(AudioServer.get_bus_volume_db(music_bus), linear_to_db(0.31)))
	Audio.set_music_volume(0.0)
	_check("muting Music does not stop or alter the target/SFX bus",
		Audio.get_music_track() == &"nomi" and Audio._music.playing
		and AudioServer.get_bus_volume_db(music_bus) <= -80.0
		and is_equal_approx(AudioServer.get_bus_volume_db(sfx_bus), saved_sfx))
	AudioServer.set_bus_volume_db(music_bus, saved_music)
	AudioServer.set_bus_volume_db(sfx_bus, saved_sfx)
	AudioServer.set_bus_volume_db(master_bus, saved_master)


func _test_outcomes() -> void:
	_new_run(0)
	await _settle_music()
	var stream: AudioStream = Audio._music.stream
	var marker: float = await _seed_playback()
	main.player.die(&"cactus")
	_check("ordinary death enters the existing freeze", main.state == main.State.DEATH_FREEZE)
	_check_uninterrupted(&"normal", stream, marker, "ordinary death retains normal BGM as before")
	main._release_hitstop()
	main._finish_death_beat()
	_check_uninterrupted(&"normal", stream, marker, "ordinary results retain normal BGM as before")
	_new_run(1)
	await _settle_music()
	# A challenge loss is the HORSE dying, so it must present exactly like the
	# endless death above: the ordinary beat, and the road BGM left running rather
	# than cut for a rescue that no longer happens.
	var challenge_stream: AudioStream = Audio._music.stream
	var challenge_marker: float = await _seed_playback()
	main.hearts = 1
	main._challenge_damage(&"cactus")
	_check("challenge road failure takes the ordinary death beat, not the rescue",
		main.state == main.State.DEATH_FREEZE and not main.world.boss_arena
		and not main.boss.is_cinematic())
	_check_uninterrupted(&"normal", challenge_stream, challenge_marker,
		"challenge road failure keeps the road BGM, exactly like an endless death")
	main._release_hitstop()
	main._finish_death_beat()
	_check_uninterrupted(&"normal", challenge_stream, challenge_marker,
		"challenge road results keep the road BGM, exactly like endless results")
	_arena()
	main.boss._enter_phase(2) # Kill while this switch is still pending.
	main.hearts = 1
	main._challenge_damage(&"boss_feather")
	_check("fatal arena damage takes the horse's own death beat, not the rescue",
		main.state == main.State.DEATH_FREEZE and not main.boss.is_cinematic()
		and not main.boss.active)
	_check_stopped("Boss death stops the encounter music immediately")
	main._release_hitstop()
	main._finish_death_beat()
	_check_stopped("Boss failure GAME_OVER has no Boss music")
	main.boss.emit_signal("phase_changed", 3)
	await _settle_music()
	_check_stopped("late phase signal/cancelled death switch cannot revive result-page music")
	main.start_run()
	_hold_automatic_simulation()
	_check("retry from Boss failure immediately owns normal", Audio.get_music_track() == &"normal")
	_arena()
	main.boss._enter_phase(3)
	main.boss._begin_cinematic()
	while main.state == main.State.RESCUE:
		main._physics_process(DT)
	_check("completed rescue opens winning GAME_OVER",
		main.challenge_won and main.state == main.State.GAME_OVER
		and main.boss._rescue_finished_sent)
	_check_stopped("Boss victory clears music before the results can linger")
	await _settle_music()
	_check_stopped("victory also cancels the pending stage-three switch")
	_arena()
	main._apply_state(main.State.PAUSED)
	main._on_pause_return_to_title()
	_hold_automatic_simulation()
	_check("paused Boss abandonment returns TITLE and resets phase", main.state == main.State.TITLE and main.boss.phase == 0)
	# Leaving a fight for the menu must hand back the MENU song, never leave the Boss
	# theme running behind the title screen.
	await _settle_music()
	_check_track(&"normal", "TITLE replaces a paused Boss song with the normal track")
	main.boss._enter_phase(2)
	await _settle_music()
	_check_track(&"normal", "stage notifications cannot start Boss music behind TITLE")


func _test_ascension_and_scene_exit() -> void:
	# Decoys -- and therefore the ascension chain -- are CHALLENGE-ONLY now, so this
	# has to run in the mode that can actually arm it.
	_new_run(1)
	await _settle_music()
	var stream: AudioStream = Audio._music.stream
	var marker: float = await _seed_playback()
	main._fake_cactus_touch_count = main.FAKE_CACTUS_EASTER_EGG_TOUCHES
	main.player.die(&"cactus")
	main._release_hitstop()
	main._finish_death_beat()
	_check("existing fake-cactus death path enters ASCENSION", main.state == main.State.ASCENSION)
	_check_uninterrupted(&"normal", stream, marker, "ascension retains normal music for its existing duck")
	await _wait(Audio.MUSIC_FADE + 0.05)
	_check("ascension keeps the authored deep duck", is_equal_approx(Audio._music.volume_db, -25.0))
	var exits_before := _scene_exit_audio.size()
	main._tick_ascension(main._ascension_started_at + main.ASCENSION_DURATION + 0.1)
	for _frame in 4:
		await get_tree().process_frame
	var planet: Node = get_tree().current_scene
	_check("deterministic ascension reaches the existing planet scene", planet is FakeCactusPlanet)
	_check("main scene exit clears playback before the destination chooses music",
		_scene_exit_audio.size() == exits_before + 1
		and _scene_exit_audio[-1]["track"] == &"" and not _scene_exit_audio[-1]["playing"])
	await _wait(Audio.MUSIC_FADE + 0.05)
	_check_track(&"normal", "planet ready explicitly selects normal, never a stale Boss song")
	if not (planet is FakeCactusPlanet):
		return
	planet._return_to_runway()
	for _frame in 4:
		await get_tree().process_frame
	main = get_tree().current_scene
	_check("planet return uses the existing TITLE route", main != null and main.state == main.State.TITLE)
	_check_track(&"normal", "returning from planet restores the menu song at TITLE")
	main.boss.connect("phase_changed", _on_phase_edge)
	main.tree_exited.connect(_record_scene_exit_audio)
	_hold_automatic_simulation()
	_arena()
	_wake_goose()
	await _let_shout_finish()
	main.boss._enter_phase(3)
	await _settle_music()
	_check_track(&"nomi", "fresh scene can start a new Boss encounter")
	Audio.play_nomi_music(2) # Leave with an outstanding replacement tween.
	get_tree().current_scene = null
	get_tree().root.remove_child(main)
	main.free()
	main = null
	_check_stopped("removing the game scene immediately clears Boss playback")
	await _wait(Audio.MUSIC_FADE + 0.05)
	_check_stopped("scene-exit cancellation prevents delayed music resurrection")


func _run() -> void:
	print("=== authored Music / NOMI regression ===")
	var verification_dir := ProjectSettings.globalize_path("res://_verification")
	var mkdir_error := DirAccess.make_dir_recursive_absolute(verification_dir)
	_check("test persistence directory exists", mkdir_error == OK or mkdir_error == ERR_ALREADY_EXISTS)
	SaveData.persistence_path = verification_dir.path_join("music_regression_save.cfg")
	SaveData.audio_persistence_path = verification_dir.path_join("music_regression_audio.cfg")
	SaveData.audio_fallback_persistence_path = verification_dir.path_join("music_regression_audio_fallback.cfg")
	SaveData.records_fallback_persistence_path = verification_dir.path_join("music_regression_records_fallback.cfg")
	get_tree().create_timer(30.0, true, false, true).timeout.connect(func():
		if not _done:
			push_error("MUSIC_REGRESSION watchdog: test exceeded its short-transition budget")
			get_tree().quit(1))
	_test_signal_contract()
	await _test_audio_targets()
	await _test_switch_races()
	if not _mount_main():
		get_tree().quit(1)
		return
	await _test_game_stages()
	await _test_music_bus()
	await _test_outcomes()
	await _test_ascension_and_scene_exit()
	get_tree().paused = false
	Engine.time_scale = 1.0
	Audio.stop_music()
	_done = true
	print("=== Music: %d passed, %d failed ===" % [_passed, _failed])
	print("MUSIC_REGRESSION: %s" % ("PASS" if _failed == 0 else "FAIL"))
	get_tree().quit(0 if _failed == 0 else 1)
