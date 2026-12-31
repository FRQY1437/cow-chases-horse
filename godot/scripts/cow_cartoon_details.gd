class_name CowCartoonDetails
extends Node2D
## Soft illustrated accents layered over the shared cow sprite frames. The source
## sprites remain the same size, so these details do not affect hitboxes or pacing.

const INK := Color("#493d3b")
const CREAM := Color("#fff6e7")
const PINK := Color("#e58ca0")
const WING_SHADE := Color("#a8bad0")

var flying := false
var chaser_aiming := false


func set_flying_mode(enabled: bool) -> void:
	flying = enabled
	queue_redraw()


func set_chaser_aiming(enabled: bool) -> void:
	if chaser_aiming == enabled:
		return
	chaser_aiming = enabled
	queue_redraw()


func _draw() -> void:
	# Face: enlarge the eye and muzzle accents so the cow reads as a character at
	# gameplay scale, not a white shape with dots. Coordinates use the shared
	# 192x148 cow-art canvas.
	draw_circle(Vector2(158.0, 61.0), 5.0, CREAM)
	draw_circle(Vector2(159.0, 61.2), 2.7, INK)
	draw_circle(Vector2(158.2, 60.2), 1.1, Color.WHITE)
	draw_arc(Vector2(158.0, 55.0), 7.0, 3.55, 5.78, 12, INK, 2.2, true)
	draw_circle(Vector2(170.0, 77.0), 4.8, Color("#f2a6b4"))
	draw_circle(Vector2(171.7, 75.8), 1.2, Color("#a85869"))
	draw_circle(Vector2(176.0, 77.4), 1.2, Color("#a85869"))
	draw_arc(Vector2(171.0, 77.0), 9.0, 0.34, 1.52, 12, INK, 1.8, true)
	draw_circle(Vector2(164.0, 83.0), 2.2, PINK)

	# Soft ears and little cream horns replace the bare geometric silhouette with
	# familiar cartoon-cow cues. Layering is deliberately subtle at game scale.
	draw_colored_polygon(PackedVector2Array([
		Vector2(143.0, 53.0), Vector2(132.0, 47.0), Vector2(138.0, 58.0),
		Vector2(147.0, 61.0),
	]), INK)
	draw_colored_polygon(PackedVector2Array([
		Vector2(141.5, 54.0), Vector2(135.7, 50.5), Vector2(139.5, 57.0),
	]), PINK)
	draw_colored_polygon(PackedVector2Array([
		Vector2(148.0, 48.0), Vector2(151.0, 39.0), Vector2(156.0, 49.0),
	]), INK)
	draw_colored_polygon(PackedVector2Array([
		Vector2(149.8, 47.0), Vector2(151.2, 42.7), Vector2(153.6, 47.4),
	]), CREAM)
	draw_colored_polygon(PackedVector2Array([
		Vector2(163.0, 50.0), Vector2(168.0, 42.0), Vector2(170.0, 54.0),
	]), INK)
	draw_colored_polygon(PackedVector2Array([
		Vector2(165.0, 50.0), Vector2(167.7, 45.8), Vector2(168.3, 51.4),
	]), CREAM)
	# A little forelock breaks the hard forehead edge and gives the face a friendly
	# silhouette even in the tiny four-frame flying animation.
	draw_colored_polygon(PackedVector2Array([
		Vector2(151.0, 55.0), Vector2(155.0, 48.0), Vector2(159.0, 54.0),
		Vector2(163.0, 50.0), Vector2(164.0, 58.0),
	]), INK)
	draw_colored_polygon(PackedVector2Array([
		Vector2(154.0, 54.0), Vector2(156.0, 51.0), Vector2(158.0, 55.0),
	]), CREAM)

	# Rounded light accents, a curved tail and split hoof marks soften the sprite's
	# flat patches without touching its collision silhouette.
	draw_arc(Vector2(94.0, 78.0), 30.0, 3.82, 5.28, 16,
		Color(1.0, 1.0, 1.0, 0.64), 2.4, true)
	draw_polyline(PackedVector2Array([
		Vector2(18.0, 81.0), Vector2(10.0, 77.0), Vector2(4.0, 82.0),
	]), INK, 2.8, true)
	draw_circle(Vector2(4.0, 82.0), 3.0, PINK)
	if not flying:
		# Ground hoof marks do not belong below the folded flying legs (y112).
		draw_line(Vector2(43.0, 127.0), Vector2(48.0, 131.0),
			Color("#d6c9bf"), 2.2, true)
		draw_line(Vector2(126.0, 127.0), Vector2(132.0, 131.0),
			Color("#d6c9bf"), 2.2, true)

	if chaser_aiming:
		# Focused brow and tiny gold sight marks distinguish the slow, deliberate
		# approach from the compressed-forward sprint pose.
		draw_line(Vector2(153.0, 53.0), Vector2(162.0, 51.0), INK, 1.8, true)
		draw_line(Vector2(181.0, 62.0), Vector2(188.0, 58.0), Color("#ffd56a"), 2.2, true)
		draw_line(Vector2(181.0, 71.0), Vector2(188.0, 75.0), Color("#ffd56a"), 2.2, true)

	if flying:
		# Feather strokes soften the flying cow's angular wing sprites and clarify
		# the wing direction without changing their animation or silhouette.
		draw_polyline(PackedVector2Array([
			Vector2(66.0, 68.0), Vector2(51.0, 56.0), Vector2(34.0, 47.0),
			Vector2(21.0, 39.0),
		]), WING_SHADE, 1.6, true)
		draw_polyline(PackedVector2Array([
			Vector2(67.0, 69.0), Vector2(52.0, 63.0), Vector2(35.0, 58.0),
			Vector2(19.0, 50.0),
		]), CREAM, 1.3, true)
		draw_polyline(PackedVector2Array([
			Vector2(123.0, 68.0), Vector2(132.0, 56.0), Vector2(140.0, 43.0),
	]), WING_SHADE, 1.5, true)
		draw_polyline(PackedVector2Array([
			Vector2(122.0, 67.0), Vector2(135.0, 62.0), Vector2(145.0, 56.0),
	]), CREAM, 1.3, true)
		# Feather scallops and a warm underside make the wings feel soft and
		# attached to a living cow rather than like rigid paper triangles.
		draw_arc(Vector2(44.0, 50.0), 20.0, 3.5, 5.8, 12,
			WING_SHADE, 2.4, true)
		draw_arc(Vector2(139.0, 50.0), 19.0, 3.6, 5.9, 12,
			WING_SHADE, 2.4, true)
		draw_line(Vector2(67.0, 87.0), Vector2(118.0, 87.0),
			Color("#e6c8a8"), 2.2, true)
