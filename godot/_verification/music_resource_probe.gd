extends SceneTree


func _initialize() -> void:
	for path in [
		"res://assets/audio/music_normal.wav",
		"res://assets/audio/music_nomi.wav",
	]:
		var stream := load(path) as AudioStreamWAV
		if stream == null:
			push_error("Missing WAV resource: %s" % path)
			quit(1)
			return
		print("MUSIC_RESOURCE %s format=%d rate=%d stereo=%s loop=%d begin=%d end=%d length=%.6f" % [
			path, stream.format, stream.mix_rate, stream.stereo, stream.loop_mode,
			stream.loop_begin, stream.loop_end, stream.get_length()])
	quit()
