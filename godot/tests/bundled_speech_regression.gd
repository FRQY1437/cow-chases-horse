extends Node
## Offline narration fallback. This is NOT an audibility test: it proves the
## shipped closed-vocabulary library can actually compose real production text
## (every catalog string, formatted values and numbers) into playable mono PCM,
## which is what keeps blind mode audible on a locked-down or voice-less PC.
var checks := 0
var failures: Array[String] = []
var uncovered: Array[String] = []


func _check(ok: bool, label: String) -> void:
	checks += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", label])
	if not ok:
		failures.append(label)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_run.call_deferred()


func _stripped(text: String) -> String:
	var result := ""
	for character in text:
		if character.strip_edges().is_empty() or character in "，,。.:：;；、%":
			continue
		result += character
	# Bare printf placeholders are replaced at runtime; they are not words.
	return result.replace("%d", "").replace("%s", "").replace("%f", "").replace("%%", "")


func _render(text: String, locale: String) -> AudioStreamWAV:
	return A11yBundledSpeech.render(text, locale)


func _run() -> void:
	var output := "res://_verification"
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--test-output="):
			output = argument.trim_prefix("--test-output=")
	_check(DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(output)) == OK,
		"isolated speech output is writable")
	SaveData.persistence_path = output.path_join("bundled_save.cfg")
	SaveData.audio_persistence_path = output.path_join("bundled_audio.cfg")
	SaveData.accessibility_persistence_path = output.path_join("bundled_a11y.cfg")
	SaveData.audio_fallback_persistence_path = ""
	SaveData.records_fallback_persistence_path = ""
	SaveData.accessibility_fallback_persistence_path = ""
	L10n.set_language("zh_CN", false)
	_check(A11yBundledSpeech.available("zh_CN"), "the shipped Chinese voice library is available")
	_check(A11yBundledSpeech.available("en"), "the shipped English voice library is available")
	_check(not A11yBundledSpeech.available("ja"),
		"an unsupported locale is reported unavailable rather than mispronounced")

	# Checking render()'s output format alone is insufficient: render() creates a
	# PCM stream even if the imported input was compressed. Verify real input data.
	var invalid_imports: Array[String] = []
	for locale in ["zh_CN", "en"]:
		var paths: Dictionary = A11yBundledSpeech._catalog[locale]
		for path in paths.values():
			var imported := A11yBundledSpeech._load_clip(String(path))
			if imported == null or imported.format != AudioStreamWAV.FORMAT_16_BITS \
					or imported.stereo or imported.mix_rate != 22050:
				invalid_imports.append(String(path))
	_check(invalid_imports.is_empty(),
		"all imported narration fragments are actual PCM16, not compressed bytes relabeled as PCM (%d invalid)"
			% invalid_imports.size())

	var covered := 0
	var total := 0
	for path in ["res://i18n/ui.json", "res://i18n/a11y.json", "res://i18n/a11y_assistance.json"]:
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		for source in parsed:
			var row: Dictionary = parsed[source]
			for locale in ["zh_CN", "en"]:
				var text := String(source) if locale == "zh_CN" else String(row.get("en", ""))
				if text.is_empty():
					continue
				total += 1
				var clip := _render(text, locale)
				if clip == null:
					# A string of only punctuation/placeholders has no spoken
					# content; it must not be counted as missing narration.
					if not _stripped(text).is_empty():
						uncovered.append("%s/%s" % [locale, text])
					continue
				# Full tutorials legitimately exceed 15 seconds. Retain a text-relative
				# and hard-bounded limit, not an arbitrary unlimited audio allowance.
				var maximum_seconds := minf(45.0, maxf(15.0, A11y.estimate_seconds(text) * 1.5))
				if clip.stereo or clip.mix_rate != 22050 or clip.get_length() <= 0.05 \
						or clip.get_length() > maximum_seconds:
					uncovered.append("%s/%s (bad audio)" % [locale, text])
					continue
				covered += 1
	print("    catalog coverage: %d/%d" % [covered, total])
	for text in uncovered.slice(0, 12):
		print("    uncovered: " + text)
	_check(uncovered.is_empty(),
		"every production catalog string composes into real mono narration (uncovered %d/%d)"
			% [uncovered.size(), total])

	var formatted := {
		"zh_CN": [tr("受伤，剩余 %d 心") % 3, tr("恢复，%d 心") % 2, tr("%d 心") % 5,
			tr("得分 %d") % 12050, tr("速度 %d") % 900, tr("，第 %d 项，共 %d 项") % [4, 13],
			"70%", "-1.5", "1250 米", "%d%%" % 70],
		"en": ["Hit, %d hearts left" % 3, "Recovered, %d hearts" % 2, "%d hearts" % 5,
			"Score %d" % 12050, "Speed %d" % 900, ", item %d of %d" % [4, 13],
			"70%", "-1.5", "1250 meters", "%d%%" % 70],
	}
	for locale in formatted:
		for text in formatted[locale]:
			var clip := _render(String(text), locale)
			_check(clip != null and not clip.stereo and clip.get_length() > 0.1,
				"%s renders formatted production value '%s'" % [locale, text])
	for letter in "ABXYZ":
		_check(_render(letter, "en") != null, "letter %s is speakable" % letter)
	_check(_render("↑", "zh_CN") != null, "arrow glyphs are spoken as words")
	_check(_render("🙂 未收录", "zh_CN") == null,
		"unknown characters return nothing instead of inventing narration")
	var cached := _render(tr("受伤，剩余 %d 心") % 3, "zh_CN")
	_check(cached == _render(tr("受伤，剩余 %d 心") % 3, "zh_CN"), "repeated text is cached")
	print("BUNDLED_SPEECH_REGRESSION: %s (%d checks)" % ["PASS" if failures.is_empty() else "FAIL", checks])
	get_tree().quit(0 if failures.is_empty() else 1)
