"""Resumable download for the Godot export templates.

The connection to GitHub drops part-way through this ~1.3 GB archive, so the
download is performed with HTTP Range requests: whatever arrived is kept and the
next attempt continues from that offset, retrying until the byte count matches
Content-Length.
"""
import os
import sys
import time
import urllib.request
import urllib.error
import zipfile
from pathlib import Path

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

VER = "4.7.2-stable"
URL = ("https://github.com/godotengine/godot/releases/download/"
       f"{VER}/Godot_v{VER}_export_templates.tpz")
DL = Path(__file__).resolve().parents[1] / "_dl"
DL.mkdir(parents=True, exist_ok=True)
DEST = DL / "godot_templates.tpz"

TPL_DIR = Path(os.environ["APPDATA"]) / "Godot" / "export_templates" / "4.7.2.stable"


def remote_size() -> int:
    req = urllib.request.Request(URL, method="HEAD",
                                headers={"User-Agent": "Mozilla/5.0"})
    with urllib.request.urlopen(req, timeout=60) as r:
        return int(r.headers.get("Content-Length") or 0)


def fetch_once(expect: int) -> int:
    """One attempt, resuming from the current file size. Returns bytes added."""
    have = DEST.stat().st_size if DEST.exists() else 0
    if have >= expect:
        return 0
    headers = {"User-Agent": "Mozilla/5.0"}
    if have:
        headers["Range"] = f"bytes={have}-"
    req = urllib.request.Request(URL, headers=headers)
    added = 0
    with urllib.request.urlopen(req, timeout=120) as r, open(DEST, "ab") as f:
        while True:
            chunk = r.read(1 << 20)
            if not chunk:
                break
            f.write(chunk)
            added += len(chunk)
    return added


def main():
    total = remote_size()
    if not total:
        print("[!] could not determine size")
        return 1
    print(f"[i] archive is {total/1e6:.0f} MB")

    t0 = time.time()
    for attempt in range(40):
        have = DEST.stat().st_size if DEST.exists() else 0
        if have >= total:
            break
        try:
            added = fetch_once(total)
        except Exception as e:
            print(f"    attempt {attempt+1}: {type(e).__name__} {e}")
            added = 0
        have = DEST.stat().st_size if DEST.exists() else 0
        pct = have * 100.0 / total
        print(f"    attempt {attempt+1:2}: {pct:5.1f}%  {have/1e6:7.1f}/"
              f"{total/1e6:.0f} MB  (+{added/1e6:.1f} MB, "
              f"{time.time()-t0:.0f}s)", flush=True)
        if added == 0 and have < total:
            time.sleep(2)

    have = DEST.stat().st_size if DEST.exists() else 0
    print(f"[+] final size {have/1e6:.1f} MB / {total/1e6:.0f} MB")
    if have < total:
        print("[!] download incomplete")
        return 1

    # verify it really is a zip before touching the install dir
    try:
        with zipfile.ZipFile(DEST) as zf:
            bad = zf.testzip()
            if bad:
                print(f"[!] corrupt entry: {bad}")
                return 1
    except zipfile.BadZipFile as e:
        print(f"[!] not a valid zip: {e}")
        return 1

    print("[+] archive OK; installing windows templates only")
    TPL_DIR.mkdir(parents=True, exist_ok=True)
    wanted = ("windows_release_x86_64.exe", "windows_debug_x86_64.exe",
              "windows_release_x86_32.exe", "windows_debug_x86_32.exe")
    count = 0
    with zipfile.ZipFile(DEST) as zf:
        for n in zf.namelist():
            base = os.path.basename(n)
            if not n.endswith("/") and base in wanted:
                target = TPL_DIR / base
                with zf.open(n) as src, open(target, "wb") as out:
                    while True:
                        buf = src.read(1 << 20)
                        if not buf:
                            break
                        out.write(buf)
                count += 1
                print(f"    installed {base}")
    if count == 0:
        print("[!] no windows templates found in archive")
        return 1

    for f in sorted(TPL_DIR.glob("windows_*")):
        print(f"[+] {f.name:34} {f.stat().st_size/1e6:6.1f} MB")
    return 0


if __name__ == "__main__":
    sys.exit(main())
