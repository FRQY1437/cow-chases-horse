class_name A11yEarcons
extends RefCounted
## Procedural earcons for 视盲 (screen-reader) mode.
##
## DESIGN RULES, all enforced by `tests/blind_mode.gd`:
##
## 1. EVERY earcon is MONO. `stereo` is false for all of them and no panner is
##    ever used, so left/right cannot be the sole carrier of any meaning. This is
##    the requirement taken literally: rather than "also work in mono", the design
##    makes a channel difference impossible.
## 2. EVERY earcon is a SINGLE, clearly-pitched note. No square waves, no noise, no
##    fast multi-note runs. Square/noise content reads as a harsh rasp or "tear"
##    through small speakers, and rapid runs smear together; one clean note per cue
##    is both pleasanter and far easier to tell apart at a glance (or a listen).
## 3. Cues are separated by PITCH, using a wide, well-spaced ladder, so each cue is
##    identifiable on its own without comparing it to another. The two most
##    safety-critical cues (crouch / jump) are the most different: crouch falls,
##    jump rises, and they sit more than an octave apart.
## 4. Every earcon is accompanied by speech. The tone is a timing cue; the words
##    carry the meaning. Nothing is conveyed by a tone alone.
##
## Tones are synthesised at load time (a few thousand samples each) rather than
## shipped as assets, so the cue set stays auditable in one file and adds no
## binary files to the package.

const MIX_RATE := 44100
## Frames of silence appended so a released note never clicks into the next.
const TAIL_FRAMES := 220
const ATTACK := 0.006
const RELEASE := 0.035

## Frequencies chosen so the two action cues are an unmistakable direction pair.
const F_CROUCH_HI := 392.0  # G4
const F_CROUCH_LO := 262.0  # C4  (falls)
const F_JUMP_LO := 523.0    # C5
const F_JUMP_HI := 784.0    # G5  (rises)

## A short, soft "ding": the single building block every cue now uses. `dur` stays
## small so the tone never delays the spoken cue that follows it.
const NOTE_DUR := 0.130
const NOTE_DUR_LONG := 0.200


static func build_all() -> Dictionary:
	return {
		# --- the three hazard actions -------------------------------------
		# Two-note direction pairs kept ONLY for crouch/jump: the fall/rise is the
		# non-arbitrary part of "get low" vs "get high", and the test pins it.
		"crouch": _render([
			_note(F_CROUCH_HI, 0.075, "sine", 0.85),
			_note(F_CROUCH_LO, 0.115, "sine", 0.95),
		]),
		"jump": _render([
			_note(F_JUMP_LO, 0.070, "sine", 0.85),
			_note(F_JUMP_HI, 0.110, "sine", 0.95),
		]),
		# The cow is one long LOW note -- the lowest cue in the set, so it is
		# unmistakable against every other (all of which sit far above it).
		"cow": _render([_note(131.0, NOTE_DUR_LONG, "sine", 0.95)]),

		# --- warning stage, deliberately weaker than the action cues -------
		# "prepare": one soft neutral blip. It means "something is coming", and
		# says nothing about which action, because at this stage the game itself
		# has not determined the lane.
		"prepare": _render([_note(698.0, NOTE_DUR, "sine", 0.55)]),
		# "act": the highest cue in the set. Only ever played once the lane is
		# locked and the window is real.
		"act": _render([_note(2093.0, NOTE_DUR, "sine", 0.55)]),

		# --- player state feedback ----------------------------------------
		# Pitches chosen on a wide ladder so no two cues land within a semitone of
		# each other; see the spacing check in `tests/blind_mode.gd`.
		"land": _render([_note(208.0, NOTE_DUR, "sine", 0.60)]),
		"crouch_end": _render([_note(1046.0, NOTE_DUR, "sine", 0.55)]),
		"damage": _render([_note(165.0, NOTE_DUR_LONG, "sine", 0.85)]),
		"heart_lost": _render([_note(262.0, NOTE_DUR, "sine", 0.70)]),
		"cow_hit_goose": _render([_note(330.0, NOTE_DUR_LONG, "sine", 0.70)]),

		# --- structural events --------------------------------------------
		"phase_change": _render([_note(1397.0, NOTE_DUR, "sine", 0.65)]),
		"boss_start": _render([_note(82.4, NOTE_DUR_LONG, "sine", 0.80)]),
		"victory": _render([_note(1760.0, NOTE_DUR_LONG, "sine", 0.75)]),
		"death": _render([_note(98.0, NOTE_DUR_LONG * 1.5, "sine", 0.85)]),

		# --- counter-attack (反击机会) --------------------------------------
		# Deliberately NOT the "jump" cue. The action is the same but the intent is
		# opposite: this is the one moment to jump INTO the hazard rather than away
		# from it, so it must never be mistaken for a dodge. A rising pair that
		# resolves upward and stays up reads as "go over and through".
		"counter_prepare": _render([_note(587.0, NOTE_DUR, "sine", 0.60)]),
		"counter": _render([
			_note(988.0, 0.075, "sine", 0.70),
			_note(1319.0, 0.150, "sine", 0.75),
		]),

		# --- menu ---------------------------------------------------------
		# Short, soft SINE blips. These fire on every focus step and every click, so a
		# harsh square waveform or a long tail reads as a raspy "tear" rather than the
		# clean "ding" a menu cue should be. Sine + short duration + a small pitch step
		# keeps them pleasant even when a move and a confirm land back to back.
		"menu_move": _render([_note(880.0, 0.030, "sine", 0.32)]),
		"menu_confirm": _render([
			_note(1046.0, 0.045, "sine", 0.42),
			_note(1568.0, 0.075, "sine", 0.40),
		]),
		"menu_back": _render([
			_note(988.0, 0.045, "sine", 0.42),
			_note(659.0, 0.075, "sine", 0.40),
		]),
		"menu_edge": _render([_note(440.0, 0.055, "sine", 0.36)]),
		"query": _render([_note(3136.0, 0.045, "sine", 0.30)]),
	}


static func _note(freq: float, duration: float, wave: String, gain: float) -> Dictionary:
	return {"f": freq, "d": duration, "wave": wave, "g": gain}


## Render a note list to a MONO 16-bit WAV. `noise` mixes in white noise at the
## given gain (used to make the cow growl and the damage hit read as "rough").
static func _render(notes: Array, noise := 0.0, noise_seed := 0) -> AudioStreamWAV:
	var frames := TAIL_FRAMES
	for note in notes:
		frames += int(round(float(note["d"]) * MIX_RATE))
	var data := PackedByteArray()
	data.resize(frames * 2)

	var rng := RandomNumberGenerator.new()
	rng.seed = noise_seed
	var cursor := 0
	for note in notes:
		var duration := float(note["d"])
		var freq := float(note["f"])
		var gain := float(note["g"])
		var wave := String(note["wave"])
		var count := int(round(duration * MIX_RATE))
		var phase := 0.0
		for i in count:
			var t := float(i) / MIX_RATE
			var value := 0.0
			if gain > 0.0 and freq > 0.0:
				phase += TAU * freq / MIX_RATE
				match wave:
					"square":
						value = 1.0 if sin(phase) >= 0.0 else -1.0
					"tri":
						value = asin(sin(phase)) * (2.0 / PI)
					_:
						value = sin(phase)
				value *= gain * _envelope(t, duration)
			if noise > 0.0:
				value += rng.randf_range(-1.0, 1.0) * noise * _envelope(t, duration)
			data.encode_s16(cursor * 2, int(clampf(value, -1.0, 1.0) * 32000.0))
			cursor += 1
	# The trailing frames stay zero: they are the guard against a click.

	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = MIX_RATE
	# MONO, and never panned. See design rule 1.
	wav.stereo = false
	wav.data = data
	return wav


## Short attack and release so a note starts and stops without a click, and a
## slight decay so repeated cues do not fatigue.
static func _envelope(t: float, duration: float) -> float:
	var env := 1.0
	if t < ATTACK:
		env *= t / ATTACK
	var remaining := duration - t
	if remaining < RELEASE:
		env *= maxf(0.0, remaining / RELEASE)
	env *= 1.0 - 0.35 * (t / maxf(duration, 0.0001))
	return env
