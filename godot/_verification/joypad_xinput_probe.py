"""Read native Xbox controller state without changing device settings."""
import ctypes
from ctypes import wintypes


class Gamepad(ctypes.Structure):
    _fields_ = [("buttons", wintypes.WORD), ("lt", wintypes.BYTE), ("rt", wintypes.BYTE),
                ("lx", ctypes.c_short), ("ly", ctypes.c_short),
                ("rx", ctypes.c_short), ("ry", ctypes.c_short)]


class State(ctypes.Structure):
    _fields_ = [("packet", wintypes.DWORD), ("gamepad", Gamepad)]


api = ctypes.WinDLL("XInput1_4.dll")
api.XInputGetState.argtypes = [wintypes.DWORD, ctypes.POINTER(State)]
api.XInputGetState.restype = wintypes.DWORD
for index in range(4):
    state = State()
    status = api.XInputGetState(index, ctypes.byref(state))
    print(f"XINPUT index={index} status={status} packet={state.packet} "
          f"buttons={state.gamepad.buttons} lt={state.gamepad.lt} rt={state.gamepad.rt} "
          f"left_stick=({state.gamepad.lx},{state.gamepad.ly})")
