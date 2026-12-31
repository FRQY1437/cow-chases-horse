extends Node
## Six-language UI. Source Chinese is the stable message ID; no gameplay state is
## rebuilt when the language changes. JSON catalogs are explicitly exported.
signal language_changed

const LOCALES := ["zh_CN", "en", "ja", "es", "ru", "ko"]
const NAMES := ["中文（简体）", "English", "日本語", "Español", "Русский", "한국어"]
const DEFAULT_LOCALE := "zh_CN"
const CATALOGS := ["res://i18n/ui.json", "res://i18n/a11y.json", "res://i18n/a11y_assistance.json"]
const FONT_PATH := "res://assets/fonts/NotoSansCJKsc-Regular.otf"
const PATH := "user://language.cfg"
const FALLBACK_FILENAME := "cow_chase_horse_language.cfg"

## Global UI font weight.
##
## The bundled Noto Sans CJK face only ships a Regular weight. The multilingual
## build replaced the previous default font (which rendered Chinese through a
## heavier system fallback) with that Regular file, so every menu and HUD string
## became visibly thinner. Re-rendering the ONE bundled face with a small synthetic
## embolden restores the previous look without adding a second 16 MB font, and it
## keeps Japanese/Korean off OS fonts.
##
## 0.55 is measured, not chosen by eye: captured at 800x600 against the previous
## build, the accent heading and body text land at 18.98% / 28.82% ink coverage
## against 21.07% / 27.23% before, the closest match of the tested values. Raising
## it further over-thickens body text before it fixes the heading.
const UI_EMBOLDEN := 0.55

var locale := DEFAULT_LOCALE
## The unmodified bundled face. Kept separate so a caller that needs extra weight
## (see `UiKit.apply_bold`) can add to `UI_EMBOLDEN` instead of nesting variations.
var raw_font: Font
## The face actually used by every UI control and custom draw call.
var font: Font
var persistence_path := PATH
var fallback_persistence_path := ""
var catalog: Dictionary = {}
var catalog_errors: Array[String] = []
var _revision := 0
var _bindings: Array[WeakRef] = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_load_catalogs()
	raw_font = load(FONT_PATH) as Font
	if raw_font != null:
		# Native labels, popup menus, custom drawings and bold FontVariations all
		# share one bundled face: Japanese/Korean must not depend on OS fonts.
		font = ui_font()
		ThemeDB.fallback_font = font
		ThemeDB.get_default_theme().default_font = font
	else:
		push_error("Missing bundled multilingual font: " + FONT_PATH)
	var executable := OS.get_executable_path()
	if executable.get_file().to_lower() == "cow_chase_horse_godot.exe":
		fallback_persistence_path = executable.get_base_dir().path_join(FALLBACK_FILENAME)
	load_preference()


func _load_catalogs() -> void:
	var translations: Dictionary = {}
	for language in LOCALES:
		var translation := Translation.new()
		translation.locale = language
		translations[language] = translation
	for path in CATALOGS:
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if not parsed is Dictionary:
			_catalog_error("Invalid translation catalog: " + path)
			continue
		for source in parsed:
			var row: Variant = parsed[source]
			if not row is Dictionary:
				_catalog_error("Invalid translation row: " + String(source))
				continue
			if catalog.has(source) and catalog[source] != row:
				_catalog_error("Conflicting translation: " + String(source))
				continue
			catalog[source] = row
			(translations[DEFAULT_LOCALE] as Translation).add_message(source, source)
			for language in LOCALES.slice(1):
				var text := String(row.get(language, ""))
				if text.is_empty() or _placeholders(source) != _placeholders(text):
					_catalog_error("Missing translation or mismatched placeholders: %s / %s" % [language, source])
					continue
				(translations[language] as Translation).add_message(source, text)
	for translation in translations.values():
		TranslationServer.add_translation(translation)


func _catalog_error(text: String) -> void:
	catalog_errors.append(text)
	push_error(text)


func _placeholders(text: String) -> Array[String]:
	var result: Array[String] = []
	var pattern := RegEx.new()
	pattern.compile("%%|%[-+0-9.]*[sdf]")
	for hit in pattern.search_all(text):
		if hit.get_string() != "%%":
			result.append(hit.get_string())
	return result


func locale_index() -> int:
	return maxi(0, LOCALES.find(locale))


## The bundled face at the shipped UI weight. `extra` adds weight on top, for the
## few HUD numbers that were already emphasised before the font changed.
func ui_font(extra := 0.0) -> Font:
	if raw_font == null:
		return null
	if is_zero_approx(UI_EMBOLDEN + extra):
		return raw_font
	var variation := FontVariation.new()
	variation.base_font = raw_font
	variation.variation_embolden = UI_EMBOLDEN + extra
	return variation


func set_language(value: String, persist := true) -> void:
	var valid := value if value in LOCALES else DEFAULT_LOCALE
	var changed := locale != valid
	locale = valid
	TranslationServer.set_locale(locale)
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_title(tr("奶牛追马"))
	_refresh_bindings()
	if changed:
		language_changed.emit()
	if persist:
		save_preference()


func load_preference() -> void:
	var primary := ConfigFile.new()
	var fallback := ConfigFile.new()
	var primary_ok := primary.load(persistence_path) == OK
	var fallback_ok := false
	if not fallback_persistence_path.is_empty():
		fallback_ok = fallback.load(fallback_persistence_path) == OK
	var primary_revision := int(primary.get_value("language", "revision", 0))
	var fallback_revision := int(fallback.get_value("language", "revision", 0))
	_revision = maxi(primary_revision, fallback_revision)
	var selected := primary
	if fallback_ok and (not primary_ok or fallback_revision > primary_revision):
		selected = fallback
	set_language(String(selected.get_value("language", "locale", DEFAULT_LOCALE)), false)


func save_preference() -> void:
	_revision = maxi(_revision + 1, int(Time.get_unix_time_from_system() * 1000.0))
	var config := ConfigFile.new()
	config.set_value("language", "locale", locale)
	config.set_value("language", "revision", _revision)
	var primary_error := config.save(persistence_path)
	var fallback_error := ERR_UNAVAILABLE
	if not fallback_persistence_path.is_empty():
		fallback_error = config.save(fallback_persistence_path)
	if primary_error != OK and fallback_error != OK:
		push_warning("Could not persist language preference (%d, %d)" % [primary_error, fallback_error])


## A nested message retains its ID/arguments rather than a previously translated
## string, e.g. a status sentence containing another translated status sentence.
func message(source: String, args: Array = []) -> Dictionary:
	return {"l10n_source": source, "l10n_args": args.duplicate(true)}


func render(source: String, args: Array = []) -> String:
	var text := tr(source)
	if args.is_empty():
		return text
	var resolved: Array = []
	for value in args:
		if value is Dictionary and value.has("l10n_source"):
			resolved.append(render(String(value["l10n_source"]), value.get("l10n_args", [])))
		elif value is String or value is StringName:
			resolved.append(tr(String(value)))
		else:
			resolved.append(value)
	return text % resolved


## Bind changing numeric values without losing the original format. Ordinary
## static Control text is left in source language for Godot's native translation.
func bind_text(control: Control, source: String, args: Array = []) -> void:
	if not control.has_meta("l10n_source"):
		_bindings.append(weakref(control))
	control.set_meta("l10n_source", source)
	control.set_meta("l10n_args", args.duplicate(true))
	control.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	control.set("text", render(source, args))


func _refresh_bindings() -> void:
	var alive: Array[WeakRef] = []
	for reference in _bindings:
		var control := reference.get_ref() as Control
		if control == null:
			continue
		control.set("text", render(String(control.get_meta("l10n_source")),
			control.get_meta("l10n_args", [])))
		alive.append(reference)
	_bindings = alive
