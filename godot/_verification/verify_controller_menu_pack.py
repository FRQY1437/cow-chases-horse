"""Verify controller menus in an exported pack using the workspace Godot engine.

Release EXEs disable --main-pack/--script path overrides. Consequently --exe
checks native build identity ONLY; the strict controller event probe always runs
in --engine against the exported compiled pack. A valid embedded GDPC pack takes
precedence over an adjacent .pck: --pck must then identify the same whole EXE.
Otherwise its actual adjacent PCK must have the same SHA-256 as --pck. Native and
engine-reported build IDs must match, and all artifacts are rehashed after both
runtime phases. This is not native-EXE controller execution, rendered-GUI
acceptance, or physical-gamepad/hardware certification.
"""
from __future__ import annotations

import argparse
import hashlib
from pathlib import Path
import re
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "_verification"
DEFAULT_ENGINE = ROOT.parent / "_godot_build" / "_engine" / "Godot_v4.7.2-stable_win64_console.exe"
DEFAULT_PCK = ROOT / "cow_chase_horse_godot.pck"
DEFAULT_EXE = ROOT / "cow_chase_horse_godot.exe"
PROBE = OUT / "controller_menu_pack_probe.gd"
PASS_MARKER = "CONTROLLER_MENU_PACK: PASS"
ERROR_PATTERN = re.compile(
    r"SCRIPT ERROR|(?:GDScript )?Parse Error|Failed to load script|"
    r"Error loading script|Could not (?:load|resolve) (?:script|autoload)|"
    r"Failed to instantiate (?:an? )?autoload|CONTROLLER_MENU_PACK: FAIL",
    re.IGNORECASE,
)


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def _has_embedded_pack(path: Path) -> bool:
    """Validate Godot's trailing pack size/magic and its embedded GDPC header."""
    with path.open("rb") as stream:
        length = stream.seek(0, 2)
        if length < 16:
            return False
        stream.seek(-12, 2)
        footer = stream.read(12)
        if footer[8:] != b"GDPC":
            return False
        pack_size = int.from_bytes(footer[:8], "little")
        pack_start = length - 12 - pack_size
        if pack_size < 4 or pack_start <= 0:
            return False
        stream.seek(pack_start)
        return stream.read(4) == b"GDPC"


def _run(command: list[str], cwd: Path, stdout_path: Path,
         deadline: float) -> tuple[int | str, str, str]:
    """Run without piped child stdio; return exit code, UTF-8 output, error."""
    exit_code: int | str = "NOT_STARTED"
    error = ""
    with stdout_path.open("w", encoding="utf-8") as stdout:
        try:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise subprocess.TimeoutExpired(command, 0)
            result = subprocess.run(
                command, cwd=str(cwd), stdout=stdout, stderr=subprocess.STDOUT,
                timeout=remaining, check=False,
            )
            exit_code = result.returncode
        except subprocess.TimeoutExpired:
            exit_code = "TIMEOUT"
            error = "External controller-menu verifier timeout expired"
        except OSError as exc:
            error = f"Could not launch verification runtime: {exc}"
    text = stdout_path.read_text(encoding="utf-8", errors="replace")
    return exit_code, text, error


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pck", type=Path,
                        help="actual exported .pck or embedded-pack .exe, never a source project")
    parser.add_argument("--exe", type=Path,
                        help="native build identity ONLY; requires the same embedded EXE or matching adjacent .pck")
    parser.add_argument("--engine", type=Path, default=DEFAULT_ENGINE,
                        help="Godot engine that ALWAYS runs the external controller probe")
    parser.add_argument("--log", type=Path, default=OUT / "controller-menu-pack.log",
                        help="UTF-8 combined native-identity/engine-probe log")
    parser.add_argument("--out-dir", type=Path, default=OUT / "controller-menu-pack",
                        help="writable directory for isolated preferences and runtime logs")
    parser.add_argument("--timeout", type=float, default=60.0,
                        help="external overall timeout in seconds, including both runtime phases")
    args = parser.parse_args(argv)
    if args.timeout <= 0:
        parser.error("--timeout must be positive")

    engine = args.engine.resolve()
    exe = args.exe.resolve() if args.exe is not None else None
    pck = args.pck.resolve() if args.pck is not None else None
    adjacent_pck = exe.with_suffix(".pck") if exe is not None else None
    log_path = args.log.resolve()
    out_dir = args.out_dir.resolve()
    log_path.parent.mkdir(parents=True, exist_ok=True)
    out_dir.mkdir(parents=True, exist_ok=True)
    engine_log = out_dir / "controller_menu_pack_engine.log"
    probe_stdout = out_dir / "controller_menu_pack_probe.stdout.log"
    native_stdout = out_dir / "controller_menu_pack_native_identity.log"
    # Clear success markers from previous runs, including phases not run today.
    for path in [engine_log, probe_stdout, native_stdout]:
        path.unlink(missing_ok=True)
    sections: list[str] = []
    errors: list[str] = []
    probe_exit: int | str = "NOT_STARTED"
    native_exit: int | str = "SKIPPED"
    native_build_id = ""
    native_identity_ok = exe is None
    pack_build_id = ""
    pck_hash = ""
    adjacent_hash = ""
    native_exe_hash = ""
    native_pack_hash = ""
    native_embedded = False
    native_pack = adjacent_pck
    native_pack_kind = "adjacent" if exe is not None else "not supplied"
    artifact_hashes: dict[Path, str] = {}
    text = ""
    deadline = time.monotonic() + args.timeout
    try:
        if exe is not None and exe.is_file() and _has_embedded_pack(exe):
            native_embedded = True
            native_pack = exe
            native_pack_kind = "embedded"
        if pck is None:
            if native_pack is not None:
                pck = native_pack
            elif DEFAULT_EXE.is_file() and _has_embedded_pack(DEFAULT_EXE):
                pck = DEFAULT_EXE.resolve()
            else:
                pck = DEFAULT_PCK.resolve()
    except OSError as exc:
        errors.append(f"Could not inspect embedded pack identity: {exc}")
    if pck is None:
        pck = DEFAULT_PCK.resolve()
    required_paths = [(engine, "engine"), (pck, "exported pack"), (PROBE, "external probe")]
    if exe is not None:
        required_paths.extend([(exe, "native executable"), (native_pack, "native actual pack")])
    for path, label in required_paths:
        if not path.is_file():
            errors.append(f"Missing {label}: {path}")
    if not errors:
        try:
            for path in [pck, exe, native_pack]:
                if path is not None and path not in artifact_hashes:
                    artifact_hashes[path] = _sha256(path)
            pck_hash = artifact_hashes[pck]
            if exe is not None:
                native_exe_hash = artifact_hashes[exe]
                native_pack_hash = artifact_hashes[native_pack]
                adjacent_hash = "" if native_embedded else native_pack_hash
                if native_pack_hash != pck_hash:
                    errors.append(f"Requested --pck differs from the native EXE's actual {native_pack_kind} pack")
        except OSError as exc:
            errors.append(f"Could not hash exported pack/native executable: {exc}")

    if not errors and exe is not None:
        # Do not pass path override flags to a release template. Headless avoids
        # a display-mode change; --build-info is the production native CLI API.
        native_exit, native_text, native_error = _run(
            [str(exe), "--headless", "--", "--build-info"], exe.parent,
            native_stdout, deadline,
        )
        sections.append("--- Native exported EXE: BUILD IDENTITY ONLY ---\n" + native_text)
        match = re.search(r"(?m)^\[build\]\s+build\s*:\s*(\S+)\s*$", native_text)
        native_build_id = match.group(1) if match else ""
        packaged = re.search(r"(?m)^\[build\]\s+packaged\s*:\s*true\s*$", native_text) is not None
        native_identity_ok = (native_exit == 0 and not native_error and packaged
                              and bool(native_build_id) and not ERROR_PATTERN.search(native_text))
        if native_error:
            errors.append(native_error)
        if not native_identity_ok:
            errors.append("Native EXE build identity failed (requires exit 0, build ID, packaged=true, no script errors)")

    if not errors:
        command = [
            str(engine), "--headless", "--main-pack", str(pck),
            "--script", str(PROBE.resolve()), "--log-file", str(engine_log),
            "--", "--out-dir", str(out_dir),
        ]
        probe_exit, probe_text, probe_error = _run(command, out_dir, probe_stdout, deadline)
        text = probe_text
        if engine_log.is_file():
            text += "\n--- Godot engine runtime log ---\n" + engine_log.read_text(encoding="utf-8", errors="replace")
        sections.append("--- Engine runtime: EXPORTED COMPILED PACK CONTROLLER EVENTS ---\n" + text)
        if probe_error:
            errors.append(probe_error)
        match = re.search(r"(?m)^CONTROLLER_MENU_PACK_BUILD_ID=(\S+)\s*$", text)
        pack_build_id = match.group(1) if match else ""
        if exe is not None and (not pack_build_id or pack_build_id != native_build_id):
            errors.append("Native EXE build ID does not match the engine-probed exported pack")
    # Recheck every distinct artifact after both runtime phases, including the
    # whole native EXE in standalone mode. In embedded mode this is one EXE hash,
    # not an unrelated adjacent PCK or a content-only hash with the EXE omitted.
    for path, expected_hash in artifact_hashes.items():
        try:
            if _sha256(path) != expected_hash:
                errors.append(f"Exported pack/native executable changed during verification: {path}")
        except OSError as exc:
            errors.append(f"Could not recheck exported artifact identity: {path}: {exc}")

    script_errors = sorted(set(ERROR_PATTERN.findall("\n".join(sections))))
    has_pass = re.search(r"(?m)^CONTROLLER_MENU_PACK: PASS\s*$", text) is not None
    passed = (probe_exit == 0 and native_identity_ok and not errors
              and not script_errors and has_pass)
    summary = [
        f"PACK_PROBE_RUNTIME={engine}",
        f"PACK_PROBE_PCK={pck}",
        f"PACK_PROBE_PCK_SHA256={pck_hash}",
        f"PACK_PROBE_EXIT={probe_exit}",
        f"PACK_PROBE_BUILD_ID={pack_build_id}",
        f"NATIVE_EXE={exe if exe is not None else 'not supplied'}",
        "NATIVE_EXE_IDENTITY_ONLY=true",
        f"NATIVE_EXE_IDENTITY_EXIT={native_exit}",
        f"NATIVE_EXE_BUILD_ID={native_build_id}",
        f"NATIVE_EXE_SHA256={native_exe_hash}",
        f"NATIVE_EXE_PACK_KIND={native_pack_kind}",
        f"NATIVE_EXE_PACK={native_pack if native_pack is not None else 'not supplied'}",
        f"NATIVE_EXE_PACK_SHA256={native_pack_hash}",
        f"NATIVE_EXE_ADJACENT_PCK_SHA256={adjacent_hash}",
        f"NATIVE_EXE_IDENTITY={'SKIPPED' if exe is None else ('PASS' if native_identity_ok else 'FAIL')}",
        f"CONTROLLER_MENU_PACK_LOG={log_path}",
        f"CONTROLLER_MENU_PACK_OUT_DIR={out_dir}",
    ]
    if errors:
        sections.append("--- Verification failures ---\n" + "\n".join(errors))
    # Normalize native byte output into one guaranteed UTF-8 deliverable log.
    log_path.write_text("\n".join(summary + sections) + "\n", encoding="utf-8")
    for line in summary:
        print(line)
    if not passed:
        for error in errors:
            print(error)
        if script_errors:
            print("Rejected script/probe errors: " + ", ".join(script_errors))
        if not has_pass:
            print(f"Missing required marker: {PASS_MARKER}")
        print("\n".join(sections))
        print("CONTROLLER_MENU_PACK_REGRESSION: FAIL")
        return 1
    print("CONTROLLER_MENU_PACK_REGRESSION: PASS (engine exported-pack events; native EXE identity only)")
    return 0


if __name__ == "__main__":
    # PowerShell and Windows Python defaults are not necessarily UTF-8.
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(encoding="utf-8", errors="replace")
    raise SystemExit(main())
