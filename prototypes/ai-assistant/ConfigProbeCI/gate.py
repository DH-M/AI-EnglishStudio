"""AI-02-only validation: no app secrets, remote writes, sign, upload or retries."""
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
BRANCH = "codex/ai02-config-probe-verify-r3"
HOST = "ab201f8b18e69eb4741ce1d3ebd9fe577c0d2fc2"
CODE = "4f0bc9b374c6f673f01d1a256664df7667f352ca"
WF = ".github/workflows/ai02-probe-r3-once.yml"
CI = "prototypes/ai-assistant/ConfigProbeCI/"
ALLOWED = {WF, *(CI+n for n in ("gate.py","native.sh","test_gate.py","README.md"))}
MARKER = "Verify frozen AI-02 configuration probe [ai02-r3-free-once]"
BUNDLE = "com.dhm.aienglishstudio.spike.ai08probe"
APP = "AI08ConfigProbe"
IPA = "AI08-ConfigProbe-unsigned.ipa"
RUNNER = "macos-15-intel"
def need(ok, reason):
    if not ok: raise ValueError(reason)
def git(*args):
    return subprocess.check_output(["git",*args]).decode().strip()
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
    need(git("rev-parse","HEAD")==commit and git("rev-parse",HOST+"^{commit}")==HOST and
         git("rev-parse",HOST+"^")=="407483137482ad261b718c6767aa9c5d5e500347" and git("rev-parse",HOST+"^^")=="878cd644462fc80f7d1f569c827068648c5d7c51" and git("rev-parse",HOST+"^^^")==CODE and git("show","-s","--format=%B",commit)==MARKER,
         "Unexpected source or frozen host")
    git("merge-base","--is-ancestor",HOST,commit)
    changes=git("diff","--name-status",HOST,commit,"--").splitlines()
    need(len(changes)==len(ALLOWED) and {l.removeprefix("A\t") for l in changes if l.startswith("A\t")}==ALLOWED,
         "Only the separate CI lane may differ from the frozen host")
def authorize():
    env=os.environ; commit=event_gate(json.loads(Path(env["GITHUB_EVENT_PATH"]).read_bytes()),env); scope(commit)
    class NoRedirect(urllib.request.HTTPRedirectHandler):
        def redirect_request(self,*args,**kwargs): return None
    opener=urllib.request.build_opener(NoRedirect())
    def get(path):
        req=urllib.request.Request("https://api.github.com/repos/"+REPO+path,headers={
            "Accept":"application/vnd.github+json","User-Agent":"ai02-probe-public-read-only",
            "Authorization":"Bearer "+env["AI02_REPO_TOKEN"],"X-GitHub-Api-Version":"2022-11-28"})
        with opener.open(req,timeout=20) as resp:
            data=resp.read(2*1024*1024+1); need(len(data)<=2*1024*1024,"Response limit")
            return json.loads(data)
    repo=get(""); rid=int(env["GITHUB_RUN_ID"]); run=get(f"/actions/runs/{rid}")
    need(repo["id"]==REPO_ID and repo["full_name"]==REPO and repo["owner"]["id"]==OWNER_ID and
         repo["visibility"]=="public" and repo["private"] is False and repo["default_branch"]!=BRANCH,"Live repository mismatch")
    branch=get("/git/ref/heads/"+BRANCH)
    need(branch["ref"]=="refs/heads/"+BRANCH and branch["object"]["sha"]==commit,"Remote branch moved")
    need(run["id"]==rid and run["path"]==WF and run["event"]=="push" and run["head_sha"]==commit and
         run["run_attempt"]==1 and run["actor"]["id"]==run["triggering_actor"]["id"]==OWNER_ID and
         run["head_branch"]==BRANCH and run["repository"]["id"]==run["head_repository"]["id"]==REPO_ID,"Invalid official run")
    inventory=get("/actions/workflows/"+str(run["workflow_id"])+"/runs?head_sha="+commit+"&event=push&per_page=100")
    need(inventory["total_count"]==1 and [v["id"] for v in inventory["workflow_runs"]]==[rid],"Duplicate or partial run inventory")
    print("Verified exact owner-created public source and run:",commit,rid)

EXPECTED = {"AI08DeepSeekTests/"+n for n in (
    "testManualCatalogThenExplicitMinimalQuestionAndRestart","testPrematureEndNonstopOrContentlessDoNotVerify",
    "testErrorClassificationNoRetryNoBalanceInferenceFrom429","testRevocationHaltsLateBytesAndNeverChoosesOtherAlias",
    "testKeyReplacementFailurePreservesOldKeyAndDeleteCleansOnlySelected","testUserStopsAfterFirstDeltaDespiteBufferedLateCompletion",
    "testOversizeContextAndCorruptMetadataFailClosed","testLateDeniedRequestCannotInvalidateCurrentDefaultOrCancelNewRequest",
    "testCommittedReplacementPendingCleanupIsDistinctFromFailedSave","testInvisibleOnlyDoesNotVerifyButPrintedCJKLatinAndEmojiDo",
    "testNetworkDropBeforeTextIsOfflineAfterTextIsInterrupted","testDiagnosticsDuringLearningDoNotTakeLeaseOrSendAnything",
    "testSSELimitsMalformedUTF8AndStopMustNotLosePriorUnicode")} | {"AI08ColdStartUITests/testSettingsReachableOnCleanInstallWithoutCredentials"}
def effective(raw_by_target):
    """Use Xcode's expanded settings, not only the XcodeGen input dictionary."""
    ids={APP:BUNDLE,APP+"Tests":BUNDLE+".tests",APP+"UITests":BUNDLE+".uitests"}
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
        if name==APP+"Tests":
            # Logic unit tests import the local package only. No app host or custom bundle loader.
            system_xctest=(host.startswith("/Applications/Xcode_16.4.app/Contents/Developer/") and
                           ".." not in Path(host).parts and Path(host).name=="xctest")
            need((not host or system_xctest) and (not loader or loader==host) and not s.get("TEST_TARGET_NAME"),
                 "Unit tests must not load a production application")
        if name==APP+"UITests":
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
    for n in (APP,APP+"Tests",APP+"UITests"):
        wrapper=n+(".app" if n==APP else ".xctest")
        paths=[p for p in root.rglob(n) if p.is_file() and p.parent.name==wrapper]
        need(paths,"Missing compiled simulator app/test binary: "+n)
        for p in paths:
            b=p.read_bytes(); x86_sim_binary(b)
            actual[p.relative_to(root).as_posix()]={"platform":"iphonesimulator","arch":"x86_64","sha256":sha(b)}
    return {"swiftpm_product":"AI08Core","swift_modules":{p.name:sha(p.read_bytes()) for p in modules},"binaries":actual}
def release_settings(raw):
    matches=[v["buildSettings"] for v in raw if v.get("target")==APP]
    need(len(matches)==1,"Missing Release app settings"); s=matches[0]
    need(s.get("PRODUCT_NAME")==APP and s.get("PRODUCT_BUNDLE_IDENTIFIER")==BUNDLE and s.get("CONFIGURATION")=="Release"
         and s.get("PLATFORM_NAME")=="iphoneos" and s.get("ARCHS","").split()==["arm64"]
         and s.get("CODE_SIGNING_ALLOWED")==s.get("CODE_SIGNING_REQUIRED")=="NO","Release must remain unsigned device arm64")
    return {k:s.get(k,"") for k in ("PRODUCT_NAME","PRODUCT_BUNDLE_IDENTIFIER","CONFIGURATION","PLATFORM_NAME","ARCHS",
                                    "ONLY_ACTIVE_ARCH","CODE_SIGNING_ALLOWED","CODE_SIGNING_REQUIRED")}
def cases(summary,tree):
    for k,want in [("totalTestCount",14),("passedTests",14),("failedTests",0),("skippedTests",0)]:
        need(type(summary.get(k)) is int and summary[k]==want,"Missing, skipped, failed or incomplete iOS tests")
    seen=set()
    def visit(n):
        if isinstance(n,list):
            for child in n: visit(child)
        elif isinstance(n,dict):
            if n.get("nodeType")=="Test Case":
                key="/".join(n["nodeIdentifier"].removesuffix("()").split("/")[-2:])
                need(n["result"]=="Passed" and key not in seen,"Duplicate or nonpassing XCTest"); seen.add(key)
            visit(n.get("children",[]))
    visit(tree["testNodes"]); need(seen==EXPECTED,"Exact 13+1 named iOS tests were not executed")
    return sorted(seen)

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
    need(receipt.get("ai02_commit")==CODE and receipt.get("host_commit")==HOST and receipt.get("host_mode")=="frozen"
         and len(receipt["inputs"])==13,"Wrong AI-02 or isolated host receipt")
    files={p.name:p for p in app.iterdir()}
    need(set(files) in ({APP,"Info.plist"},{APP,"Info.plist","PkgInfo"}) and
         all(stat.S_ISREG(p.lstat().st_mode) and p.stat().st_size<=64*1024**2 for p in files.values()),
         "Unapproved, signed or unexpected probe bundle contents")
    pl=plistlib.loads(files["Info.plist"].read_bytes())
    need(pl["CFBundleIdentifier"]==BUNDLE and pl["CFBundleExecutable"]==APP and pl["CFBundlePackageType"]=="APPL"
         and pl["DTPlatformName"]=="iphoneos" and pl["DTSDKName"]=="iphoneos18.5" and pl["DTXcodeBuild"]=="16F6"
         and pl["CFBundleSupportedPlatforms"]==["iPhoneOS"] and pl["MinimumOSVersion"]=="17.0" and
         pl["CFBundleVersion"]=="1" and pl["CFBundleShortVersionString"]=="0.1" and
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
        for n,p in sorted(files.items()): z.write(p,"Payload/"+APP+".app/"+n)
    with zipfile.ZipFile(temp) as z:
        need(z.testzip() is None and len(z.infolist())==len(entries) and
             {m.filename:sha(z.read(m)) for m in z.infolist()}==entries,"Packaged bytes differ from audited app")
        need(z.getinfo("Payload/"+APP+".app/"+APP).external_attr>>16 & 0o111,"IPA lost executable mode")
    digest=sha(temp.read_bytes()); size=temp.stat().st_size
    manifest={"schema":1,"probe_only":True,"signed":False,"device_tested":False,"provider_tested":False,
              "verify_sha":session["GITHUB_SHA"],"frozen_host_sha":HOST,"frozen_ai02_sha":CODE,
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
if __name__=="__main__":
    if sys.argv[1:]==["authorize"]: authorize()
    elif len(sys.argv)==4 and sys.argv[1]=="sim-products": dump(Path(sys.argv[3]),sim_products(sys.argv[2]))
    elif len(sys.argv)==4 and sys.argv[1]=="release-settings": dump(Path(sys.argv[3]),release_settings(json.loads(Path(sys.argv[2]).read_bytes())))
    elif len(sys.argv)==4 and sys.argv[1]=="settings":
        raw=Path(sys.argv[2]); dump(Path(sys.argv[3]),effective({n:json.loads((raw/(n+".json")).read_bytes()) for n in (APP,APP+"Tests",APP+"UITests")}))
    elif len(sys.argv)==3 and sys.argv[1]=="cases":
        p=Path(sys.argv[2]); dump(p/"named-tests.json",cases(json.loads((p/"summary.json").read_bytes()),json.loads((p/"tree.json").read_bytes())))
    elif len(sys.argv)==5 and sys.argv[1]=="package": package(*sys.argv[2:])
    else: raise SystemExit("Expected authorize / cases EVIDENCE / package APP EVIDENCE OUTPUT")
