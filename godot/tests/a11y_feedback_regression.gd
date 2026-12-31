extends Node
## Production audio gates and real feather motion; not a physical listening test.
const DT := 1.0 / 60.0
# A deliberately nonphysical connected backend makes silence testable even when
# no real controller is available. Action words must never submit motor output.
class FakeMotor extends RefCounted:
	var commands: Array = []
	func capability_report() -> Dictionary:
		return {"connected": true, "available": true, "device": 9876,
			"native_slot": -1, "backend": "fake", "physical": false}
	func start(_target: Dictionary, weak: float, strong: float, duration_ms: int) -> bool:
		commands.append({"weak": weak, "strong": strong, "duration_ms": duration_ms})
		return true
	func stop(_target: Dictionary) -> void:
		pass

var motor := FakeMotor.new()
var failures: Array[String] = []
var checks := 0
var prompts: Array[Dictionary] = []
var main: Node
var reaction_left := -1
var pending_action := ""
var release_at := -1.0

func _check(ok: bool, label: String) -> void:
	checks += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])
	if not ok:
		failures.append(label)

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_run.call_deferred()

func _record(id: String) -> void:
	prompts.append({"id": id, "eta": A11y.cue_eta,
		"time": float(main.boss.battle_time) if is_instance_valid(main) else 0.0})
	if id in ["jump", "again", "crouch"] and is_instance_valid(main):
		reaction_left = 6 # 100 ms response after the already audible short command.
		pending_action = id

func _run() -> void:
	var output := "res://_verification"
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--test-output="):
			output = argument.trim_prefix("--test-output=")
	_check(DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(output)) == OK,
		"isolated feedback output is writable")
	SaveData.persistence_path = output.path_join("feedback_save.cfg")
	SaveData.audio_persistence_path = output.path_join("feedback_audio.cfg")
	SaveData.accessibility_persistence_path = output.path_join("feedback_a11y.cfg")
	SaveData.audio_fallback_persistence_path = ""
	SaveData.records_fallback_persistence_path = ""
	SaveData.accessibility_fallback_persistence_path = ""
	L10n.set_language("zh_CN", false)
	SaveData.set_screen_reader_enabled(false)
	Haptics.stop_all()
	Haptics._test_backend = motor
	Haptics._focused = true
	SaveData.haptics_enabled = true
	SaveData.haptics_strength = 0.5
	SaveData.a11y_haptics_enabled = true # Simulate a caller retaining an old option.
	A11y.action_prompt_played.connect(_record)
	for locale in ["zh_CN", "en"]:
		for id in A11yPrompts.WORDS:
			var stream := A11yPrompts.bundled(id, locale)
			_check(stream != null and not stream.stereo and stream.get_length() > 0.05,
				"%s/%s ships real mono spoken audio" % [locale, id])
	_check(A11yPrompts.bundled("jump", "zh_CN").get_length() <= A11y.ACT_ETA_JUMP,
		"Chinese jump word fits the real action lead")
	_check(A11yPrompts.bundled("crouch", "zh_CN").get_length() <= A11y.ACT_ETA_CROUCH,
		"Chinese crouch word fits the real action lead")
	var volumes := [SaveData.music_volume, SaveData.master_volume, SaveData.sfx_volume]
	Audio.play_title_music()
	var player: AudioStreamPlayer = Audio._music
	SaveData.set_screen_reader_enabled(true)
	# "Silent" means genuinely INAUDIBLE: either the stream is not running, or it is
	# paused, AND the gain is pinned. Asserting only on `stream_paused` was wrong --
	# Godot ignores that flag on a stream that was never started, so a stopped-but-halted
	# stream reads `false`. The audible predicate below is the real contract.
	var _audible := func() -> bool:
		return player.playing and not player.stream_paused and player.volume_db > -80.0
	# The TITLE (main menu) music must keep playing under blind mode.
	_check(Audio.is_accessibility_halted() and _audible.call(),
		"blind mode keeps the title menu music playing (only in-game music is silenced)")
	# THE REGRESSION THAT MATTERED: the title and a run share the SAME `normal` track,
	# so starting a run is the idempotent path with no track change. The halt must still
	# be re-applied, or the menu BGM keeps sounding for the entire run. Checking only
	# because the track *changed* (the Boss case below) missed this for a long time.
	Audio.play_music()
	_check(not _audible.call() and player.volume_db <= -80.0,
		"starting a run on the SAME track still silences the music (title->run leak)")
	Audio.play_title_music()
	_check(_audible.call(),
		"returning to the title re-starts menu music on the same-track path")
	Audio.play_nomi_music(1)
	await get_tree().create_timer(0.4).timeout
	_check(not _audible.call() and player.volume_db <= -80.0,
		"in-game (Boss) music is silenced under blind mode")
	Audio.unduck_music()
	Audio.set_menu_halt(false)
	_check(not _audible.call(), "pause resume cannot unmute blind-mode music")
	Audio.set_menu_halt(true)
	# Returning to the title must restore its music even while blind mode stays on.
	Audio.play_title_music()
	_check(_audible.call(),
		"returning to the title restores menu music under blind mode")
	Audio.set_menu_halt(false)
	SaveData.set_screen_reader_enabled(false)
	Audio.play_music()
	_check(not Audio.is_accessibility_halted() and _audible.call(),
		"turning blind mode off restores in-game music too")
	_check(volumes == [SaveData.music_volume, SaveData.master_volume, SaveData.sfx_volume],
		"accessibility never rewrites chosen audio volumes")
	SaveData.set_screen_reader_enabled(true)
	A11y.speak("占用语音通道的长状态报告", A11y.Priority.LOW)
	A11y._speaking_until = A11y._now() + 30.0
	A11y._play_prompt("jump", true)
	_check(A11y._queue.is_empty() and A11y._prompt_player.playing,
		"short action word starts immediately, not behind a long status report")
	for action in ["jump", "crouch", "counter", "again", "release"]:
		var before := prompts.size()
		A11y._play_prompt(action, true)
		_check(prompts.size() == before + 1 and prompts[-1].id == action
			and motor.commands.is_empty(),
			"real %s action word remains audible without submitting vibration" % action)
		A11y._preview_running = true
		A11y._play_prompt(action, true)
		A11y._preview_running = false
		_check(motor.commands.is_empty(), "%s action preview is also sound-only" % action)
	A11y.stop_all_speech()
	A11y._last_cue_key = ""
	A11y._on_hazard_warning(0, 0.3, 1.0, "live")
	var first_count := prompts.size()
	for i in 60:
		A11y._on_hazard_warning(0, 0.3, 1.0, "live")
	_check(prompts.size() == first_count, "one road contact never spams sixty action words")
	A11y._on_hazard_warning(-1, 999.0, 0.0, "")
	_check(A11y.cue_kind.is_empty(), "passed road hazards clear spoken state")
	A11y._on_hazard_warning(0, 0.3, 1.0, "live")
	_check(prompts.size() == first_count + 1, "a subsequent same-kind road hazard is not suppressed")
	A11y.reset_run_cues()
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
	for lane in [1, 0]:
		await _feather_route(lane)
	# Bug regression: starting a run while blind mode is ON must silence the in-game
	# music. The run selects the same `normal` track as the title, but must be flagged
	# in-game so the accessibility gate applies (the title is exempt, the run is not).
	main.choose_mode(main.RunMode.CHALLENGE)
	main._apply_state(main.State.RUNNING)
	main.start_run() if main.has_method("start_run") else main.call("start_run")
	await get_tree().create_timer(0.3).timeout
	var player2: AudioStreamPlayer = Audio._music
	_check(not Audio._title_mode and not player2.playing and player2.volume_db <= -80.0,
		"starting a run under blind mode silences in-game music (title stays exempt)")
	main.free()
	main = null
	A11y.reset_run_cues()
	# Menu navigation and activation must each have a tone under blind mode. The
	# navigation tone fires on focus change; the activation tone fires on any button
	# press. Both earcons must exist and actually start a player when played.
	var built_earcons := A11yEarcons.build_all()
	_check(built_earcons.has("menu_move") and built_earcons.has("menu_confirm"),
		"menu navigation and confirm earcons exist")
	SaveData.set_screen_reader_enabled(true)
	SaveData.earcons_enabled = true
	for ep in A11y._earcon_players:
		ep.stop()
	A11y.earcon("menu_move")
	await get_tree().process_frame
	var any_move := false
	for ep in A11y._earcon_players:
		if ep.playing:
			any_move = true
	_check(any_move, "menu move tone plays under blind mode")
	for ep in A11y._earcon_players:
		ep.stop()
	A11y.earcon("menu_confirm")
	await get_tree().process_frame
	var any_confirm := false
	for ep in A11y._earcon_players:
		if ep.playing:
			any_confirm = true
	_check(any_confirm, "menu confirm tone plays under blind mode")
	_check(motor.commands.is_empty(),
		"road hazards, feather guidance and menu sounds never submit motor output")
	Haptics.stop_all()
	Haptics._test_backend = null
	SaveData.set_screen_reader_enabled(false)
	SaveData.earcons_enabled = false
	SaveData.set_screen_reader_enabled(false)
	print("A11Y_FEEDBACK_REGRESSION: %s (%d checks)" % ["PASS" if failures.is_empty() else "FAIL", checks])
	get_tree().quit(0 if failures.is_empty() else 1)

func _feather_route(lane: int) -> void:
	Input.action_release("crouch")
	main.player.revive()
	main.hearts = 5
	main.hurt_left = 0.0
	main.boss.reset()
	main.boss.active = true
	main.boss.phase = 1
	main.boss.set_plan([{"accent_last": true, "attacks": [
		{"kind": "feather", "lane": lane, "pair": lane == 1, "read": 1.0, "following_gap": 0.12}]}])
	A11y.reset_run_cues()
	prompts.clear()
	reaction_left = -1
	release_at = -1.0
	var action_seen_after_warning := false
	for frame in 240:
		if reaction_left >= 0:
			reaction_left -= 1
			if reaction_left == 0:
				if pending_action == "crouch":
					Input.action_press("crouch")
					release_at = main.boss.battle_time + 0.75
				else:
					main.player.jump()
		if release_at > 0.0 and main.boss.battle_time >= release_at:
			Input.action_release("crouch")
			release_at = -1.0
		main.player._physics_process(DT)
		main.boss.step(DT, main.player, main.world, false)
		A11y._poll_boss(DT)
		if A11y.cue_stage == "act" and main.boss.action != "feather_warning":
			action_seen_after_warning = true
	var actions := prompts.filter(func(p): return p.id in ["jump", "again", "crouch"])
	_check(action_seen_after_warning, "lane %d gets an action while the actual feather is flying" % lane)
	_check(actions.size() == (2 if lane == 1 else 1),
		"lane %d gets exactly one command per real projectile (%d)" % [lane, actions.size()])
	for action in actions:
		var lead := A11y.ACT_ETA_JUMP if lane == 1 else A11y.ACT_ETA_CROUCH
		_check(float(action.eta) <= lead + DT and float(action.eta) >= lead - 2.0 * DT,
			"lane %d command uses the real contact lead %.3f" % [lane, action.eta])
	if lane == 1 and actions.size() == 2:
		_check(actions[0].id == "jump" and actions[1].id == "again", "paired feathers say jump, then jump again")
		_check(absf(float(actions[1].time) - float(actions[0].time) - 1.0) < 2.0 * DT,
			"paired action words stay exactly one second apart")
	_check(main.hearts == 5 and main.player.is_alive(),
		"lane %d real player dodges using only the action command with 100ms reaction" % lane)
	Input.action_release("crouch")
