extends Node


func _ready() -> void:
	await get_tree().process_frame
	var index_path := "res://resources/a11y_voice_index.json"
	print("index exists: ", FileAccess.file_exists(index_path))
	var decoded: Variant = JSON.parse_string(FileAccess.get_file_as_string(index_path))
	for locale in ["zh_CN", "en"]:
		var entries: Dictionary = decoded[locale]
		var first := String(entries.values()[0])
		print(locale, " entries=", entries.size(), " first=", first)
		print("  exists=", ResourceLoader.exists(first), " file=", FileAccess.file_exists(first))
		var wav := ResourceLoader.load(first) as AudioStreamWAV
		if wav == null:
			print("  load failed")
			continue
		print("  mix_rate=", wav.mix_rate, " stereo=", wav.stereo, " format=", wav.format, " data=", wav.data.size(), " len=", wav.get_length())
	print("available zh_CN=", A11yBundledSpeech.available("zh_CN"), " en=", A11yBundledSpeech.available("en"))
	for locale in ["zh_CN", "en"]:
		var entries: Dictionary = decoded[locale]
		var unloadable: Array[String] = []
		var bad: Array[String] = []
		for word in entries:
			var path := String(entries[word])
			if not ResourceLoader.exists(path):
				unloadable.append(String(word))
				continue
			var clip := ResourceLoader.load(path) as AudioStreamWAV
			if clip == null or clip.stereo or clip.mix_rate != 22050 or clip.data.is_empty():
				bad.append(String(word))
		print(locale, " unloadable=", unloadable.size(), unloadable.slice(0, 8))
		print(locale, " bad=", bad.size(), bad.slice(0, 8))
	get_tree().quit(0)
