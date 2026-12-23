#!/usr/bin/env python3
"""Recreate the 07H voice-role change from reviewed v2. No model, network or learner data.
Default: verify committed v3 byte-for-byte. --emit FILE writes a NEW file only.
"""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import sys
# The pinned portable Python uses an isolated path table.
sys.path.insert(0,str(Path(__file__).resolve().parent))
from p42_course import COURSE, FROZEN_V2, V2_SHA, parse

def derive_v3(frozen):
    if sha256(frozen).hexdigest() != V2_SHA:
        raise ValueError('expected the exact reviewed v2 course')
    course=parse(frozen)
    course['version']=3
    audio={a['id']:a for a in course['audio']}
    cards={c['objectID']:c for c in course['cards']}
    for task in course['wordTasks']:
        obj=task['target']; historic=task['audioID']; current=cards[obj]['wordAudioID']
        if historic!='sam-word-'+obj or current!='word-'+obj or audio[current]['voice']!='Kristin':
            raise ValueError('unexpected reviewed word binding')
        task['audioID']=current
        audio[historic]['uses']=['historicalReceipt']
        audio[current]['uses']=['isolatedWord','singleWordPrompt','prompt']
    return (json.dumps(course,ensure_ascii=False,indent=2)+'\n').encode('utf-8')

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--emit',type=Path,help='write to a new file; never overwrites')
    args=parser.parse_args()
    root=Path(__file__).resolve().parents[1]/'ios/Resources/Courses'
    candidate=derive_v3((root/FROZEN_V2).read_bytes())
    if args.emit is not None:
        with args.emit.open('xb') as dest:dest.write(candidate)
    elif candidate!=(root/COURSE).read_bytes():
        raise SystemExit('07H content differs from approved deterministic v2-to-v3 binding')
    print('07H course SHA-256:',sha256(candidate).hexdigest())
