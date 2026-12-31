class_name A11yPrompts
extends RefCounted
## Words, not unexplained beeps. The same IDs power live cues and the tutorial.
## Chinese/English defaults ship as mono clips; selected voice/rate is cached by
## the speech bridge before play. Other locales use their installed TTS voice.
const WORDS := {
	"prepare": "准备",
	"prepare_jump": "准备跳",
	"prepare_crouch": "准备蹲",
	"prepare_counter": "准备反击",
	"prepare_double": "准备，跳两次",
	"jump": "跳",
	"crouch": "蹲",
	"again": "再跳",
	"counter": "跳，反击",
	"release": "松开下蹲",
}

static func bundled(id: String, locale: String) -> AudioStreamWAV:
	if locale not in ["zh_CN", "en"] or not WORDS.has(id):
		return null
	var path := "res://assets/audio/a11y/%s/%s.wav" % [locale, id]
	if not ResourceLoader.exists(path):
		return null
	return load(path) as AudioStreamWAV

## SAPI adds leading/trailing silence. Strip that silence, never phonemes, so
## the first word starts immediately when the real action window opens.
static func trim_wav(wav: AudioStreamWAV) -> AudioStreamWAV:
	if wav == null or wav.stereo or wav.format != AudioStreamWAV.FORMAT_16_BITS:
		return wav
	var frames := wav.data.size() / 2
	var first := 0
	var last := frames - 1
	while first < frames and absi(wav.data.decode_s16(first * 2)) < 100:
		first += 1
	while last > first and absi(wav.data.decode_s16(last * 2)) < 100:
		last -= 1
	if first >= frames:
		return wav
	first = maxi(0, first - int(wav.mix_rate * 0.005))
	last = mini(frames - 1, last + int(wav.mix_rate * 0.025))
	wav.data = wav.data.slice(first * 2, (last + 1) * 2)
	return wav
