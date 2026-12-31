extends Node
## Accessibility: 色盲模式 (colour-blind mode) and 视盲模式 (screen-reader mode).
##
## SCOPE AND NON-NEGOTIABLES.
##
## This autoload is ADDITIVE READ-ONLY PRESENTATION. It never writes a hitbox,
## never changes a timing constant, never alters spawn or Boss progression, never
## touches the chaser. It now independently HALTS background music while blind
## mode is on, without rewriting volume preferences. Everything it does is derived
## from information the player could already see or hear; disabling restores audio.
##
## WHY ONE SOURCE OF TRUTH FOR CUES. The visual cues (dashed/solid lane, glyph,
## cow icon) and the audio cues (earcon + speech) are generated from the SAME
## `cue_*` state, updated once per frame. Two independent derivations would be
## free to disagree, and a blind player acting on audio while a sighted player
## sees something else is precisely the failure this feature must not have.
##
## THE TWO MODES ARE INDEPENDENT. Colour-blind mode is a rendering change;
## screen-reader mode is an audio channel. Both may be on at once, they persist to
## separate keys, and each can be turned off without disturbing the other.

signal colorblind_changed(mode: int)
signal screen_reader_changed(enabled: bool)
signal cue_changed()
signal preview_finished
signal action_prompt_played(id: String)
var _prompt_player: AudioStreamPlayer
var _voice_clips: Dictionary = {}
var _clip_signature := ""
var _preview_running := false
var _preview_clock := 0.0
var _preview_end := 0.0
var _preview_steps: Array[Dictionary] = []
var _prompt_focus_until := 0.0
var _feather_cued: Dictionary = {}
var _road_threat_seen := ""
## Emitted when the remappable status key changes, so any settings row showing it
## can refresh. The capture itself is owned here rather than by the menu, because
## `_input` sees the key before any menu's `_unhandled_input` would.
signal status_key_changed(keycode: int)

## The run this layer is reading. Registered by `game.gd`; null on the title
## screen, which is exactly when there is nothing to narrate.
var run: Node = null

# ---------------------------------------------------------------- cue thresholds
## These are calibrated against the REAL dodge windows, measured from the shared
## physics model (`RoadModules.trajectory()`), not chosen by feel. The numbers in
## the comments come from `tests/blind_mode.gd`, which re-derives them.
##
## A jump gives 40 physics frames = 0.667 s of air. The horse's feet are above a
## tall cactus (60 px) for 0.533 s, starting 0.067 s after the key press. So the
## hazard may arrive anywhere in [0.067 s, 0.583 s] after a correct press.
const ACT_ETA_JUMP := 0.45
## A crouch lasts at most CROUCH_MAX_SECONDS = 1.5 s before the horse stands up on
## its own. The cow's body plus the horse's box takes 115 px / speed to pass, so at
## 0.50 s of warning a normal reaction still finishes well inside the limit.
const ACT_ETA_CROUCH := 0.50
## Start of the "something is coming" warning, matching the HUD's own cue window.
const PREPARE_ETA := 1.6
## If the player is still crouching this close to the auto-stand, say so: holding
## past 1.5 s stands the horse up and loses the dodge.
const CROUCH_RELEASE_WARN := 0.30
## An earcon/speech pair is not repeated inside this window for the same key.
const DEDUP_SECONDS := 0.55

## Mirrors of the NOMI encounter's projectile geometry. `nomi_boss.gd` has no
## `class_name`, so these cannot be referenced as constants; `tests/blind_mode.gd`
## drives the real encounter and asserts the pair spacing really is 1.00 s, so a
## change over there fails the suite here instead of silently mistiming a cue.
##
## Updated with the 2026-10 projectile pass: the feather speed is now 470 px/s and
## the pair gap is DERIVED from it to preserve an exact 1.00 s contact separation.
## Keeping the two in step is the whole point of this mirror -- a narration cue
## timed from a stale speed is worse than no cue, because it is confidently wrong.
const FEATHER_SPEED := 620.0
const DOUBLE_FEATHER_SECONDS := 1.0
const DOUBLE_FEATHER_GAP := FEATHER_SPEED * DOUBLE_FEATHER_SECONDS
const FEATHER_HOME_X := 710.0
const FEATHER_SIZE_X := 36.0
## Seconds from the strike beginning to the head reaching the horse.
const NECK_CONTACT_LEAD := 0.08
## Seconds from the dive beginning to the body reaching the horse.
const DIVE_CONTACT_LEAD := 0.22
## A hazard cue that could not be spoken before this long is dropped rather than
## announced late: a late "crouch" is worse than silence.
const SPEECH_EXPIRY_SECONDS := 1.1

# ---------------------------------------------------------------- cue geometry
## Screen heights of the two lane guides, mirroring the world lines the hazards
## actually travel along: the upper lane is the Boss head-height line
## (`GROUND_Y - HEAD_LINE_CLEARANCE` = 380) and the lower lane is the flying cow's
## own flight line (`LOWER_Y` = 450). Kept here so the drawn guide and the spoken
## cue can never describe different lanes.
const HIGH_LANE_Y := 380.0
const LOW_LANE_Y := 450.0
## The HUD's heart cap, mirrored for the overlay's segmented bar.
const HUD_HEART_LIMIT := 5
## How long before the counter cow reaches the horse the "jump to counter" cue
## fires. The counter cow travels the same AIM/SPRINT model as the road cow, so the
## jump window is the same 0.45 s; this is the same calibration, named separately
## because the counter is a different decision from a dodge.
const COUNTER_ETA := ACT_ETA_JUMP

# ---------------------------------------------------------------- cue state
## "" | "road_cactus" | "road_cow" | "boss_feather" | "boss_neck" | "boss_dive"
var cue_kind := ""
## "crouch" | "jump" | "" -- "" while the game itself has not determined the lane.
var cue_action := ""
## 0 = high lane (crouch), 1 = low lane (jump), -1 = not yet determined.
var cue_lane := -1
## Seconds until the hazard's real contact with the horse.
var cue_eta := -1.0
## "prepare" (coming, lane unknown) | "act" (the dodge window is now) | "none".
var cue_stage := "none"
## True once the lane is committed and may therefore be announced truthfully.
var cue_lane_locked := false
## True when this is a double (two-contact) attack that needs TWO actions.
var cue_double := false
## Proximity 0..1 for the cow indicator; -1 when no cow is inbound.
var cue_proximity := -1.0
## True when the current cue is the counter-attack opportunity rather than a dodge.
## The two demand different intent -- "jump so the cow hits Nomi" versus "jump to
## clear a cactus" -- so the cue says which one it is instead of leaving the player
## to guess why the same action is being asked for.
var cue_counter := false
## Hold only scene-dependent visuals during ascension. Input and speech remain live.
var scene_visuals_frozen := false

# ---------------------------------------------------------------- internals
var _speech: A11ySpeech
var _earcons := {}
var _earcon_players: Array[AudioStreamPlayer] = []
var _earcon_index := 0
## Rate limit for slider-step tones: `value_changed` fires per step while the player
## holds a direction, so the tone is throttled instead of machine-gunning.
const SLIDER_TONE_MIN_GAP := 0.12
var _last_slider_tone_at := -100.0
## How long after a confirm tone a move tone is suppressed. Godot emits the focus change
## first and the press right after, so this window merges them into one clean chime.
const CONFIRM_TONE_WINDOW := 0.15
var _last_confirm_tone_at := -100.0
var _overlay: CanvasLayer

## Speech queue. Kept on this side of the pipe because the bridge's own
## SpeakAsync queue has no priority, no dedup and no expiry.
var _queue: Array[Dictionary] = []
var _speaking_until := 0.0
var _queue_serial := 0
var _dedup: Dictionary = {}
var _last_cue_key := ""
var _crouch_held_for := 0.0
var _crouch_release_warned := false
var _hearts_seen := -1
var _damage_flash := 0.0
var _victory_seen := false
var _boss_phase_seen := 0
var _last_action := ""
var _probe_done := false
var _grayscale_layer: CanvasLayer
var _status_key := KEY_H
var _status_key_capture := false

enum Priority { LOW, NORMAL, HIGH, URGENT }


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_earcons = A11yEarcons.build_all()
	for i in 6:
		var p := AudioStreamPlayer.new()
		# SFX bus: the player's existing 音效音量 slider governs narration, so
		# accessibility audio cannot silently override the user's volume.
		p.bus = "SFX"
		p.process_mode = Node.PROCESS_MODE_ALWAYS
		add_child(p)
		_earcon_players.append(p)
	_speech = A11ySpeech.new()
	_speech.name = "A11ySpeech"
	add_child(_speech)
	_speech.clip_ready.connect(_on_clip_ready)
	_speech.utterance_started.connect(func(duration: float): _speaking_until = _now() + duration + 0.1)
	_prompt_player = AudioStreamPlayer.new()
	_prompt_player.bus = "SFX"
	_prompt_player.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_prompt_player)
	_overlay = preload("res://scripts/a11y_overlay.gd").new()
	_overlay.name = "A11yOverlay"
	add_child(_overlay)
	_build_grayscale_layer()
	Events.game_paused.connect(_on_game_paused)
	Events.player_died.connect(_on_player_died)
	Events.game_over.connect(_on_game_over)
	Events.game_started.connect(_on_game_started)
	Events.hazard_warning.connect(_on_hazard_warning)
	Events.player_landed.connect(_on_player_landed)
	Events.player_crouch_ended.connect(_on_crouch_ended)
	Events.player_jumped.connect(_on_player_jumped)
	# Menu narration is centralised on the viewport's own focus signal rather than
	# added to each of the four menus. Every menu in this game is built from
	# `Control`s that take focus, so one hook covers all of them -- and a menu added
	# later is narrated automatically instead of being silently left out.
	get_viewport().gui_focus_changed.connect(_on_focus_changed)
	L10n.language_changed.connect(_on_language_changed)
	# Every button press anywhere (keyboard, pad, mouse) gets a confirm tone so a blind
	# player can hear an activation even on menus that do not announce it themselves.
	get_tree().node_added.connect(_on_node_added)


func _exit_tree() -> void:
	if _speech != null:
		_speech.stop()


# ================================================================ settings
## Called by `SaveData` once its files are loaded. Idempotent.
func apply_persisted_settings() -> void:
	_status_key = int(_meta_status_key())
	Audio.set_accessibility_halt(SaveData.screen_reader_enabled)
	_apply_palette()
	colorblind_changed.emit(SaveData.colorblind_mode)
	screen_reader_changed.emit(SaveData.screen_reader_enabled)
	if SaveData.screen_reader_enabled:
		# Enabling from a saved file must not turn on a silent mode either.
		_ensure_speech(true)


## The status-query key is stored on `SaveData`'s metadata so it travels with the
## accessibility file without needing its own getter/setter pair there.
func _meta_status_key() -> int:
	if SaveData.has_meta("a11y_status_key"):
		return int(SaveData.get_meta("a11y_status_key"))
	return KEY_H


func on_colorblind_changed() -> void:
	_apply_palette()
	colorblind_changed.emit(SaveData.colorblind_mode)
	cue_changed.emit()


func on_screen_reader_changed() -> void:
	stop_preview()
	Audio.set_accessibility_halt(SaveData.screen_reader_enabled)
	screen_reader_changed.emit(SaveData.screen_reader_enabled)
	if SaveData.screen_reader_enabled:
		_ensure_speech(true)
	else:
		stop_all_speech()
		for player in _earcon_players:
			player.stop()
		Haptics.stop_all()
		_clear_cue()


func on_speech_settings_changed() -> void:
	if _speech == null:
		return
	_speech.set_rate(SaveData.speech_rate)
	_speech.set_voice(SaveData.speech_voice)
	_clip_signature = ""
	_voice_clips.clear()
	_prime_voice_clips()


func _on_language_changed() -> void:
	# Utterances already formatted in the old locale must not survive the switch.
	stop_preview()
	stop_all_speech()
	if _speech != null:
		_speech.set_voice(SaveData.speech_voice)
	_clip_signature = ""
	_voice_clips.clear()
	_prime_voice_clips()


func _build_grayscale_layer() -> void:
	_grayscale_layer = CanvasLayer.new()
	_grayscale_layer.name = "Achromatopsia"
	_grayscale_layer.layer = 90
	_grayscale_layer.visible = SaveData.colorblind_mode == SaveData.Colorblind.ACHROMATOPSIA
	add_child(_grayscale_layer)
	var frame := ColorRect.new()
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var material := ShaderMaterial.new()
	material.shader = preload("res://scripts/a11y_grayscale.gdshader")
	frame.material = material
	_grayscale_layer.add_child(frame)


func _apply_palette() -> void:
	Palette.apply_overrides(A11yPresets.overrides_for(SaveData.colorblind_mode))
	if _grayscale_layer != null:
		_grayscale_layer.visible = SaveData.colorblind_mode == SaveData.Colorblind.ACHROMATOPSIA


func colorblind_active() -> bool:
	return SaveData.colorblind_mode != SaveData.Colorblind.OFF


func screen_reader_active() -> bool:
	return SaveData.screen_reader_enabled


# ---------------------------------------------------------------- capability
## Start speech if it can work. Returns false when it cannot, and the caller is
## expected to say so rather than present a silent "screen reader".
func _ensure_speech(announce := false) -> bool:
	if _speech == null:
		return false
	if _speech.status == A11ySpeech.Status.READY and _speech.is_available():
		# A ready probe does not mean a working channel: the child can greet us and
		# still fail its first render. Verify real output, then fall back if needed.
		if _speech.backend_name() == "none":
			_speech.stop()
		if _speech.backend_name() == "none" and not _speech.start():
			return false
		if _speech.backend_name() == "sapi_pending":
			# Give the first utterance a short, bounded chance to actually produce
			# audio before deciding the machine voice is unusable here.
			for i in 30:
				_speech.poll()
				if _speech.backend_name() != "sapi_pending":
					break
				OS.delay_msec(10)
		if not _speech.is_working() and not _speech._enable_bundled():
			return false
		_prime_voice_clips()
		return true
	if not _probe_done:
		_probe_done = true
		_speech.probe(SaveData.speech_voice, SaveData.speech_rate)
	if not _speech.is_available():
		return false
	if not _speech.start():
		return false
	# A system backend that has never produced audio is not a working channel.
	if _speech.backend_name() == "sapi_pending" or not _speech.is_working():
		if not _speech._enable_bundled():
			return false
	_prime_voice_clips()
	if announce:
		# A short confirmation that narration is really audible. Without this the
		# player cannot tell "no voices installed" from "working but quiet".
		speak(tr("语音已就绪"), Priority.HIGH, "ready", 0.0, false)
	return true


## Everything a player (or a reviewer) needs to know about what is really active.
## `speech_available` false means the feature is NOT functioning, whatever the
## setting says -- the report and the settings screen both surface this.
func bundled_voice_name() -> String:
	return _speech.bundled_voice_name() if _speech != null else ""


func capability_report() -> Dictionary:
	var muted := _is_muted()
	return {
		"colorblind_mode": SaveData.colorblind_mode,
		"colorblind_label": tr(SaveData.COLORBLIND_LABELS[SaveData.colorblind_mode]),
		"screen_reader_enabled": SaveData.screen_reader_enabled,
		"speech_status": _speech.status if _speech != null else A11ySpeech.Status.UNPROBED,
		"speech_available": _speech.is_available() if _speech != null else false,
		"speech_detail": _speech.detail() if _speech != null else tr("未检测"),
		"voices": _speech.voices.duplicate() if _speech != null else [],
		"speech_backend": _speech.backend_name() if _speech != null else "none",
		"bundled_voice": bundled_voice_name(),
		"audio_muted": muted,
		"audio_driver": AudioServer.get_driver_name(),
		"earcons_enabled": SaveData.earcons_enabled,
		"status_key": OS.get_keycode_string(_status_key),
		# Stated explicitly so nobody reads this as a full assistive-technology
		# claim. See ACCESSIBILITY.md.
		"os_screen_reader_active": _os_screen_reader_active(),
	}


## True when the user's own volume settings would make narration inaudible. Blind
## mode must report this instead of pretending to work.
func _is_muted() -> bool:
	var master := AudioServer.get_bus_index("Master")
	var sfx := AudioServer.get_bus_index("SFX")
	if master >= 0 and (AudioServer.is_bus_mute(master) \
			or AudioServer.get_bus_volume_db(master) <= -79.0):
		return true
	if sfx >= 0 and (AudioServer.is_bus_mute(sfx) \
			or AudioServer.get_bus_volume_db(sfx) <= -79.0):
		return true
	return false


func _os_screen_reader_active() -> bool:
	if not DisplayServer.has_method("accessibility_screen_reader_active"):
		return false
	return DisplayServer.accessibility_screen_reader_active()


# ================================================================ earcons
## Play a short cue. Never queued behind speech, so a dodge cue is never delayed
## by a long sentence.
##
## MENU cues are monophonic: the previous one is cut off first. The pool rotates
## players, and without this a fast double click left two chimes ringing over each
## other; the beat between them is what made button presses sound like a raspy
## "tear" instead of a clean ding. Gameplay cues keep the overlapping pool, where
## two different cues sounding together is informative rather than noise.
const MENU_EARCONS := ["menu_move", "menu_confirm", "menu_back", "menu_edge"]
func earcon(name: String) -> void:
	if (not SaveData.screen_reader_enabled and not _preview_running) or not SaveData.earcons_enabled:
		return
	if not _earcons.has(name):
		return
	if name in MENU_EARCONS:
		for other in _earcon_players:
			if other.playing:
				other.stop()
	var p := _earcon_players[_earcon_index]
	_earcon_index = (_earcon_index + 1) % _earcon_players.size()
	p.stream = _earcons[name]
	# Quiet accents reinforce words; they must not mask consonants.
	p.volume_db = -14.0 if name in ["jump", "crouch", "counter", "prepare", "cow", "act", "counter_prepare"] else -8.0
	p.play()


## The speech queue is also flushed when the mode is switched off mid-sentence.
func on_earcons_changed() -> void:
	if not SaveData.earcons_enabled:
		for player in _earcon_players:
			player.stop()


# ================================================================ immediate words / preview
func _prime_voice_clips() -> void:
	if _speech == null or not _speech.is_available():
		return
	var signature := (L10n.locale + _speech.active_voice + str(_speech.rate)).sha256_text()
	if signature == _clip_signature:
		return
	_clip_signature = signature
	_voice_clips.clear()
	for id in A11yPrompts.WORDS:
		_speech.request_clip(signature + "/" + String(id), tr(A11yPrompts.WORDS[id]))


func _on_clip_ready(id: String, path: String) -> void:
	var parts := id.split("/")
	if parts.size() != 2 or parts[0] != _clip_signature:
		return # Old language/voice replies must not replace current prompts.
	var clip := AudioStreamWAV.load_from_file(path)
	if clip != null:
		_voice_clips[parts[1]] = A11yPrompts.trim_wav(clip)


## A dedicated player starts this frame, never behind menu/status/health narration.
func _play_prompt(id: String, urgent := true) -> void:
	if not SaveData.screen_reader_enabled and not _preview_running:
		return
	var clip: AudioStreamWAV = _voice_clips.get(id)
	if clip == null:
		clip = A11yPrompts.bundled(id, L10n.locale)
	if urgent:
		stop_all_speech()
		for player in _earcon_players:
			player.stop()
	if clip != null:
		_prompt_player.stream = clip
		_prompt_player.play()
		_speaking_until = _now() + clip.get_length() + 0.06
	else:
		# An uncached locale still preempts immediately; never enqueue a late action.
		speak(tr(A11yPrompts.WORDS[id]), Priority.URGENT if urgent else Priority.HIGH,
			"", 0.15, false)
		_pump_speech(0.0)
	_prompt_focus_until = maxf(_speaking_until, _now() + 0.45)
	Audio.set_cue_focus(true)
	action_prompt_played.emit(id)


func prepare_preview() -> bool:
	# Probe is explicit and does not turn the feature on or save any preference.
	return _ensure_speech(false)


func preview_active() -> bool:
	return _preview_running


func stop_preview() -> void:
	var was_active := _preview_running
	_preview_running = false
	_preview_steps.clear()
	if was_active:
		stop_all_speech()
		for player in _earcon_players:
			player.stop()
		Haptics.stop_all()
	Audio.set_preview_halt(false)
	if was_active:
		preview_finished.emit()


func preview_sample(id: String) -> bool:
	if id not in ["instructions", "jump", "crouch", "counter", "damage", "death"]:
		return false
	stop_preview()
	stop_all_speech()
	_preview_running = true
	_preview_clock = 0.0
	Audio.set_preview_halt(true)
	var text := ""
	match id:
		"instructions":
			text = tr("先听准备提示，暂时不要操作。听到跳，按跳跃；听到蹲，按住下蹲。听到再跳，落地后再跳一次。听到松开下蹲，松开按键。反击时跳过奶牛，让奶牛撞上大鹅。行动口令只通过声音提示，不触发震动。手柄震动仅提示受伤和死亡。")
		"jump": text = tr("跳跃试听。准备跳只需等待；听到跳，立即按跳跃。")
		"crouch": text = tr("下蹲试听。准备蹲只需等待；听到蹲，按住下蹲；危险过去后松开。")
		"counter": text = tr("反击试听。准备反击只需等待；听到跳、反击，跳过奶牛，让奶牛撞上大鹅。")
		"damage": text = tr("受伤试听。短促震动表示受伤，不改变角色操作。")
		"death": text = tr("死亡试听。较长的两段震动表示本局结束。")
	# Missing speech remains an honest tone-only preview, never an availability claim.
	var ready := prepare_preview()
	if ready:
		speak(text, Priority.URGENT, "", 0.0, false)
	# Slow menu voices need a longer tutorial window; never interrupt a learner's
	# explanation with the sample action. English length estimates stay conservative.
	var slow_factor := pow(1.2, float(maxi(0, -SaveData.speech_rate)))
	var explanation_seconds := estimate_seconds(text)
	# The expanded sound-only teaching must finish before sample actions/end cut
	# narration off. Shipped PCM gives a real bound without altering speech queues.
	var bundled_explanation := A11yBundledSpeech.render(text, L10n.locale)
	if bundled_explanation != null:
		explanation_seconds = maxf(explanation_seconds, bundled_explanation.get_length())
	var start := explanation_seconds * slow_factor + 0.8 if ready else 0.2
	if id in ["jump", "crouch", "counter"]:
		_preview_steps.append({"at": start, "prompt": "prepare_" + id})
		_preview_steps.append({"at": start + PREPARE_ETA - (ACT_ETA_CROUCH if id == "crouch" else ACT_ETA_JUMP), "prompt": id})
		_preview_end = start + 2.3
	elif id in ["damage", "death"]:
		_preview_steps.append({"at": start, "event": id})
		_preview_end = start + (2.8 if id == "damage" else 1.8)
	else:
		_preview_end = start
	return ready or SaveData.earcons_enabled


func _tick_preview(delta: float) -> void:
	if not _preview_running:
		return
	_preview_clock += delta
	while not _preview_steps.is_empty() and _preview_clock >= float(_preview_steps[0]["at"]):
		var step: Dictionary = _preview_steps.pop_front()
		if step.has("prompt"):
			var id := String(step["prompt"])
			_play_prompt(id, true)
			earcon(id if id in ["jump", "crouch", "counter"] else "prepare")
		else:
			var id := String(step["event"])
			earcon(id)
			Haptics.preview("hurt" if id == "damage" else "death")
			speak(tr("受伤，剩余 %d 心") % 2 if id == "damage" else tr("本局结束"), Priority.URGENT, "", 0.0, false)
	if _preview_clock >= _preview_end:
		stop_preview()


# ================================================================ speech
## Queue an utterance.
##
## `dedup_key` suppresses an identical cue inside DEDUP_SECONDS, which is what
## stops a per-frame warning from narrating sixty times a second.
## `expiry` > 0 drops the utterance if it has not started within that many
## seconds: a late hazard cue is misinformation, so silence is preferred.
## `duck` asks for a short BGM dip so the words sit above the music.
func speak(text: String, priority := Priority.NORMAL, dedup_key := "",
		expiry := 0.0, duck := true) -> void:
	if (not SaveData.screen_reader_enabled and not _preview_running) or text.strip_edges().is_empty():
		return
	if not _ensure_speech():
		return
	var now := _now()
	if not dedup_key.is_empty():
		if _dedup.has(dedup_key) and now - float(_dedup[dedup_key]) < DEDUP_SECONDS:
			return
		_dedup[dedup_key] = now
	_queue_serial += 1
	if priority >= Priority.URGENT:
		# Preempt: drop everything pending and cut the current utterance short, so
		# an urgent dodge cue cannot wait behind a queued menu line.
		_queue.clear()
		_speech.stop_speaking()
		_speaking_until = 0.0
	var entry := {
		"text": tr(text), "priority": priority, "serial": _queue_serial,
		"expires_at": (now + expiry) if expiry > 0.0 else 0.0,
		"duck": duck,
	}
	_queue.append(entry)
	# Highest priority first, then FIFO, so urgent cues overtake queued ones.
	_queue.sort_custom(func(a, b):
		if int(a["priority"]) != int(b["priority"]):
			return int(a["priority"]) > int(b["priority"])
		return int(a["serial"]) < int(b["serial"]))
	if priority >= Priority.HIGH:
		Audio.set_speech_duck(true)


## Estimated spoken length. Chinese narration at rate 0 is roughly five
## characters per second; the constant is deliberately generous so the queue does
## not talk over itself.
static func estimate_seconds(text: String) -> float:
	return maxf(0.35, float(text.length()) / 5.0)


func stop_all_speech() -> void:
	_queue.clear()
	if _speech != null:
		_speech.stop_speaking()
	_speaking_until = 0.0
	if _prompt_player != null:
		_prompt_player.stop()
	_prompt_focus_until = 0.0
	Audio.set_cue_focus(false)
	Audio.set_speech_duck(false)


func _pump_speech(delta: float) -> void:
	if _speech == null:
		return
	_speech.poll()
	if _queue.is_empty():
		return
	var now := _now()
	if now < _speaking_until:
		return
	# Drop anything that has gone stale before it ever spoke.
	while not _queue.is_empty():
		var head: Dictionary = _queue[0]
		var expires := float(head["expires_at"])
		if expires > 0.0 and now > expires:
			_queue.remove_at(0)
			continue
		break
	if _queue.is_empty():
		return
	var entry: Dictionary = _queue.pop_front()
	if _speech.say(String(entry["text"]), int(entry["priority"])):
		_speaking_until = now + estimate_seconds(String(entry["text"]))
	else:
		_speaking_until = now + 0.25
	if not _queue.is_empty():
		Audio.set_speech_duck(true)


# ================================================================ run binding
## `game.gd` registers the active run so this layer can read the boss and player
## without reaching into scene-tree paths or adding groups.
func bind_run(node: Node) -> void:
	run = node
	_reset_run_state()


func unbind_run() -> void:
	stop_preview()
	stop_all_speech()
	run = null
	_reset_run_state()


## Called on every new run and every return to the title. Anything still being
## spoken belongs to the previous run and must not survive into this one.
func reset_run_cues() -> void:
	stop_all_speech()
	_reset_run_state()
	_dedup.clear()


func _reset_run_state() -> void:
	cue_kind = ""
	cue_action = ""
	cue_lane = -1
	cue_eta = -1.0
	cue_stage = "none"
	cue_lane_locked = false
	cue_double = false
	cue_proximity = -1.0
	_last_cue_key = ""
	_crouch_held_for = 0.0
	_crouch_release_warned = false
	_hearts_seen = -1
	_victory_seen = false
	_boss_phase_seen = 0
	_last_action = ""
	_damage_flash = 0.0
	cue_counter = false
	_road_threat_seen = ""
	_feather_cued.clear()


func _on_game_started() -> void:
	# A new run must never inherit a stale hazard announcement.
	stop_all_speech()
	_reset_run_state()
	_dedup.clear()
	if SaveData.screen_reader_enabled:
		earcon("menu_confirm")


func _on_game_paused(paused: bool) -> void:
	_last_cue_key = ""
	_feather_cued.clear()
	if paused:
		# Nothing from the frozen run may keep talking over the pause menu.
		stop_all_speech()
		_dedup.clear()
		if SaveData.screen_reader_enabled:
			earcon("menu_back")


func _on_player_died(reason: StringName) -> void:
	stop_all_speech()
	if not SaveData.screen_reader_enabled:
		return
	earcon("death")
	Audio.set_speech_duck(false)
	speak(_death_reason_text(reason), Priority.URGENT, "death", 0.0, false)


func _on_game_over(_score: int, _is_new_best: bool) -> void:
	# The result screen narrates itself; make sure no run cue survives into it.
	stop_all_speech()


func _death_reason_text(reason: StringName) -> String:
	match String(reason):
		"cactus":
			return tr("撞到仙人掌，倒下")
		"flying_cow":
			return tr("被飞牛撞到，倒下")
		"chaser":
			return tr("被奶牛追上")
		"boss_head":
			return tr("被诺米啄到，倒下")
		"boss_dive":
			return tr("被诺米俯冲撞到，倒下")
		"boss_feather":
			return tr("被羽毛打中，倒下")
	return tr("倒下")


# ================================================================ player feedback
func _on_player_landed(impact: float) -> void:
	if not SaveData.screen_reader_enabled:
		return
	earcon("land")
	# Landing already has a quiet tone. Repeating 'landed' competes with the
	# next hazard and conveys no decision, especially in closely spaced volleys.


func _on_crouch_ended() -> void:
	_crouch_held_for = 0.0
	_crouch_release_warned = false
	if SaveData.screen_reader_enabled:
		earcon("crouch_end")


func _on_player_jumped() -> void:
	_crouch_held_for = 0.0
	_crouch_release_warned = false


# ================================================================ hazard cues
## Road hazard. `kind` is the director's own kind, which is exactly the
## information the HUD already shows on screen. Fake cacti are deliberately
## indistinguishable here: the director reports them as ordinary cacti, and this
## layer must not leak which ones are harmless.
func _on_hazard_warning(kind: int, eta: float, urgency: float, source: String) -> void:
	if not SaveData.screen_reader_enabled:
		return
	# The road is deliberately bare during the arena, and the encounter has its
	# own lane cues. A stale road warning must not overwrite them.
	var boss = run.get("boss") if run != null else null
	if boss != null and is_instance_valid(boss) and bool(boss.get("active")):
		return
	var threat_key := "%d" % kind
	var world = run.get("world") if is_instance_valid(run) else null
	var chaser := false
	if is_instance_valid(world):
		if bool(world.get("quiet_road")):
			_clear_cue()
			return
		threat_key = "road_%s" % world.get("warn_threat_id")
		if bool(world.call("cow_active")):
			var cow_x := float(world.get("_cow_x"))
			var touch_x := WorldScroller.PLAYER_X - PlayerHorse.BODY_WIDTH * 0.5 - (WorldScroller.COW_WIDTH - 5.0)
			if cow_x < touch_x:
				var speed := maxf(1.0, float(world.get("speed")))
				var cow_eta := RoadModules.chaser_travel_px(cow_x, touch_x) / speed
				if cow_eta <= PREPARE_ETA and cow_eta < eta:
					chaser = true
					eta = cow_eta
					kind = 0 # Ground-level cow is jumped, unlike a flying cow.
					threat_key = "chaser"
	if kind < 0 or eta > PREPARE_ETA:
		_road_threat_seen = ""
		_clear_cue()
		return
	if threat_key != _road_threat_seen:
		_road_threat_seen = threat_key
		_last_cue_key = ""
	var is_cow := kind == 1
	cue_counter = false
	cue_kind = "road_chaser" if chaser else ("road_cow" if is_cow else "road_cactus")
	# A cactus is a ground hazard (jump, low lane); a flying cow is ducked under
	# (crouch, high lane). Both facts are already visible on screen.
	cue_action = "crouch" if is_cow else "jump"
	cue_lane = 0 if is_cow else 1
	cue_lane_locked = true
	cue_double = false
	cue_eta = eta
	cue_proximity = clampf(urgency, 0.0, 1.0)
	var act_eta := ACT_ETA_CROUCH if is_cow else ACT_ETA_JUMP
	if eta <= act_eta:
		_fire_act("road")
	else:
		# The cow gets its own timbre so it is never confused with a cactus by ear
		# alone -- the two demand opposite postures.
		_fire_prepare("road", "飞牛" if is_cow else "仙人掌", "cow" if is_cow else "prepare")
	cue_changed.emit()


## The "something is coming" stage. Names the hazard TYPE only. It deliberately
## does NOT name an action: the game's own warning contract reports type,
## direction and urgency, and at this range the required response is not yet the
## interesting information.
func _fire_prepare(channel: String, label: String, earcon_name := "prepare") -> void:
	cue_stage = "prepare"
	var key := "%s_prepare_%s" % [channel, label]
	if _last_cue_key == key:
		return
	_last_cue_key = key
	var prompt := "prepare"
	if cue_lane_locked and not cue_action.is_empty():
		# The tutorial explains paired attacks; don't squeeze a long 'twice' line
		# into the short first warning. Each contact gets its own short command.
		prompt = "prepare_" + cue_action
	_play_prompt(prompt, true)
	earcon(earcon_name)


## The "act now" stage. This is the cue that must be calibrated: too early and the
## jump lands short, too late and the hazard is already through.
func _fire_act(channel: String) -> void:
	cue_stage = "act"
	var key := "%s_act_%d" % [channel, cue_lane]
	if _last_cue_key == key:
		return
	_last_cue_key = key
	var action := cue_action
	if action.is_empty():
		# The lane is not committed, so the honest cue is "get ready", not an
		# action. Naming one here would invent information the game withholds.
		_play_prompt("prepare", true)
		earcon("act")
		return
	# One action per real contact: a pair gets a second separate jump, not a
	# rushed sentence telling the player to double-press while still airborne.
	_play_prompt(action, true)
	earcon(action)


func _action_word(action: String, double: bool) -> String:
	if action == "crouch":
		return tr("下蹲")
	if double:
		return tr("连跳两次")
	return tr("跳跃")


# ================================================================ boss cues
## Reads the NOMI encounter through its public read contract only.
##
## The lane is announced ONLY once the boss reports `locked`. While it reports
## `preparing` the authored lane is genuinely undetermined (`dive_select` hides it,
## `neck_track` follows the horse), so announcing it would be inventing a fact --
## and would make the mode actively harmful rather than helpful.
##
## `battle_time` is only read to schedule the second contact of a double feather;
## `_neck_lock_seconds` / `_dive_warning_seconds` are NOT read, because a private
## field can be renamed without any test noticing. The remaining read time is
## derived from the action's own total instead.
func _poll_boss(_delta: float) -> void:
	if not SaveData.screen_reader_enabled or run == null:
		return
	var boss = run.get("boss")
	if boss == null or not is_instance_valid(boss):
		return
	if not bool(boss.get("active")) or bool(boss.get("finished")):
		return
	var action := String(boss.get("action"))
	if action != _last_action:
		_on_boss_action_changed(action)
	var lane := int(boss.get("attack_lane"))
	var changed := false
	# The counter window is checked FIRST and takes ownership of the cue while it is
	# open. During a rest the normal chain would otherwise call `_clear_cue()` every
	# frame, which resets the dedup key and would re-speak the counter cue 60 times a
	# second. A rest has no dodge to announce, so nothing is lost by prioritising it.
	if _counter_window_open(boss):
		changed = _apply_counter_cue(boss)
	else:
		if cue_counter:
			cue_counter = false
			changed = true
		if _poll_flying_feathers(boss):
			changed = true
		elif action == "feather_warning":
			changed = _set_boss_cue("boss_feather", lane,
				_boss_contact_eta(boss, action)) or changed
		elif action == "neck_lock":
			changed = _set_boss_cue("boss_neck", lane,
				_boss_contact_eta(boss, action)) or changed
		elif action == "dive_warning":
			changed = _set_boss_cue("boss_dive", lane,
				_boss_contact_eta(boss, action)) or changed
		elif String(boss.call("heavy_warning_state")) == "preparing":
			# Committed to an attack, lane still hidden. Naming an action here would
			# be inventing the one fact the game deliberately withholds.
			changed = _assign_cue("boss_neck" if action == "neck_track" else "boss_dive",
				"", -1, false, false, _boss_contact_eta(boss, action), -1.0)
			if changed:
				_fire_prepare("boss", "诺米准备")
		else:
			changed = _clear_cue() or changed
	if changed:
		cue_changed.emit()


## Follow REAL flying feathers, including the interval after feather_warning.
## Previously that interval cleared the cue: the first feather never reached an
## action threshold while the warning was up. Each physical contact is now keyed
## by its fixed-step arrival time; pairs are two separate, correctly timed actions.
func _poll_flying_feathers(boss) -> bool:
	var nearest: Dictionary = {}
	var eta := INF
	var contact_x := WorldScroller.PLAYER_X + PlayerHorse.BODY_WIDTH * 0.5 + FEATHER_SIZE_X * 0.5
	for feather in boss.get("feathers"):
		var point: Vector2 = feather["position"]
		if point.x <= contact_x or bool(feather.get("consumed", false)):
			continue
		var lead := (point.x - contact_x) / maxf(1.0, float(feather.get("speed", FEATHER_SPEED)))
		if lead < eta:
			nearest = feather
			eta = lead
	if nearest.is_empty() or eta > PREPARE_ETA:
		return false
	var lane := int(nearest.get("lane", 1))
	var action := "crouch" if lane == 0 else "jump"
	_assign_cue("boss_feather", action, lane, true, bool(nearest.get("pair", false)), eta, -1.0)
	var key := "%d_%d" % [int(round((float(boss.get("battle_time")) + eta) / RoadModules.DT)), lane]
	var act_eta := ACT_ETA_CROUCH if lane == 0 else ACT_ETA_JUMP
	if eta <= act_eta:
		cue_stage = "act"
		if not _feather_cued.has(key):
			_feather_cued[key] = true
			var second := int(nearest.get("pair_index", 0)) > 0
			_play_prompt("again" if second and lane == 1 else action, true)
			earcon(action)
	else:
		cue_stage = "prepare"
	return true


## The 反击机会 window: during a rest the encounter sends a cow down the road, and
## the horse must JUMP it so the cow continues on and strikes Nomi. It is the one
## moment where the correct action is not a dodge, so it gets its own words and its
## own earcon rather than reusing the hazard cue -- "jump" alone would be honest but
## would leave a blind player unable to tell a counter from a cactus.
##
## The window is read from the encounter's own `cow_approach_left`, which counts to
## the cow reaching the horse, so it tracks real motion instead of a guess.
func _counter_window_open(boss) -> bool:
	if bool(boss.get("cow_pending")):
		pass
	elif bool(boss.get("cow_in_flight")) and not bool(boss.get("cow_crossed_horse")):
		pass
	else:
		return false
	var approach := float(boss.get("cow_approach_left"))
	# Before the cow is close enough to act on there is nothing to say yet; the
	# encounter's own 1.5 s warning is the prepare stage.
	return approach >= 0.0 and approach <= PREPARE_ETA


func _apply_counter_cue(boss) -> bool:
	cue_counter = true
	cue_double = false
	cue_lane = 1 # The counter cow runs on the ground: jump over it.
	cue_lane_locked = true
	cue_action = "jump"
	cue_eta = float(boss.get("cow_approach_left"))
	cue_proximity = clampf(1.0 - cue_eta / PREPARE_ETA, 0.0, 1.0)
	var changed := _assign_cue("boss_counter", "jump", 1, true, false, cue_eta,
		cue_proximity)
	if cue_eta <= COUNTER_ETA:
		cue_stage = "act"
		if _last_cue_key != "counter_act":
			_last_cue_key = "counter_act"
			_play_prompt("counter", true)
			earcon("counter")
	else:
		cue_stage = "prepare"
		if _last_cue_key != "counter_prepare":
			_last_cue_key = "counter_prepare"
			_play_prompt("prepare_counter", true)
			earcon("counter_prepare")
	return changed


## Assign the cue fields, reporting whether anything actually changed. Emitting
## `cue_changed` unconditionally would fire it 60 times a second.
func _assign_cue(kind: String, action: String, lane: int, locked: bool,
		double: bool, eta: float, proximity: float) -> bool:
	if cue_kind == kind and cue_action == action and cue_lane == lane \
			and cue_lane_locked == locked and cue_double == double \
			and is_equal_approx(cue_eta, eta) and is_equal_approx(cue_proximity, proximity):
		return false
	cue_kind = kind
	cue_action = action
	cue_lane = lane
	cue_lane_locked = locked
	cue_double = double
	cue_eta = eta
	cue_proximity = proximity
	return true


func _clear_cue() -> bool:
	if cue_kind.is_empty() and cue_stage == "none":
		return false
	_assign_cue("", "", -1, false, false, -1.0, -1.0)
	cue_stage = "none"
	cue_counter = false
	_last_cue_key = ""
	return true


func _set_boss_cue(kind: String, lane: int, eta: float) -> bool:
	# Lane 0 is the upper lane: crouch under it (the collision is crouch-only).
	# Lane 1 is the lower lane: jump it. Verified against `_tick_feathers` and the
	# neck/dive `grounded_duck` exemptions, not assumed from the names.
	var action := "crouch" if lane == 0 else "jump"
	var changed := _assign_cue(kind, action, lane, true, cue_double, eta, -1.0)
	var act_eta := ACT_ETA_CROUCH if action == "crouch" else ACT_ETA_JUMP
	if eta <= act_eta:
		_fire_act("boss")
	else:
		_fire_prepare("boss", "诺米高位" if lane == 0 else "诺米低位")
	return changed


func _on_boss_action_changed(action: String) -> void:
	_last_action = action
	# A fired pair remains in flight after the warning state ends.
	# Its second contact must retain its identity through that transition.
	# A new action invalidates the previous action's "already announced" key.
	_last_cue_key = ""
	if action != "feather_warning":
		return
	var boss = run.get("boss")
	cue_double = boss != null and bool(boss.call("feather_pair_armed"))


## Seconds from NOW until this attack's first real contact with the horse.
##
## Derived from the boss's own action clock plus the projectile's real travel
## time, so it tracks actual motion. The previous action's remaining time is not
## needed: only `action_left` and the fixed geometry are used.
func _boss_contact_eta(boss, action: String) -> float:
	var left := float(boss.get("action_left"))
	match action:
		"feather_warning":
			# The feather starts at HOME and must reach the horse's front edge.
			# `(710 - (360 + 20 + 18)) / 380` = 0.821 s of real travel.
			var contact_x: float = WorldScroller.PLAYER_X \
				+ PlayerHorse.BODY_WIDTH * 0.5 + FEATHER_SIZE_X * 0.5
			var travel: float = (FEATHER_HOME_X - contact_x) / FEATHER_SPEED
			return left + maxf(0.0, travel)
		"neck_lock":
			return left + NECK_CONTACT_LEAD
		"dive_warning":
			return left + DIVE_CONTACT_LEAD
	return -1.0


# ================================================================ per-frame
## The two modes have different needs, so the early-outs are ordered carefully:
## speech pumping must happen even with no run (menu narration), and the
## colour-blind overlay must be refreshed even when the screen reader is off.
func _process(delta: float) -> void:
	if _speech != null:
		_speech.set_volume(int(round(SaveData.effective_master_volume() * SaveData.effective_sfx_volume() * 100.0)))
	_tick_preview(delta)
	_pump_speech(delta)
	var speaking := _now() < maxf(_speaking_until, _prompt_focus_until)
	var live_speaker := _speech != null and _speech.is_speaking_now()
	Audio.set_cue_focus(speaking or live_speaker)
	if not speaking and not live_speaker and _queue.is_empty():
		Audio.set_speech_duck(false)
	if scene_visuals_frozen:
		return
	if _damage_flash > 0.0:
		_damage_flash = maxf(0.0, _damage_flash - delta)
	var colorblind := colorblind_active()
	var reader := SaveData.screen_reader_enabled
	if not colorblind and not reader:
		if _overlay != null:
			_overlay.visible = false
		return
	var live := run != null and is_instance_valid(run)
	var run_state: Variant = run.get("state") if live else null
	if live:
		# Visual synchronization remains live in menus/countdown too. Only gameplay
		# narration is gated; otherwise returning from ascension strands the overlay.
		_poll_hearts()
		if reader and not get_tree().paused and (run_state == null or int(run_state) == 2):
			_poll_boss(delta)
			_poll_crouch_limit(delta)
			_poll_victory()
	if _overlay != null:
		_overlay.sync()


## Read-only accessors for the colour-blind overlay. The overlay reads the cue
## through these rather than duplicating the derivation, so the drawn cue and the
## spoken cue can never disagree.
func damage_flash() -> float:
	return _damage_flash


func observed_hearts() -> int:
	return _hearts_seen


func observed_heart_limit() -> int:
	if run != null and is_instance_valid(run) and run.has_method("challenge_heart_limit"):
		return int(run.call("challenge_heart_limit"))
	return HUD_HEART_LIMIT


func observed_challenge() -> bool:
	if run == null or not is_instance_valid(run):
		return false
	# Challenge mode is the only mode that shows hearts at all.
	return int(run.get("run_mode")) == 1


## Holding crouch past CROUCH_MAX_SECONDS stands the horse up on its own, which
## loses the dodge the player was holding for. Warn before that happens.
##
## Read through `is_ducking()` rather than comparing the `state` enum: the enum is
## an int, so `String(state)` would be "2" and never match "duck" -- a cue that
## silently never fires.
func _poll_crouch_limit(delta: float) -> void:
	var player = run.get("player")
	if player == null or not is_instance_valid(player):
		return
	if not bool(player.call("is_ducking")):
		_crouch_held_for = 0.0
		_crouch_release_warned = false
		return
	_crouch_held_for += delta
	if not SaveData.screen_reader_enabled or _crouch_release_warned:
		return
	if _crouch_held_for >= RoadModules.CROUCH_MAX_SECONDS - CROUCH_RELEASE_WARN:
		_crouch_release_warned = true
		_play_prompt("release", true)
		earcon("crouch_end")


func _poll_hearts() -> void:
	var hearts = run.get("hearts")
	if hearts == null:
		return
	var value := int(hearts)
	if _hearts_seen < 0:
		_hearts_seen = value
		return
	if value < _hearts_seen:
		_damage_flash = 0.9
		if SaveData.screen_reader_enabled and value > 0 and (run.get("state") == null or int(run.get("state")) == 2):
			earcon("damage")
			speak(tr("受伤，剩余 %d 心") % value, Priority.URGENT, "", 0.0, false)
	elif value > _hearts_seen:
		if SaveData.screen_reader_enabled:
			speak(tr("恢复，%d 心") % value, Priority.NORMAL, "", 0.0, false)
	_hearts_seen = value


func _poll_victory() -> void:
	var boss = run.get("boss")
	if boss == null or not is_instance_valid(boss):
		return
	var phase := int(boss.get("phase"))
	if phase > _boss_phase_seen:
		# `phase` also counts the intro (0) and the post-defeat stage, so only a
		# genuine combat-stage advance is announced.
		var announced := phase > 1
		_boss_phase_seen = phase
		if announced and SaveData.screen_reader_enabled:
			earcon("phase_change")
			speak(tr("阶段 %d") % phase, Priority.HIGH, "phase_%d" % phase, 0.0, false)
		return
	if bool(boss.get("finished")) and not _victory_seen:
		_victory_seen = true
		if SaveData.screen_reader_enabled:
			earcon("victory")
			speak(tr("挑战成功，诺米被撞飞"), Priority.URGENT, "victory", 0.0, false)


## Called by `game.gd` when the boss's cow actually hits the goose.
func on_cow_hit_goose() -> void:
	if not SaveData.screen_reader_enabled:
		return
	earcon("cow_hit_goose")
	speak(tr("奶牛撞上诺米"), Priority.HIGH, "cow_goose", 0.0, false)


## The rescue cow charges in from the right and rams Nomi. A blind player must get
## an earcon AND a spoken warning the moment the charge begins, not only on the
## impact, or the beat reads as a silent gap followed by a sudden crash.
func on_rescue_cow_charge() -> void:
	if not SaveData.screen_reader_enabled:
		return
	earcon("cow")
	speak(tr("奶牛冲过来了，小心"), Priority.HIGH, "cow_charge", 0.0, false)


func on_boss_begun() -> void:
	if not SaveData.screen_reader_enabled:
		return
	earcon("boss_start")
	speak(tr("诺米出现，躲开上下两路攻击"), Priority.HIGH, "boss_start", 0.0, false)


# ================================================================ status query
## The remappable status key. `_input` is used rather than the `pause` action
## because this key must work in every scene, including the ones that do not
## process gameplay input.
func _input(event: InputEvent) -> void:
	if is_instance_valid(run) and run.has_method("is_cutscene_locked") and run.is_cutscene_locked():
		return
	if not (event is InputEventKey):
		return
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return
	if _status_key_capture:
		_status_key_capture = false
		# Escape abandons the capture and leaves the old key in place, so the row
		# cannot be used to accidentally unset the only way to query status.
		if int(key.keycode) != KEY_ESCAPE:
			set_status_key(int(key.keycode))
		else:
			status_key_changed.emit(_status_key)
			if SaveData.screen_reader_enabled:
				speak(tr("已取消"), Priority.HIGH, "", 0.0, false)
		get_viewport().set_input_as_handled()
		return
	if not SaveData.screen_reader_enabled:
		return
	if int(key.keycode) != _status_key and int(key.physical_keycode) != _status_key:
		return
	get_viewport().set_input_as_handled()
	speak(status_report(), Priority.HIGH, "", 0.0, false)


## A full spoken snapshot of everything the player could see on the HUD. This is
## the manual-play lifeline: it never plays the game for the player, it only
## reports state on request.
func status_report() -> String:
	if run == null or not is_instance_valid(run):
		return tr("不在游戏中")
	var parts: Array[String] = []
	var hearts = run.get("hearts")
	if hearts != null:
		parts.append(tr("%d 心") % int(hearts))
	var score = run.get("score")
	if score != null:
		parts.append(tr("得分 %d") % int(score))
	var world = run.get("world")
	if world != null and is_instance_valid(world):
		var meters = world.call("distance_meters")
		parts.append(tr("%d 米") % int(meters))
		parts.append(tr("速度 %d") % int(round(float(world.get("speed")))))
	var boss = run.get("boss")
	if boss != null and is_instance_valid(boss) and bool(boss.get("active")):
		var text := String(boss.call("status_text"))
		if not text.is_empty():
			parts.append(tr(text))
	# The imminent hazard is the single most useful thing to repeat.
	if cue_kind == "boss_counter" and cue_eta >= 0.0:
		# The counter is not a hazard: it is the one chance to hit back, so it is
		# reported as an opportunity rather than as "something is about to hit you".
		parts.append(tr("反击机会 还有 %.1f 秒，跳过奶牛") % cue_eta)
	elif not cue_kind.is_empty() and cue_eta >= 0.0:
		var hazard := tr("仙人掌") if cue_kind == "road_cactus" else \
			(tr("飞牛") if cue_kind == "road_cow" else tr("诺米攻击"))
		parts.append(tr("%s 还有 %.1f 秒") % [hazard, cue_eta])
	return tr("，").join(parts)


func set_status_key(keycode: int) -> void:
	_status_key = keycode
	_status_key_capture = false
	SaveData.set_meta("a11y_status_key", keycode)
	SaveData.save_accessibility()
	status_key_changed.emit(keycode)
	if SaveData.screen_reader_enabled:
		speak(tr("状态查询键改为 %s") % OS.get_keycode_string(keycode),
			Priority.HIGH, "", 0.0, false)


func status_key() -> int:
	return _status_key


func begin_status_key_capture() -> void:
	_status_key_capture = true


func cancel_status_key_capture() -> void:
	_status_key_capture = false


func is_capturing_status_key() -> bool:
	return _status_key_capture


# ================================================================ menu narration
## Announce a menu row: its name, its current value, and where the highlight is.
## The full row vocabulary the brief asks for (name + value + position) lives
## here so every menu narrates identically.
func announce_row(name: String, value := "", index := -1, total := -1) -> void:
	if not SaveData.screen_reader_enabled or _preview_running:
		return
	# Focus describes the current row, never a backlog of rows already left.
	stop_all_speech()
	var text := tr(name)
	if not value.is_empty():
		text += tr("，") + tr(value)
	if index >= 0 and total > 0:
		text += tr("，第 %d 项，共 %d 项") % [index + 1, total]
	speak(text, Priority.NORMAL, "row_" + name, 0.0, false)


func announce_confirm(name: String) -> void:
	if not SaveData.screen_reader_enabled:
		return
	_play_confirm_tone()
	speak(tr(name), Priority.HIGH, "", 0.0, false)


func announce_back(where := "返回") -> void:
	if not SaveData.screen_reader_enabled:
		return
	earcon("menu_back")
	speak(tr(where), Priority.HIGH, "", 0.0, false)


func announce_move() -> void:
	if not SaveData.screen_reader_enabled:
		return
	earcon("menu_move")


func announce_edge() -> void:
	if not SaveData.screen_reader_enabled:
		return
	# An earcon and nothing more. Speaking a word at every edge press would flood
	# the channel with chatter the player did not ask for; a distinct tone already
	# says "there is nothing further this way".
	earcon("menu_edge")


## Every focus change anywhere in the game is narrated from here.
##
## WHY THE VIEWPORT SIGNAL: the game has four separate menus (title, settings,
## pause, results) plus the fake-cactus scene, each built in its own script. Hooking
## the viewport means all of them are covered by one implementation, and the
## narration vocabulary cannot drift between them. A menu that takes focus is
## narrated; nothing has to opt in.
##
## Position is included so a blind player can tell "I am on the third of seven
## rows" rather than only hearing the row's own text.
func _on_focus_changed(control: Control) -> void:
	if not SaveData.screen_reader_enabled or control == null:
		return
	# The navigation TONE comes before every narration guard on purpose. It must not
	# depend on the row having a readable label or being fully visible yet: the tone is
	# the "focus moved" signal, and dropping it because a label was momentarily empty
	# left button presses silent. A click fires focus-change then the press, so the move
	# tone also steps aside when a confirm is already sounding.
	if control.focus_mode != Control.FOCUS_NONE and not _confirm_tone_active():
		earcon("menu_move")
	# Only narrate focus that the player can actually see and reach.
	if not control.is_visible_in_tree() or control.focus_mode == Control.FOCUS_NONE:
		return
	var info := describe_control(control)
	var name := String(info["name"])
	if name.strip_edges().is_empty():
		return
	var siblings := _focusable_siblings(control)
	var index := siblings.find(control)
	announce_row(name, String(info["value"]), index, siblings.size())


## True while a confirm tone started within the last few milliseconds. Godot delivers
## `gui_focus_changed` immediately before the button's `pressed`, so this is what lets
## the move tone step aside for the confirm instead of overlapping it.
func _confirm_tone_active() -> bool:
	return _now() - _last_confirm_tone_at < CONFIRM_TONE_WINDOW


func _play_confirm_tone() -> void:
	_last_confirm_tone_at = _now()
	earcon("menu_confirm")


## Universal activation tone for every interactive settings control while screen reader
## mode is on. `pressed` alone was NOT full coverage: the settings card is built from
## CheckBox, OptionButton and HSlider, and only CheckBox goes through `pressed`.
##   * OptionButton emits `item_selected` when a popup row is chosen (never `pressed`)
##   * HSlider is not a BaseButton at all; arrowing it emits only `value_changed`
## so a blind player got no tone for picking a dropdown entry or adjusting a slider.
func _on_node_added(node: Node) -> void:
	if node is BaseButton:
		node.pressed.connect(_on_any_button_pressed)
	if node is CheckBox:
		node.toggled.connect(_on_any_control_changed)
	if node is OptionButton:
		node.item_selected.connect(_on_any_option_selected)
	if node is HSlider:
		node.value_changed.connect(_on_any_slider_changed)


func _on_any_button_pressed() -> void:
	if not SaveData.screen_reader_enabled:
		return
	_play_confirm_tone()


func _on_any_control_changed(_value: Variant) -> void:
	if not SaveData.screen_reader_enabled:
		return
	_play_confirm_tone()


func _on_any_option_selected(_index: int) -> void:
	if not SaveData.screen_reader_enabled:
		return
	_play_confirm_tone()


## A slider fires `value_changed` for every step, which would machine-gun the tone.
## The row already narrates its value, so the tone is rate-limited to a short window.
func _on_any_slider_changed(_value: float) -> void:
	if not SaveData.screen_reader_enabled:
		return
	var now := _now()
	if now - _last_slider_tone_at < SLIDER_TONE_MIN_GAP:
		return
	_last_slider_tone_at = now
	_play_confirm_tone()


## The focusable controls sharing a parent with `control`, in tree order. This is
## what makes "第 3 项，共 7 项" mean something to a listener: it is the same list the
## d-pad actually walks.
func _focusable_siblings(control: Control) -> Array[Control]:
	var result: Array[Control] = []
	var parent := control.get_parent()
	if parent == null:
		return result
	_collect_focusable(parent, result)
	return result


func _collect_focusable(node: Node, into: Array[Control]) -> void:
	for child in node.get_children():
		if child is Control:
			var c := child as Control
			if c.focus_mode != Control.FOCUS_NONE and c.is_visible_in_tree():
				into.append(c)
		# Rows are wrapped in HBox/VBox containers, so the walk has to descend.
		_collect_focusable(child, into)


## The text a focused Control should be announced with. Reads only what the
## control already displays, so narration cannot describe a state the player
## cannot also reach by looking.
func describe_control(control: Control) -> Dictionary:
	var name := ""
	var value := ""
	if control is Button or control is CheckBox or control is CheckButton:
		name = tr((control as Button).text)
		# An ICON button has no text of its own, so it carries its name in
		# `a11y_label`. Without this the speaker would be announced as nothing at all,
		# which is worse for a screen-reader user than any wording mismatch.
		if name.is_empty():
			name = tr(String(control.get_meta("a11y_label", "")))
		# A button that opens a submenu can carry a digest of what is inside, so the
		# player hears the current state without walking the whole submenu. Buttons
		# have no value of their own, so this is the only way to say it.
		value = tr(String(control.get_meta("a11y_value", "")))
		# A toggle-style icon button states its own on/off through `a11y_state`.
		var state := String(control.get_meta("a11y_state", ""))
		if not state.is_empty():
			value = tr(state)
	elif control is Label:
		name = tr((control as Label).text)
	if control is CheckBox or control is CheckButton:
		value = tr("已开启") if (control as BaseButton).button_pressed else tr("已关闭")
	elif control is HSlider:
		var slider := control as HSlider
		name = tr(String(slider.get_meta("a11y_label", "滑块")))
		# Compute the fraction from the slider's OWN range. Assuming 0..1 would
		# narrate a 0..100 slider as "100%" at every position, which is worse than
		# saying nothing: it is confidently wrong.
		var span := slider.max_value - slider.min_value
		var fraction := 0.0 if span <= 0.0 \
			else clampf((slider.value - slider.min_value) / span, 0.0, 1.0)
		value = tr("%d%%") % int(round(fraction * 100.0))
	elif control is OptionButton:
		var option := control as OptionButton
		name = tr(String(option.get_meta("a11y_label", "选项")))
		if option.selected >= 0:
			value = tr(option.get_item_text(option.selected))
	return {"name": name, "value": value}


func _now() -> float:
	return float(Time.get_ticks_msec()) / 1000.0
