# Python 3; authoring-only. This build never downloads anything.
"""Build the prototype's standalone Sam audio map from vendored approved text + the
already obtained, pinned local Piper distribution and en_US-ljspeech-high voice.
Usage: python render.py --piper-root PATH --ffmpeg PATH [--verify-only].
Output bytes may differ across render runs. Do not use this to refresh P3 assets.
"""
import argparse, array, base64, hashlib, json, math, subprocess, sys, tempfile, wave, zipfile
from pathlib import Path

if not __debug__:
    raise RuntimeError('Do not disable assertions for this authoring/verification tool.')

ROOT = Path(__file__).resolve().parent
JS = ROOT.parent / "audio.js"
INVENTORY = ROOT / "audio-index.json"
VOICE_SHA = "5d4f08ba6a2a48c44592eed3ce56bf85e9de3dd4e20df90541ae68a8310c029a"
CFG_SHA = "7e1f4634af596d83cca997fb7a931ba80b70f8a316a2655ee69c55365e0ace14"
DIST_SHA = "f3c58906402b24f3a96d92145f58acba6d86c9b5db896d207f78dc80811efcea"
JS_HEADER = '/* Offline P4.0 synthetic Sam / en-US; no requests, no microphone. See voice/. */\nwindow.P4AUDIO = '
def sha(b):
    return hashlib.sha256(b).hexdigest()

def run(*args, data=None):
    return subprocess.run([str(a) for a in args], input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True).stdout

def utterances():
    items = json.loads((ROOT / 'voice-lines.json').read_text(encoding='utf-8'))
    assert len(items) == len({x['id'] for x in items}) == len({x['text'] for x in items})
    return items

def audio_map():
    s = JS.read_text(encoding='utf-8')
    assert s.startswith(JS_HEADER) and s.endswith(';\n')
    return json.loads(s[len(JS_HEADER):-2])

def rms_peak(raw):
    pcm = array.array('h'); pcm.frombytes(raw)
    if sys.byteorder != 'little':
        pcm.byteswap()
    assert len(pcm)>0
    peak = max(abs(s) for s in pcm) / 32768
    rms = math.sqrt(sum(s*s for s in pcm)/len(pcm))/32768
    assert 0.001 < rms <= 1 and 0.1 < peak < 1, (rms, peak)
    return len(pcm), round(20*math.log10(rms),2), round(20*math.log10(peak),2)

def decoded(ffmpeg, b):
    raw = run(ffmpeg,'-nostdin','-hide_banner','-loglevel','error','-i','pipe:0','-map','0:a:0','-ar','22050','-ac','1','-f','s16le','pipe:1',data=b)
    samples, rms, peak = rms_peak(raw)
    return dict(auditableDurationMs=round(1000*samples/22050), decodedRmsDBFS=rms, decodedPeakDBFS=peak)

def check(ffmpeg):
    items = utterances()
    ss=audio_map(); defs=json.loads(INVENTORY.read_text(encoding='utf-8'))['clips']
    assert {i['text'] for i in items} == set(ss) == {d['text'] for d in defs}
    for u,d in zip(items,defs,strict=True):
        assert u=={k:d[k] for k in u}
        mime,b64=ss[u['text']].split(',',1); assert mime=='data:audio/mp4;base64'
        b=base64.b64decode(b64,validate=True); assert d['sha256']==sha(b) and d['bytes']==len(b)
        assert b'ftyp' in b[:32]
        q=decoded(ffmpeg,b)
        assert all(d[k]==v for k,v in q.items())
    print(f"{len(defs)} unique clips: all digests, AAC decodes, byte lengths, signal + duration passed; {sum(x['bytes'] for x in defs)} total bytes.")

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--piper-root',type=Path)
    parser.add_argument('--ffmpeg', required=True,type=Path)
    parser.add_argument('--verify-only',action='store_true')
    p=parser.parse_args()
    if p.verify_only:
        return check(p.ffmpeg)
    if not p.piper_root:
        parser.error('--piper-root is required to render')
    r=p.piper_root.resolve()
    exe=r/'piper'/'piper.exe'; model=r/'en_US-ljspeech-high.onnx'; cfg=r/'en_US-ljspeech-high.onnx.json'; dist=r/'piper.zip'
    assert sha(dist.read_bytes())==DIST_SHA and sha(model.read_bytes())==VOICE_SHA and sha(cfg.read_bytes())==CFG_SHA
    with zipfile.ZipFile(dist) as z:
        # Verify all runtime components (including the phonemizer/language data)
        # against the previously pinned archive, without installing or extracting.
        for n in z.namelist():
            if n.endswith('/'): continue
            path=(r/n).resolve()
            assert path.is_relative_to(r) and z.read(n)==path.read_bytes(), n
    items=utterances(); mapping={}; defs=[]
    source_root=ROOT.parents[2] / 'ios' / 'Resources' / 'Courses' / 'starter-en'
    manifest=json.loads((source_root/'manifest.json').read_text(encoding='utf-8'))
    with tempfile.TemporaryDirectory(prefix="studio-p40-voice-") as tmpdir:
        tmp=Path(tmpdir)
        # Explicit per-utterance filenames, never interpolate user text into shell commands.
        records=[]
        for u in items:
            if u.get('reuse'):
                continue
            records.append({'text':u['text'], 'output_file':str(tmp/(u['id']+'.wav'))})
        if records:
            run(exe,'--model',model,'--config',cfg,'--json-input','--length_scale','1.10','--sentence_silence','0.18',data=('\n'.join(json.dumps(x,ensure_ascii=False) for x in records)+'\n').encode('utf-8'))
        for u in items:
            if path:=u.get('reuse'):
                asset=next(x for x in manifest['assets'] if x['path']==path)
                b=(source_root/path).read_bytes(); assert sha(b)==asset['sha256']
            else:
                wav=tmp/(u['id']+'.wav'); m4a=tmp/(u['id']+'.m4a')
                with wave.open(str(wav)) as w:
                    assert w.getsampwidth()==2 and w.getnchannels()==1 and w.getframerate()==22050
                    pcm=array.array('h'); pcm.frombytes(w.readframes(w.getnframes()))
                    peak=max(abs(s) for s in pcm); assert peak>32
                scale=32768*10**(-4/20)/peak
                run(p.ffmpeg,'-nostdin','-v','error','-i',wav,'-af',f'volume={scale:.9f}','-c:a','aac','-b:a','64k','-ar','22050','-ac','1','-movflags','+faststart','-map_metadata','-1',m4a)
                b=m4a.read_bytes()
            mapping[u['text']]='data:audio/mp4;base64,'+base64.b64encode(b).decode('ascii')
            defs.append({**u,'container':'M4A','codec':'AAC-LC','bytes':len(b),'sha256':sha(b),**decoded(p.ffmpeg,b)})
    JS.write_bytes((JS_HEADER+json.dumps(mapping,ensure_ascii=False,indent=1)+';\n').encode('utf-8'))
    INVENTORY.write_bytes((json.dumps({'version':1,'speaker':'Sam (local synthetic reference voice)','voice':'en_US-ljspeech-high','locale':'en-US','normalRate':1.0,'slowRate':0.8,'licenseSource':'P3-CONTENT.md; LJ Speech US public domain provenance, rendered excerpts only','clips':defs},ensure_ascii=False,indent=2)+'\n').encode('utf-8'))
    check(p.ffmpeg)

if __name__ == '__main__': main()
