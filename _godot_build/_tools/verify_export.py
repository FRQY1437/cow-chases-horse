"""Verify the EXPORTED build by actually rendering it.

This closes the gap that let a broken export slip through: `--headless` uses a
dummy renderer that produces no image, so a headless smoke test cannot see a
visual regression. This launches the real exported executable (or the project
under a real renderer), waits for the game to reach a chosen moment, grabs the
window with GDI, and checks the frame is not a flat dark colour.

Usage:
    python verify_export.py                      # exported exe, 8s
    python verify_export.py --at 20 --out x.png
    python verify_export.py --project            # run the project, not the exe
"""
import argparse
import ctypes
import ctypes.wintypes as wt
import subprocess
import sys
import time
from pathlib import Path

from PIL import Image

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

ROOT = Path(__file__).resolve().parents[2]
PROJ = ROOT / "godot"
DEFAULT_EXE = PROJ / "cow_chase_horse_godot.exe"
GODOT = ROOT / "_godot_build" / "_engine" / "Godot_v4.7.2-stable_win64_console.exe"
SHOTS = ROOT / "_godot_build" / "_verify"

user32 = ctypes.windll.user32
# GDI copies device pixels. Avoid a DPI-virtualized window rect cropping the
# capture on 150%/200% desktops while the Godot window renders at native DPI.
user32.SetProcessDPIAware()
gdi32 = ctypes.windll.gdi32


class BITMAPINFOHEADER(ctypes.Structure):
    _fields_ = [("biSize", wt.DWORD), ("biWidth", wt.LONG), ("biHeight", wt.LONG),
                ("biPlanes", wt.WORD), ("biBitCount", wt.WORD),
                ("biCompression", wt.DWORD), ("biSizeImage", wt.DWORD),
                ("biXPelsPerMeter", wt.LONG), ("biYPelsPerMeter", wt.LONG),
                ("biClrUsed", wt.DWORD), ("biClrImportant", wt.DWORD)]


def read_embedded_pck_size(exe: Path) -> int | None:
    """Return the size of a pack embedded in `exe`, or None if there is none.

    Godot writes an embedded pack as a trailer: `[uint64 pck_size][magic "GDPC"]`
    at the very end of the file, with the pack starting at
    `filesize - 12 - pck_size`.
    """
    size = exe.stat().st_size
    if size < 12:
        return None
    with exe.open("rb") as handle:
        handle.seek(size - 12)
        trailer = handle.read(12)
    if len(trailer) != 12 or trailer[8:12] != b"GDPC":
        return None
    pck_size = int.from_bytes(trailer[0:8], "little")
    if pck_size <= 0 or pck_size > size - 12:
        return None
    return pck_size


def grab(hwnd: int) -> Image.Image | None:
    """Capture a window with GDI (no extra dependencies).

    `PrintWindow` returns a blank/stale surface for some hardware-accelerated
    windows, and the client-only flag can yield a wrong-sized buffer, so this
    retries a few strategies and returns the first frame that has real variation.
    """
    rect = wt.RECT()
    user32.GetWindowRect(hwnd, ctypes.byref(rect))
    w, h = rect.right - rect.left, rect.bottom - rect.top
    if w <= 0 or h <= 0:
        return None

    hdc = user32.GetDC(hwnd)
    mem = gdi32.CreateCompatibleDC(hdc)
    bmp = gdi32.CreateCompatibleBitmap(hdc, w, h)
    gdi32.SelectObject(mem, bmp)

    best: Image.Image | None = None
    best_var = -1.0
    # flag 0 = whole window, 1 = client only, 2 = whole window + render
    for flag in (2, 0, 1):
        user32.PrintWindow(hwnd, mem, flag)
        time.sleep(0.12)

        bmi = BITMAPINFOHEADER()
        bmi.biSize = ctypes.sizeof(BITMAPINFOHEADER)
        bmi.biWidth, bmi.biHeight = w, -h    # negative => top-down rows
        bmi.biPlanes, bmi.biBitCount = 1, 32
        bmi.biCompression = 0

        buf = ctypes.create_string_buffer(w * h * 4)
        gdi32.GetDIBits(mem, bmp, 0, h, buf, ctypes.byref(bmi), 0)
        im = Image.frombuffer("RGBA", (w, h), buf, "raw", "BGRA", 0, 1)
        im = im.convert("RGB")

        # a captured frame is usable if it is not a single flat colour
        var = im.convert("L").getextrema()
        spread = float(var[1] - var[0])
        if spread > best_var:
            best_var, best = spread, im
        if spread > 40:
            break

    gdi32.DeleteObject(bmp)
    gdi32.DeleteDC(mem)
    user32.ReleaseDC(hwnd, hdc)
    return best


def find_window(pid: int, timeout: float = 30.0) -> int:
    """Wait for a visible, reasonably sized top-level window owned by pid."""
    deadline = time.time() + timeout
    while time.time() < deadline:
        found = []

        @ctypes.WINFUNCTYPE(ctypes.c_bool, wt.HWND, wt.LPARAM)
        def cb(hwnd, _):
            owner = wt.DWORD()
            user32.GetWindowThreadProcessId(hwnd, ctypes.byref(owner))
            if owner.value == pid and user32.IsWindowVisible(hwnd):
                r = wt.RECT()
                user32.GetClientRect(hwnd, ctypes.byref(r))
                if r.right - r.left > 200 and r.bottom - r.top > 200:
                    found.append(hwnd)
            return True

        user32.EnumWindows(cb, 0)
        if found:
            return found[0]
        time.sleep(0.3)
    return 0


def analyse(im: Image.Image, label: str) -> dict:
    """Summarise the frame: is the ground band black? Is the sky sane?"""
    w, h = im.size
    px = im.load()

    def avg(y0, y1):
        n = 0
        tot = [0, 0, 0]
        for y in range(y0, y1, 3):
            for x in range(0, w, 5):
                c = px[x, y]
                for i in range(3):
                    tot[i] += c[i]
                n += 1
        return tuple(v // max(n, 1) for v in tot)

    sky = avg(int(h * 0.10), int(h * 0.25))
    mid = avg(int(h * 0.55), int(h * 0.70))
    ground = avg(int(h * 0.82), int(h * 0.98))

    def lum(c):
        return (c[0] * 299 + c[1] * 587 + c[2] * 114) // 1000

    print(f"  {label}: sky={sky} mid={mid} ground={ground}")
    ok = True
    if lum(ground) < 24:
        print("    !! ground band is near-black")
        ok = False
    if lum(sky) < 60:
        print("    !! sky band is dark"
              " (expected a bright gradient)")
        ok = False
    return {"ok": ok, "sky": sky, "ground": ground, "lum_ground": lum(ground)}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--at", type=float, default=8.0)
    ap.add_argument("--out", default="")
    ap.add_argument("--project", action="store_true")
    ap.add_argument("--manual", action="store_true",
                    help="leave the title screen idle instead of auto-starting")
    ap.add_argument("--cow-probe", action="store_true",
                    help="enable the packaged chaser trace and marker")
    ap.add_argument("--project-window", action="store_true",
                    help="use the executable's configured window mode and size")
    ap.add_argument("--maximized", action="store_true",
                    help="launch the executable maximized for a fit-to-screen check")
    ap.add_argument("--exe", type=Path, default=DEFAULT_EXE,
                    help="packaged executable to render (its adjacent PCK is used)")
    ap.add_argument("--out-dir", type=Path, default=SHOTS)
    ap.add_argument("--seconds", type=float, default=0.0,
                    help="override --at for a late capture")
    args = ap.parse_args()

    at = args.seconds or args.at
    exe = args.exe.resolve()
    shots = args.out_dir.resolve()
    shots.mkdir(parents=True, exist_ok=True)
    out = Path(args.out).resolve() if args.out else shots / f"export_t{int(at)}.png"

    auto_args = [] if args.manual else ["--", "--auto"]
    if args.cow_probe:
        if not auto_args:
            auto_args = ["--"]
        auto_args.append("--cow-probe")
    window_args = [] if args.project_window else [
        "--resolution", "800x600", "--position", "120,120"]
    if args.maximized:
        window_args.append("--maximized")
    if args.project:
        cmd = [str(GODOT), "--path", str(PROJ)] + window_args + auto_args
        label = "project title" if args.manual else "project"
    else:
        if not exe.is_file():
            raise FileNotFoundError(exe)
        # A release build may embed its pack in the exe (export_presets
        # `binary_format/embed_pck=true`) or ship a sibling `.pck`. Requiring the
        # sibling unconditionally rejected a perfectly good single-file build.
        adjacent_pck = exe.with_suffix(".pck")
        embedded = read_embedded_pck_size(exe) is not None
        if not adjacent_pck.is_file() and not embedded:
            raise FileNotFoundError(adjacent_pck)
        layout = "embedded pck" if embedded and not adjacent_pck.is_file() else "sibling pck"
        cmd = [str(exe)] + window_args + auto_args
        label = ("exported title" if args.manual else "exported exe") + f" [{layout}]"
    print(f"[i] launching {label}: at={at}s")

    proc = subprocess.Popen(cmd, cwd=str(PROJ))
    try:
        hwnd = find_window(proc.pid, timeout=40)
        if not hwnd:
            print("[!] no window appeared")
            return 1
        print(f"[i] window found (hwnd={hwnd}), waiting {at}s")
        time.sleep(at)
        im = grab(hwnd)
        if im is None:
            print("[!] grab failed")
            return 1
        im.save(out)
        print(f"[+] saved {out} ({im.width}x{im.height})")
        return 0 if analyse(im, label)["ok"] else 1
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=10)
        except subprocess.TimeoutExpired:
            proc.kill()


if __name__ == "__main__":
    sys.exit(main())
