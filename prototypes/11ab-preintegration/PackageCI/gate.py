"""Validate a standalone synthetic combination app; no model requests, learner data, signing or retries."""
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import stat
import struct
import subprocess
import sys
import time
import urllib.request
import zipfile

REPO = "DH-M/AI-EnglishStudio"
REPO_ID = 1501670139
OWNER = "DH-M"
OWNER_ID = 62165304
BRANCH = 'codex/11ab-combination-package-r3-once-v1'
SOURCE = '7ddb20f407831505d54e2ff8f304a3dabe0d6601'
WF = '.github/workflows/ab11-package-r3-once.yml'
CI = 'prototypes/11ab-preintegration/PackageCI/'
MARKER = 'Verify calibrated synthetic StudioCombinationLab [public-ab11-package-r3-once]'
BUNDLE = 'com.dhm.aienglishstudio.synthetic.combination'
APP = 'StudioCombinationLab'
UNIT = 'StudioCombinationTests'
UI = 'StudioCombinationUITests'
IPA = 'StudioCombinationLab-unsigned.ipa'
PROJECT = 'prototypes/11ab-preintegration'
RUNNER = 'macos-15-intel'
ALLOWED={WF,*(CI+n for n in ("gate.py","native.sh","test_gate.py","README.md"))}
ROOT=Path(__file__).resolve().parents[3]
def need(ok, reason):
    if not ok: raise ValueError(reason)
def git(*args):
    return subprocess.check_output(["git","-c","safe.directory="+ROOT.as_posix(),"-C",str(ROOT),*args]).decode().strip()
def sha(data): return hashlib.sha256(data).hexdigest()
def dump(path,value):
    path.write_text(json.dumps(value,ensure_ascii=False,sort_keys=True,indent=2)+"\n",encoding="utf-8")
def event_gate(ev,env):
    r=ev["repository"]; who=ev["sender"]; head=ev["head_commit"]; commit=env["GITHUB_SHA"]
    need(re.fullmatch(r"[0-9a-f]{40}",commit) and r["id"]==REPO_ID and r["full_name"]==REPO and
         r["owner"]["id"]==OWNER_ID and r["owner"]["login"]==OWNER and r["visibility"]=="public" and r["private"] is False and
         who["id"]==OWNER_ID and who["login"]==OWNER and env["GITHUB_REPOSITORY"]==REPO and
         env["GITHUB_REPOSITORY_ID"]==str(REPO_ID) and env["GITHUB_ACTOR_ID"]==str(OWNER_ID) and
         env["GITHUB_ACTOR"]==env["GITHUB_TRIGGERING_ACTOR"]==OWNER and env["GITHUB_EVENT_NAME"]=="push" and
         env["GITHUB_REF"]==ev["ref"]=="refs/heads/"+BRANCH and ev["created"] is True and ev["deleted"] is False and
         ev["forced"] is False and ev["before"]=="0"*40 and head["id"]==ev["after"]==commit and head["message"]==MARKER and
         env["GITHUB_RUN_ATTEMPT"]=="1" and env["GITHUB_WORKFLOW_REF"]==REPO+"/"+WF+"@refs/heads/"+BRANCH,
         "Not the authorized first owner push to the dedicated public branch")
    return commit

def scope(commit):
    need(git("rev-parse","HEAD")==commit and git("rev-list","--parents","-n","1",commit).split()==[commit,SOURCE]
        and git("show","-s","--format=%B",commit)==MARKER, "Wrong direct source/marker")
    changes=git("diff","--name-status","--no-renames",SOURCE,commit,"--").splitlines()
    need(len(changes)==len(ALLOWED) and {l[2:] for l in changes if l.startswith("A\t")}==ALLOWED, "Scope must only ADD dedicated CI files")
    for name in ALLOWED:
        need(git("ls-tree",commit,"--",name).startswith("100644 blob "), "Unexpected CI file mode")

def authorize():
    env=os.environ; commit=event_gate(json.loads(Path(env["GITHUB_EVENT_PATH"]).read_bytes()),env); scope(commit)
    class NoRedirect(urllib.request.HTTPRedirectHandler):
        def redirect_request(self,*args,**kwargs): return None
    opener=urllib.request.build_opener(NoRedirect())
    def get(path):
        req=urllib.request.Request("https://api.github.com/repos/"+REPO+path,headers={
            "Accept":"application/vnd.github+json","User-Agent":"aies-isolated-public-read-only",
            "Authorization":"Bearer "+env["LANE_REPO_TOKEN"],"X-GitHub-Api-Version":"2022-11-28"})
        with opener.open(req,timeout=20) as resp:
            data=resp.read(2*1024*1024+1); need(len(data)<=2*1024*1024,"Response limit")
            return json.loads(data)
    repo=get(""); rid=int(env["GITHUB_RUN_ID"]); run=get(f"/actions/runs/{rid}")
    need(repo["id"]==REPO_ID and repo["full_name"]==REPO and repo["owner"]["id"]==OWNER_ID and
         repo["visibility"]=="public" and repo["private"] is False and repo["default_branch"]=="spike/p0-ios" and repo["fork"] is False,"Live repository mismatch")
    branch=get("/git/ref/heads/"+BRANCH)
    need(branch["ref"]=="refs/heads/"+BRANCH and branch["object"]["sha"]==commit,"Remote branch moved")
    need(run["id"]==rid and run["path"]==WF and run["event"]=="push" and run["head_sha"]==commit and
         run["run_attempt"]==1 and run["actor"]["id"]==run["triggering_actor"]["id"]==OWNER_ID and
         run["head_branch"]==BRANCH and run["repository"]["id"]==run["head_repository"]["id"]==REPO_ID,"Invalid official run")
    inventory=get("/actions/workflows/"+str(run["workflow_id"])+"/runs?head_sha="+commit+"&event=push&per_page=100")
    need(inventory["total_count"]==1 and [v["id"] for v in inventory["workflow_runs"]]==[rid],"Duplicate or partial run inventory")
    print("Verified exact owner-created public source and run:",commit,rid)

def effective(raw_by_target):
    """Use Xcode's expanded settings, not only the XcodeGen input dictionary."""
    ids={APP:BUNDLE,UNIT:BUNDLE+".tests",UI:BUNDLE+".uitests"}
    need(set(raw_by_target)==set(ids),"Missing target settings")
    result={}
    for name,bid in ids.items():
        entries=[e for e in raw_by_target[name] if e.get("target")==name]
        need(len(entries)==1,"Missing or duplicate expanded target settings: "+name)
        s=entries[0]["buildSettings"]
        product=name+(".app" if name==APP else ".xctest")
        exe=s.get("EXECUTABLE_PATH","")
        need(s.get("PRODUCT_NAME")==s.get("PRODUCT_MODULE_NAME")==s.get("EXECUTABLE_NAME")==name and
             s.get("FULL_PRODUCT_NAME")==product and s.get("WRAPPER_NAME")==product and
             ("/"+exe).endswith("/"+product+"/"+name) and s.get("SWIFT_MODULE_NAME",name)==name and
             s.get("PRODUCT_BUNDLE_IDENTIFIER")==bid and s.get("CODE_SIGNING_ALLOWED")=="NO" and
             s.get("CODE_SIGNING_REQUIRED")=="NO" and s.get("PLATFORM_NAME")=="iphonesimulator" and
             s.get("CONFIGURATION")=="Debug", "Unexpected expanded product, module, executable, destination or identity: "+name)
        host=s.get("TEST_HOST",""); loader=s.get("BUNDLE_LOADER","")
        if name==UNIT:
            # Logic unit tests import the local package only. No app host or custom bundle loader.
            system_xctest=(host.startswith("/Applications/Xcode_16.4.app/Contents/Developer/") and
                           ".." not in Path(host).parts and Path(host).name=="xctest")
            need((not host or system_xctest) and (not loader or loader==host) and not s.get("TEST_TARGET_NAME"),
                 "Unit tests must not load a production application")
        if name==UI:
            need(s.get("TEST_TARGET_NAME")==APP and "EnglishStudioSpike" not in host+loader,
                 "UI test destination is not the dedicated probe")
        need(s.get("ARCHS","").split()==["x86_64"] and s.get("ONLY_ACTIVE_ARCH")=="YES",
             "Debug simulator targets and their package must use only the Intel runner architecture: "+name)
        result[name]={"archs":["x86_64"],"only_active_arch":"YES","product":product,"module":s["PRODUCT_MODULE_NAME"],"executable":name,"bundle_id":bid,
                      "test_target":s.get("TEST_TARGET_NAME",""),"test_host_leaf":Path(host).name if host else "",
                      "bundle_loader_leaf":Path(loader).name if loader else ""}
    need(len({x["module"] for x in result.values()})==3 and len({x["product"] for x in result.values()})==3,
         "R1 XCTest product/module output collision")
    return result

def x86_sim_binary(data):
    need(len(data)>=32 and data[:4]==b"\xcf\xfa\xed\xfe","Simulator binary must be a thin Mach-O")
    _,cpu,_,kind,count,sz,_,_=struct.unpack_from("<8I",data)
    need(cpu==0x01000007 and kind in (2,8) and 0<count<512 and 32+sz<=len(data),"Not the Intel simulator app/test binary")
    pos=32; platforms=[]
    for _ in range(count):
        need(pos+8<=32+sz,"Bad load command"); cmd,l=struct.unpack_from("<II",data,pos)
        need(l>=8 and pos+l<=32+sz,"Bad simulator Mach-O length")
        if cmd==0x32:
            need(l>=24,"Bad simulator build version"); platforms.append(struct.unpack_from("<I",data,pos+8)[0])
        pos+=l
    need(pos==32+sz and platforms==[7],"Expected iOS Simulator build platform, not a device")
def assert_module_inventory(names):
    need(bool(names) and len(names)==len(set(names)) and all(n in
         ("x86_64.swiftmodule","x86_64-apple-ios-simulator.swiftmodule") for n in names),
         "The compiled SwiftPM product does not contain ONLY the x86_64 simulator module")
def sim_products(root):
    root=Path(root); need(root.name=="Debug-iphonesimulator" and root.is_dir(),"Missing Debug simulator products")
    folder=root/"AI08Core.swiftmodule"; modules=sorted(folder.glob("*.swiftmodule"))
    assert_module_inventory([p.name for p in modules]); actual={}
    for n in (APP,UNIT,UI):
        wrapper=n+(".app" if n==APP else ".xctest")
        paths=[p for p in root.rglob(n) if p.is_file() and p.parent.name==wrapper]
        need(paths,"Missing compiled simulator app/test binary: "+n)
        for p in paths:
            b=p.read_bytes(); x86_sim_binary(b)
            actual[p.relative_to(root).as_posix()]={"platform":"iphonesimulator","arch":"x86_64","sha256":sha(b)}
    return {"swiftpm_product":"AI08Core","swift_modules":{p.name:sha(p.read_bytes()) for p in modules},"binaries":actual}

def expected_tests():
    return json.loads(subprocess.check_output(["git","-c","safe.directory="+ROOT.as_posix(),"-C",str(ROOT),"cat-file","blob",SOURCE+":prototypes/11ab-preintegration/named-tests.json"]))
def cases(summary,tree):
    require=set(expected_tests()); need(len(require)==62,"Invalid frozen manifest")
    need(summary.get("result")=="Passed" and summary.get("testFailures")==[], "Test plan did not pass")
    for key, value in (("totalTestCount",62),("passedTests",62),("failedTests",0),("skippedTests",0),("expectedFailures",0)):
        need(type(summary.get(key))==int and summary[key]==value, "Missing, skipped or failed native test")
    ds=summary.get("devicesAndConfigurations",[]); need(len(ds)==1,"Exactly one device/plan required")
    device=ds[0]["device"]; need(device.get("modelName")=="iPhone 12" and device.get("osVersion")=="18.5" and
        device.get("platform")=="iOS Simulator" and device.get("architecture")=="x86_64" and tree["devices"]==[device],"Unexpected simulator")
    seen=set()
    def visit(nodes):
        for n in nodes:
            if n.get("nodeType")=="Test Case":
                uri=n.get("nodeIdentifierURL",""); prefix="test://com.apple.xcode/"+APP+"/"
                need(uri.startswith(prefix),"Unexpected scheme"); name=uri[len(prefix):]
                need(name in require and name not in seen and n["nodeIdentifier"]==name.split("/",1)[1]+"()" and n.get("result")=="Passed","Unknown, repeated or nonpassing test")
                seen.add(name)
            visit(n.get("children",[]))
    visit(tree.get("testNodes",[])); need(seen==require,"Test identity set mismatch")
    return sorted(seen)

def readblob(relative):
    return subprocess.check_output(["git","-c","safe.directory="+ROOT.as_posix(),"-C",str(ROOT),"cat-file","blob",SOURCE+":"+relative])
def build_paths():
    package="prototypes/ai-assistant/"
    shared=[package+"Package.swift"]
    for sub in ("Sources/AI08Core","Tests/AI08CoreTests"):
        shared.extend(git("ls-tree","-r","--name-only",SOURCE,"--",package+sub).splitlines())
    comb="prototypes/11ab-preintegration/"
    paths=shared+[comb+"App/CombinationLab.swift",comb+"UITests/CombinationTests.swift",comb+"project.yml",
                  "ios/SpikeApp/DesignSystem/StudioControlWriteGate.swift"]
    return paths,[comb+"named-tests.json"]
def receipt(root):
    root=Path(root).resolve()
    need(subprocess.check_output(["git","-c","safe.directory="+root.as_posix(),"-C",str(root),"rev-parse","HEAD"],text=True).strip()==SOURCE,"Wrong frozen worktree")
    hostpaths,additional=build_paths()
    def record(path):
        mode=git("ls-tree",SOURCE,"--",path); p=root/path
        need(mode.startswith("100644 blob ") and p.is_file() and not p.is_symlink() and p.resolve()==p
             and p.read_bytes()==readblob(path),"Unverified build input: "+path)
        return {"path":path,"sha256":sha(readblob(path))}
    spec=json.loads(readblob(PROJECT+"/project.yml"))
    need(spec["targets"][APP]["type"]=="application" and spec["schemes"][APP]["test"]["targets"]==[UNIT,UI] and
         spec["settings"]["base"]["CODE_SIGNING_ALLOWED"]==spec["settings"]["base"]["CODE_SIGNING_REQUIRED"]=="NO","Unexpected scheme/signing policy")
    return {"source":SOURCE,"verify_sha":os.environ["GITHUB_SHA"],"repo_id":REPO_ID,"scheme":APP,
            "host_inputs":[record(n) for n in sorted(hostpaths)],"other_inputs":[record(n) for n in sorted(additional)],
            "test_manifest_sha256":sha(json.dumps(sorted(expected_tests())).encode()),"synthetic_only":True}
def release_settings(raw):
    matches=[v["buildSettings"] for v in raw if v.get("target")==APP]
    need(len(matches)==1,"Missing Release app settings"); s=matches[0]
    need(s.get("PRODUCT_NAME")==APP and s.get("PRODUCT_BUNDLE_IDENTIFIER")==BUNDLE and s.get("CONFIGURATION")=="Release"
         and s.get("IPHONEOS_DEPLOYMENT_TARGET")=="17.0" and s.get("TARGETED_DEVICE_FAMILY")=="1"
         and s.get("PLATFORM_NAME")=="iphoneos" and s.get("ARCHS","").split()==["arm64"]
         and s.get("CODE_SIGNING_ALLOWED")==s.get("CODE_SIGNING_REQUIRED")=="NO","Release must remain unsigned device arm64")
    return {k:s.get(k,"") for k in ("PRODUCT_NAME","PRODUCT_BUNDLE_IDENTIFIER","CONFIGURATION","PLATFORM_NAME","ARCHS",
                                    "ONLY_ACTIVE_ARCH","IPHONEOS_DEPLOYMENT_TARGET","TARGETED_DEVICE_FAMILY","CODE_SIGNING_ALLOWED","CODE_SIGNING_REQUIRED")}

def macho(data):
    need(len(data)>=32 and data[:4]==b"\xcf\xfa\xed\xfe","Not a 64-bit little-endian Mach-O")
    _,cpu,_,kind,n,size,_,_=struct.unpack_from("<8I",data)
    need(cpu==0x0100000c and kind==2 and 0<n<512 and 32+size<=len(data),"Not a thin ARM64 executable")
    pos=32; platform=[]
    for _ in range(n):
        need(pos+8<=32+size,"Invalid Mach-O commands")
        cmd,l=struct.unpack_from("<II",data,pos)
        need(l>=8 and pos+l<=32+size and cmd!=0x1d,"Signed or malformed executable")
        if cmd==0x32:
            need(l>=24,"Short build version"); platform.append(struct.unpack_from("<III",data,pos+8))
        if cmd in (0x21,0x2c):
            need(l>=20 and struct.unpack_from("<I",data,pos+16)[0]==0,"Encrypted executable")
        pos+=l
    need(pos==32+size and platform==[(2,17<<16,(18<<16)|(5<<8))],"Wrong device platform, deployment target or SDK")

def package(app, evidence, out):
    app=Path(app); evidence=Path(evidence); out=Path(out)
    session=os.environ
    need(not out.exists() and app.name==APP+".app" and app.parent.name=="Release-iphoneos"
         and app.is_dir() and not app.is_symlink(),"Unexpected output or device app")
    summary=json.loads((evidence/"summary.json").read_bytes()); tree=json.loads((evidence/"tree.json").read_bytes())
    names=cases(summary,tree)
    receipt=json.loads((evidence/"source-receipt.json").read_bytes())
    host,other=build_paths()
    def claims(paths): return [{"path":n,"sha256":sha(readblob(n))} for n in sorted(paths)]
    need(len(host)==33 and len(set(host+other))==34 and other==[PROJECT+"/named-tests.json"]
         and receipt=={"source":SOURCE,"scheme":APP,"verify_sha":session["GITHUB_SHA"],"repo_id":REPO_ID,
                       "host_inputs":claims(host),"other_inputs":claims(other),"synthetic_only":True,
                       "test_manifest_sha256":sha(json.dumps(names).encode())}, "Wrong source, run or input hashes")
    need(json.loads((evidence/"named-tests.json").read_bytes())==names,"Wrong verified case receipt")
    settings=json.loads((evidence/"release-settings.json").read_bytes())
    need(settings["PRODUCT_NAME"]==APP and settings["PRODUCT_BUNDLE_IDENTIFIER"]==BUNDLE and
         settings["PLATFORM_NAME"]=="iphoneos" and settings["ARCHS"]=="arm64" and settings["CONFIGURATION"]=="Release" and
         settings["IPHONEOS_DEPLOYMENT_TARGET"]=="17.0" and settings["TARGETED_DEVICE_FAMILY"]=="1" and
         settings["CODE_SIGNING_ALLOWED"]==settings["CODE_SIGNING_REQUIRED"]=="NO", "Wrong verified Release settings")
    files={p.name:p for p in app.iterdir()}
    need(set(files) in ({APP,"Info.plist"},{APP,"Info.plist","PkgInfo"}) and
         all(stat.S_ISREG(p.lstat().st_mode) and p.stat().st_size<=64*1024**2 for p in files.values()),
         "Unapproved, signed or unexpected probe bundle contents")
    pl=plistlib.loads(files["Info.plist"].read_bytes())
    need(pl["CFBundleIdentifier"]==BUNDLE and pl["CFBundleExecutable"]==APP and pl["CFBundlePackageType"]=="APPL"
         and pl["DTPlatformName"]=="iphoneos" and pl["DTSDKName"]=="iphoneos18.5" and pl["DTXcodeBuild"]=="16F6"
         and pl["CFBundleSupportedPlatforms"]==["iPhoneOS"] and pl["MinimumOSVersion"]=="17.0" and
         pl["CFBundleVersion"]=="1" and pl["CFBundleShortVersionString"]=="0.1" and pl.get("UIDeviceFamily")==[1]
         and pl.get("CFBundleDisplayName")==json.loads(readblob(PROJECT+"/project.yml"))["targets"][APP]["settings"]["base"]["INFOPLIST_KEY_CFBundleDisplayName"]
         and not any(k.endswith("UsageDescription") for k in pl) and
         not any(k in pl for k in ["NSAppTransportSecurity","NSMicrophoneUsageDescription","NSSpeechRecognitionUsageDescription"]),
         "Probe identity, SDK, permissions or version mismatch")
    need(os.access(files[APP],os.X_OK),"Missing executable permission")
    macho(files[APP].read_bytes())
    # No signature stripping, injecting, or postprocessing a signed binary.
    signed=subprocess.run(["/usr/bin/codesign","-dvv",str(files[APP])],capture_output=True)
    need(signed.returncode!=0 and b"not signed at all" in signed.stderr,"Expected confirmed unsigned code")
    entries={"Payload/"+APP+".app/"+n:sha(p.read_bytes()) for n,p in files.items()}
    out.mkdir()
    temp=out/(IPA+".partial")
    with zipfile.ZipFile(temp,"x",compression=zipfile.ZIP_DEFLATED) as z:
        # Set canonical Unix metadata; do not leak source timestamps, user names, or platform flags.
        # The audited real device executable must already have execute permission before archiving.
        for n,p in sorted(files.items()):
            zi=zipfile.ZipInfo("Payload/"+APP+".app/"+n,(1980,1,1,0,0,0)); zi.create_system=3
            zi.external_attr=(0o100755 if n==APP else 0o100644)<<16
            zi.compress_type=zipfile.ZIP_DEFLATED; z.writestr(zi,p.read_bytes())
    with zipfile.ZipFile(temp) as z:
        need(z.testzip() is None and len(z.infolist())==len(entries) and
             {m.filename:sha(z.read(m)) for m in z.infolist()}==entries,"Packaged bytes differ from audited app")
        need(z.getinfo("Payload/"+APP+".app/"+APP).external_attr>>16 & 0o111,"IPA lost executable mode")
    digest=sha(temp.read_bytes()); size=temp.stat().st_size
    manifest={"schema":1,"probe_only":True,"signed":False,"device_tested":False,"provider_tested":False,
              "verify_sha":session["GITHUB_SHA"],"frozen_source":SOURCE,"scheme":APP,"standalone_synthetic_combination":True,
              "provider":"in-memory mock only","knowledge_store":"memory only","audio":"none","version":"0.1","build":"1",
              "workflow":WF,"github_artifact":"ab11-package-r3-unsigned-"+session["GITHUB_RUN_ID"]+"-1",
              "repository_id":REPO_ID,"branch":BRANCH,"run_id":int(session["GITHUB_RUN_ID"]),"attempt":1,
              "runner_label":RUNNER,"bundle_id":BUNDLE,"sdk":"iphoneos18.5","toolchain":"Xcode 16.4 (16F6)",
              "architecture":"arm64","ipa":IPA,"sha256":digest,"size":size,"members":entries,
              "passed_tests":names,"source_receipt_sha256":sha((evidence/"source-receipt.json").read_bytes()),
              "target_settings_sha256":sha((evidence/"target-settings.json").read_bytes()),
              "simulator_products_sha256":sha((evidence/"simulator-products.json").read_bytes()),
              "release_settings_sha256":sha((evidence/"release-settings.json").read_bytes()),
              "summary_sha256":sha((evidence/"summary.json").read_bytes()),"tree_sha256":sha((evidence/"tree.json").read_bytes())}
    dump(out/"manifest.json",manifest); temp.rename(out/IPA)
    print("Verified unsigned isolated IPA:",size,digest)



FAILED_URI="test://com.apple.xcode/StudioCombinationLab/StudioCombinationUITests/CombinationTests/testRenderedGatedButtonAndToggleKeepSiblingsStableAndRejectBusyTouches"
def gate_visual_failure(evidence):
    tree=json.loads((Path(evidence)/"tree.json").read_bytes())
    dev=tree["devices"]; need(len(dev)==1 and (dev[0]["modelName"],dev[0]["osVersion"],dev[0]["platform"],dev[0]["architecture"])==("iPhone 12","18.5","iOS Simulator","x86_64"),"Wrong failure screenshot device")
    def walk(nodes):
        for n in nodes:
            yield n
            yield from walk(n.get("children",[]))
    target=[n for n in walk(tree.get("testNodes",[])) if n.get("nodeType")=="Test Case" and n.get("nodeIdentifierURL")==FAILED_URI]
    need(len(target)==1 and target[0].get("result")=="Failed" and any(n.get("nodeType")=="Failure Message" and "AB11R3 phase=" in n.get("name","") for n in walk(target[0].get("children",[]))),"No eligible synthetic failure diagnostic")
def export_gate_png(evidence,exported):
    # Reuse the project's proven Xcode 16.4 export-attachments manifest pattern. No
    # raw xcresult, automatic screenshots/videos, hierarchies or arbitrary names are shared.
    import zlib
    dest=Path(evidence); root=Path(exported).resolve();gate_visual_failure(dest)
    mf=root/"manifest.json";need(mf.is_file() and not mf.is_symlink() and mf.stat().st_size<=2*1024**2,"Invalid Xcode attachment manifest")
    def entries(x):
        if isinstance(x,list):
            for item in x:yield from entries(item)
        elif isinstance(x,dict):
            if "exportedFileName" in x:yield x
            for item in x.values():
                if isinstance(item,(dict,list)):yield from entries(item)
    hits=[n for n in entries(json.loads(mf.read_bytes())) if re.match(r"^AB11R3GateFailure(?:[^A-Za-z0-9]|$)",str(n.get("suggestedHumanReadableName","")))]
    need(len(hits)==1,"Missing or ambiguous app-scoped screenshot")
    n=hits[0]["exportedFileName"];need(isinstance(n,str) and re.fullmatch(r"[A-Za-z0-9_.-]+\.png",n,re.I) and ".." not in n,"External attachment file rejected")
    p=root/n;need(p.is_file() and not p.is_symlink() and p.resolve()==p and 24<=p.stat().st_size<=6*1024**2,"Invalid screenshot attachment")
    b=p.read_bytes();need(b[:8]==b"\x89PNG\r\n\x1a\n","Not a PNG")
    pos=8;kinds=[];w=h=0
    while pos<len(b):
        need(pos+12<=len(b),"Truncated PNG");size=struct.unpack_from(">I",b,pos)[0];typ=b[pos+4:pos+8];end=pos+8+size
        need(end+4<=len(b) and zlib.crc32(b[pos+4:end])==struct.unpack_from(">I",b,end)[0],"Damaged PNG chunk")
        if not kinds:
            need(typ==b"IHDR" and size==13,"Missing PNG header");w,h=struct.unpack_from(">II",b,pos+8)
        need(typ not in (b"eXIf",b"tEXt",b"zTXt",b"iTXt"),"Unapproved screenshot metadata")
        kinds.append(typ);pos=end+4
    need(kinds.count(b"IHDR")==kinds.count(b"IEND")==1 and kinds[-1]==b"IEND" and b"IDAT" in kinds and 300<=w<=1600 and w<h<=3200,"Unexpected PNG rendersize or content")
    image=dest/"AB11R3GateFailure.png";need(not image.exists(),"Prior screenshot not replaced")
    with image.open("xb") as f:f.write(b)
    dump(dest/"gate-failure-screenshot.json",{"synthetic":True,"physical_device":False,"test":FAILED_URI,"width":w,"height":h,"sha256":sha(b),"source":SOURCE,"wrapper":os.environ["GITHUB_SHA"]})

if __name__=="__main__":
    args=sys.argv[1:]
    if args==["authorize"]:authorize()
    elif len(args)==3 and args[0]=="receipt":dump(Path(args[2]),receipt(args[1]))
    elif len(args)==2 and args[0]=="cases":
        p=Path(args[1]); dump(p/"named-tests.json",cases(json.loads((p/"summary.json").read_bytes()),json.loads((p/"tree.json").read_bytes())))
    elif len(args)==2 and args[0]=="visual-failure":gate_visual_failure(args[1])
    elif len(args)==3 and args[0]=="export-gate-png":export_gate_png(*args[1:])
    elif len(args)==3 and args[0]=="sim-products":dump(Path(args[2]),sim_products(args[1]))
    elif len(args)==3 and args[0]=="settings":
        raw=Path(args[1]);dump(Path(args[2]),effective({n:json.loads((raw/(n+".json")).read_bytes()) for n in (APP,UNIT,UI)}))
    elif len(args)==3 and args[0]=="release-settings":dump(Path(args[2]),release_settings(json.loads(Path(args[1]).read_bytes())))
    elif len(args)==4 and args[0]=="package":package(*args[1:])
    else:raise SystemExit("Unsupported command for this lane")
