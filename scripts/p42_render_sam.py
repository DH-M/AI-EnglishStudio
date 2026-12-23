#!/usr/bin/env python3
"""Local authoring only: synthesize declared new Sam phrases to a scratch directory.
Never downloads tools, writes weights to the repo, or overwrites an approved clip."""
import argparse, hashlib, json, subprocess, wave, array, math, zipfile
from pathlib import Path

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def run(tool, args, **kw):
    return subprocess.run([str(tool), *map(str,args)], check=True, capture_output=True, **kw)

def main():
    p=argparse.ArgumentParser()
    p.add_argument('--tool-dir',type=Path,required=True,help='directory with the pinned piper.zip, extracted piper/ and en_US-ljspeech-high.onnx')
    p.add_argument('--voice', choices=('Sam', 'Kristin'), default='Sam')
    p.add_argument('--kristin-dir', type=Path, help='directory containing original pinned Kristin model and config')
    p.add_argument('--ffmpeg',type=Path,required=True)
    p.add_argument('--script',type=Path,required=True,help='UTF-8 JSON object mapping reviewed asset IDs to original English text')
    p.add_argument('--output',type=Path,required=True,help='untracked fresh scratch directory')
    a=p.parse_args()
    d=a.tool_dir
    src = d if a.voice == 'Sam' else a.kristin_dir
    if src is None: raise ValueError('Kristin requires --kristin-dir')
    model, model_sha, config_sha = {
        'Sam': ('en_US-ljspeech-high', '5d4f08ba6a2a48c44592eed3ce56bf85e9de3dd4e20df90541ae68a8310c029a', '7e1f4634af596d83cca997fb7a931ba80b70f8a316a2655ee69c55365e0ace14'),
        'Kristin': ('en_US-kristin-medium', '5849957f929cbf720c258f8458692d6103fff2f0e3d3b19c8259474bb06a18d4', '5681426d4aead22195de70531eeeeddb46493cfaffc5764b2ea3db73428b651c'),
    }[a.voice]
    model_path = src / (model+'.onnx')
    if digest(model_path) != model_sha or digest(src/(model+'.onnx.json')) != config_sha:
        raise ValueError('wrong voice or phonemizer configuration')
    if digest(d/'piper.zip') != 'f3c58906402b24f3a96d92145f58acba6d86c9b5db896d207f78dc80811efcea':
        raise ValueError('wrong Piper distribution')
    # Validate the binaries/data actually used as well as the upstream archive.
    with zipfile.ZipFile(d/'piper.zip') as z:
        for item in z.infolist():
            if item.is_dir(): continue
            if not item.filename.startswith('piper/') or (d/item.filename).read_bytes()!=z.read(item):
                raise ValueError('unexpected extracted Piper component')
    import re
    s=json.loads(a.script.read_bytes()); a.output.mkdir(parents=True,exist_ok=False)
    lines=[]
    for k,v in s.items():
        if not re.fullmatch(r'[a-z0-9-]+',k) or not re.fullmatch("[A-Za-z ,.'’!?-]{1,100}",v): raise ValueError('unexpected script')
        lines.append(json.dumps({'text':v,'output_file':str((a.output/(k+'.wav')).resolve())}))
    run(d/'piper/piper.exe',['--model',model_path,'--json-input','--length_scale','1.10','--sentence_silence','0.18'],
        input=('\n'.join(lines)+'\n').encode('utf-8'),cwd=d/'piper')
    results={}
    for k in s:
        w=a.output/(k+'.wav')
        with wave.open(str(w),'rb') as f:
            if (f.getsampwidth(),f.getframerate(),f.getnchannels())!=(2,22050,1): raise ValueError('unexpected PCM')
            samples=array.array('h',f.readframes(f.getnframes()))
        n=len(samples)
        if n<.28*22050 or n>10*22050: raise ValueError('implausible duration: '+k)
        peak=max(map(abs,samples))/32768
        if peak < .001: raise ValueError('empty audio')
        gain=-4-20*math.log10(peak)
        if a.voice == 'Kristin':
            # Same active-RMS target and peak ceiling as the chosen R2 isolated voice.
            block=round(22050*.020)
            frames=[samples[i:i+block] for i in range(0,n,block)]
            active=[f for f in frames if math.sqrt(sum(x*x for x in f)/len(f))/32768 > .01]
            if not active: raise ValueError('no active speech')
            rms=math.sqrt(sum(x*x for f in active for x in f)/sum(map(len,active)))/32768
            gain=min(gain,-23-20*math.log10(rms))
        target=a.output/(k+'.m4a')
        run(a.ffmpeg,['-hide_banner','-loglevel','error','-nostdin','-n','-i',w,'-af',f'volume={gain:.6f}dB','-map_metadata','-1','-c:a','aac','-b:a',('96k' if a.voice=='Kristin' else '72k'),'-ar','22050','-ac','1','-movflags','+faststart',target])
        pcm=run(a.ffmpeg,['-hide_banner','-loglevel','error','-nostdin','-i',target,'-map','0:a:0','-f','f32le','-']).stdout
        decoded=array.array('f');decoded.frombytes(pcm)
        if abs(len(decoded)-n)>2048 or not decoded or max(map(abs,decoded))<.01: raise ValueError('decode mismatch')
        results[k]={'text':s[k],'sha256':digest(target),'bytes':target.stat().st_size,'sampleRateHz':22050,'durationMs':round(1000*n/22050),'decodedPeakDBFS':round(20*math.log10(max(map(abs,decoded))),2)}
    (a.output/'render-report.json').write_text(json.dumps(results,indent=2),encoding='utf-8')
    print('Rendered and decoded',len(results),a.voice,'utterances; audition required.')
if __name__=='__main__':main()
