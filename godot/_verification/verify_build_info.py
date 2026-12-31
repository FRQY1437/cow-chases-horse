"""Capture build-info from the actual shipped root executable and enforce its identity."""
from pathlib import Path
import argparse
import re
import subprocess
import sys

PROJ = Path(__file__).resolve().parents[1]
DEFAULT_EXE = PROJ / "cow_chase_horse_godot.exe"
OUT = PROJ / "_verification"
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--exe", type=Path, default=DEFAULT_EXE)
parser.add_argument("--out-dir", type=Path, default=OUT)
parser.add_argument("--timeout", type=float, default=60.0)
args = parser.parse_args()
EXE = args.exe.resolve()
OUT = args.out_dir.resolve()
OUT.mkdir(parents=True, exist_ok=True)
stdout_path = OUT / "build-info.stdout.log"
stderr_path = OUT / "build-info.stderr.log"
with stdout_path.open("w", encoding="utf-8") as stdout, stderr_path.open("w", encoding="utf-8") as stderr:
    result = subprocess.run([str(EXE), "--", "--build-info"], cwd=str(EXE.parent),
                            stdout=stdout, stderr=stderr, timeout=args.timeout, check=False)
text = stdout_path.read_text(encoding="utf-8", errors="replace")
stamp_text = (PROJ / "scripts" / "build_stamp.gd").read_text(encoding="utf-8")
match = re.search(r'const BUILD_ID := "([^"]+)"', stamp_text)
if not match:
    raise RuntimeError("could not read BUILD_ID from build_stamp.gd")
expected_build_id = match.group(1)
version_match = re.search(r'const SPAWN_VERSION := "([^"]+)"', stamp_text)
if not version_match:
    raise RuntimeError("could not read SPAWN_VERSION from build_stamp.gd")
expected_spawn_version = version_match.group(1)
checks = {
    "build id": expected_build_id in text,
    "module generator": f"generator : {expected_spawn_version}" in text,
    "packaged flag": "packaged : true" in text,
    "15 modules": "modules  : 15" in text,
    "catalog": '"compound"' in text,
}
print(f"BUILD_INFO_EXIT={result.returncode}")
for label, ok in checks.items():
    print(f"[{ 'PASS' if ok else 'FAIL' }] {label}")
print(f"BUILD_INFO_STDOUT={stdout_path}")
if result.returncode != 0 or not all(checks.values()):
    raise SystemExit(1)
print("BUILD_INFO_REGRESSION: PASS")
