extends Node
## Context-neutral physical controller state. Never maps A/B into Godot's shared
## jump/back actions: the scene owner alone decides what a fresh press means.
signal prompts_changed
signal controller_disconnected
signal focus_visibility_changed
## Haptics owns output, not input. These boundaries never lock player controls.
signal haptics_target_changed
signal input_boundary

const TRIGGER_PRESS := 0.55
const TRIGGER_RELEASE := 0.35
const STICK_PRESS := 0.55
const STICK_RELEASE := 0.25
const REPEAT_DELAY := 0.38
const REPEAT_INTERVAL := 0.12
const FOCUS_SECONDS := 2.0
## Native XInput fallback device id. Real Godot joypads use 0..3, so 64 can
## never collide with an authentic device, and its state can never be confused
## with a keyboard: fallbacks are created and compared only inside this script.
const NATIVE_DEVICE := 64
const XINPUT_A := 0x1000
const XINPUT_B := 0x2000
const XINPUT_X := 0x4000
const XINPUT_Y := 0x8000
const XINPUT_START := 0x0010
const XINPUT_BACK := 0x0020
const XINPUT_DPAD_UP := 0x0001
const XINPUT_DPAD_DOWN := 0x0002
const XINPUT_DPAD_LEFT := 0x0004
const XINPUT_DPAD_RIGHT := 0x0008

var _owner: Node
var _handler: Callable
var _buttons: Dictionary = {}
var _axes: Dictionary = {}
var _triggers: Dictionary = {}
var _blocked_buttons: Dictionary = {}
var _blocked_sticks: Dictionary = {}
var _blocked_triggers: Dictionary = {}
var _pad_recent := false
var _device := -1
var _ps_labels := false
var _nav := Vector2i.ZERO
var _repeat_left := 0.0
var _focus_visible := false
var _focus_left := 0.0
# Windows-only XInput fallback. Godot's SDL backend enumerated zero joypads on
# this machine while Windows XInput reported a healthy Xbox pad, so physical
# controller events never reached the game at all.
var _native_bridge: Object = null
var _native_failed := false
var _native_connected := false
var _native_buttons: Dictionary = {}
var _native_axis := Vector2.ZERO
var _native_trigger := 0.0
var _native_slot := -1
var _native_states: Dictionary = {}
var _native_dispatching := false
var _native_vibration_available := false
# Separate hardware-only target: injected test events may control menus but must
# never make a phantom device eligible for vibration.
var _haptics_device := -1
var _haptics_slot := -1
# Face-button layout. Godot/SDL exposes positions (0=south, 1=east, 2=west,
# 3=north), but the label printed on each physical button depends on the pad:
# Nintendo/Switch puts A on the east button and B on the south one, so "the
# button the player reads as A" is a different index. Other layouts keep the
# Xbox/PS arrangement. Detection drives both dispatch and the printed labels.
const LAYOUT_XBOX := 0
const LAYOUT_NINTENDO := 1
var _layout := LAYOUT_XBOX

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	# Native PopupMenu navigation can run before its window_input forwarding
	# callback. Remove only built-in controller UI bindings so each physical press
	# has one owner; retain all keyboard/mouse bindings and all gameplay actions.
	# Without this, one D-pad Down can skip two resolution entries, or native
	# A/B can activate/close a child before the contextual router handles it.
	for action in InputMap.get_actions():
		if not String(action).begins_with("ui_"):
			continue
		for event in InputMap.action_get_events(action):
			if event is InputEventJoypadButton or event is InputEventJoypadMotion:
				InputMap.action_erase_event(action, event)
	Input.joy_connection_changed.connect(_on_connection_changed)
	L10n.language_changed.connect(func(): prompts_changed.emit())
	# Controllers already present at startup may have an axis held. Sample once;
	# thereafter only real input events update state (also supports test events).
	for device in Input.get_connected_joypads():
		_sample_device(device)
	quarantine()
	_init_native_fallback()

func bind(owner: Node, handler: Callable) -> void:
	_owner = owner
	_handler = handler
	quarantine()

func unbind(owner: Node) -> void:
	if _owner == owner:
		quarantine()
		_owner = null
		_handler = Callable()

func _sample_device(device: int) -> void:
	for button in range(JOY_BUTTON_MAX):
		if Input.is_joy_button_pressed(device, button):
			_buttons[Vector2i(device, button)] = true
	var x := Input.get_joy_axis(device, JOY_AXIS_LEFT_X)
	var y := Input.get_joy_axis(device, JOY_AXIS_LEFT_Y)
	_axes[device] = Vector2(x, y)
	_triggers[device] = Input.get_joy_axis(device, JOY_AXIS_TRIGGER_LEFT) >= TRIGGER_PRESS

## A boundary consumes the entire press, not just its current event. A held
## trigger/button/stick is rearmed only by a real release/neutral, never a timer.
func quarantine() -> void:
	for key in _buttons:
		if _buttons[key]:
			_blocked_buttons[key] = true
	for device in _triggers:
		if _triggers[device]:
			_blocked_triggers[device] = true
	for device in _axes:
		if (_axes[device] as Vector2).length() > STICK_RELEASE:
			_blocked_sticks[device] = true
	# Keyboard ownership stays native; never release another device's action.
	_nav = Vector2i.ZERO
	_repeat_left = 0.0
	input_boundary.emit()

func keyboard_crouch_pressed() -> bool:
	return Input.is_action_pressed("crouch")

## Enable the native XInput bridge only when Godot itself sees no joypads at all.
## A working SDL device keeps its authentic events; this never double-drives one.
## A GDExtension dependency must be a real file on disk, so the shipped layout
## keeps windows_xinput_bridge.dll beside the executable. Packaged builds only
## expose user:// writes, so probe the real executable directory first.
func _native_library_dir() -> String:
	var directory := OS.get_executable_path().get_base_dir()
	if FileAccess.file_exists(directory.path_join("windows_xinput_bridge.dll")):
		return directory
	# Source checkout/editor: the extension resolves its sibling native DLL.
	if FileAccess.file_exists("res://native/windows_xinput_bridge.dll"):
		return ProjectSettings.globalize_path("res://native")
	return ""


func _init_native_fallback() -> void:
	if OS.get_name() != "Windows" or _native_bridge != null or _native_failed:
		return
	if not Input.get_connected_joypads().is_empty():
		return
	var directory := _native_library_dir()
	if directory.is_empty():
		return
	var library := ProjectSettings.globalize_path("res://native/windows_xinput_bridge.gdextension")
	if not FileAccess.file_exists("res://native/windows_xinput_bridge.gdextension"):
		return
	var extension: Resource = load(library)
	if extension == null or not ClassDB.class_exists("XInputBridge"):
		_native_failed = true
		return
	var bridge: Object = ClassDB.instantiate("XInputBridge")
	if bridge == null or not bridge.has_method("poll"):
		_native_failed = true
		return
	_native_bridge = bridge
	set_physics_process(true)


func _physics_process(_delta: float) -> void:
	_poll_native_fallback()


## XInput reports the left stick's Y as positive UP, while Godot's joypad axis
## convention is positive DOWN. Only the native path needs the negation, so the
## stick matches SDL pads and the D-pad: push up selects the previous item.
func native_axis_from_state(state: Dictionary) -> Vector2:
	return Vector2(
		clampf(float(state.get("lx", 0)) / 32767.0, -1.0, 1.0),
		clampf(-float(state.get("ly", 0)) / 32767.0, -1.0, 1.0))


func _poll_native_fallback() -> void:
	if _native_bridge == null:
		_init_native_fallback()
		return
	# SDL becomes authoritative as soon as a real Godot device appears.
	if not Input.get_connected_joypads().is_empty():
		_deactivate_native()
		return
	var decoded: Variant = JSON.parse_string(String(_native_bridge.call("poll")))
	if not decoded is Dictionary:
		_deactivate_native()
		return
	_native_vibration_available = bool(decoded.get("vibration_available", false)) \
		and _native_bridge.has_method("vibrate")
	var current: Dictionary = {}
	var active_slot := -1
	for entry in decoded.get("states", []):
		if not entry is Dictionary or not bool(entry.get("connected", false)):
			continue
		var slot := int(entry.get("index", -1))
		if slot < 0 or slot > 3:
			continue
		current[slot] = entry
		var previous: Dictionary = _native_states.get(slot, {})
		var pressed := int(entry.get("buttons", 0)) & ~int(previous.get("buttons", 0))
		var axis := native_axis_from_state(entry)
		var old_axis := native_axis_from_state(previous)
		var trigger := float(entry.get("lt", 0)) / 255.0
		if pressed != 0 or (axis.length() >= STICK_PRESS and axis.distance_to(old_axis) > 0.08) \
				or (trigger >= TRIGGER_PRESS and float(previous.get("lt", 0)) / 255.0 < TRIGGER_PRESS):
			active_slot = slot
	_native_states = current
	if current.is_empty():
		_deactivate_native()
		return
	var selected := active_slot if active_slot >= 0 else _native_slot
	if not current.has(selected):
		selected = int(current.keys()[0])
	if selected != _native_slot:
		_release_native()
		_clear_haptics_target()
		_native_slot = selected
	_native_connected = true
	_native_dispatching = true
	if active_slot >= 0:
		_set_device(true, NATIVE_DEVICE)
	var state: Dictionary = current[selected]
	_dispatch_native_buttons(int(state.get("buttons", 0)))
	_dispatch_native_axis(native_axis_from_state(state))
	_dispatch_native_trigger(float(state.get("lt", 0)) / 255.0)
	_native_dispatching = false


func _deactivate_native() -> void:
	var was_active := _native_connected
	_release_native()
	_native_connected = false
	_native_slot = -1
	_native_states.clear()
	if _haptics_device == NATIVE_DEVICE:
		_clear_haptics_target()
	if was_active and _device == NATIVE_DEVICE and _pad_recent:
		_set_device(false)
		controller_disconnected.emit()


func _release_native() -> void:
	if _native_buttons.is_empty() and _native_axis == Vector2.ZERO and _native_trigger == 0.0:
		return
	for button in _native_buttons.keys():
		_apply_native_button(int(button), false)
	_native_buttons.clear()
	_native_axis = Vector2.ZERO
	_native_trigger = 0.0
	_axes.erase(NATIVE_DEVICE)
	_triggers.erase(NATIVE_DEVICE)
	_blocked_sticks.erase(NATIVE_DEVICE)
	_blocked_triggers.erase(NATIVE_DEVICE)
	_update_navigation(NATIVE_DEVICE)


func _apply_native_button(button: int, pressed: bool) -> void:
	var event := InputEventJoypadButton.new()
	event.device = NATIVE_DEVICE
	event.button_index = button
	event.pressed = pressed
	handle_event(event)


func _dispatch_native_buttons(mask: int) -> void:
	# Every mapped physical button is diffed into its own real joypad edge event,
	# so the existing quarantine/repeat/context router sees no synthetic shortcut.
	var mapped := [
		[XINPUT_A, JOY_BUTTON_A], [XINPUT_B, JOY_BUTTON_B], [XINPUT_X, JOY_BUTTON_X],
		[XINPUT_START, JOY_BUTTON_START],
		[XINPUT_DPAD_UP, JOY_BUTTON_DPAD_UP], [XINPUT_DPAD_DOWN, JOY_BUTTON_DPAD_DOWN],
		[XINPUT_DPAD_LEFT, JOY_BUTTON_DPAD_LEFT], [XINPUT_DPAD_RIGHT, JOY_BUTTON_DPAD_RIGHT],
	]
	for pair in mapped:
		var held := (mask & int(pair[0])) != 0
		var was_held: bool = _native_buttons.get(pair[1], false)
		if held != was_held:
			_native_buttons[pair[1]] = held
			_apply_native_button(int(pair[1]), held)


func _dispatch_native_axis(axis: Vector2) -> void:
	var previous := _native_axis
	_native_axis = axis
	_axes[NATIVE_DEVICE] = axis
	if axis.length() <= STICK_RELEASE:
		_blocked_sticks.erase(NATIVE_DEVICE)
	if axis.length() >= STICK_PRESS and axis.distance_to(previous) > 0.08:
		_set_device(true, NATIVE_DEVICE)
	_update_navigation(NATIVE_DEVICE)


func _dispatch_native_trigger(value: float) -> void:
	var previous := _native_trigger
	_native_trigger = value
	var held := value >= TRIGGER_PRESS
	if value <= TRIGGER_RELEASE:
		_triggers[NATIVE_DEVICE] = false
		_blocked_triggers.erase(NATIVE_DEVICE)
	elif held:
		_triggers[NATIVE_DEVICE] = true
		if previous < TRIGGER_PRESS:
			_set_device(true, NATIVE_DEVICE)


func crouch_pressed() -> bool:
	if keyboard_crouch_pressed():
		return true
	for key in _buttons:
		if key.y in [JOY_BUTTON_B, JOY_BUTTON_DPAD_DOWN] \
				and _buttons[key] and not _blocked_buttons.has(key):
			return true
	for device in _triggers:
		if _triggers[device] and not _blocked_triggers.has(device):
			return true
	return false

## Planet only. The runner NEVER calls this method.
func movement_x() -> float:
	var result := 0.0
	for device in _axes:
		if _blocked_sticks.has(device):
			continue
		var x: float = _axes[device].x
		if absf(x) > STICK_RELEASE and absf(x) > absf(result):
			result = signf(x) * (absf(x) - STICK_RELEASE) / (1.0 - STICK_RELEASE)
	return clampf(result, -1.0, 1.0)

func focus_visible() -> bool:
	return _focus_visible

## Read-only diagnostic for --pad-probe: no synthetic state is reported as input.
func native_status() -> String:
	if _native_bridge == null:
		return "inactive"
	return "active connected=%s slot=%d vibration=%s buttons=%s stick=%s trigger=%.2f" % [
		_native_connected, _native_slot, _native_vibration_available,
		str(_native_buttons.keys()), str(_native_axis), _native_trigger]

## Hardware-only output contract. Godot has no cross-platform motor capability
## query, so its API availability is not a claim of physically verified rumble.
func haptics_target() -> Dictionary:
	var native := _haptics_device == NATIVE_DEVICE
	var connected := _native_connected and _native_states.has(_haptics_slot) if native \
		else _haptics_device in Input.get_connected_joypads()
	return {
		"connected": connected, "device": _haptics_device,
		"native_slot": _haptics_slot if native else -1,
		"backend": "xinput" if native else ("godot" if connected else "none"),
		"available": connected and (not native or _native_vibration_available),
		"physical": _native_bridge != null and _native_bridge.is_class("XInputBridge") if native else true,
		"hardware_verified": false,
		"name": "XInput slot %d" % _haptics_slot if native else Input.get_joy_name(_haptics_device),
	}


func _record_haptics_target(device: int, slot: int = -1) -> void:
	if device == _haptics_device and slot == _haptics_slot:
		return
	_haptics_device = device
	_haptics_slot = slot
	haptics_target_changed.emit()


func _clear_haptics_target() -> void:
	if _haptics_device == -1:
		return
	_haptics_device = -1
	_haptics_slot = -1
	haptics_target_changed.emit()


func haptics_start(target: Dictionary, weak: float, strong: float, duration_ms: int) -> bool:
	var current := haptics_target()
	if not bool(current.available) or current.device != target.get("device", -1) \
			or current.native_slot != target.get("native_slot", -1):
		return false
	if current.backend == "xinput":
		# 64 is an input routing id ONLY, never a Godot motor device id.
		return int(_native_bridge.call("vibrate", int(current.native_slot), weak, strong, duration_ms)) == 0
	Input.start_joy_vibration(int(current.device), weak, strong, duration_ms / 1000.0)
	return true


func haptics_stop(target: Dictionary) -> void:
	if target.get("backend", "none") == "xinput":
		var slot := int(target.get("native_slot", -1))
		if _native_bridge != null and _native_bridge.has_method("vibrate") and slot >= 0 and slot < 4:
			_native_bridge.call("vibrate", slot, 0.0, 0.0, 0)
	elif target.get("backend", "none") == "godot":
		var device := int(target.get("device", -1))
		if device >= 0 and device != NATIVE_DEVICE:
			Input.stop_joy_vibration(device)


## Boundary metadata without hard-coding gameplay state values. Quarantine is
## called before the owner changes state, so consumers inspect this deferred.
func haptics_context_name() -> String:
	if not is_instance_valid(_owner):
		return "unbound"
	var script: Script = _owner.get_script()
	if script == null:
		return "menu"
	var constants := script.get_script_constant_map()
	var states: Variant = constants.get("State", {})
	if states is Dictionary and not states.is_empty():
		var state: Variant = _owner.get("state")
		for label in states:
			if states[label] == state:
				return String(label)
	return "context"


func _exit_tree() -> void:
	if _native_bridge != null and _native_bridge.has_method("stop_all"):
		_native_bridge.call("stop_all")


func _show_focus() -> void:
	_focus_left = FOCUS_SECONDS
	if not _focus_visible:
		_focus_visible = true
		focus_visibility_changed.emit()

func _hide_focus() -> void:
	_focus_left = 0.0
	if _focus_visible:
		_focus_visible = false
		focus_visibility_changed.emit()

func is_gamepad() -> bool:
	return _pad_recent

func button_label(action: String) -> String:
	if _layout == LAYOUT_NINTENDO:
		# Printed labels only: the physical south button reads B and the east one
		# reads A; west/north keep X/Y. Dispatch is handled by the same layout.
		match action:
			"accept": return "A"
			"back": return "B"
			"extra": return "Y" if _ps_labels else "X"
			"crouch": return "ZL" if _ps_labels else "LT"
			"menu": return "+/Options" if _ps_labels else "+"
	match action:
		"accept": return "×" if _ps_labels else "A"
		"back": return "○" if _ps_labels else "B"
		"extra": return "□" if _ps_labels else "X"
		"crouch": return "L2" if _ps_labels else "LT"
		"menu": return "Options" if _ps_labels else "Menu"
	return action

func hint(context: String) -> String:
	if not is_gamepad():
		match context:
			"menu": return tr("方向键导航 · Enter 确认 · ESC 返回")
			"settings": return tr("↑↓ 选择项目 · ←→ 调整 · Enter 确认 · ESC 返回")
			"run": return tr("空格 / ↑ 跳跃 · ↓ / S 下蹲 · P / ESC 暂停")
			"pause": return tr("空格 确认 · P/ESC 取消暂停 · R 重开")
			"results": return tr("R / 空格 同模式重开 · ESC 返回标题")
			"planet": return tr("← → / A D 移动 · 空格跳跃 · E 互动 · R 重开 · Enter / Esc 回标题")
	var a := button_label("accept")
	var b := button_label("back")
	var x := button_label("extra")
	match context:
		"menu": return tr("十字键 / 左摇杆导航 · %s 确认 · %s 返回") % [a, b]
		"settings": return tr("十字键 / 左摇杆：上下选择、左右调整 · %s 确认 · %s 返回") % [a, b]
		"run": return tr("%s 跳跃 · %s / %s / ↓ 下蹲 · %s 或 %s 暂停") % [
			a, button_label("crouch"), b, button_label("menu"), x]
		"pause": return tr("%s 确认 · %s / %s 继续 · 重开需确认") % [
			a, button_label("menu"), b]
		"results": return tr("十字键 / 左摇杆左右选择 · %s 确认 · %s 返回主菜单 · %s 选择模式") % [a, b, x]
		"planet": return tr("左摇杆移动 · %s 跳跃 · %s 互动 · %s 退出确认") % [a, x, b]
	return ""

func _set_device(pad: bool, device: int = -1) -> void:
	if not pad:
		_clear_haptics_target()
	elif device == NATIVE_DEVICE:
		if _native_dispatching and _native_connected and _native_slot >= 0:
			_record_haptics_target(device, _native_slot)
		else:
			_clear_haptics_target()
	elif device in Input.get_connected_joypads():
		_record_haptics_target(device)
	else:
		_clear_haptics_target()
	var ps := _ps_labels
	var layout := _layout
	if pad:
		if device == NATIVE_DEVICE:
			# Native XInput fallback: an Xbox-family pad, so keep Xbox labels.
			ps = false
			layout = LAYOUT_XBOX
		else:
			var name_lower := Input.get_joy_name(device).to_lower()
			var guid := Input.get_joy_guid(device).to_lower()
			ps = "playstation" in name_lower or "dualshock" in name_lower \
				or "dualsense" in name_lower or "sony" in name_lower or "ps4" in name_lower or "ps5" in name_lower \
				or name_lower == "wireless controller" or "4c05" in guid
			layout = _detect_layout(name_lower, guid)
	var changed := _pad_recent != pad or (pad and (
		_device != device or _ps_labels != ps or _layout != layout))
	_pad_recent = pad
	if pad:
		_device = device
		_ps_labels = ps
		_layout = layout
	if changed:
		prompts_changed.emit()

## Nintendo/Switch pads swap the south/east buttons: their physical south button
## is printed B and their east button is printed A. Detect by name/GUID/VID so
## both dispatch and the printed prompts follow the pad the player is holding.
func _detect_layout(name_lower: String, guid: String) -> int:
	var nintendo := "nintendo" in name_lower or "switch" in name_lower \
		or "joy-con" in name_lower or "joycon" in name_lower or "pro controller" in name_lower
	# SDL GUIDs store the vendor id as little-endian bytes, so 0x057e Nintendo
	# appears as "7e05". Accept both byte orders to survive driver variants.
	# 0x0f0d HORI and 0x20d6 PowerA/BDA also ship Nintendo-layout pads.
	for vendor in ["7e05", "057e", "0d0f", "0f0d", "d620", "20d6"]:
		if vendor in guid:
			nintendo = true
	return LAYOUT_NINTENDO if nintendo else LAYOUT_XBOX

func _input(event: InputEvent) -> void:
	if event is InputEventJoypadButton or event is InputEventJoypadMotion:
		handle_event(event)
		# Prevent built-in ui_accept/ui_cancel (which also bind A/B by default)
		# from reaching focused controls AFTER our context-specific dispatch.
		get_viewport().set_input_as_handled()
	else:
		observe_event(event)

## Observe even a consumed keyboard cheat or a native popup's mouse event.
func observe_event(event: InputEvent) -> void:
	if event is InputEventKey:
		if event.pressed and not event.echo:
			_set_device(false)
			if event.keycode in [KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT, KEY_TAB, KEY_ENTER, KEY_KP_ENTER]:
				_show_focus()
			else:
				_hide_focus()
	elif event is InputEventMouseButton:
		if event.pressed:
			_set_device(false)
			_hide_focus()
	elif event is InputEventMouseMotion and event.relative.length() >= 2.0:
		_set_device(false)
		_hide_focus()

## Map a physical Godot button index to the player's intent for the current pad.
## Nintendo layout swaps the south/east pair, so its east button is "A" (confirm)
## and its south button is "B" (back); west/north stay X/Y.
func _command_for_button(button: int) -> StringName:
	match button:
		JOY_BUTTON_A:
			return &"back" if _layout == LAYOUT_NINTENDO else &"accept"
		JOY_BUTTON_B:
			return &"accept" if _layout == LAYOUT_NINTENDO else &"back"
		JOY_BUTTON_X:
			return &"extra"
		JOY_BUTTON_Y:
			return &"extra" if _layout == LAYOUT_NINTENDO else &""
		JOY_BUTTON_START, JOY_BUTTON_BACK:
			return &"menu"
	return &""


func handle_event(event: InputEvent) -> void:
	if event is InputEventJoypadButton:
		var key := Vector2i(event.device, event.button_index)
		var was_held: bool = _buttons.get(key, false)
		_buttons[key] = event.pressed
		if not event.pressed:
			_blocked_buttons.erase(key)
		elif not was_held and not _blocked_buttons.has(key):
			_set_device(true, event.device)
			var command := _command_for_button(event.button_index)
			if command != &"":
				_dispatch(command)
		_update_navigation(event.device)
	elif event is InputEventJoypadMotion:
		var device := event.device
		if event.axis == JOY_AXIS_TRIGGER_LEFT:
			var held: bool = _triggers.get(device, false)
			if event.axis_value <= TRIGGER_RELEASE:
				_triggers[device] = false
				_blocked_triggers.erase(device)
			elif event.axis_value >= TRIGGER_PRESS:
				_triggers[device] = true
				if not held:
					_set_device(true, device)
		elif event.axis in [JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y]:
			var axis: Vector2 = _axes.get(device, Vector2.ZERO)
			axis[event.axis] = event.axis_value
			_axes[device] = axis
			if axis.length() <= STICK_RELEASE:
				_blocked_sticks.erase(device)
			if axis.length() >= STICK_PRESS:
				_set_device(true, device)
			_update_navigation(device)

func _button_held(device: int, button: int) -> bool:
	var key := Vector2i(device, button)
	return _buttons.get(key, false) and not _blocked_buttons.has(key)

func _update_navigation(device: int) -> void:
	var next := Vector2i.ZERO
	if _button_held(device, JOY_BUTTON_DPAD_UP): next.y -= 1
	if _button_held(device, JOY_BUTTON_DPAD_DOWN): next.y += 1
	if _button_held(device, JOY_BUTTON_DPAD_LEFT): next.x -= 1
	if _button_held(device, JOY_BUTTON_DPAD_RIGHT): next.x += 1
	if next == Vector2i.ZERO and not _blocked_sticks.has(device):
		var stick: Vector2 = _axes.get(device, Vector2.ZERO)
		var threshold := STICK_RELEASE if device == _device and _nav != Vector2i.ZERO else STICK_PRESS
		if maxf(absf(stick.x), absf(stick.y)) >= threshold:
			if absf(stick.x) > absf(stick.y): next.x = 1 if stick.x > 0 else -1
			else: next.y = 1 if stick.y > 0 else -1
	if next != _nav:
		_nav = next
		_repeat_left = REPEAT_DELAY
		if next != Vector2i.ZERO:
			_dispatch_navigation()

func _dispatch_navigation() -> void:
	if _nav.y != 0: _dispatch(&"down" if _nav.y > 0 else &"up")
	elif _nav.x != 0: _dispatch(&"right" if _nav.x > 0 else &"left")

func _dispatch(command: StringName) -> void:
	if is_instance_valid(_owner) and _handler.is_valid():
		_show_focus()
		_handler.call(command)

func _process(delta: float) -> void:
	if _focus_visible:
		_focus_left = maxf(0.0, _focus_left - delta)
		if _focus_left <= 0.0:
			_hide_focus()
	if _nav == Vector2i.ZERO:
		return
	_repeat_left -= delta
	if _repeat_left <= 0.0:
		_repeat_left = REPEAT_INTERVAL
		_dispatch_navigation()

func _notification(what: int) -> void:
	if what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_FOCUS_OUT]:
		quarantine()

func _on_connection_changed(device: int, connected: bool) -> void:
	if connected:
		if _native_connected:
			_deactivate_native()
		_sample_device(device)
		quarantine()
		return
	if _haptics_device == device:
		_clear_haptics_target()
	quarantine()
	for key in _buttons.keys():
		if key.x == device:
			_buttons.erase(key)
			_blocked_buttons.erase(key)
	_axes.erase(device)
	_triggers.erase(device)
	_blocked_sticks.erase(device)
	_blocked_triggers.erase(device)
	if _device == device and _pad_recent:
		_set_device(false)
		controller_disconnected.emit()
