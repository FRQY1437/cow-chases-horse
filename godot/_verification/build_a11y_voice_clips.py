"""Generate deterministic mono default action words from installed SAPI desktop voices.
This is a development tool; players do not need Python. Runtime voice/rate overrides
are rendered by tts_bridge.ps1. No online synthesis or third-party voice assets.
"""
from pathlib import Path
import array
import base64
import json
import subprocess
import wave

ROOT = Path(__file__).resolve().parents[1]
WORDS = {
    'zh_CN': {'prepare': '准备', 'prepare_jump': '准备跳', 'prepare_crouch': '准备蹲',
              'prepare_counter': '准备反击', 'prepare_double': '准备，跳两次',
              'jump': '跳', 'crouch': '蹲', 'again': '再跳', 'counter': '跳，反击',
              'release': '松开下蹲'},
    'en': {'prepare': 'Ready', 'prepare_jump': 'Ready to jump', 'prepare_crouch': 'Ready to crouch',
           'prepare_counter': 'Ready to counter', 'prepare_double': 'Ready, two jumps',
           'jump': 'Jump', 'crouch': 'Crouch', 'again': 'Jump again', 'counter': 'Jump, counter',
           'release': 'Release crouch'},
}

def main():
    jobs = []
    for locale, words in WORDS.items():
        folder = ROOT / 'assets/audio/a11y' / locale
        folder.mkdir(parents=True, exist_ok=True)
        for key, text in words.items():
            jobs.append({'voice': 'Microsoft Huihui Desktop' if locale == 'zh_CN' else 'Microsoft Zira Desktop',
                         'path': str(folder / f'{key}.wav'), 'text': text})
    payload = base64.b64encode(json.dumps(jobs, ensure_ascii=False).encode('utf-8')).decode()
    script = r'''
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Speech
$jobs=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('PAYLOAD')) | ConvertFrom-Json
$s=New-Object System.Speech.Synthesis.SpeechSynthesizer
try {
 foreach($j in $jobs) {
  $s.SelectVoice($j.voice)
  $s.Rate=0
  $s.SetOutputToWaveFile($j.path)
  $s.Speak($j.text)
  $s.SetOutputToNull()
 }
} finally { $s.Dispose() }
'''.replace('PAYLOAD', payload)
    encoded = base64.b64encode(script.encode('utf-16-le')).decode()
    subprocess.run(['powershell', '-NoProfile', '-EncodedCommand', encoded], check=True)
    for job in jobs:
        path = Path(job['path'])
        with wave.open(str(path), 'rb') as f:
            rate, channels, width = f.getframerate(), f.getnchannels(), f.getsampwidth()
            assert channels == 1 and width == 2
            samples = array.array('h', f.readframes(f.getnframes()))
        active = [i for i, sample in enumerate(samples) if abs(sample) >= 100]
        assert active, path
        samples = samples[max(0, active[0] - int(rate * .005)):min(len(samples), active[-1] + int(rate * .025))]
        peak = max(abs(v) for v in samples)
        gain = 23000 / peak
        samples = array.array('h', (int(v * gain) for v in samples))
        with wave.open(str(path), 'wb') as f:
            f.setparams((1, 2, rate, len(samples), 'NONE', 'not compressed'))
            f.writeframes(samples.tobytes())
        print(f'{path.relative_to(ROOT)}: {len(samples)/rate:.3f}s mono PCM16')

if __name__ == '__main__':
    main()
