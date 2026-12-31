"""Run the PCK resource probe against the actual exported PCK as a main pack."""
from pathlib import Path
import argparse
import re
import subprocess
import sys
import atexit
import hashlib
import shutil
import tempfile

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "_verification"
DEFAULT_ENGINE = ROOT.parent / "_godot_build" / "_engine" / "Godot_v4.7.2-stable_win64_console.exe"
DEFAULT_PCK = ROOT / "cow_chase_horse_godot.pck"
PROBE = OUT / "pck_probe.gd"
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--pck", type=Path, default=DEFAULT_PCK)
parser.add_argument("--engine", type=Path, default=DEFAULT_ENGINE)
parser.add_argument("--log", type=Path, default=OUT / "pck-content.log")
parser.add_argument("--timeout", type=float, default=120.0)
args = parser.parse_args()
PCK = args.pck.resolve()
ENGINE = args.engine.resolve()
LOG = args.log.resolve()
LOG.parent.mkdir(parents=True, exist_ok=True)
# Exported GDExtensions resolve real DLLs beside the running executable. Using
# the development engine in-place can silently load its older neighbouring DLL,
# not the candidate's bridge. Never mutate that engine or any production DLL:
# probe the SAME compiled pack with an isolated copy of BOTH engine binaries and
# the candidate's real sidecar. A fresh process is required (reloadable=false).
native_bridge = PCK.parent / "windows_xinput_bridge.dll"
native_bridge_hash = ""
if sys.platform == "win32":
    if not native_bridge.is_file():
        raise RuntimeError(f"Missing candidate native bridge: {native_bridge}")
    runtime_dir = Path(tempfile.mkdtemp(prefix="pack-native-probe-", dir=LOG.parent))
    atexit.register(shutil.rmtree, runtime_dir, ignore_errors=True)
    real_engine = ENGINE.with_name(ENGINE.name.replace("_console.exe", ".exe"))
    for binary in {ENGINE, real_engine}:
        if not binary.is_file():
            raise RuntimeError(f"Missing real Godot probe engine: {binary}")
        shutil.copy2(binary, runtime_dir / binary.name)
    native_bridge_hash = hashlib.sha256(native_bridge.read_bytes()).hexdigest()
    copied_bridge = runtime_dir / native_bridge.name
    shutil.copy2(native_bridge, copied_bridge)
    if hashlib.sha256(copied_bridge.read_bytes()).hexdigest() != native_bridge_hash:
        raise RuntimeError("Candidate native bridge copy failed integrity check")
    ENGINE = runtime_dir / ENGINE.name
    print(f"PCK_NATIVE_DLL_SHA256={native_bridge_hash}")
command = [str(ENGINE), "--headless", "--main-pack", str(PCK), "--script", str(PROBE)]
with LOG.open("w", encoding="utf-8") as log:
    result = subprocess.run(command, cwd=str(ROOT.parent), stdout=log,
                            stderr=subprocess.STDOUT, timeout=args.timeout, check=False)
text = LOG.read_text(encoding="utf-8", errors="replace")
stamp_text = (ROOT / "scripts" / "build_stamp.gd").read_text(encoding="utf-8")
match = re.search(r'const BUILD_ID := "([^"]+)"', stamp_text)
if not match:
    raise RuntimeError("could not read BUILD_ID from build_stamp.gd")
expected_build_id = match.group(1)
version_match = re.search(r'const SPAWN_VERSION := "([^"]+)"', stamp_text)
if not version_match:
    raise RuntimeError("could not read SPAWN_VERSION from build_stamp.gd")
expected_spawn_version = version_match.group(1)
required = [
    "PCK_MOUNTED=true",
    "res://autoload/l10n.gd file=false loadable=true",
    "res://autoload/l10n.gdc=true",
    "res://autoload/pad_input.gd file=false loadable=true",
    "res://autoload/pad_input.gdc=true",
    "PCK_SCRIPT_MAPPING res://autoload/pad_input.gd raw=false remap=true compiled=true",
    "PCK_NATIVE_XINPUT_BRIDGE_GDEXTENSION=true",
    "res://scripts/ui_kit.gd file=false loadable=true",
    "res://scripts/ui_kit.gdc=true",
    "PCK_CONTROLLER_METHODS title.handle_pad=true game._handle_pad=true UiKit.pad_menu=true",
    "PCK_CONTROLLER_INCLUDED=true",
    "res://scripts/road_modules.gd file=false loadable=true",
    "res://scripts/module_planner.gd file=false loadable=true",
    "res://scripts/module_solver.gd file=false loadable=true",
    "res://scripts/build_stamp.gd file=false loadable=true",
    "res://scripts/game.gd file=false loadable=true",
    "res://scripts/world_scroller.gd file=false loadable=true",
    "res://scripts/hud.gd file=false loadable=true",
    "res://scripts/title_screen.gd file=false loadable=true",
    "res://scripts/game_over.gd file=false loadable=true",
    "res://scripts/nomi_boss.gd file=false loadable=true",
    "res://scripts/player_horse.gd file=false loadable=true",
    "res://scripts/obstacle.gd file=false loadable=true",
    "res://scripts/cow_cartoon_details.gd file=false loadable=true",
    "res://scripts/fake_cactus_planet.gd file=false loadable=true",
    "res://scripts/ascension_effect.gd file=false loadable=true",
    "res://scripts/road_modules.gdc=true",
    "res://scripts/module_planner.gdc=true",
    "res://scripts/module_solver.gdc=true",
    "res://scripts/build_stamp.gdc=true",
    "res://scripts/game.gdc=true",
    "res://scripts/world_scroller.gdc=true",
    "res://scripts/hud.gdc=true",
    "res://scripts/title_screen.gdc=true",
    "res://scripts/game_over.gdc=true",
    "res://scripts/nomi_boss.gdc=true",
    "res://scripts/player_horse.gdc=true",
    "res://scripts/obstacle.gdc=true",
    "res://scripts/cow_cartoon_details.gdc=true",
    "PCK_CHALLENGE_INCLUDED=true",
    "PCK_MODE_SELECTION_INCLUDED=true",
    "PCK_REST_COW_RULE=true",
    "PCK_NOMI_ACCENT_RHYTHM=true",
    "PCK_MUSIC_STAGE_LOOPS=true",
    "PCK_MUSIC_STAGING_EXCLUDED=true",
    "PCK_ENCOUNTER_AUDIO=true",
    "PCK_PAUSE_FULL_SILENCE=true",
    "PCK_TITLE_MUSIC=true",
    "PCK_KEYBOARD_MENUS=true",
    "res://autoload/audio.gdc=true",
    "PCK_MINIMAL_TELEGRAPHS=true",
    "PCK_BOSS_CHEAT_INCLUDED=true",
    "PCK_BOTTOM_LEFT_HEARTS=true",
    "PCK_CROUCH_1_5S_RULE=true",
    "PCK_COW_ARRIVAL_ARROW=true",
    "PCK_CINEMATIC_HORSE_STOP=true",
    "PCK_ARENA_WAIT_RELEASABLE=true",
    "PCK_HEAD_HEIGHT_HAZARDS=true",
    "PCK_FEATHER_LANE_LOWERED=true",
    "PCK_FLYING_COW_LOWERED=true",
    "PCK_DECOYS_CHALLENGE_ONLY=true",
    "res://scripts/fake_cactus_planet.gdc=true",
    "res://scripts/ascension_effect.gdc=true",
    "PCK_PLANET_SCENE_LOADABLE=true",
    # Accessibility gate. Its absence is why a build with zero a11y scripts once
    # shipped green: the modes are additive, so nothing else regressed.
    "res://autoload/a11y.gd file=false loadable=true",
    "res://scripts/a11y_overlay.gd file=false loadable=true",
    "res://scripts/a11y_presets.gd file=false loadable=true",
    "res://scripts/a11y_speech.gd file=false loadable=true",
    "res://scripts/a11y_earcons.gd file=false loadable=true",
    "PCK_A11Y_SPEECH_BRIDGE=true",
    "PCK_A11Y_MENU_WIRED=true",
    "PCK_A11Y_INCLUDED=true",
    f"PCK_BUILD_ID={expected_build_id}",
    f"PCK_SPAWN_VERSION={expected_spawn_version}",
    "PCK_VERIFICATION_ARTIFACT_EXCLUDED=true",
    "PCK_CONTENT_PROBE=PASS",
]
missing = [line for line in required if line not in text]
script_errors = re.findall(r"SCRIPT ERROR|(?:GDScript )?Parse Error|Failed to load script", text, re.IGNORECASE)
print(f"PCK_PROBE_EXIT={result.returncode}")
print(f"PCK_PROBE_LOG={LOG}")
for line in required:
    print(f"[{ 'PASS' if line not in missing else 'FAIL' }] {line}")
if result.returncode != 0 or missing or script_errors:
    print(text)
    raise SystemExit(1)
# Exercise the new phase/lifecycle/loop contract against this compiled PCK too.
# The external assertions load production scenes via res://, so they cannot
# accidentally validate source game scripts instead of the candidate's scripts.
music_log = LOG.with_name(LOG.stem + "-music.log")
music_command = [str(ENGINE), "--headless", "--main-pack", str(PCK),
                 "--log-file", str(LOG.with_name(LOG.stem + "-music-engine.log")),
                 "--script", str(OUT / "music_pack_probe.gd"), "--",
                 str(ROOT / "tests" / "music_regression.gd")]
with music_log.open("w", encoding="utf-8") as log:
    music_result = subprocess.run(music_command, cwd=str(ROOT.parent), stdout=log,
                                  stderr=subprocess.STDOUT, timeout=args.timeout,
                                  check=False)
music_text = music_log.read_text(encoding="utf-8", errors="replace")
music_errors = re.findall(r"SCRIPT ERROR|(?:GDScript )?Parse Error|Failed to load script",
                          music_text, re.IGNORECASE)
print(f"PCK_MUSIC_EXIT={music_result.returncode}")
print(f"PCK_MUSIC_LOG={music_log}")
if music_result.returncode != 0 or music_errors or "MUSIC_REGRESSION: PASS" not in music_text:
    print(music_text)
    raise SystemExit(1)
print("PCK_MUSIC_REGRESSION: PASS")
# Language catalogs/font and real menu behavior must also survive export.
l10n_log = LOG.with_name(LOG.stem + "-localization.log")
l10n_command = [str(ENGINE), "--headless", "--main-pack", str(PCK),
                "--script", str(OUT / "localization_pack_probe.gd"), "--",
                str(ROOT / "tests" / "localization_regression.gd"),
                "--l10n-out=" + str(LOG.parent / "localization-pack")]
with l10n_log.open("w", encoding="utf-8") as log:
    l10n_result = subprocess.run(l10n_command, cwd=str(ROOT.parent), stdout=log,
                                 stderr=subprocess.STDOUT, timeout=args.timeout,
                                 check=False)
l10n_text = l10n_log.read_text(encoding="utf-8", errors="replace")
l10n_errors = re.findall(r"SCRIPT ERROR|(?:GDScript )?Parse Error|Failed to load script",
                         l10n_text, re.IGNORECASE)
print(f"PCK_LOCALIZATION_EXIT={l10n_result.returncode}")
print(f"PCK_LOCALIZATION_LOG={l10n_log}")
if l10n_result.returncode != 0 or l10n_errors or "LOCALIZATION_REGRESSION: PASS" not in l10n_text:
    print(l10n_text)
    raise SystemExit(1)
print("PCK_LOCALIZATION_REGRESSION: PASS")
# Do not publish a candidate that only passed source feedback tests. These external
# suites instantiate res:// production scenes/autoloads FROM the compiled pack.
# All haptic output uses a deliberately nonphysical fake backend.
for label, suite, marker in [
    ("haptics", "haptics_regression.gd", "HAPTICS_REGRESSION: PASS"),
    ("feedback", "a11y_feedback_regression.gd", "A11Y_FEEDBACK_REGRESSION: PASS"),
    ("feedback-settings", "a11y_settings_preview.gd", "A11Y_SETTINGS_PREVIEW: PASS"),
    ("bundled-speech", "bundled_speech_regression.gd", "BUNDLED_SPEECH_REGRESSION: PASS"),
]:
    feedback_log = LOG.with_name(LOG.stem + "-" + label + ".log")
    output_dir = LOG.parent / "feedback-pack" / label
    output_dir.mkdir(parents=True, exist_ok=True)
    feedback_command = [str(ENGINE), "--headless", "--main-pack", str(PCK),
                        "--log-file", str(LOG.with_name(LOG.stem + "-" + label + "-engine.log")),
                        "--script", str(OUT / "feedback_pack_probe.gd"), "--",
                        str(ROOT / "tests" / suite), "--test-output=" + str(output_dir)]
    with feedback_log.open("w", encoding="utf-8") as log:
        feedback_result = subprocess.run(feedback_command, cwd=str(ROOT.parent), stdout=log,
                                         stderr=subprocess.STDOUT, timeout=args.timeout,
                                         check=False)
    feedback_text = feedback_log.read_text(encoding="utf-8", errors="replace")
    feedback_errors = re.findall(r"SCRIPT ERROR|(?:GDScript )?Parse Error|Failed to load script",
                                 feedback_text, re.IGNORECASE)
    print(f"PCK_{label.upper().replace('-', '_')}_EXIT={feedback_result.returncode}")
    print(f"PCK_{label.upper().replace('-', '_')}_LOG={feedback_log}")
    if feedback_result.returncode != 0 or feedback_errors or marker not in feedback_text:
        print(feedback_text)
        raise SystemExit(1)
    print(f"PCK_{label.upper().replace('-', '_')}_REGRESSION: PASS")
if native_bridge_hash and hashlib.sha256(native_bridge.read_bytes()).hexdigest() != native_bridge_hash:
    raise RuntimeError("Candidate native bridge changed during pack verification")
print("PCK_CONTENT_REGRESSION: PASS")
