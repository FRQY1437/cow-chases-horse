extends SceneTree
## Read-only hardware enumeration; no simulated events or controller mappings.

class Observer extends Node:
	func _input(event: InputEvent) -> void:
		if event is InputEventJoypadButton:
			print("HARDWARE_BUTTON device=%d button=%d pressed=%s" % [event.device, event.button_index, event.pressed])
		elif event is InputEventJoypadMotion and absf(event.axis_value) > 0.35:
			print("HARDWARE_AXIS device=%d axis=%d value=%.3f" % [event.device, event.axis, event.axis_value])

func _initialize() -> void:
	call_deferred("_probe")

func _probe() -> void:
	var observer := Observer.new()
	observer.process_mode = Node.PROCESS_MODE_ALWAYS
	root.add_child(observer)
	Input.joy_connection_changed.connect(func(device: int, connected: bool):
		print("HARDWARE_CONNECTION device=%d connected=%s" % [device, connected]))
	print("HARDWARE_ENGINE=%s" % OS.get_executable_path())
	for second in range(4):
		var devices := Input.get_connected_joypads()
		print("HARDWARE_DEVICES=%s" % str(devices))
		for device in devices:
			var buttons: Array[int] = []
			for button in range(JOY_BUTTON_MAX):
				if Input.is_joy_button_pressed(device, button):
					buttons.append(button)
			var axes: Array[float] = []
			for axis in range(JOY_AXIS_MAX):
				axes.append(Input.get_joy_axis(device, axis))
			print("HARDWARE_PAD device=%d name=%s guid=%s known=%s buttons=%s axes=%s" % [device,
				Input.get_joy_name(device), Input.get_joy_guid(device), Input.is_joy_known(device), str(buttons), str(axes)])
		await create_timer(1.0).timeout
	print("HARDWARE_PROBE_DONE")
	quit()
