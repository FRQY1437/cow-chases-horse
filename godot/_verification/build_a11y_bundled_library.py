"""Build an offline zh/en narration fallback from production message catalogs.
No privilege changes and no online services. Shipping clips lets locked-down or
voice-less PCs narrate menus, values, health and tutorials through Godot audio.
"""
from pathlib import Path
import array
import hashlib
import json
import re
import subprocess
import wave

PROJ = Path(__file__).resolve().parents[1]
PLACEHOLDER = re.compile(r'%[-+0-9.]*[sdf]|%%')
VOICE_SYMBOLS = {
 'zh_CN': {'/':'斜杠','↑':'向上','↓':'向下','←':'向左','→':'向右','＋':'加','+':'加','×':'乘'},
 'en': {'/':'slash','↑':'up','↓':'down','←':'left','→':'right','＋':'plus','+':'plus','×':'times'},
}
EXTRAS = {
 'zh_CN': ['零','一','二','三','四','五','六','七','八','九','十','百','千','万','点','负','百分之',
           '×','乘','内置中文语音','内置英文语音'],
 'en': ['zero','one','two','three','four','five','six','seven','eight','nine','ten','eleven',
        'twelve','thirteen','fourteen','fifteen','sixteen','seventeen','eighteen','nineteen',
        'twenty','thirty','forty','fifty','sixty','seventy','eighty','ninety','hundred','thousand',
        'million','point','minus','percent','times','Built-in Chinese voice','Built-in English voice'],
}

def normalize(path):
    with wave.open(str(path), 'rb') as f:
        rate, channels, width = f.getframerate(), f.getnchannels(), f.getsampwidth()
        assert rate == 22050 and channels == 1 and width == 2, (path,rate,channels,width)
        samples = array.array('h', f.readframes(f.getnframes()))
    active = [i for i, sample in enumerate(samples) if abs(sample) >= 100]
    if not active:
        raise ValueError(f'Empty voice clip: {path}')
    samples = samples[max(0, active[0]-int(rate*.005)):min(len(samples),active[-1]+int(rate*.025))]
    gain = 23000 / max(abs(v) for v in samples)
    samples = array.array('h',(int(v*gain) for v in samples))
    with wave.open(str(path), 'wb') as f:
        f.setparams((1,2,rate,len(samples),'NONE','not compressed'))
        f.writeframes(samples.tobytes())
    return len(samples) / rate

def main():
    texts = {locale:set(values) for locale,values in EXTRAS.items()}
    for catalog in sorted((PROJ/'i18n').glob('*.json')):
        for source,row in json.loads(catalog.read_text(encoding='utf-8')).items():
            for locale,text in [('zh_CN',source),('en',row['en'])]:
                # Fixed lines and literal components of formatted production text.
                chunks = PLACEHOLDER.split(text) if PLACEHOLDER.search(text) else [text]
                for chunk in chunks:
                    chunk = chunk.strip(' \t\r\n，,。.:：;；·、!?！？()（）')
                    if chunk:
                        texts[locale].add(chunk)
    for locale in texts:
        texts[locale].update(chr(n) for n in range(ord('A'),ord('Z')+1))
        texts[locale].update(VOICE_SYMBOLS[locale])
        texts[locale] = {t for t in texts[locale] if re.search(r'[A-Za-z0-9\u3400-\u9fff]',t) or t in VOICE_SYMBOLS[locale]}
    index = {}
    jobs = []
    for locale, phrases in texts.items():
        folder = PROJ/'assets/audio/a11y/bundled'/locale
        folder.mkdir(parents=True,exist_ok=True)
        index[locale] = {}
        for phrase in sorted(phrases):
            digest = hashlib.sha256((locale+'\0'+phrase).encode('utf-8')).hexdigest()[:24]
            path = folder/f'{digest}.wav'
            index[locale][phrase] = 'res://' + path.relative_to(PROJ).as_posix()
            if path.exists():
                with wave.open(str(path),'rb') as f:
                    previous = array.array('h',f.readframes(f.getnframes()))
                if not any(abs(v)>=100 for v in previous):
                    path.unlink()
            jobs.append({'text':VOICE_SYMBOLS[locale].get(phrase,phrase),'path':str(path),'voice':'Microsoft Huihui Desktop' if locale=='zh_CN' else 'Microsoft Zira Desktop'})
        for letter in 'ABCDEFGHIJKLMNOPQRSTUVWXYZ':
            index[locale][letter.lower()] = index[locale][letter]
    jobfile = PROJ/'_verification/a11y_library_jobs.json'
    jobfile.write_text(json.dumps(jobs,ensure_ascii=False,indent=2),encoding='utf-8')
    subprocess.run(['powershell','-NoProfile','-ExecutionPolicy','Bypass','-File',str(PROJ/'_verification/render_a11y_library.ps1'),'-JobsFile',str(jobfile)],check=True)
    total_seconds = sum(normalize(Path(job['path'])) for job in jobs)
    target = PROJ/'resources/a11y_voice_index.json'
    target.write_text(json.dumps(index,ensure_ascii=False,indent=2),encoding='utf-8')
    # Godot re-imports WAV as IMA-ADPCM by default, which defeats direct PCM
    # concatenation. Force plain PCM16 for this narration folder.
    force_pcm = PROJ/'_verification/force_bundled_pcm.py'
    print(f'NOTE: run {force_pcm} to set force/pcm on every generated .import file')
    bytes_total = sum(Path(job['path']).stat().st_size for job in jobs)
    print(f'BUNDLED_VOICE_LIBRARY: {len(jobs)} clips, {bytes_total/1048576:.2f} MiB, {total_seconds:.1f}s; {target}')

if __name__=='__main__':
    main()
