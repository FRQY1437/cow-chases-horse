"""Tiered, bounded Godot test runner.

Default is intentionally quick. Heavy solver matrices and real-time simulations
are opt-in via --suite full/diagnostic. Every child has an external timeout and
its own log; failures always produce a non-zero exit.
"""
from __future__ import annotations

import argparse
import re
import subprocess
import sys
import time

# Windows terminals may default to GBK; report six-language failures without
# crashing the runner before remaining cases can be checked.
if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
from pathlib import Path

PROJ = Path(__file__).resolve().parents[1]
ROOT = PROJ.parent
ENGINE = ROOT / "_godot_build" / "_engine" / "Godot_v4.7.2-stable_win64_console.exe"
OUT = PROJ / "_verification" / "test-runs"

# Entries are (label, scene-or-None, timeout seconds, user args, expected marker).
SUITES = {
    "quick": [
        ("main-scene-load", None, 30, [], ""),
        ("haptics-regression", "haptics_regression", 90, [], "HAPTICS_REGRESSION: PASS"),
        ("a11y-feedback-regression", "a11y_feedback_regression", 90, [], "A11Y_FEEDBACK_REGRESSION: PASS"),
        ("bundled-speech-regression", "bundled_speech_regression", 150, [], "BUNDLED_SPEECH_REGRESSION: PASS"),
        ("a11y-settings-preview", "a11y_settings_preview", 90, [], "A11Y_SETTINGS_PREVIEW: PASS"),
        ("localization-regression", "localization_regression", 90,
         ["--l10n-out=" + str(OUT / "localization")], "LOCALIZATION_REGRESSION: PASS"),
        ("music-regression", "music_regression", 60, [], "MUSIC_REGRESSION: PASS"),
        ("startup-state", "startup_state_regression", 60, [], "STARTUP_STATE_REGRESSION: PASS"),
        ("fake-cactus-planet", "fake_cactus_planet_regression", 60, [], "FAKE_CACTUS_EASTER_EGG_REGRESSION: PASS"),
        ("run-mode-lifecycle", "run_mode_lifecycle_regression", 90, [], "RUN_MODE_LIFECYCLE_REGRESSION: PASS"),
        ("ascension-freeze", "ascension_freeze_regression", 30, [], "ASCENSION_FREEZE_REGRESSION: PASS"),
        ("fake-cactus-cheat", "fake_cactus_cheat_regression", 60, [], "FAKE_CACTUS_CHEAT_REGRESSION: PASS"),
        ("settings-regression", "settings_regression", 60, [], "SETTINGS_REGRESSION: PASS"),
        ("keyboard-menu-regression", "keyboard_menu_regression", 90, [], "KEYBOARD_MENU_REGRESSION: PASS"),
        ("controller-regression", "controller_regression", 60, [], "CONTROLLER_REGRESSION: PASS"),
        ("boss-command-regression", "boss_command_regression", 60, [], "BOSS_COMMAND_REGRESSION: PASS"),
        ("cow-arrow-regression", "cow_arrow_regression", 60, [], "COW_ARROW_REGRESSION: PASS"),
        ("boss-presentation-regression", "boss_presentation_regression", 60, [], "BOSS_PRESENTATION_REGRESSION: PASS"),
        ("cinematic-horse-regression", "cinematic_horse_regression", 60, [], "CINEMATIC_HORSE_REGRESSION: PASS"),
        ("hearts-hud-regression", "hearts_hud_regression", 60, ["--test-main-hearts"], "HEARTS_HUD_REGRESSION: PASS"),
        ("high-hazard-regression", "high_hazard_regression", 60, [], "HIGH_HAZARD_REGRESSION: PASS"),
        ("cow-altitude-regression", "cow_altitude_regression", 60, [], "COW_ALTITUDE_REGRESSION: PASS"),
        ("stance-solver-regression", "stance_solver_regression", 60, [], "STANCE_SOLVER_REGRESSION: PASS"),
        ("input-flow-regression", "input_flow_regression", 90, [], "INPUT_FLOW_REGRESSION: PASS"),
        ("return-title-flow", "return_title_flow", 90, [], "RETURN_TITLE_FLOW: PASS"),
        ("challenge-regression", "challenge_regression", 120, [], "CHALLENGE_REGRESSION: PASS"),
        ("hardcore-rescue-regression", "hardcore_rescue_regression", 90, [], "HARDCORE_RESCUE_REGRESSION: PASS"),
        ("challenge-live", "challenge_live", 120, [], "CHALLENGE_LIVE: PASS"),
    ],
    "localization": [
        ("localization-regression", "localization_regression", 90,
         ["--l10n-out=" + str(OUT / "localization")], "LOCALIZATION_REGRESSION: PASS"),
    ],
    "localization-visual": [
        ("localization-visual", "localization_visual", 90,
         ["--l10n-out=" + str(OUT / "localization-visual")], "LOCALIZATION_REGRESSION: PASS"),
    ],
    "encounter": [
        ("challenge-regression", "challenge_regression", 120, [], "CHALLENGE_REGRESSION: PASS"),
        ("challenge-live", "challenge_live", 120, [], "CHALLENGE_LIVE: PASS"),
        ("encounter-pad-900", "challenge_live", 120,
         ["--pad-driver", "--route-speed=900"], "CONTROLLER_CHALLENGE_LIVE: PASS"),
        ("encounter-pad-1500", "challenge_live", 120,
         ["--pad-driver", "--route-speed=1500"], "CONTROLLER_CHALLENGE_LIVE: PASS"),
    ],
    "controller-visual": [
        ("controller-visual", "controller_visual", 60, [], "CONTROLLER_VISUAL: PASS"),
    ],
    # Accessibility features. `colorblind-mode` and `speech-bridge` need a real
    # renderer/audio device, so they are NOT in `quick`: under `--headless` the
    # speech bridge has no device and the colour checks would measure nothing.
    "a11y": [
        ("haptics-regression", "haptics_regression", 90, [], "HAPTICS_REGRESSION: PASS"),
        ("a11y-feedback-regression", "a11y_feedback_regression", 90, [], "A11Y_FEEDBACK_REGRESSION: PASS"),
        ("bundled-speech-regression", "bundled_speech_regression", 150, [], "BUNDLED_SPEECH_REGRESSION: PASS"),
        ("a11y-settings-preview", "a11y_settings_preview", 90, [], "A11Y_SETTINGS_PREVIEW: PASS"),
        ("blind-mode", "blind_mode", 300, [], "BLIND_MODE: PASS"),
        ("speech-bridge", "speech_bridge", 180, [], "SPEECH_BRIDGE: PASS"),
        ("colorblind-mode", "colorblind_mode", 180, [], "COLORBLIND_MODE: PASS"),
    ],
    "controller": [
        ("controller-regression", "controller_regression", 60, [], "CONTROLLER_REGRESSION: PASS"),
        ("controller-boss-900", "challenge_live", 120,
         ["--pad-driver", "--route-speed=900"], "CONTROLLER_CHALLENGE_LIVE: PASS"),
        ("controller-boss-1500", "challenge_live", 120,
         ["--pad-driver", "--route-speed=1500"], "CONTROLLER_CHALLENGE_LIVE: PASS"),
    ],
    "challenge": [
        ("challenge-regression", "challenge_regression", 120, [], "CHALLENGE_REGRESSION: PASS"),
        ("hardcore-rescue-regression", "hardcore_rescue_regression", 90, [], "HARDCORE_RESCUE_REGRESSION: PASS"),
        ("challenge-live", "challenge_live", 120, [], "CHALLENGE_LIVE: PASS"),
    ],
    "gameplay": [
        ("high-hazard-regression", "high_hazard_regression", 60, [], "HIGH_HAZARD_REGRESSION: PASS"),
        ("stance-solver-regression", "stance_solver_regression", 60, [], "STANCE_SOLVER_REGRESSION: PASS"),
        ("original-rules", "original_rules", 120, [], ""),
        ("player-acceptance", "player_acceptance", 120, [], ""),
    ],
    "spawn-sample": [
        ("module-acceptance-sample", "module_acceptance", 120,
         ["--sections=1,3,4", "--case-limit=2", "--speed-limit=2"], ""),
    ],
    "full": [
        ("main-scene-load", None, 30, [], ""),
        ("haptics-regression", "haptics_regression", 90, [], "HAPTICS_REGRESSION: PASS"),
        ("a11y-feedback-regression", "a11y_feedback_regression", 90, [], "A11Y_FEEDBACK_REGRESSION: PASS"),
        ("bundled-speech-regression", "bundled_speech_regression", 150, [], "BUNDLED_SPEECH_REGRESSION: PASS"),
        ("a11y-settings-preview", "a11y_settings_preview", 90, [], "A11Y_SETTINGS_PREVIEW: PASS"),
        ("localization-regression", "localization_regression", 90,
         ["--l10n-out=" + str(OUT / "localization")], "LOCALIZATION_REGRESSION: PASS"),
        ("music-regression", "music_regression", 60, [], "MUSIC_REGRESSION: PASS"),
        ("startup-state", "startup_state_regression", 60, [], "STARTUP_STATE_REGRESSION: PASS"),
        ("fake-cactus-planet", "fake_cactus_planet_regression", 60, [], "FAKE_CACTUS_EASTER_EGG_REGRESSION: PASS"),
        ("run-mode-lifecycle", "run_mode_lifecycle_regression", 90, [], "RUN_MODE_LIFECYCLE_REGRESSION: PASS"),
        ("ascension-freeze", "ascension_freeze_regression", 30, [], "ASCENSION_FREEZE_REGRESSION: PASS"),
        ("fake-cactus-cheat", "fake_cactus_cheat_regression", 60, [], "FAKE_CACTUS_CHEAT_REGRESSION: PASS"),
        ("challenge-regression", "challenge_regression", 120, [], "CHALLENGE_REGRESSION: PASS"),
        ("hardcore-rescue-regression", "hardcore_rescue_regression", 90, [], "HARDCORE_RESCUE_REGRESSION: PASS"),
        ("challenge-live", "challenge_live", 120, [], "CHALLENGE_LIVE: PASS"),
        ("original-rules", "original_rules", 180, [], ""),
        ("player-acceptance", "player_acceptance", 180, [], ""),
        ("module-acceptance", "module_acceptance", 1200, [], ""),
        ("fairness-audit", "fairness_audit", 1200, [], ""),
        ("spawn-fix-verification", "spawn_fix_verify", 1200, [], ""),
    ],
    "diagnostic": [
        ("spacing-sweep-report-only", "module_spacing_sweep", 900, [], ""),
        ("derive-constraints-report-only", "derive_constraints", 900, [], ""),
        ("pressure-audit", "pressure_audit", 900, [], ""),
    ],
}

BAD_LOG = re.compile(
    r"GDScript Parse Error|SCRIPT ERROR|Parse Error|Failed to load script|"
    r"Invalid polygon data|triangulation failed|TypedArray|typed\.validate", re.I)

# Scenes that must NOT be run under `--headless`. `controller_visual` and
# `colorblind_mode` sample real rendered frames, and `speech_bridge` needs a real
# audio device to enumerate voices. `blind_mode`'s live-run and speech-probe checks
# are the point of that suite, so it runs with a display too. Under `--headless`
# these would report SKIP and a green suite would mean nothing.
NEEDS_DISPLAY = {"localization_visual", "controller_visual", "colorblind_mode", "speech_bridge",
                 "blind_mode"}



def command_for(scene: str | None, user_args: list[str]) -> list[str]:
    cmd = [str(ENGINE), "--path", str(PROJ)]
    if scene not in NEEDS_DISPLAY:
        cmd.append("--headless")
    if scene in {"challenge_live", "ascension_freeze_regression"}:
        # Stable positive 1/60 deltas for live animation/physics observations.
        cmd.extend(["--fixed-fps", "60"])
    if scene is None:
        cmd.extend(["--quit-after", "3"])
    else:
        cmd.append(f"res://tests/{scene}.tscn")
    if user_args:
        cmd.append("--")
        cmd.extend(user_args)
    return cmd


def run_case(label: str, scene: str | None, timeout: int,
             user_args: list[str], marker: str) -> bool:
    log_path = OUT / f"{label}.log"
    cmd = command_for(scene, user_args)
    started = time.monotonic()
    try:
        with log_path.open("w", encoding="utf-8") as log:
            result = subprocess.run(cmd, cwd=PROJ, stdout=log,
                                    stderr=subprocess.STDOUT, timeout=timeout,
                                    check=False)
        elapsed = time.monotonic() - started
        text = log_path.read_text(encoding="utf-8", errors="replace")
        errors = BAD_LOG.findall(text)
        ok = result.returncode == 0 and not errors and (not marker or marker in text)
        print(f"[{ 'PASS' if ok else 'FAIL' }] {label}: exit={result.returncode}, "
              f"elapsed={elapsed:.2f}s, timeout={timeout}s, log={log_path}")
        if not ok:
            if errors:
                print("  script/parse errors:", errors[:8])
            if marker and marker not in text:
                print(f"  missing required marker: {marker}")
            print(text[-6000:])
        return ok
    except subprocess.TimeoutExpired as exc:
        elapsed = time.monotonic() - started
        print(f"[FAIL] {label}: external timeout after {elapsed:.2f}s; log={log_path}")
        if exc.stdout:
            print(str(exc.stdout)[-2000:])
        return False
    except OSError as exc:
        print(f"[FAIL] {label}: could not launch Godot: {exc}")
        return False


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--suite", choices=[*SUITES, "list"], default="quick")
    parser.add_argument("--case-timeout", type=int, default=0,
                        help="override each selected case timeout (seconds)")
    args = parser.parse_args()
    if args.suite == "list":
        for name, cases in SUITES.items():
            print(f"{name}: " + ", ".join(case[0] for case in cases))
        return 0
    if not ENGINE.is_file():
        print(f"[FAIL] Godot executable not found: {ENGINE}")
        return 2
    OUT.mkdir(parents=True, exist_ok=True)
    print(f"suite={args.suite}; project={PROJ}; engine={ENGINE}")
    failed = []
    started = time.monotonic()
    for label, scene, timeout, user_args, marker in SUITES[args.suite]:
        if args.case_timeout > 0:
            timeout = args.case_timeout
        if not run_case(label, scene, timeout, user_args, marker):
            failed.append(label)
    elapsed = time.monotonic() - started
    print(f"SUITE {args.suite}: {'FAIL' if failed else 'PASS'}; "
          f"{len(failed)} failed; elapsed={elapsed:.2f}s")
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
