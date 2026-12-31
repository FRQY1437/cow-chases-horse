extends SceneTree
const Bundled = preload("res://scripts/a11y_bundled_speech.gd")
func _initialize() -> void:
	print("BUNDLED grammar ", Bundled._zh_integer(10010), " ", Bundled._en_integer(999999))
	print("BUNDLED percent ", Bundled._number_at("70%", 0, "zh_CN"), " ", Bundled._number_at(".1", 0, "en"))
	quit()
