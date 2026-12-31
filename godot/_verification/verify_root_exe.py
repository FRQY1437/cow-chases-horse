"""Launch the exact packaged executable and verify Start -> mode choice -> play."""
from __future__ import annotations

import argparse
import ctypes
import importlib.util
import statistics
import subprocess
import time
from pathlib import Path

from PIL import ImageChops, ImageStat

ROOT = Path(__file__).resolve().parents[2]
PROJ = ROOT / "godot"
DEFAULT_EXE = PROJ / "cow_chase_horse_godot.exe"
DEFAULT_OUT = PROJ / "_verification"
VERIFY_TOOL = ROOT / "_godot_build" / "_tools" / "verify_export.py"

spec = importlib.util.spec_from_file_location("verify_export", VERIFY_TOOL)
verify_export = importlib.util.module_from_spec(spec)
assert spec and spec.loader
spec.loader.exec_module(verify_export)

user32 = verify_export.user32
kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
VK_SPACE = 0x20
VK_P = 0x50
VK_R = 0x52
VK_ESCAPE = 0x1B
WM_KEYDOWN = 0x0100
WM_KEYUP = 0x0101
WM_CLOSE = 0x0010
user32.MapVirtualKeyW.argtypes = [verify_export.wt.UINT, verify_export.wt.UINT]
user32.MapVirtualKeyW.restype = verify_export.wt.UINT
user32.PostMessageW.argtypes = [verify_export.wt.HWND, verify_export.wt.UINT,
                                verify_export.wt.WPARAM, verify_export.wt.LPARAM]
user32.PostMessageW.restype = verify_export.wt.BOOL


def tap(hwnd: int, vk: int) -> None:
    scan = user32.MapVirtualKeyW(vk, 0)
    down = 1 | (scan << 16)
    up = down | (1 << 30) | (1 << 31)
    if not user32.PostMessageW(hwnd, WM_KEYDOWN, vk, down):
        raise OSError(f"WM_KEYDOWN was rejected for virtual key {vk}")
    time.sleep(0.08)
    if not user32.PostMessageW(hwnd, WM_KEYUP, vk, up):
        raise OSError(f"WM_KEYUP was rejected for virtual key {vk}")
    time.sleep(0.12)


class KeyboardInput(ctypes.Structure):
    _fields_ = [("wVk", ctypes.c_ushort), ("wScan", ctypes.c_ushort),
                ("dwFlags", ctypes.c_ulong), ("time", ctypes.c_ulong),
                ("dwExtraInfo", ctypes.c_size_t)]


class MouseInput(ctypes.Structure):
    _fields_ = [("dx", ctypes.c_long), ("dy", ctypes.c_long),
                ("mouseData", ctypes.c_ulong), ("dwFlags", ctypes.c_ulong),
                ("time", ctypes.c_ulong), ("dwExtraInfo", ctypes.c_size_t)]


class HardwareInput(ctypes.Structure):
    _fields_ = [("uMsg", ctypes.c_ulong), ("wParamL", ctypes.c_ushort),
                ("wParamH", ctypes.c_ushort)]


class InputUnion(ctypes.Union):
    _fields_ = [("ki", KeyboardInput), ("mi", MouseInput), ("hi", HardwareInput)]


class NativeInput(ctypes.Structure):
    _fields_ = [("type", ctypes.c_ulong), ("data", InputUnion)]


user32.SendInput.argtypes = [ctypes.c_uint, ctypes.POINTER(NativeInput), ctypes.c_int]
user32.SendInput.restype = ctypes.c_uint
user32.GetForegroundWindow.restype = verify_export.wt.HWND
user32.SetForegroundWindow.argtypes = [verify_export.wt.HWND]
user32.AttachThreadInput.argtypes = [ctypes.c_ulong, ctypes.c_ulong, verify_export.wt.BOOL]
user32.BringWindowToTop.argtypes = [verify_export.wt.HWND]
user32.ShowWindow.argtypes = [verify_export.wt.HWND, ctypes.c_int]
kernel32.GetCurrentThreadId.restype = ctypes.c_ulong
user32.GetWindowThreadProcessId.argtypes = [verify_export.wt.HWND, ctypes.POINTER(ctypes.c_ulong)]


def _alt_unlock() -> None:
    """Clear Windows' foreground lock by synthesising an ALT press/release.

    Kept for callers that need a genuine foreground change but are NOT delivering
    gameplay keystrokes (the game resets its cheat buffer on Alt). Not used by
    `take_foreground` for exactly that reason.
    """
    for flags in (0, 0x0002):
        try:
            event = NativeInput()
            event.type = 1  # INPUT_KEYBOARD
            event.data.ki = KeyboardInput(0x12, user32.MapVirtualKeyW(0x12, 0), flags, 0, 0)
            user32.SendInput(1, ctypes.byref(event), ctypes.sizeof(event))
        except Exception:
            pass
        time.sleep(0.03)


def take_foreground(hwnd: int, attempts: int = 3) -> bool:
    """Best-effort focus steal, retried.

    A plain SetForegroundWindow is refused whenever another process owns the
    foreground. Windows only honours it for the foreground thread, so attach our
    input queue to the owning thread (the documented way to satisfy the lock rule)
    and retry, because the other window can steal focus straight back.

    Deliberately does NOT synthesise an ALT press: the game clears its running
    cheat-command buffer on Alt, so an ALT-based unlock would silently corrupt the
    very keystrokes this function exists to deliver.
    """
    for _ in range(attempts):
        if user32.GetForegroundWindow() == hwnd:
            return True
        user32.ShowWindow(hwnd, 9)  # SW_RESTORE
        foreign = user32.GetForegroundWindow()
        foreign_pid = ctypes.c_ulong()
        foreign_thread = user32.GetWindowThreadProcessId(foreign, ctypes.byref(foreign_pid))
        our_thread = kernel32.GetCurrentThreadId()
        attached = False
        if foreign_thread and foreign_thread != our_thread:
            attached = bool(user32.AttachThreadInput(foreign_thread, our_thread, True))
        try:
            user32.BringWindowToTop(hwnd)
            user32.SetForegroundWindow(hwnd)
            user32.SetActiveWindow(hwnd)
        finally:
            if attached:
                user32.AttachThreadInput(foreign_thread, our_thread, False)
        # Give the compositor a moment, then confirm.
        for _ in range(30):
            if user32.GetForegroundWindow() == hwnd:
                return True
            time.sleep(0.05)
    return user32.GetForegroundWindow() == hwnd


def hardware_key(hwnd: int, vk: int, pressed: bool) -> None:
    """Windows SendInput: the focused window's ordinary keyboard path, not PostMessage.

    Focus is retried a few times first: another window can grab the foreground
    between two keystrokes, and aborting the whole run on that transient would
    report a false failure.
    """
    if not take_foreground(hwnd, attempts=5):
        raise RuntimeError("game window is not focused for the native keyboard test")
    event = NativeInput()
    event.type = 1  # INPUT_KEYBOARD
    event.data.ki = KeyboardInput(vk, user32.MapVirtualKeyW(vk, 0),
                                  0 if pressed else 0x0002, 0, 0)
    if user32.SendInput(1, ctypes.byref(event), ctypes.sizeof(event)) != 1:
        raise RuntimeError("Windows rejected the native keyboard input")
    time.sleep(0.08 if pressed else 0.12)


def hardware_tap(hwnd: int, vk: int) -> None:
    hardware_key(hwnd, vk, True)
    hardware_key(hwnd, vk, False)


def count_hearts(image) -> list:
    """Areas of large connected red fills in the screen-space bottom-left HUD."""
    image = image.convert("RGB")
    width, height = image.size
    pixels = image.load()
    red = set()
    for y in range(int(height * .84), int(height * .99)):
        for x in range(0, int(width * .45)):
            r, g, b = pixels[x, y]
            if r >= 160 and g < 125 and b < 140 and r > 1.4 * g and r > 1.2 * b:
                red.add((x, y))
    areas = []
    while red:
        point = red.pop()
        stack = [point]
        area = 1
        while stack:
            x, y = stack.pop()
            for neighbour in ((x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)):
                if neighbour in red:
                    red.remove(neighbour)
                    stack.append(neighbour)
                    area += 1
        if area >= 200:
            areas.append(area)
    return sorted(areas)


def assert_heart_count(image, expected: int, name: str) -> None:
    """Count large connected red fills in the screen-space bottom-left HUD."""
    areas = count_hearts(image)
    print(f"NATIVE_HEARTS {name}: count={len(areas)} expected={expected} areas={areas}")
    if len(areas) != expected:
        raise RuntimeError(f"{name}: expected {expected} separate red hearts, found {len(areas)}")


def wait_for_hearts(hwnd: int, expected: int, name: str, timeout: float = 14.0):
    """Poll until the HUD really shows `expected` hearts, then return that frame.

    Sleeping a fixed time is not reliable: a focus loss auto-pauses the game, so
    the run advances less than the wall clock suggests. Polling the real state
    (clearing an auto-pause as it goes) measures the rule, not the timer.
    """
    deadline = time.time() + timeout
    image = None
    while time.time() < deadline:
        ensure_running(hwnd)
        image = verify_export.grab(hwnd)
        if image is not None and len(count_hearts(image)) == expected:
            print(f"NATIVE_HEARTS {name}: reached {expected} hearts")
            return image
        time.sleep(0.25)
    areas = count_hearts(image) if image is not None else []
    raise RuntimeError(f"{name}: never reached {expected} hearts (last={areas})")


def click(hwnd: int, x: float, y: float) -> None:
    """Send an actual client mouse click at an 800x600 logical UI position."""
    rect = verify_export.wt.RECT()
    user32.GetClientRect(hwnd, ctypes.byref(rect))
    width, height = rect.right - rect.left, rect.bottom - rect.top
    scale = min(width / 800.0, height / 600.0)
    px = round((width - 800.0 * scale) / 2.0 + x * scale)
    py = round((height - 600.0 * scale) / 2.0 + y * scale)
    position = (py << 16) | px
    for message, mask in [(0x0200, 0), (0x0201, 1), (0x0202, 0)]:
        if not user32.PostMessageW(hwnd, message, mask, position):
            raise OSError(f"mouse message {message:#x} was rejected")
        time.sleep(0.10)
    time.sleep(0.30)


def sky_luminance(image) -> float:
    """Mean luminance of the logical sky band (200..400 x 20..60).

    The pause overlay dims the whole frame, so this cleanly separates "running"
    (~176) from "paused" (~100) without reading any HUD text.
    """
    width, height = image.size
    scale = min(width / 800.0, height / 600.0)
    ox = (width - 800.0 * scale) / 2.0
    oy = (height - 600.0 * scale) / 2.0
    box = (int(ox + 200 * scale), int(oy + 20 * scale),
           int(ox + 400 * scale), int(oy + 60 * scale))
    crop = image.convert("L").crop(box)
    pixels = list(crop.get_flattened_data()) if hasattr(crop, "get_flattened_data") \
        else list(crop.getdata())
    return sum(pixels) / max(1, len(pixels))


def ensure_running(hwnd: int) -> None:
    """Re-focus and clear the focus-loss auto-pause before a measurement.

    The game deliberately pauses when it loses focus. Any long native run can be
    interrupted by another window taking the foreground, and the pause dim then
    hides whatever the next assertion wants to read, so undo it first.

    NOTE: `P` is intentionally ignored during COUNTDOWN, so this only clears a
    genuine pause; a fresh restart's countdown simply has to be waited out.
    """
    take_foreground(hwnd)
    time.sleep(0.2)
    for _ in range(4):
        image = verify_export.grab(hwnd)
        if image is None:
            return
        if sky_luminance(image) > 135.0:
            return
        tap(hwnd, VK_P)  # P toggles the focus-loss pause back off.
        time.sleep(0.45)


def wait_until_running(hwnd: int, timeout: float = 6.0) -> None:
    """Wait out the ~1s pre-run countdown so a pause press will be accepted.

    `P` is deliberately ignored while the countdown banner is up, so the only
    reliable approach is to let the real countdown elapse.
    """
    take_foreground(hwnd)
    time.sleep(2.0)


def capture(hwnd: int, name: str, out_dir: Path, clear_auto_pause: bool = True):
    # Measurements assume live play, but the deliberate pause/resume checks must
    # observe the real pause, so they opt out of clearing it.
    if clear_auto_pause:
        ensure_running(hwnd)
    image = verify_export.grab(hwnd)
    if image is None:
        raise RuntimeError(f"could not capture {name}")
    path = out_dir / f"root-exe-{name}.png"
    image.save(path)
    extrema = image.convert("L").getextrema()
    spread = extrema[1] - extrema[0]
    print(f"CAPTURE {name}: {path} size={image.size} grayscale_spread={spread}")
    if spread < 40:
        raise RuntimeError(f"capture {name} looks blank (spread={spread})")
    return image


def mean_difference(a, b) -> float:
    diff = ImageChops.difference(a.convert("RGB"), b.convert("RGB"))
    return statistics.mean(ImageStat.Stat(diff).mean)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", type=Path, default=DEFAULT_EXE)
    parser.add_argument("--out-dir", type=Path, default=DEFAULT_OUT)
    args = parser.parse_args()
    exe = args.exe.resolve()
    out = args.out_dir.resolve()
    if not exe.is_file():
        raise FileNotFoundError(exe)
    if not exe.with_suffix(".pck").is_file():
        raise FileNotFoundError(exe.with_suffix(".pck"))
    out.mkdir(parents=True, exist_ok=True)
    process_log = (out / "root-exe-gui.stdout.log").open("w", encoding="utf-8")
    process_err = (out / "root-exe-gui.stderr.log").open("w", encoding="utf-8")
    proc = subprocess.Popen([str(exe)], cwd=str(exe.parent), stdout=process_log,
                            stderr=process_err)
    checks_succeeded = False
    try:
        hwnd = verify_export.find_window(proc.pid, timeout=30)
        if not hwnd:
            raise RuntimeError(f"no visible game window; exit={proc.poll()}")
        user32.ShowWindow(hwnd, 9)  # SW_RESTORE
        take_foreground(hwnd)
        print(f"ROOT_EXE_PATH={exe}")
        print(f"ROOT_EXE_PID={proc.pid} HWND={hwnd}")

        # No command-line args and no input for >=5 seconds: title must persist.
        time.sleep(5.2)
        if proc.poll() is not None:
            raise RuntimeError(f"exe exited during idle title check: {proc.returncode}")
        title = capture(hwnd, "title-startup-5s", out)

        # Actual mouse-activated Start, not --auto/source hooks. Retry: the host
        # genuinely has other windows competing for input, so a single click can be
        # swallowed without meaning the game ignored it.
        modes = None
        for attempt in range(6):
            take_foreground(hwnd)
            time.sleep(0.35)  # Let the compositor settle before clicking/grabbing.
            click(hwnd, 666, 366)
            time.sleep(0.45)
            candidate = verify_export.grab(hwnd)
            if candidate is not None and mean_difference(title, candidate) >= 15:
                modes = candidate
                modes.save(out / "root-exe-mode-selection.png")
                print(f"CAPTURE mode-selection: {out / 'root-exe-mode-selection.png'} size={modes.size}")
                break
            time.sleep(0.6)
        if modes is None:
            raise RuntimeError("clicking Start did not visibly open the mode card")
        for attempt in range(6):
            take_foreground(hwnd)
            time.sleep(0.3)
            tap(hwnd, 0x32)  # Challenge choice on the visible mode card.
            time.sleep(1.35)
            candidate = verify_export.grab(hwnd)
            if candidate is not None and mean_difference(modes, candidate) >= 15:
                break
            time.sleep(0.4)
        else:
            raise RuntimeError("choosing Challenge did not visibly leave the mode card")

        # Choosing Challenge starts a short countdown and may auto-pause if another
        # window steals focus, so poll for the real HUD instead of trusting a sleep.
        running = wait_for_hearts(hwnd, 3, "challenge start", timeout=12.0)
        running.save(out / "root-exe-challenge-running.png")
        print(f"CAPTURE challenge-running: {out / 'root-exe-challenge-running.png'} size={running.size}")
        # SendInput exercises normal focused keyboard events, including a real
        # Shift press BETWEEN letters (the old matcher discarded that prefix).
        hardware_tap(hwnd, 0x42)
        hardware_tap(hwnd, 0x4F)
        hardware_key(hwnd, 0x10, True)
        try:
            hardware_tap(hwnd, 0x53)
        finally:
            hardware_key(hwnd, 0x10, False)
        hardware_tap(hwnd, 0x53)
        wait_for_hearts(hwnd, 4, "boss once-only kilometer reward", timeout=6.0)
        skipped = capture(hwnd, "boss-cheat-1900", out, clear_auto_pause=False)
        assert_heart_count(skipped, 4, "boss once-only kilometer reward")
        # The 'boos' alias must not award a second kilometre. Re-focus first: a
        # focus loss auto-pauses the game and the dim would hide the hearts.
        take_foreground(hwnd)
        for key in (0x42, 0x4F, 0x4F, 0x53):
            hardware_tap(hwnd, key)
        alias = capture(hwnd, "boos-cheat-1900", out)
        assert_heart_count(alias, 4, "boos alias does not duplicate the reward")
        # Normal movement to 2000 m earns the SECOND real reward (4 -> 5). Poll for
        # it rather than trusting a fixed sleep, which an auto-pause can eat.
        five_hearts = wait_for_hearts(hwnd, 5, "normal 2000m reward")
        five_hearts.save(out / "root-exe-challenge-five-hearts.png")
        print(f"CAPTURE challenge-five-hearts: {out / 'root-exe-challenge-five-hearts.png'} size={five_hearts.size}")

        # Normalise to a known RUNNING state first: if a focus loss auto-paused the
        # game during the wait above, the P below would RESUME it and the whole
        # pause/resume observation would be inverted.
        ensure_running(hwnd)
        tap(hwnd, VK_P)
        time.sleep(0.25)
        paused = capture(hwnd, "paused", out, clear_auto_pause=False)
        tap(hwnd, VK_P)
        time.sleep(0.35)
        resumed = capture(hwnd, "resumed", out, clear_auto_pause=False)

        # R from the pause panel must clear the pause and start a fresh countdown.
        ensure_running(hwnd)
        tap(hwnd, VK_P)
        time.sleep(0.20)
        tap(hwnd, VK_R)
        time.sleep(1.35)
        # R must start a fresh run, so the HUD resets 5 -> 3. Poll for the reset,
        # tolerating an auto-pause along the way (it does not stop R restarting).
        restarted = wait_for_hearts(hwnd, 3, "restart clears old hearts", timeout=10.0)
        restarted.save(out / "root-exe-restarted-after-R.png")
        print(f"CAPTURE restarted-after-R: {out / 'root-exe-restarted-after-R.png'} size={restarted.size}")
        # Let the restarted run's countdown finish, then pause to reach the panel.
        # P is ignored DURING the countdown, so wait for genuine play first and
        # re-pause on every attempt: clicking the panel position while the run is
        # live would otherwise just keep playing.
        returned = None
        for _ in range(5):
            wait_until_running(hwnd)
            ensure_running(hwnd)
            tap(hwnd, VK_P)
            time.sleep(0.35)
            panel = verify_export.grab(hwnd)
            if panel is not None:
                panel.save(out / f"debug-return-attempt-{_}.png")
            click(hwnd, 398, 448)  # 返回主菜单; Escape only resumes the pause.
            time.sleep(0.5)
            candidate = verify_export.grab(hwnd)
            if candidate is not None:
                candidate.save(out / f"debug-return-after-{_}.png")
            if candidate is not None and mean_difference(title, candidate) < 15:
                returned = candidate
                returned.save(out / "root-exe-title-after-return-button.png")
                print(f"CAPTURE title-after-return-button: "
                      f"{out / 'root-exe-title-after-return-button.png'} size={returned.size}")
                break
            time.sleep(0.4)
        if returned is None:
            raise RuntimeError("Return-to-Title button did not restore the title screen")
        click(hwnd, 666, 366)
        time.sleep(0.20)
        tap(hwnd, 0x31)  # Endless on the mode card.
        # Endless has no challenge hearts at all; poll so a late frame cannot
        # report a stale challenge HUD as an Endless leak.
        endless = wait_for_hearts(hwnd, 0, "endless hides challenge hearts", timeout=6.0)
        endless.save(out / "root-exe-endless-running.png")
        print(f"CAPTURE endless-running: {out / 'root-exe-endless-running.png'} size={endless.size}")

        d_title_running = mean_difference(title, running)
        d_pause_run = mean_difference(running, paused)
        d_resume_pause = mean_difference(paused, resumed)
        d_pause_restart = mean_difference(paused, restarted)
        d_title_pause = mean_difference(title, paused)
        d_title_return = mean_difference(title, returned)
        print(f"FRAME_DIFF title/run={d_title_running:.2f} running/pause={d_pause_run:.2f} "
              f"pause/resume={d_resume_pause:.2f} pause/restart={d_pause_restart:.2f} "
              f"title/pause={d_title_pause:.2f} title/return={d_title_return:.2f}")
        # The pause overlay dims the frame, so a genuine pause/resume must produce a
        # substantial difference -- not merely a non-zero one.
        if d_title_running < 10 or d_pause_run < 15 or d_resume_pause < 15:
            raise RuntimeError("keyboard input did not visibly start, pause and resume the game")
        if d_pause_restart < 15:
            raise RuntimeError("R did not visibly leave the pause overlay")
        if d_title_return > 20:
            raise RuntimeError("Return-to-Title button did not restore the title screen")
        if mean_difference(modes, endless) < 15:
            raise RuntimeError("choosing Endless did not leave the mode card")
        if proc.poll() is not None:
            raise RuntimeError(f"exe exited before GUI checks finished: {proc.returncode}")
        checks_succeeded = True
        return 0
    finally:
        if proc.poll() is None:
            user32.PostMessageW(hwnd if 'hwnd' in locals() else 0, WM_CLOSE, 0, 0)
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.terminate()
                try:
                    proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait(timeout=5)
        process_log.close()
        process_err.close()
        if checks_succeeded:
            native_log = (out / "root-exe-gui.stdout.log").read_text(encoding="utf-8", errors="replace")
            required_commands = ("[cheat] command accepted: boss", "[cheat] command accepted: boos")
            if any(marker not in native_log for marker in required_commands):
                raise RuntimeError("exported exe did not confirm both normal keyboard boss/boos commands")
            print("ROOT_EXE_BOSS_CHEAT: PASS (SendInput boss/boos, intervening Shift, native1900m)")
            print("ROOT_EXE_HEARTS: PASS (bottom-left3/4/5 red fills, restart3, endless0)")
            print("ROOT_EXE_GUI_REGRESSION: PASS "
                  "(exact exe, mouse Start -> modes, boss shortcut, Challenge/Endless, pause/resume, restart, title)")


if __name__ == "__main__":
    raise SystemExit(main())
