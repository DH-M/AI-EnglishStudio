#!/usr/bin/env python3
"""Validate the local production listening pack. No network, TTS, or learner data.
CLI: python -B scripts/p42_course.py [--root CHECKOUT]"""
import argparse
import hashlib
import json
import math
import re
from pathlib import Path, PurePosixPath

COURSE = 'p42-formal/course.json'
FROZEN_V2 = 'p42-formal/course-v2.json'
V2_SHA = '690a34a1e211d3f93e969f5027e494cf067ef572b7fc517d48ea5b6b40e52465'
ALLOW = 'config/p42-formal-assets.json'
BASE = ('config/p1-course-assets.json','config/p3-course-assets.json','config/p41-room-assets.json','config/p420-listening-assets.json')
CORE = (('S04a','find','book','Find the book.'),('S04b','find','cup','Find the cup.'),('S04c','find','desk','Show me the desk.'),('S05','place','book','Put the book on the desk.'))
TASK_KEYS = set('id group stage action target instruction audioID chunkIDs englishHelp chineseHelp rangeHelp keyword correctFeedback correctFeedbackAudioID wrongFeedback skipBehavior resumeBehavior relation destination next'.split())
OBJECT_KEYS = set('id label english kind layer movable x y w h feedbackAudioID'.split())
ACTIONS = {'find','pickup','place'}

def check(value, msg):
    if not value: raise ValueError(msg)
def unique(pairs):
    result = {}
    for k,v in pairs:
        check(k not in result,'duplicate JSON key: '+k)
        result[k] = v
    return result

def parse(data): return json.loads(data, object_pairs_hook=unique)
def index(items, what):
    check(isinstance(items,list) and bool(items),'empty '+what)
    found={}
    folded=set()
    for item in items:
        check(isinstance(item,dict),'invalid '+what)
        k=item.get('id')
        check(isinstance(k,str) and re.fullmatch(r'[a-zA-Z0-9][a-zA-Z0-9-]*',k),'bad '+what+' ID')
        check(k.casefold() not in folded,'duplicate '+what+' ID: '+k)
        folded.add(k.casefold());found[k]=item
    return found

def rect(o):
    x,y,w,h=(o.get(k) for k in ('x','y','w','h'))
    check(all(type(n) in (int,float) and math.isfinite(n) for n in (x,y,w,h)) and min(x,y)>=0 and min(w,h)>0 and x+w<=1.000001 and y+h<=1.000001,'invalid hit rectangle: '+o['id'])
    return (x,y,x+w,y+h)
def inside(rect,x,y): return rect[0]<=x<=rect[2] and rect[1]<=y<=rect[3]
def overlaps(a,b): return min(a[2],b[2])>max(a[0],b[0]) and min(a[3],b[3])>max(a[1],b[1])
def clean(s): return s.translate(str.maketrans('’','\'')).casefold().strip().strip('.!?')

def validate(doc, *, bundled=None):
    check(type(doc)==dict and type(doc.get('schemaVersion')) is int and doc['schemaVersion']==1 and type(doc.get('version')) is int and doc['version'] in (1,2,3),'unsupported version')
    check(doc.get('courseID')=='my-room-listening' and doc.get('sceneID')=='my-room' and doc.get('locale')=='en-US','unrecognized course, scene or locale')
    chapters=index(doc['tasks'],'task');objects=index(doc['objects'],'object');zones=index(doc['zones'],'zone')
    cards=index(doc['cards'],'card');chunks=index(doc['chunks'],'chunk');audio=index(doc['audio'],'audio');knowledge=index(doc['knowledge'],'knowledge');sources=index(doc['sources'],'source')
    for obj in objects.values():
        check(set(obj)==OBJECT_KEYS and obj['kind'] in {'desk','book','cup','chair','window','picture'},'unknown object art or answer-bearing object metadata')
        check(type(obj['layer']) is int and type(obj['movable']) is bool and all(isinstance(obj[k],str) and obj[k].strip() for k in ('label','english')),'invalid object')
        check(obj['feedbackAudioID'] in audio and 'observedObject' in audio[obj['feedbackAudioID']]['uses'] and clean(obj['english']) in clean(audio[obj['feedbackAudioID']]['text']).split(),'wrong observed-object feedback')
        rect(obj)
    check(sum(o['movable'] for o in objects.values())>=2,'single movable choice leaks answer')
    check(len(set(o['label'] for o in objects.values()))==len(objects),'indistinguishable object labels')
    allowed_places={};zoneRects=[]
    for z in zones.values():
        check(set(z)==set('id destination relation x y w h anchorX anchorY'.split()),'unexpected zone keys')
        dst=z['destination'];rel=z['relation'];pair=(rel,dst)
        check(dst in objects and not objects[dst]['movable'] and rel in {'on','under'} and pair not in allowed_places,'invalid destination or relation')
        allowed_places[pair]=z; r=rect(z);zoneRects.append(r)
        check(inside(r,z['anchorX'],z['anchorY']),'placement anchor outside valid drop area')
    check(not any(overlaps(r,t) for i,r in enumerate(zoneRects) for t in zoneRects[:i]),'overlapping drop choices')
    moves={k for k,o in objects.items() if o['movable']}
    for m in [doc['initialState']]+[v['placements'] for v in index(doc['layoutPresets'],'layout preset').values()]:
        check(set(m)==moves and all(z in zones for z in m.values()),'unsupported saved initial placement')
    used=set()
    for id,a in audio.items():
        path=a.get('path','')
        check(isinstance(path,str) and re.fullmatch(r'(?:p42-formal/audio|p420-listening|p41-room|starter-en/assets/audio)/[a-z0-9][a-z0-9-]*\.m4a',path),'not a local offline audio path: '+id)
        check(re.fullmatch(r'[a-f0-9]{64}',a['sha256']) and a['sourceID'] in sources and a['license']=='Public-Domain-US' and a['voice'] in {'Sam','Kristin'} and a['author']=='AI English Studio' and a['rate']==1 and a['bytes']>0 and bool(a['audition']) and bool(a['uses']),'missing review, rights or digest: '+id)
        check((a['voice']=='Kristin')==('isolatedWord' in a['uses']) and sources[a['sourceID']]['voice']==a['voice'],'inconsistent voice usage: '+id)
        check(a['source'] in {'kristin-selected','kristin-new','sam-existing','sam-new','sam-p40-index'},'unknown provenance: '+id)
        if bundled is not None:check(bundled.get(path)==a['sha256'],'audio missing or digest mismatch: '+path)
    check(len({a['path'].casefold() for a in audio.values()})==len(audio),'ambiguous duplicate audio path')
    def reference(aid,kind,txt=None):
        check(aid in audio and kind in audio[aid]['uses'],'missing '+kind+' audio: '+str(aid))
        if doc['version']==3:
            required='Kristin' if kind in {'singleWordPrompt','isolatedWord'} else 'Sam'
            check(audio[aid]['voice']==required,'wrong 07H voice for '+kind+': '+aid)
        if txt is not None:check(clean(txt)==clean(audio[aid]['text']),'audio text differs from '+kind+': '+aid)
        used.add(aid)
    for obj in objects.values():reference(obj['feedbackAudioID'],'observedObject')
    for c in chunks.values():
        check(c['kind']=='independentExample','unverified source slice')
        reference(c['audioID'],'chunk',c['text'])
    for c in cards.values():
        check(c['objectID'] in objects and c['knowledgeID'] in knowledge and clean(c['word'])==clean(knowledge[c['knowledgeID']]['english']),'dangling card knowledge or object ID')
        reference(c['wordAudioID'],'isolatedWord',c['word']);reference(c['exampleAudioID'],'example',c['example'])
        check(all(isinstance(c[k],str) and c[k].strip() for k in ('chinese','ipa','phonics')) and c['chunkIDs'] and all(id in chunks for id in c['chunkIDs']),'incomplete word card')
    ipa_by_word={c['word']:c['ipa'] for c in cards.values()}
    check(len(ipa_by_word)==len(cards) and all(ipa_by_word.get(w)==p for w,p in (('book','/bʊk/'),('cup','/kʌp/'),('desk','/dɛsk/'))),'required US card pronunciation absent')
    groups={'core':[],'extension':[]}
    for t in chapters.values():
        check(set(t)<=TASK_KEYS,'unsupported or answer-bearing prompt field: '+t['id'])
        g=t['group'];target=t['target'];action=t['action']
        check(g in groups and action in ACTIONS and target in objects,'unsupported action or target')
        groups[g].append(t['id']);reference(t['audioID'],'prompt',t['instruction'])
        aid=t['correctFeedbackAudioID'];check(aid in audio and ('confirmation' in audio[aid]['uses'] or 'completedAction' in audio[aid]['uses']),'incorrect result sound')
        check(clean(t['correctFeedback'])==clean(audio[aid]['text']),'feedback text mismatch');used.add(aid)
        check(t['chunkIDs'] and all(id in chunks for id in t['chunkIDs']),'dangling task chunk')
        check(all(isinstance(t.get(k),str) and t[k].strip() for k in ('rangeHelp','keyword','chineseHelp','englishHelp')),'missing optional-support text')
        check(t.get('skipBehavior')=='advanceWithoutPlacementOrAward' and t.get('resumeBehavior')=='restoreSameAttempt' and t.get('wrongFeedback')=='selectedObjectThenOfferReplay','unsupported progression')
        if action!='find':check(objects[target]['movable'],'non-movable target')
        if action=='place':check((t.get('relation'),t.get('destination')) in allowed_places,'no legal drop zone')
        else:check('relation' not in t and 'destination' not in t,'unexpected destination')
    if doc['version'] >= 2:
        words=index(doc.get('wordTasks'),'word task')
        check(len(words)==len(objects) and set(words)=={'W-'+k for k in objects}
              and not set(words)&set(chapters),'six distinct word prompts are required')
        check(set(c['objectID'] for c in cards.values())==set(objects)
              and len(cards)==len(objects),'six distinct cards are required')
        card_for={c['objectID']:c for c in cards.values()}
        for id,t in words.items():
            obj=t.get('target')
            check(set(t)<=TASK_KEYS and t.get('stage')==t.get('group')=='word'
                  and t.get('action')=='find' and id=='W-'+str(obj) and obj in objects
                  and not (set(t)&{'relation','destination'}),'invalid isolated-word target or answer-bearing metadata')
            card=card_for[obj]
            check(clean(t['instruction'])==clean(objects[obj]['english'])==clean(card['word'])
                  and t['englishHelp']==t['instruction'] and t['chineseHelp']==card['chinese']
                  and t['chunkIDs'] and all(c in chunks for c in t['chunkIDs']),
                  'word text or help mismatch')
            reference(t['audioID'],'singleWordPrompt',t['instruction'])
            if doc['version']==2:  # Frozen contract for interpreting v2 only.
                check(audio[t['audioID']]['voice']=='Sam' and 'prompt' in audio[t['audioID']]['uses']
                      and audio[card['wordAudioID']]['voice']=='Kristin'
                      and audio[t['audioID']]['sha256']!=audio[card['wordAudioID']]['sha256'],
                      'isolated prompt and card must use distinct approved voice assets')
            else:
                check(t['audioID']==card['wordAudioID']=='word-'+obj
                      and 'prompt' in audio[t['audioID']]['uses'],
                      '07H isolated prompt must share the Kristin word-card recording')
                check(audio.get(t.get('correctFeedbackAudioID'),{}).get('voice')=='Sam','wrong 07H confirmation voice')
            check(t['correctFeedbackAudioID']==objects[obj]['feedbackAudioID']
                  and t.get('skipBehavior')=='advanceWithoutPlacementOrAward'
                  and t.get('resumeBehavior')=='restoreSameAttempt'
                  and t.get('wrongFeedback')=='selectedObjectThenOfferReplay','incorrect word feedback or progression')
            reference(t['correctFeedbackAudioID'],'confirmation',t['correctFeedback'])
        seen=set();curr=doc['entry'].get('word')
        while curr is not None:
            check(curr in words and curr not in seen,'word script cycle, unknown or cross-track edge')
            seen.add(curr);curr=words[curr].get('next')
        check(seen==set(words),'unreachable word task')
        m=doc.get('placementFeedback',{})
        check(set(m)==moves and all(set(v)==set(zones) for v in m.values()),'incomplete placement feedback table')
        for target,options in m.items():
            for zid,aid in options.items():
                z=zones[zid]
                reference(aid,'completedAction',f"The {objects[target]['english']} is {z['relation']} the {objects[z['destination']]['english']}.")
        for t in chapters.values():
            if t['action']=='place':
                zid=allowed_places[(t['relation'],t['destination'])]['id']
                check(t['correctFeedbackAudioID']==m[t['target']][zid],'actual placement feedback mismatch')
        zh=doc.get('translations',{})
        check(set(zh)==set(audio) and all(isinstance(v,str) and re.search(r'[\u4e00-\u9fff]',v) for v in zh.values()),'missing local Chinese translation')
        for t in list(chapters.values())+list(words.values()):
            check(zh[t['audioID']]==t['chineseHelp'],'prompt translation mismatch')
        for c in chunks.values():
            check(zh[c['audioID']]==c['chinese'],'chunk translation mismatch')
        for c in cards.values():
            check(zh[c['wordAudioID']]==c['chinese'],'word translation mismatch')
    if doc['version']==3:
        historical={'sam-word-'+k for k in objects}
        check(historical <= set(audio) and used.isdisjoint(historical)
              and {id for id,a in audio.items() if 'historicalReceipt' in a['uses']}==historical,
              'invalid historical receipt-only inventory')
        for k in objects:
            a=audio['sam-word-'+k]
            check(a['uses']==['historicalReceipt'] and a['voice']=='Sam' and clean(a['text'])==k,
                  'old Sam prompt is historical receipt-only')
        used.update(historical)
    check(used==set(audio),'orphaned audio entry: '+str(set(audio)-used))
    check(groups['core']==[x[0] for x in CORE],'core order/identity changed')
    for id,act,obj,txt in CORE:
        t=chapters[id];check((t['action'],t['target'],t['instruction'])==(act,obj,txt),'required core utterance or action mismatch')
    check((chapters['S05']['relation'],chapters['S05']['destination'])==('on','desk'),'incorrect S05 outcome')
    for group,ids in groups.items():
        seen=set();curr=doc['entry'][group]
        while curr is not None:
            check(curr in ids and curr not in seen,'script dead-end, cycle or cross-track edge')
            seen.add(curr);curr=chapters[curr].get('next')
        check(seen==set(ids),'unreachable '+group+' task')
    check(len({clean(t['instruction']) for t in chapters.values()})==len(chapters),'duplicated wording in command inventory')
    return {'wordTasks':len(doc.get('wordTasks',[])),'tasks':len(chapters),'core':len(groups['core']),'extensions':len(groups['extension']),'objects':len(objects),'zones':len(zones),'chunks':len(chunks),'cards':len(cards),'audio':len(audio)}

def audit(root):
    course_root=root/'ios/Resources/Courses';formal=parse((root/ALLOW).read_bytes())['files']
    baseline={}
    for name in BASE:baseline.update(parse((root/name).read_bytes())['files'])
    check(set(baseline).isdisjoint(formal),'formal approvals collide with previous release')
    c=parse((course_root/COURSE).read_bytes())
    frozen=(course_root/FROZEN_V2).read_bytes()
    check(hashlib.sha256(frozen).hexdigest()==V2_SHA,'frozen v2 course changed')
    legacy=parse(frozen)
    expected={COURSE,FROZEN_V2}|{a['path'] for a in c['audio'] if a['path'].startswith('p42-formal/')}
    check(expected==set(formal),'reviewed formal asset inventory differs')
    merged=baseline|formal
    validate(legacy,bundled=merged)
    # Bind unchanged audio identity AND actual bytes to v2; never alias an old
    # callback to a new speaker simply because the stable task/object matches.
    sig=lambda doc:{x['id']:(x['path'],x['sha256'],x['bytes'],x['voice']) for x in doc['audio']}
    active_audio=sig(c)
    check(all(active_audio.get(k)==v for k,v in sig(legacy).items()),'v2 clip identity changed')
    counts=validate(c,bundled=merged)
    check(c['version']==3 and counts['extensions']==16 and counts['wordTasks']==6,'unexpected production inventory')
    for p in {COURSE,FROZEN_V2}|{a['path'] for a in c['audio']}:
        b=(course_root/p).read_bytes();check(hashlib.sha256(b).hexdigest()==merged[p],'digest mismatch on disk: '+p)
        if p not in (COURSE,FROZEN_V2):check(len(b)==next(a['bytes'] for a in c['audio'] if a['path']==p),'file size mismatch: '+p)
    return counts

if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--root',type=Path,default=Path(__file__).resolve().parents[1]);args=p.parse_args()
    try:print('P4.2 formal:',json.dumps(audit(args.root)))
    except (KeyError,OSError,TypeError,ValueError) as exc:raise SystemExit(f'P4.2 formal rejected: {exc}') from exc
