extends Node2D
## Draws the two reference lines used by the flying-cow altitude capture.

var _head_line := 0.0
var _cow_line := 0.0

func setup(head_line: float, cow_line: float) -> void:
	_head_line = head_line
	_cow_line = cow_line

func _draw() -> void:
	# The shared horse-head art line (unchanged by the cow drop).
	draw_line(Vector2(0.0, _head_line), Vector2(800.0, _head_line),
		Color(1.0, 0.25, 0.25, 0.9), 2.0)
	draw_string(ThemeDB.fallback_font, Vector2(8.0, _head_line - 6.0),
		"horse-head line y%.0f" % _head_line, HORIZONTAL_ALIGNMENT_LEFT, -1, 16,
		Color(1.0, 0.35, 0.35))
	# Where the flying cow's feet now sit.
	draw_line(Vector2(0.0, _cow_line), Vector2(800.0, _cow_line),
		Color(0.25, 0.85, 1.0, 0.9), 2.0)
	draw_string(ThemeDB.fallback_font, Vector2(8.0, _cow_line + 18.0),
		"cow feet y%.0f" % _cow_line, HORIZONTAL_ALIGNMENT_LEFT, -1, 16,
		Color(0.35, 0.9, 1.0))
