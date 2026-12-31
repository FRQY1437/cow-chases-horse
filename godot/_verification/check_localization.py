"""Validate complete six-language catalogs, placeholders and runtime message IDs."""
from __future__ import annotations
import json
import re
from pathlib import Path

PROJ = Path(__file__).resolve().parents[1]
LANGUAGES = ("en", "ja", "es", "ru", "ko")
PLACEHOLDER = re.compile(r"%%|%[-+0-9.]*[sdf]")
STRING = re.compile(r'"(?:\\.|[^"\\])*"')
HAN = re.compile(r"[\u3400-\u9fff]")
FILES = [
    "scripts/title_screen.gd", "scripts/hud.gd", "scripts/game_over.gd",
    "scripts/pause_panel.gd", "scripts/fake_cactus_planet.gd", "scripts/game.gd",
    "scripts/nomi_boss.gd", "scripts/a11y_overlay.gd", "scripts/a11y_speech.gd",
    "scripts/ui_kit.gd", "autoload/pad_input.gd", "autoload/a11y.gd",
    "autoload/save_data.gd",
]


def main() -> int:
    errors = []
    merged = {}
    for path in sorted((PROJ / "i18n").glob("*.json")):
        rows = json.loads(path.read_text(encoding="utf-8"))
        for source, row in rows.items():
            if source in merged and merged[source] != row:
                errors.append(f"Conflicting message {source!r}: {path.name}")
            merged[source] = row
            expected = [p for p in PLACEHOLDER.findall(source) if p != "%%"]
            for language in LANGUAGES:
                value = row.get(language, "")
                if not value:
                    errors.append(f"Missing {language}: {source!r}")
                if [p for p in PLACEHOLDER.findall(value) if p != "%%"] != expected:
                    errors.append(f"Wrong placeholders {language}: {source!r}")
    if len(merged) < 100:
        errors.append(f"Incomplete catalog: only {len(merged)} messages")
    missing = {}
    for relative in FILES:
        path = PROJ / relative
        in_voice_matching = False
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            code = line.strip()
            if code.startswith("func "):
                in_voice_matching = relative == "scripts/a11y_speech.gd" and "preferred_voice(" in code
            if (not code or code.startswith("#") or "push_warning(" in code
                    or in_voice_matching):
                continue
            # Read string literals before an inline comment without treating a #
            # inside a Color/string literal as a comment.
            last = 0
            for match in STRING.finditer(code):
                if "#" in code[last:match.start()]:
                    break
                last = match.end()
                source = json.loads(match.group())
                if HAN.search(source) and source not in merged:
                    missing.setdefault(source, []).append(f"{relative}:{number}")
    for source, references in missing.items():
        errors.append(f"Untranslated source {source!r} at {', '.join(references)}")
    print(f"Catalog: {len(merged)} source messages x {len(LANGUAGES) + 1} languages")
    for error in errors:
        print("[FAIL] " + error)
    print("LOCALIZATION_CATALOG: " + ("FAIL" if errors else "PASS"))
    return 1 if errors else 0


if __name__ == "__main__":
    raise SystemExit(main())
