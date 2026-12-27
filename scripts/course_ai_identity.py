"""Prove the delivered *course* host identity from the actual built product, offline."""
from __future__ import annotations
import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import plistlib
import re
import stat
import struct
import subprocess
import zipfile

from p1_ci_context import CONFIG
from p1_assets import rules, LEGAL_SHA256

ROOT = Path(__file__).resolve().parents[1]
PRODUCT = "EnglishStudioSpike"
BUNDLE = "com.dhm.aienglishstudio.spike"
HOST = "course-ai"
PRIVACY = "17784da62e51f74c5859df32fe402e01e25cdf6f797a4add06e2a3ce15c911f4"
STATIC = {"Info.plist", PRODUCT, "PkgInfo", "GRDB-LICENSE.txt",
          "GRDB_GRDB.bundle/Info.plist", "GRDB_GRDB.bundle/PrivacyInfo.xcprivacy"}
def check(ok, why):
    if not ok: raise ValueError(why)
def digest(b): return hashlib.sha256(b).hexdigest()

def executable(b):
    check(all(marker not in b for marker in (b"--configured-dock14", b"FixtureTransport14", b"configuredDock14")),
          "simulator fixture in device executable")
    check(len(b) >= 32, "empty or truncated executable")
    magic, cpu, _, kind, count, size, _, _ = struct.unpack_from("<8I", b)
    check((magic,cpu,kind)==(0xfeedfacf,0x100000c,2) and 0<count<=2048 and 8*count<=size<=len(b)-32,"not thin arm64 MH_EXECUTE")
    off,end,versions=32,32+size,[]
    for _ in range(count):
        check(off+8<=end, "partial load command")
        cmd,num=struct.unpack_from("<II",b,off)
        check(num>=8 and num%8==0 and off+num<=end, "invalid Mach-O command")
        check(cmd!=0x1d,"code signature not allowed")
        if cmd in (0x21,0x2c):
            check(num>=(20 if cmd==0x21 else 24) and struct.unpack_from("<I",b,off+16)[0]==0,"encrypted executable")
        if cmd==0x32:
            check(num>=24,"invalid build-version command")
            versions.append(struct.unpack_from("<III",b,off+8))
        off+=num
    check(off==end and versions==[(2,17<<16,(18<<16)+(5<<8))],"expected iOS device platform, minimum 17.0, SDK 18.5")
    return digest(b)

def validate_payload(names, read, sha, assets):
    check(re.fullmatch(r"[0-9a-f]{40}",sha) is not None,"expected full source SHA")
    check(set(names)==STATIC|{"Courses/"+a for a in assets}, "wrong host resources or unapproved packaged file")
    info=plistlib.loads(read("Info.plist"))
    expected={"CFBundleIdentifier":BUNDLE,"CFBundleExecutable":PRODUCT,"CFBundleDisplayName":"AI English Studio",
              "CFBundleShortVersionString":CONFIG["version"],"CFBundleVersion":CONFIG["build"],
              "CFBundlePackageType":"APPL","DTPlatformName":"iphoneos","DTSDKName":"iphoneos18.5",
              "MinimumOSVersion":"17.0","StudioHostKind":HOST,"StudioSourceRevision":sha}
    check(all(info.get(k)==v for k,v in expected.items()), "installed product identity/source/SDK mismatch")
    check(info.get("CFBundleSupportedPlatforms")==["iPhoneOS"] and info.get("UIDeviceFamily")==[1],
          "not the iPhone course application")
    check(not info.get("NSAppTransportSecurity") and not info.get("UIBackgroundModes"),"unexpected transport or background permissions")
    check(all(isinstance(info.get(k),str) and info[k].strip() for k in ("NSMicrophoneUsageDescription","NSSpeechRecognitionUsageDescription")),
          "missing original explicit on-device speech/recording purposes")
    check(read("PkgInfo")==b"APPL????" and digest(read("GRDB-LICENSE.txt"))==LEGAL_SHA256 and
          digest(read("GRDB_GRDB.bundle/PrivacyInfo.xcprivacy"))==PRIVACY,"resource metadata mismatch")
    resource_info=plistlib.loads(read("GRDB_GRDB.bundle/Info.plist"))
    for k,v in {"CFBundleIdentifier":"grdb.swift.GRDB.resources","CFBundlePackageType":"BNDL","CFBundleSupportedPlatforms":["iPhoneOS"],
                "CFBundleName":"GRDB_GRDB","DTSDKName":"iphoneos18.5"}.items():
        check(resource_info.get(k)==v,"foreign dependency resource bundle")
    for path,expected_hash in assets.items():check(digest(read("Courses/"+path))==expected_hash,"approved course bytes changed: "+path)
    return {"sourceSha":sha,"sourceShort":sha[:12],"hostKind":HOST,"scheme":PRODUCT,"entry":PRODUCT+"App",
            "bundleId":BUNDLE,"version":CONFIG["version"],"build":CONFIG["build"],"sdk":"18.5","minimumOS":"17.0",
            "executableSha256":executable(read(PRODUCT)),"bundleFiles":len(names),"courseAssets":len(assets),"signing":"unsigned"}

def allowed_dirs(assets):
    files=STATIC|{"Courses/"+a for a in assets}
    return {parent.as_posix() for n in files for parent in Path(n).parents if parent.as_posix()!="."}

def validate_device(path, sha, assets):
    check(path.name==PRODUCT+".app" and path.is_dir() and not path.is_symlink(), "not the expected device app")
    items=list(path.rglob("*"))
    check(all(not x.is_symlink() and (x.is_dir() or x.is_file()) for x in items),"unexpected link or special file")
    check({x.relative_to(path).as_posix() for x in items if x.is_dir()}==allowed_dirs(assets),"unexpected device bundle directory")
    return validate_payload([x.relative_to(path).as_posix() for x in items if x.is_file()], lambda n:(path/n).read_bytes(), sha, assets)

def validate_ipa(path, sha, assets):
    with zipfile.ZipFile(path) as z:
        prefix="Payload/"+PRODUCT+".app/"
        data={}
        seen=set()
        for i in z.infolist():
            name=i.filename.rstrip("/")
            check(name and all(x not in ("",".","..") and chr(92) not in x and ":" not in x for x in name.split("/")) and name.casefold() not in seen,"ambiguous IPA path")
            seen.add(name.casefold())
            check(not i.flag_bits&1 and stat.S_IFMT(i.external_attr>>16) in (0,stat.S_IFREG if not i.is_dir() else stat.S_IFDIR),"non-regular member")
            if i.is_dir():
                check(name in ("Payload",prefix[:-1]) or (name.startswith(prefix) and name[len(prefix):] in allowed_dirs(assets)),"alien IPA directory")
                continue
            check(name.startswith(prefix) and i.file_size<=64*1024*1024,"unexpected file")
            data[name[len(prefix):]]=i
        return validate_payload(list(data), lambda n:z.read(data[n]), sha, assets)

def check_delivery(path, sha, expected_digest, full_run, candidate_run, assets):
    """Offline validation only. Caller independently obtains the official C artifact digest and run IDs."""
    check(isinstance(expected_digest,str) and re.fullmatch(r"[0-9a-f]{64}",expected_digest),"supply official C download digest")
    check(type(full_run) is int and type(candidate_run) is int and min(full_run,candidate_run)>0 and full_run!=candidate_run,"need B and later C run IDs")
    h=hashlib.sha256()
    with path.open("rb") as f:
        for block in iter(lambda:f.read(1048576),b""):h.update(block)
    actual=h.hexdigest()
    check(actual==expected_digest,"download differs from GitHub artifact digest")
    ipa=CONFIG["ipa"]
    with zipfile.ZipFile(path) as z:
        files={info.filename:info for info in z.infolist()}
        check(len(files)==len(z.infolist()) and set(files)=={ipa,ipa+".sha256","package.json","BUILD-AND-INSTALL.txt"},
              "not the isolated official delivery set")
        for name,info in files.items():
            check(not info.flag_bits&1 and stat.S_IFMT(info.external_attr>>16) in (0,stat.S_IFREG)
                  and 0<info.file_size<=(256*1024*1024 if name==ipa else 256*1024),"unexpected artifact member")
        raw=z.read(ipa); checksum=digest(raw)
        check(z.read(ipa+".sha256").decode("ascii").strip()==checksum+"  "+ipa,"IPA checksum mismatch")
        m=json.loads(z.read("package.json"))
        receipt=validate_ipa(io.BytesIO(raw),sha,assets)
        check(all(m.get(k)==v for k,v in {"sourceSha":sha,"sourceShort":sha[:12],"hostKind":HOST,"scheme":PRODUCT,
            "repository":"DH-M/AI-EnglishStudio","ref":CONFIG["candidateRef"],"runId":str(candidate_run),"runAttempt":"1",
            "bundleId":BUNDLE,"marketingVersion":CONFIG["version"],"buildNumber":CONFIG["build"],"sha256":checksum,
            "sizeBytes":len(raw),"filename":ipa,"courseIdentity":receipt,"executableSha256":receipt["executableSha256"],
            "signing":"unsigned","requiresLocalSigning":True}.items()),"manifest disagrees with downloaded candidate")
        v=m.get("verification") or {}; previous=v.get("fullCourseIdentity") or {}
        check(v.get("runId")==full_run and v.get("runAttempt")==1 and v.get("sha")==sha and v.get("runner")=="macos-15-intel"
              and re.fullmatch(r"[0-9a-f]{64}",str(previous.get("executableSha256")))
              and (previous|{"executableSha256":receipt["executableSha256"]})==receipt,
              "download not linked to expected same-source Full")
        return {"downloadSha256":actual,"ipaSha256":checksum,"fullRun":full_run,"candidateRun":candidate_run,**receipt}

def main():
    ap=argparse.ArgumentParser(); ap.add_argument("action",choices=("device-audit","ipa-audit","delivery-audit")); ap.add_argument("--ipa",type=Path); ap.add_argument("--sha")
    ap.add_argument("--delivery",type=Path); ap.add_argument("--official-digest"); ap.add_argument("--full-run",type=int); ap.add_argument("--candidate-run",type=int)
    args=ap.parse_args()
    if args.action=="device-audit":
        sha=os.environ["GITHUB_SHA"]
        check(subprocess.check_output(["git","rev-parse","HEAD"],cwd=ROOT,text=True).strip()==sha,"wrong checkout")
        base=Path(os.environ["RUNNER_TEMP"])
        audit=validate_device(base/CONFIG["deviceDerived"]/"Build"/"Products"/"Release-iphoneos"/(PRODUCT+".app"),sha,rules(ROOT))
        dest=base/CONFIG["evidence"]/"course-ai-device.json"
        with dest.open("x", encoding="utf-8") as f: json.dump(audit,f,indent=2);f.write(chr(10))
    elif args.action=="delivery-audit":
        audit=check_delivery(args.delivery,args.sha,args.official_digest,args.full_run,args.candidate_run,rules(ROOT))
    else:
        audit=validate_ipa(args.ipa,args.sha,rules(ROOT))
    print(json.dumps(audit,sort_keys=True))
if __name__=="__main__": main()
