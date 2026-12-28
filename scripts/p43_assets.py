"""Phase 15 media trust boundary: source-relative, literal allowlists; no network or inference.

approved_files(root) returns only NEW bundle members, keyed as Courses/p43-speaking/...
The 28 existing bundle paths are validated and referenced; they are NOT packaged twice.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import re
import stat
import struct
import zlib

EDITION_KEYS = {"id", "text", "voice", "origin", "originID", "path"}
LINE_IDS = [prefix + f"{num:02}" for prefix, top in
            (("W",12),("P",18),("Q",18),("E",22),("D",18)) for num in range(1,top+1)]
BASE = {"desk", "chair", "window", "picture", "cup", "book"}
GEOMETRY = {
    "morning": (BASE, {"cup":"on-desk", "book":"on-chair", "picture":"on-wall"}),
    "afternoon": (BASE, {"cup":"on-chair", "book":"under-desk", "picture":"on-wall"}),
    "under-desk-drill": (BASE, {"cup":"under-desk", "book":"on-chair", "picture":"on-wall"}),
    "writing-corner": ({"pen","notebook","desk","chair"}, {"pen":"on-desk","notebook":"on-chair"}),
    "school-prep": ({"pencil","bag","desk","chair"}, {"pencil":"on-desk","bag":"on-chair"}),
    "evening-reading": ({"lamp","clock","desk"}, {"lamp":"on-desk","clock":"on-wall"}),
}
def need(test, msg):
    if not test:
        raise ValueError("P4.3 assets: " + msg)

def digest(raw):
    return hashlib.sha256(raw).hexdigest()

def pairs(items):
    out={}
    for k,v in items:
        need(k not in out, "duplicate JSON key "+k)
        out[k]=v
    return out

def data(raw):
    return json.loads(raw, object_pairs_hook=pairs)

def resolve(root, name):
    need(isinstance(name,str) and bool(re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9._/-]*",name)),
         "invalid relative path")
    part=PurePosixPath(name)
    need(not part.is_absolute() and part.as_posix()==name and not {"..","."}.intersection(part.parts), "ambiguous path")
    out=root
    for component in part.parts:
        out=out/component
        need(not out.is_symlink() and not (getattr(out.lstat(),"st_file_attributes",0) & 1024),"symlink or reparse: "+name)
    need(root.resolve() in out.resolve().parents and out.is_file(),"not a regular in-root file: "+name)
    return out

def check_png(b,width,height):
    need(b[:8]==b"\x89PNG\r\n\x1a\n" and len(b)>80,"invalid PNG")
    off=8;types=[]
    while off+12<=len(b):
        size=struct.unpack_from(">I",b,off)[0];end=off+12+size
        need(size<=len(b)-off-12,"truncated PNG")
        tag=b[off+4:off+8]; payload=b[off+8:end-4]
        need(zlib.crc32(tag+payload)&0xffffffff==struct.unpack_from(">I",b,end-4)[0],"invalid PNG CRC")
        if not types:need(tag==b"IHDR" and len(payload)==13 and struct.unpack_from(">II",payload)==(width,height),"PNG geometry mismatch")
        types.append(tag);off=end
        if tag==b"IEND":break
    need(off==len(b) and types[-1:]==[b"IEND"] and b"IDAT" in types and b"acTL" not in types,"non-static/trailing PNG data")

def approved_files(root:Path)->dict[str,bytes]:
    root=Path(root);courses=root/"ios/Resources/Courses";package=courses/"p43-speaking"
    allow=data((root/"config/p43-speaking-assets.json").read_bytes())
    spec=data((root/"scripts/p43_asset_edition.json").read_bytes())
    need(type(allow.get("schema")) is int and allow["schema"]==1 and type(allow.get("files")) is dict,"invalid allowlist")
    need(spec.get("edition")==1 and type(spec.get("lines")) is list and [r.get("id") for r in spec["lines"]]==LINE_IDS,"invalid script inventory")
    approved=allow["files"]; actual=set()
    need(package.is_dir() and not package.is_symlink() and not (getattr(package.lstat(),"st_file_attributes",0)&1024),"unsafe course directory")
    for p in package.rglob("*"):
        need(not p.is_symlink() and not(getattr(p.lstat(),"st_file_attributes",0)&1024),"symlink under course directory")
        if p.is_dir():continue
        need(stat.S_ISREG(p.stat().st_mode),"unexpected file type")
        actual.add(p.relative_to(courses).as_posix())
    need(actual==set(approved),"missing or extra package file(s)")
    result={}
    for path,h in approved.items():
        need(path.startswith("p43-speaking/") and re.fullmatch(r"[a-f0-9]{64}",h),"invalid approved path/digest")
        raw=resolve(courses,path).read_bytes()
        need(digest(raw)==h,"wrong bundled bytes: "+path)
        result["Courses/"+path]=raw
    m=data(result["Courses/p43-speaking/manifest.json"])
    need(m.get("schemaVersion")==m.get("version")==1 and m["courseID"]=="my-room-speaking" and m["locale"]=="en-US","wrong course identity")
    formal=data((courses/"p42-formal/course.json").read_bytes());existing={a["id"]:a for a in formal["audio"]}
    original=data((root/"prototypes/p4-0/voice/audio-index.json").read_bytes());proto={a["id"]:a for a in original["clips"]}
    need(original.get("voice")=="en_US-ljspeech-high","untrusted prototype voice")
    sources=m.get("sources");need(isinstance(sources,list) and len(sources)==3 and sources[:2]==formal["sources"]
        and sources[2].get("id")=="studio-original" and sources[2].get("license")=="studio-original","unauthorized media source")
    need([a.get("id") for a in m.get("audio",[])]==LINE_IDS,"missing, duplicate or unexpected audio")
    paths=set(); hashes=set();required={"p43-speaking/manifest.json"}
    for expected,a in zip(spec["lines"],m["audio"]):
        need(set(expected)==EDITION_KEYS and all(a.get(k)==v for k,v in expected.items()),"wrong script, voice or source for "+str(a.get("id")))
        k=a["id"];name=a["path"];voice="Kristin" if k.startswith("W") else "Sam"
        source={"Kristin":"piper-kristin","Sam":"piper-ljspeech"}[voice]
        need(a["voice"]==voice and a["sourceID"]==source and a["license"]=="Public-Domain-US","incorrect voice/source")
        need(name.endswith(".m4a") and name not in paths,"colliding audio path")
        need(type(a.get("bytes")) is int and a["bytes"]>256 and type(a.get("durationMs")) is int and 250<=a["durationMs"]<=11000 and a.get("sampleRateHz")==22050,"implausible audio")
        raw=resolve(courses,name).read_bytes();h=digest(raw)
        need(raw[4:8]==b"ftyp" and b"mp4a" in raw and b"mdat" in raw and len(raw)==a["bytes"] and h==a["sha256"] and h not in hashes,"unmatched audio bytes")
        paths.add(name);hashes.add(h)
        if a["origin"]=="p42-v3":
            old=existing.get(a["originID"],{})
            need(all(a[key]==old.get(key) for key in ("text","voice","sourceID","license","path","bytes","sha256")),"old media identity replaced")
        elif a["origin"] in ("approved-prototype-in-bundle","approved-prototype-import"):
            prior=proto.get(a["originID"],{})
            need(voice=="Sam" and a["text"]==prior.get("text") and h==prior.get("sha256") and len(raw)==prior.get("bytes"),"prototype source/bytes mismatch")
            need((a["origin"]=="approved-prototype-import")==name.startswith("p43-speaking/"),"prototype unpack/duplication mismatch")
        else:
            need(a["origin"]=="piper-offline" and name=="p43-speaking/audio/"+k.lower()+".m4a" and a["originID"]==("en_US-kristin-medium" if voice=="Kristin" else "en_US-ljspeech-high"),"unexpected synthesis path")
        if name.startswith("p43-speaking/"):required.add(name)
    pics=m.get("images",[]); ids=[p.get("id") for p in pics]
    need(len(pics)==6 and set(ids)==set(GEOMETRY),"missing/duplicate layout")
    geometry={}
    for pic in pics:
        k=pic["id"];name=pic["path"];raw=resolve(courses,name).read_bytes();required.add(name)
        need(name=="p43-speaking/images/"+k+".png" and (pic["width"],pic["height"])==(780,804)
             and pic.get("bytes")==len(raw) and pic.get("sha256")==digest(raw) and pic.get("license")=="studio-original","wrong illustration identity")
        check_png(raw,pic["width"],pic["height"])
        ids,facts=GEOMETRY[k];objs=pic["objects"];rects={}
        need({o.get("id") for o in objs}==ids and len(objs)==len(ids),"missing/duplicate hotspot")
        for obj in objs:
            i=obj["id"];v=obj["rect"]
            need(obj.get("placement")==facts.get(i),"incorrect spatial claim: "+k+"/"+i)
            need(isinstance(v,list) and len(v)==4 and all(type(n) in (int,float) and n==n for n in v) and min(v)>=0 and v[2]>0 and v[3]>0 and v[0]+v[2]<=1.000001 and v[1]+v[3]<=1.000001,"hotspot outside image")
            rects[i]=v
        geometry[k]=rects
    need(all(v==geometry["under-desk-drill"][i] for i,v in geometry["morning"].items() if i!="cup") and geometry["morning"]["cup"]!=geometry["under-desk-drill"]["cup"],"more than cup changed in one-variable drill")
    need(required==actual,"unreferenced / missing source file")
    return result

if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__);p.add_argument("--root",type=Path,default=Path(__file__).resolve().parents[1])
    args=p.parse_args(); files=approved_files(args.root)
    print(f"PASS: 88 voice/text/source bindings, six illustrated scene facts, {len(files)} new allowlisted bundle files.")
