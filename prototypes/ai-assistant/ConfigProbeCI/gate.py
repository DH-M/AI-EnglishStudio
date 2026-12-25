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
BRANCH = "codex/ai02-config-probe-verify"
HOST = "878cd644462fc80f7d1f569c827068648c5d7c51"
CODE = "4f0bc9b374c6f673f01d1a256664df7667f352ca"
WF = ".github/workflows/ai02-probe-once.yml"
CI = "prototypes/ai-assistant/ConfigProbeCI/"
ALLOWED = {WF, *(CI+n for n in ("gate.py","native.sh","test_gate.py","README.md"))}
MARKER = "Verify frozen AI-02 configuration probe [ai02-free-once]"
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
         git("rev-parse",HOST+"^")==CODE and git("show","-s","--format=%B",commit)==MARKER,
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
              "summary_sha256":sha((evidence/"summary.json").read_bytes()),"tree_sha256":sha((evidence/"tree.json").read_bytes())}
    dump(out/"manifest.json",manifest); temp.rename(out/IPA)
    print("Verified unsigned isolated IPA:",size,digest)
if __name__=="__main__":
    if sys.argv[1:]==["authorize"]: authorize()
    elif len(sys.argv)==3 and sys.argv[1]=="cases":
        p=Path(sys.argv[2]); dump(p/"named-tests.json",cases(json.loads((p/"summary.json").read_bytes()),json.loads((p/"tree.json").read_bytes())))
    elif len(sys.argv)==5 and sys.argv[1]=="package": package(*sys.argv[2:])
    else: raise SystemExit("Expected authorize / cases EVIDENCE / package APP EVIDENCE OUTPUT")
