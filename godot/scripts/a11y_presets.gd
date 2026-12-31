class_name A11yPresets
extends RefCounted
## One role palette per preset. Colors are remapped at the point of drawing so
## the horse, cacti and cows keep their own silhouettes and interior detail.

const ROLE_CACTUS := "CACTUS"
const ROLE_COW := "COW"
const ROLE_HORSE := "HORSE"
const ROLE_DANGER := "UI_DANGER"
const ROLE_ACCENT := "UI_ACCENT"
const ROLE_ROAD := "ASPHALT"

const REQUIRED_PAIRS := [
	[ROLE_CACTUS, ROLE_COW], [ROLE_CACTUS, ROLE_HORSE], [ROLE_COW, ROLE_HORSE],
	[ROLE_DANGER, ROLE_ACCENT], [ROLE_CACTUS, ROLE_ROAD],
]
const MIN_PAIR_DISTANCE := 0.22
const MIN_GRAY_GAP := 0.06

# Cactus, horse, cow, danger, accent, panel, pavement, asphalt.
const SWATCHES := {
	SaveData.Colorblind.PROTANOPIA: ["#5c9fe9", "#ffd387", "#fffaf3", "#fff5cd", "#6bc0fe", "#253042", "#566981", "#202938"],
	SaveData.Colorblind.DEUTERANOPIA: ["#9c89ed", "#ffcc61", "#fafaff", "#fff5d7", "#8eb6fc", "#24233c", "#605777", "#221f35"],
	SaveData.Colorblind.TRITANOPIA: ["#ee7193", "#86e5bb", "#fffaf8", "#fff1f5", "#7dd9b5", "#2b2830", "#665760", "#261e2a"],
	SaveData.Colorblind.ACHROMATOPSIA: ["#878787", "#bcbcbc", "#e8e8e8", "#eeeeee", "#aaaaaa", "#242424", "#535353", "#232323"],
	SaveData.Colorblind.PROTANOMALY: ["#73b7e7", "#f3c479", "#fff9ef", "#fff4d3", "#82c8ed", "#262e38", "#5e6e7e", "#252934"],
	SaveData.Colorblind.DEUTERANOMALY: ["#a791d9", "#f3c599", "#faf8ff", "#fff3e3", "#acbaf2", "#2c2838", "#6a607a", "#282435"],
	SaveData.Colorblind.TRITANOMALY: ["#d5757c", "#a2d7c1", "#fff8f0", "#fff2de", "#83cdb7", "#302932", "#6d6466", "#2b242c"],
	SaveData.Colorblind.LOW_SATURATION: ["#818d9a", "#c5b88f", "#f0efec", "#fff3dc", "#afbac8", "#2a2d32", "#535961", "#272a2f"],
	SaveData.Colorblind.HIGH_CONTRAST: ["#70a8ff", "#ffd362", "#ffffff", "#fff5d7", "#78d8ff", "#171d27", "#414b5d", "#111722"],
}

# Machado et al. (2009), 100% and 50% severity matrices in linear RGB.
# Used to validate the palettes in the test suite.
const SIMULATION_MATRICES := {
	SaveData.Colorblind.PROTANOPIA: [
		Vector3(0.152286, 1.052583, -0.204868),
		Vector3(0.114503, 0.786281, 0.099216),
		Vector3(-0.003882, -0.048116, 1.051998),
	],
	SaveData.Colorblind.DEUTERANOPIA: [
		Vector3(0.367322, 0.860646, -0.227968),
		Vector3(0.280085, 0.672501, 0.047413),
		Vector3(-0.011820, 0.042940, 0.968881),
	],
	SaveData.Colorblind.TRITANOPIA: [
		Vector3(1.255528, -0.076749, -0.178779),
		Vector3(-0.078411, 0.930809, 0.147602),
		Vector3(0.004733, 0.691367, 0.303900),
	],
	SaveData.Colorblind.PROTANOMALY: [
		Vector3(0.458064, 0.679578, -0.137642),
		Vector3(0.092785, 0.846313, 0.060902),
		Vector3(-0.007494, -0.016807, 1.024301),
	],
	SaveData.Colorblind.DEUTERANOMALY: [
		Vector3(0.547494, 0.607765, -0.155259),
		Vector3(0.181692, 0.781742, 0.036566),
		Vector3(-0.010410, 0.027275, 0.983136),
	],
	SaveData.Colorblind.TRITANOMALY: [
		Vector3(1.017277, 0.027029, -0.044306),
		Vector3(-0.006113, 0.958479, 0.047634),
		Vector3(0.006379, 0.248708, 0.744913),
	],
}


static func overrides_for(mode: int) -> Dictionary:
	if not SWATCHES.has(mode):
		return {}
	var swatches: Array = SWATCHES[mode]
	var cactus := Color(swatches[0])
	var horse := Color(swatches[1])
	var cow := Color(swatches[2])
	var danger := Color(swatches[3])
	var accent := Color(swatches[4])
	var panel := Color(swatches[5])
	var pavement := Color(swatches[6])
	var asphalt := Color(swatches[7])
	var text := Color("#f5f5f5")
	var shadow := Color("#101010")
	return {
		"CACTUS": cactus, "CACTUS_DARK": cactus.lerp(shadow, 0.78),
		"HORSE": horse, "HORSE_DARK": horse.lerp(shadow, 0.80),
		"COW": cow, "COW_DARK": cow.lerp(shadow, 0.90),
		"COW_ACCENT": cow.lerp(accent, 0.57),
		"UI_DANGER": danger, "UI_ACCENT": accent,
		"UI_BORDER": accent.lerp(text, 0.28),
		"UI_PANEL": panel, "UI_PANEL_SOFT": panel.lerp(text, 0.045),
		"UI_TEXT": text, "UI_TEXT_DIM": text.lerp(pavement, 0.24),
		"UI_SHADOW": Color(0.04, 0.04, 0.04, 0.82),
		"ASPHALT": asphalt, "ASPHALT_DARK": asphalt.lerp(shadow, 0.38),
		"SIDEWALK": pavement, "ROAD_LINE": asphalt.lerp(pavement, 0.76),
		"SKY_TOP": asphalt.lerp(pavement, 0.40),
		"SKY_MID": pavement.lerp(text, 0.23),
		"SKY_LOW": pavement.lerp(text, 0.32),
		"CITY_FAR": pavement, "CITY_MID": asphalt.lerp(pavement, 0.60),
		"CITY_NEAR": asphalt.lerp(pavement, 0.32),
		"WINDOW_LIT": pavement.lerp(accent, 0.25),
		"DUST": pavement, "DUST_LIGHT": pavement.lerp(text, 0.24),
		"IMPACT": danger,
	}


static func role_color(mode: int, role: String) -> Color:
	return overrides_for(mode).get(role, Palette.get(role + "_BASE"))


static func to_linear(c: float) -> float:
	return c / 12.92 if c <= 0.04045 else pow((c + 0.055) / 1.055, 2.4)


static func to_srgb(c: float) -> float:
	var v := clampf(c, 0.0, 1.0)
	return v * 12.92 if v <= 0.0031308 else 1.055 * pow(v, 1.0 / 2.4) - 0.055


static func relative_luminance(c: Color) -> float:
	return Vector3(0.2126, 0.7152, 0.0722).dot(
		Vector3(to_linear(c.r), to_linear(c.g), to_linear(c.b)))


static func simulate(c: Color, mode: int) -> Color:
	if mode in [SaveData.Colorblind.ACHROMATOPSIA, SaveData.Colorblind.LOW_SATURATION]:
		return grayscale(c)
	if not SIMULATION_MATRICES.has(mode):
		return c
	var matrix: Array = SIMULATION_MATRICES[mode]
	var lin := Vector3(to_linear(c.r), to_linear(c.g), to_linear(c.b))
	return Color(to_srgb(matrix[0].dot(lin)), to_srgb(matrix[1].dot(lin)),
		to_srgb(matrix[2].dot(lin)), c.a)


static func pair_distance(a: Color, b: Color, mode: int) -> float:
	var sa := simulate(a, mode)
	var sb := simulate(b, mode)
	var delta := Vector3(sa.r - sb.r, sa.g - sb.g, sa.b - sb.b)
	return (delta * Vector3(0.30, 0.59, 0.11)).length() * 3.0


static func contrast_ratio(a: Color, b: Color) -> float:
	var la := relative_luminance(a)
	var lb := relative_luminance(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


static func grayscale(c: Color) -> Color:
	var s := to_srgb(relative_luminance(c))
	return Color(s, s, s, c.a)
