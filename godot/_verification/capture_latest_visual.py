from __future__ import annotations
import importlib.util
import subprocess
import time
from pathlib import Path
root = Path(__file__).resolve().parents[2]
verify_path = root / "_godot_build" / "_tools" / "verify_export.py"
spec = importlib.util.spec_from_file_location("verify_export", verify_path)
verify = importlib.util.module_from_spec(spec)
assert spec and spec.loader
spec.loader.exec_module(verify)
exe = root / "godot" / "_package" / "cow_chase_horse_responsive_esc" / "cow_chase_horse_godot.exe"
out = root / "godot" / "_verification" / "latest_visual.png"
proc = subprocess.Popen([str(exe)], cwd=str(exe.parent))
try:
    hwnd = verify.find_window(proc.pid, timeout=25)
    if not hwnd:
        raise RuntimeError("no window found")
    time.sleep(5.0)
    image = verify.grab(hwnd)
    if image is None:
        raise RuntimeError("window capture failed")
    image.save(out)
    print(f"CAPTURED {out} {image.size}")
finally:
    if proc.poll() is None:
        verify.user32.PostMessageW(hwnd, 0x0010, 0, 0)
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.terminate()
            proc.wait(timeout=5)
