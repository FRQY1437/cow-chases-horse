extends SceneTree
## Standalone source/packed-resource regression. Reads real production catalogs,
## calls the production renderer, and never writes preferences or changes locale.
const Bundled = preload("res://scripts/a11y_bundled_speech.gd")
const CATALOGS := ["res://i18n/ui.json", "res://i18n/a11y.json", "res://i18n/a11y_assistance.json"]
var checks := 0
var failures: Array[String] = []
var catalog: Dictionary = {}

class StatusWorld extends Node:
	var speed := 900.0
	func distance_meters() -> float:
		return 1250.0

class StatusRun extends Node:
	var hearts := 2
	var score := 320
	var world: Node
	var boss: Node = null

func _initialize() -> void:
	call_deferred("_run")

func _check(ok: bool, label: String) -> void:
	checks += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])
	if not ok:
		failures.append(label)

func _text(source: String, locale: String) -> String:
	return source if locale == "zh_CN" else String((catalog.get(source, {}) as Dictionary).get(locale, ""))

func _audio(text: String, locale: String, label: String) -> void:
	var wav := Bundled.render(text, locale)
	var ok := wav != null and not wav.stereo and wav.format == AudioStreamWAV.FORMAT_16_BITS and wav.mix_rate == 22050 and wav.get_length() > 0.05
	if ok:
		var data := wav.data
		var active := false
		for at in range(0, data.size(), 2):
			if absi(data.decode_s16(at)) > 100:
				active = true
				break
		ok = active
	_check(ok, "%s / %s: %s" % [locale, label, text])

func _format_fixture(template: String, locale: String) -> String:
	var pattern := RegEx.new()
	pattern.compile("%%|%[-+0-9.]*[sdf]")
	var result := ""
	var at := 0
	for hit in pattern.search_all(template):
		result += template.substr(at, hit.get_start() - at)
		var spec := hit.get_string()
		if spec == "%%":
			result += "%"
		elif spec.ends_with("s"):
			result += _text("主音量", locale)
		elif spec.ends_with("f"):
			result += "0.1"
		else:
			result += "75"
		at = hit.get_end()
	return result + template.substr(at)

func _run() -> void:
	for path: String in CATALOGS:
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		_check(parsed is Dictionary, "real UTF-8 production catalog: " + path)
		if parsed is Dictionary:
			catalog.merge(parsed, true)
	var before_locale: String = L10n.locale
	_check(catalog.has("受伤，剩余 %d 心"), "UTF-8 source health literal is intact")
	for locale: String in ["zh_CN", "en"]:
		_check(Bundled.available(locale), locale + " has a real bundled voice")
		if not Bundled.available(locale):
			continue
		var row := _text("主音量", locale) + _text("，", locale) + "75%" + (_text("，第 %d 项，共 %d 项", locale) % [4, 13])
		_audio(row, locale, "formatted menu row")
		_audio(_text("受伤，剩余 %d 心", locale) % 2, locale, "damage health")
		_audio(_text("恢复，%d 心", locale) % 3, locale, "recovery health")
		_audio(_text("血量 %d / %d", locale) % [2, 5], locale, "health ratio")
		_audio(_text("%d 米", locale) % 1250, locale, "distance")
		_audio(_text("反击机会 还有 %.1f 秒，跳过奶牛", locale) % 0.1, locale, "decimal countdown")
		_audio(_text("确认重新开始", locale), locale, "confirmation")
		_audio(_text("状态查询键改为 %s", locale) % "F", locale, "button letter")
		_audio("70%", locale, "percentage grammar")
		_audio(".1", locale, "decimal without leading zero")
		_audio("-1.5", locale, "negative decimal")
		_audio("999999", locale, "large number")
		var unsupported: Array[String] = []
		for source: String in catalog:
			var fixture := _format_fixture(_text(source, locale), locale)
			var tokens := Bundled._tokenize(fixture, locale)
			if tokens.is_empty():
				unsupported.append(fixture)
				continue
			for token: String in tokens:
				if token != Bundled.PAUSE and not (Bundled._catalog[locale] as Dictionary).has(token):
					unsupported.append(fixture)
					break
		_check(unsupported.is_empty(), "%s complete real catalog coverage (%d messages, missing=%s)" % [locale, catalog.size(), str(unsupported)])
		var cached := Bundled.render(row, locale)
		_check(cached != null and cached == Bundled.render(row, locale), locale + " reuses cached utterance")
		_check(Bundled._tokenize(_text("不在游戏中", locale), locale) == [_text("不在游戏中", locale)], locale + " longest exact catalog literal wins")
		_check(Bundled.render(_text("主音量", locale) + "🦄", locale) == null, locale + " unknown suffix rejects whole utterance")
		_check(Bundled.render(" \t，。 ", locale) == null, locale + " punctuation-only is not speech")
	_check("".join(Bundled._zh_integer(10)) == "十", "Chinese 10 omits leading one")
	_check("".join(Bundled._zh_integer(101)) == "一百零一", "Chinese internal zero")
	_check("".join(Bundled._zh_integer(10010)) == "一万零一十", "Chinese ten-thousand boundary")
	_check("".join(Bundled._zh_integer(999999)) == "九十九万九千九百九十九", "Chinese 999999 grammar")
	_check("".join(Bundled._number_at("70%", 0, "zh_CN")["tokens"]) == "百分之七十", "Chinese percentage precedes number")
	_check(" ".join(Bundled._number_at("70%", 0, "en")["tokens"]) == "seventy percent", "English percentage follows number")
	_check(" ".join(Bundled._number_at(".1", 0, "en")["tokens"]) == "zero point one", "English decimal digit grammar")
	_check(" ".join(Bundled._en_integer(1250)) == "one thousand two hundred fifty", "English thousands and hundreds grammar")
	_check(not Bundled.available("ja") and Bundled.render("主音量", "ja") == null, "unsupported locale fails without changing locale")
	# Actual production status/control formatting, not a copied gameplay formatter.
	var a11y := root.get_node("A11y")
	var fake_world := StatusWorld.new()
	var fake_run := StatusRun.new()
	fake_run.world = fake_world
	var previous_run: Node = a11y.run
	var previous_cue: String = a11y.cue_kind
	a11y.run = fake_run
	a11y.cue_kind = ""
	_audio(a11y.status_report(), before_locale, "actual production status_report")
	a11y.run = previous_run
	a11y.cue_kind = previous_cue
	fake_run.free()
	fake_world.free()
	var slider := HSlider.new()
	slider.min_value = 0.0
	slider.max_value = 100.0
	slider.value = 75.0
	slider.set_meta("a11y_label", "主音量")
	var info: Dictionary = a11y.describe_control(slider)
	_audio(String(info["name"]) + _text("，", before_locale) + String(info["value"]), before_locale, "actual production slider description")
	slider.free()
	for value in 70:
		Bundled.render(str(value) + "%", "zh_CN")
	_check(Bundled._utterance_cache.size() <= 64 and Bundled._clip_cache.size() <= 128, "utterance and clip caches are bounded")
	_check(L10n.locale == before_locale, "render never mutates the saved/global locale")
	print("BUNDLED_SPEECH: %s (%d checks)" % ["PASS" if failures.is_empty() else "FAIL", checks])
	quit(0 if failures.is_empty() else 1)
