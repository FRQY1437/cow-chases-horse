"""Force generated narration clips to import as raw PCM16.

Godot's WAV importer defaults to compressed audio (mode 2 in Godot 4.7),
which cannot be concatenated as plain PCM at runtime. Set compress/mode=0
in generated `.import` files, then run Godot import to rebuild resources.
Only changed metadata is written; existing PCM assets remain untouched.
"""
from pathlib import Path
import re

PROJ = Path(__file__).resolve().parents[1]
ROOT = PROJ / 'assets/audio/a11y/bundled'


def main() -> None:
    changed = 0
    for locale in ['zh_CN', 'en']:
        folder = ROOT / locale
        if not folder.is_dir():
            continue
        for wav in folder.glob('*.wav'):
            import_file = wav.with_suffix('.wav.import')
            if not import_file.is_file():
                print(f'[WARN] no .import for {wav.name} (run a Godot import first)')
                continue
            original = import_file.read_text(encoding='utf-8')
            # Replace any compression mode in-place. Adding mode=0 before an
            # existing mode=2 creates duplicate keys: Godot keeps the LAST value.
            text, count = re.subn(r'^compress/mode=.*$', 'compress/mode=0',
                                  original, flags=re.MULTILINE)
            if not count:
                text = text.replace('[params]', '[params]\ncompress/mode=0')
            if text != original:
                import_file.write_text(text, encoding='utf-8')
                changed += 1
    print(f'BUNDLED_PCM_FORCED imports={changed}')


if __name__ == '__main__':
    main()
