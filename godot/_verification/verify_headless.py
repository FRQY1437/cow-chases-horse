"""Backward-compatible alias for the bounded default Godot smoke suite."""
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
RUNNER = ROOT / "_verification" / "run_tests.py"
PYTHON = sys.executable
command = [PYTHON, str(RUNNER), "--suite", "quick"]
result = subprocess.run(command, cwd=ROOT.parent, check=False)
print(f"VERIFY_HEADLESS_EXIT={result.returncode}")
raise SystemExit(result.returncode)
