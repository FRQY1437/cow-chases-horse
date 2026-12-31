class_name A11yBundledSpeech
extends RefCounted
## Offline, closed-vocabulary narration. No processes, network, preferences or disk
## writes: exact catalog fragments and standard number grammar compose mono PCM.
## Unknown characters fail the entire utterance rather than inventing narration.

const INDEX_PATH := "res://resources/a11y_voice_index.json"
const SAMPLE_RATE := 22050
const CACHE_LIMIT := 64
const CLIP_CACHE_LIMIT := 128
const PAUSE := "\u001e"
const PUNCTUATION := ",.;:!?，。；：！？、…—–-()[]{}<>\"'“”‘’（）【】《》「」『』/\\|·•%％"
const EN_SMALL := ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
const EN_TENS := ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
const ZH_DIGITS := "零一二三四五六七八九"

static var _catalog: Dictionary = {}
static var _prefixes: Dictionary = {}
static var _availability: Dictionary = {}
static var _clip_cache: Dictionary = {}
static var _clip_order: Array[String] = []
static var _utterance_cache: Dictionary = {}
static var _utterance_order: Array[String] = []


static func available(locale: String) -> bool:
	if locale not in ["zh_CN", "en"] or not _ensure_index():
		return false
	if _availability.has(locale):
		return bool(_availability[locale])
	var entries: Dictionary = _catalog.get(locale, {})
	if entries.is_empty():
		return false
	for path: String in entries.values():
		if not ResourceLoader.exists(path) and not FileAccess.file_exists(path):
			return false
	# Validate real PCM, not just a manifest containing nonexistent/invalid assets.
	var first: String = String(entries.values()[0])
	if _load_clip(first) == null:
		return false
	_availability[locale] = true
	return true


static func render(text: String, locale: String) -> AudioStreamWAV:
	if text.strip_edges().is_empty() or not available(locale):
		return null
	var cache_key := locale + "\u001f" + text
	if _utterance_cache.has(cache_key):
		_touch(_utterance_order, cache_key)
		return _utterance_cache[cache_key] as AudioStreamWAV
	var tokens := _tokenize(text, locale)
	if tokens.is_empty():
		return null
	var entries: Dictionary = _catalog[locale]
	var pcm := PackedByteArray()
	var has_audio := false
	var paused := false
	for token: String in tokens:
		if token == PAUSE:
			if has_audio and not paused:
				pcm.append_array(_silence(0.05))
				paused = true
			continue
		if not entries.has(token):
			return null
		var clip := _load_clip(String(entries[token]))
		if clip == null:
			return null
		if has_audio and not paused:
			pcm.append_array(_silence(0.02))
		pcm.append_array(clip.data)
		has_audio = true
		paused = false
	if not has_audio:
		return null
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = SAMPLE_RATE
	wav.stereo = false
	wav.data = pcm
	_utterance_cache[cache_key] = wav
	_touch(_utterance_order, cache_key)
	while _utterance_order.size() > CACHE_LIMIT:
		_utterance_cache.erase(_utterance_order.pop_front())
	return wav


static func _ensure_index() -> bool:
	if not _catalog.is_empty():
		return true
	if not FileAccess.file_exists(INDEX_PATH):
		return false
	var decoded: Variant = JSON.parse_string(FileAccess.get_file_as_string(INDEX_PATH))
	if not decoded is Dictionary:
		return false
	for locale: String in ["zh_CN", "en"]:
		var raw: Variant = decoded.get(locale)
		if not raw is Dictionary:
			continue
		var entries: Dictionary = {}
		var buckets: Dictionary = {}
		for literal: Variant in raw:
			if not literal is String or String(literal).is_empty() or not raw[literal] is String:
				continue
			var word := String(literal)
			var path := String(raw[literal])
			if not path.begins_with("res://"):
				continue
			entries[word] = path
			var first := word.substr(0, 1)
			if not buckets.has(first):
				buckets[first] = []
			(buckets[first] as Array).append(word)
		for bucket: Array in buckets.values():
			bucket.sort_custom(func(a: String, b: String) -> bool: return a.length() > b.length())
		if not entries.is_empty():
			_catalog[locale] = entries
			_prefixes[locale] = buckets
	return not _catalog.is_empty()


static func _tokenize(text: String, locale: String) -> Array[String]:
	var result: Array[String] = []
	var buckets: Dictionary = _prefixes.get(locale, {})
	var at := 0
	while at < text.length():
		# Full catalog phrases (including punctuation) take precedence over grammar.
		var remainder := text.substr(at)
		var first := remainder.substr(0, 1)
		var matched := ""
		for candidate: String in buckets.get(first, []):
			if remainder.begins_with(candidate):
				matched = candidate
				break
		# "×" in resolution strings is a spoken symbol, not punctuation.
		if matched == "×":
			result.append(matched)
			at += matched.length()
			continue
		# A one-character digit fragment must not steal a formatted numeric run.
		if not matched.is_empty() and not (matched.length() == 1 and _digit(first)):
			result.append(matched)
			at += matched.length()
			continue
		var number := _number_at(text, at, locale)
		if not number.is_empty():
			result.append_array(number["tokens"] as Array[String])
			at = int(number["end"])
			continue
		if first.strip_edges().is_empty():
			at += 1
			continue
		if PUNCTUATION.contains(first):
			if result.is_empty() or result.back() != PAUSE:
				result.append(PAUSE)
			at += 1
			continue
		return []
	return result


static func _number_at(text: String, start: int, locale: String) -> Dictionary:
	var at := start
	var negative := false
	if text.substr(at, 1) in ["-", "−"]:
		negative = true
		at += 1
	var integer_start := at
	while at < text.length() and _digit(text.substr(at, 1)):
		at += 1
	var integer := text.substr(integer_start, at - integer_start)
	var fraction := ""
	if at + 1 < text.length() and text.substr(at, 1) == "." and _digit(text.substr(at + 1, 1)):
		at += 1
		var fraction_start := at
		while at < text.length() and _digit(text.substr(at, 1)):
			at += 1
		fraction = text.substr(fraction_start, at - fraction_start)
	if integer.is_empty() and fraction.is_empty():
		return {}
	if integer.is_empty():
		integer = "0"
	var percent := false
	var after_space := at
	while after_space < text.length() and text.substr(after_space, 1).strip_edges().is_empty():
		after_space += 1
	if text.substr(after_space, 1) in ["%", "％"]:
		percent = true
		at = after_space + 1
	var words: Array[String] = []
	if locale == "zh_CN" and percent:
		words.append("百分之")
	if negative:
		words.append("负" if locale == "zh_CN" else "minus")
	# Leading-zero codes and unusually long scores are read digit by digit.
	if (integer.length() > 1 and integer.begins_with("0")) or integer.length() > (6 if locale == "zh_CN" else 9):
		words.append_array(_digit_words(integer, locale))
	elif locale == "zh_CN":
		words.append_array(_zh_integer(int(integer)))
	else:
		words.append_array(_en_integer(int(integer)))
	if not fraction.is_empty():
		words.append("点" if locale == "zh_CN" else "point")
		words.append_array(_digit_words(fraction, locale))
	if locale == "en" and percent:
		words.append("percent")
	return {"tokens": words, "end": at}


static func _digit(text: String) -> bool:
	return text.length() == 1 and text >= "0" and text <= "9"


static func _digit_words(text: String, locale: String) -> Array[String]:
	var result: Array[String] = []
	for at in text.length():
		var value := int(text.substr(at, 1))
		result.append(ZH_DIGITS.substr(value, 1) if locale == "zh_CN" else String(EN_SMALL[value]))
	return result


static func _zh_integer(value: int) -> Array[String]:
	if value == 0:
		return ["零"]
	if value < 10000:
		return _zh_group(value, true)
	var result := _zh_group(value / 10000, true)
	result.append("万")
	var low := value % 10000
	if low > 0:
		if low < 1000:
			result.append("零")
		result.append_array(_zh_group(low, false))
	return result


static func _zh_group(value: int, omit_leading_one: bool) -> Array[String]:
	var result: Array[String] = []
	var pending_zero := false
	var places := [1000, 100, 10, 1]
	var units := ["千", "百", "十", ""]
	for index in places.size():
		var place := int(places[index])
		var digit := (value / place) % 10
		if digit == 0:
			if not result.is_empty():
				pending_zero = true
			continue
		if pending_zero:
			result.append("零")
			pending_zero = false
		if not (place == 10 and digit == 1 and result.is_empty() and omit_leading_one):
			result.append(ZH_DIGITS.substr(digit, 1))
		if place > 1:
			result.append(String(units[index]))
	return result


static func _en_integer(value: int) -> Array[String]:
	if value < 20:
		return [String(EN_SMALL[value])]
	var result: Array[String] = []
	if value < 100:
		result.append(String(EN_TENS[value / 10]))
		if value % 10 != 0:
			result.append(String(EN_SMALL[value % 10]))
		return result
	for magnitude in [1000000, 1000, 100]:
		if value >= int(magnitude):
			result.append_array(_en_integer(value / int(magnitude)))
			result.append({1000000: "million", 1000: "thousand", 100: "hundred"}[magnitude])
			if value % int(magnitude) != 0:
				result.append_array(_en_integer(value % int(magnitude)))
			return result
	return result


static func _load_clip(path: String) -> AudioStreamWAV:
	if _clip_cache.has(path):
		_touch(_clip_order, path)
		return _clip_cache[path] as AudioStreamWAV
	# Imported WAV remaps survive export; a PCK may omit the original WAV bytes.
	var wav: AudioStreamWAV = null
	if ResourceLoader.exists(path):
		wav = ResourceLoader.load(path) as AudioStreamWAV
	if wav == null and FileAccess.file_exists(path):
		wav = AudioStreamWAV.load_from_file(path)
	# Godot re-encodes imported WAVs; the sample files are PCM16 but the imported
	# resource may report FORMAT_16_BITS or a packed variant. Rejecting on the enum
	# alone discarded a library that loads and plays. Real validation is the data.
	if wav == null or wav.stereo or wav.mix_rate != SAMPLE_RATE or wav.data.is_empty() \
			or wav.data.size() % 2 != 0 or wav.get_length() <= 0.0:
		return null
	_clip_cache[path] = wav
	_touch(_clip_order, path)
	while _clip_order.size() > CLIP_CACHE_LIMIT:
		_clip_cache.erase(_clip_order.pop_front())
	return wav


static func _silence(seconds: float) -> PackedByteArray:
	var result := PackedByteArray()
	result.resize(int(round(SAMPLE_RATE * seconds)) * 2)
	result.fill(0)
	return result


static func _touch(order: Array[String], key: String) -> void:
	order.erase(key)
	order.append(key)
