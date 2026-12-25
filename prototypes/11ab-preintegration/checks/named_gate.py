"""Verify a newly generated XCResult export for the combined offline host.
This is a local test aid, not a P4.2 B proof, workflow authorization, or artifact signer.
"""
import json
import re
import sys
from pathlib import Path

LAB=Path(__file__).resolve().parents[1]
ROOT=LAB.parents[1]
MANIFEST=LAB/'named-tests.json'

def source_names():
    groups={
      'StudioCombinationTests':sorted((LAB.parent/'ai-assistant/Tests/AI08CoreTests').glob('*.swift')),
      'StudioCombinationUITests':sorted((LAB/'UITests').glob('*.swift'))}
    names=set()
    for target, files in groups.items():
        for f in files:
            text=f.read_text(encoding='utf-8')
            classes=re.findall(r'\bclass\s+(\w+)\s*:\s*XCTestCase\b',text)
            cases=re.findall(r'\bfunc\s+(test\w+)\(\)',text)
            if len(classes)!=1 or not cases: raise ValueError('review test structure: '+f.name)
            for test in cases:
                id=f'{target}/{classes[0]}/{test}'
                if id in names: raise ValueError('duplicate source test: '+id)
                names.add(id)
    return names

def verify(summary, tree, expected):
    count=len(expected)
    if not count or summary.get('result')!='Passed' or summary.get('testFailures')!=[]:
        raise ValueError('no successful XCResult')
    for k,n in [('totalTestCount',count),('passedTests',count),('failedTests',0),('skippedTests',0),('expectedFailures',0)]:
        if summary.get(k)!=n:raise ValueError(k)
    devices=summary.get('devicesAndConfigurations',[])
    if len(devices)!=1:raise ValueError('not exactly one device/configuration')
    d=devices[0]['device']
    if (d['modelName'],d['osVersion'],d['platform'],d['architecture'])!=('iPhone 12','18.5','iOS Simulator','x86_64'):raise ValueError('unexpected simulator')
    if tree.get('devices')!=[d]:raise ValueError('device identity mismatch')
    seen=set()
    def walk(nodes):
        for node in nodes:
            if node.get('nodeType')=='Test Case':
                match=re.fullmatch(r'test://com\.apple\.xcode/StudioCombinationLab/(StudioCombination(?:UI)?Tests)/(\w+)/(test\w+)',node.get('nodeIdentifierURL',''))
                if not match or node.get('nodeIdentifier')!=f'{match[2]}/{match[3]}()' or node.get('result')!='Passed':
                    raise ValueError('failed/unexpected test')
                name='/'.join(match.groups())
                if name in seen:raise ValueError('repeated test')
                seen.add(name)
            walk(node.get('children',[]))
    walk(tree.get('testNodes',[]))
    if seen!=expected:raise ValueError('named test set mismatch')
    return count

def expected():
    names=json.loads(MANIFEST.read_text(encoding='utf8'))
    if not isinstance(names,list) or names!=sorted(source_names()):raise ValueError('frozen test list differs from source')
    return set(names)

if __name__=='__main__':
    if len(sys.argv)==2 and sys.argv[1]=='--list':
        print('\n'.join(sorted(expected())))
    elif len(sys.argv)==3:
        docs=[json.loads(Path(path).read_text(encoding='utf8')) for path in sys.argv[1:]]
        print(f'{verify(*docs,expected())} named tests passed on the intended simulator')
    else:raise SystemExit('usage: named_gate.py --list | summary.json tree.json')
