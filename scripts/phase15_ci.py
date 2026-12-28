"""P4.3 manual, limited public simulator/GRDB lane; not a Full or device receipt."""
from __future__ import annotations

import datetime as dt
import io
import json
import os
from pathlib import Path
import re
import runpy
import stat
import subprocess
import sys
import tempfile
import uuid
import zipfile
import phase12_focused as legacy
from p42_build import (CONFIG, GithubAPI, MAX_RECORD, REPO, ROOT, SCREENSHOTS, WORKFLOW,
    VerificationError, evidence, gate_contract, list_all, parse_timestamp, repository_visibility,
    require, sha256, unique, utc_now, verify_steps)

BRANCH="codex/p43-offline-speaking"
REF="refs/heads/"+BRANCH
OWNER,OWNER_ID,REPO_ID,WF_ID="DH-M",62165304,1501670139,462336863
BASE="a56664cbb119d00ab17462bfcdcc0392cef16039"
FLOOR_HASH="f1a0510a494d957e084365244c869e9cd97781eab4423934a0258e4d3bdb88fd"
SCOPE_HASH="362ee38e085caf928a6bc6a3db5d40788ddb081b59187bdc8ba7abc731583e53"
SCHEMA="p43.offline-speaking.focused.v1"
RUNNER="macos-15-intel"
HOST_STEP="Verify speaking storage and migration fixtures"
STEPS=(*legacy.STEPS,HOST_STEP)
PRE=("Check out exact source","Check authorization, locks and resource inventory","Reject duplicate supplemental dispatch")
URL="test://com.apple.xcode/EnglishStudioSpike/"
UNVERIFIED=["Full iOS suite and Full screenshot inventory", "Full cross-process restart gate",
    "physical iPhone installation, genuine user upgrade, offline permissions, real microphone, interruptions and listening",
    "learner outcomes; no live AI provider request was tested"]


def title(mode): return "iOS "+mode+" \u00b7 "+BRANCH
def load(path): return json.loads(Path(path).read_bytes(),object_pairs_hook=unique)
def canonical(v): return json.dumps(v,sort_keys=True,separators=(",",":"),ensure_ascii=True).encode("ascii")
def pattern(expr,v): return isinstance(v,str) and re.fullmatch(expr,v) is not None
def good_sha(v): return pattern(r"[0-9a-f]{40}",v)
def good_digest(v): return pattern(r"[0-9a-f]{64}",v)
def tag(v): return pattern(r"sha256:[0-9a-f]{64}",v)
def unique_names(v):
    require(isinstance(v,list) and v and all(isinstance(x,str) for x in v) and len(set(v))==len(v),"empty or duplicate inventory")
    return v


def dispatch_mode(env,event):
    """Exact P4.3 branch only; never grant Quick, Full, Candidate or cross-branch proof."""
    repo=event.get("repository") or {};inp=event.get("inputs") or {}
    sha=env.get("GITHUB_SHA");mode=inp.get("build_mode")
    if not good_sha(sha) or mode not in ("focused","experience"):return None
    checks={"GITHUB_ACTIONS":"true","RUNNER_ENVIRONMENT":"github-hosted","RUNNER_ARCH":"X64",
        "GITHUB_REPOSITORY":REPO,"GITHUB_REPOSITORY_ID":str(REPO_ID),"GITHUB_REPOSITORY_OWNER_ID":str(OWNER_ID),
        "GITHUB_ACTOR_ID":str(OWNER_ID),"GITHUB_REF":REF,"GITHUB_WORKFLOW_REF":REPO+"/"+WORKFLOW+"@"+REF,
        "GITHUB_WORKFLOW_SHA":sha,"GITHUB_ACTOR":OWNER,"GITHUB_TRIGGERING_ACTOR":OWNER,
        "GITHUB_EVENT_NAME":"workflow_dispatch","GITHUB_RUN_ATTEMPT":"1"}
    if any(env.get(k)!=v for k,v in checks.items()):return None
    if (env.get("GITHUB_JOB"),env.get("RUNNER_OS")) not in (("preflight","Linux"),(mode,"macOS")):return None
    if (repository_visibility(repo)!="public" or repo.get("fork") is not False or
        (repo.get("owner") or {}).get("id")!=OWNER_ID or inp.get("expected_sha")!=sha or
        not (inp.get("confirm_free_quota") is True or inp.get("confirm_free_quota")=="true") or inp.get("mac_runner")!=RUNNER):return None
    selector=inp.get("verification_run_id","")
    if mode=="experience" and not pattern(r"reviewed-p43:[1-9][0-9]{0,19}",selector):return None
    if mode=="focused" and selector!="":return None
    return mode


def context(*allowed):
    evt=load(os.environ["GITHUB_EVENT_PATH"]);mode=dispatch_mode(os.environ,evt)
    require(mode and mode==os.environ.get("P42_BUILD_MODE") and
            (not allowed or (mode,os.environ["GITHUB_JOB"]) in allowed),"unauthorized phase15 context")
    require(subprocess.check_output(["git","rev-parse","HEAD"],cwd=ROOT,text=True).strip()==os.environ["GITHUB_SHA"]
            and pattern(r"[1-9][0-9]{0,19}",os.environ.get("GITHUB_RUN_ID")),"missing or wrong checkout/run identity")
    return mode,evt


def scope(doc=None):
    doc=doc if doc is not None else load(ROOT/"config/phase15-gates.json")
    require(sha256(canonical(doc))==SCOPE_HASH,"unreviewed phase15 acceptance scope")
    f=doc["preserve"]
    require(doc.get("schema")=="p43-gates.v1" and doc.get("baseline")==BASE and
            sha256(canonical(f))==FLOOR_HASH,"legacy Full/14 floor changed")
    ios=list(f["focused"]);host=list(f["host"]);shots=dict(f["focusedShots"])
    coverage={f"T{i:02d}":[] for i in range(1,29)}
    coverage["T24"]=list(f["focused"])
    for key,dst in (("newIOS",ios),("newHost",host)):
        rows=doc[key];require(isinstance(rows,list) and rows,"missing phase15 cases")
        for row in rows:
            name=row["name"]
            fmt=(r"(EnglishStudioSpikeTests|EnglishStudioShellUITests|CourseAssistantKitAcceptanceTests)/" if key=="newIOS" else "")+r"[A-Za-z]\w*/test[A-Za-z0-9_]+"
            require(pattern(fmt,name),"invalid case selector")
            dst.append(name)
            for t in unique_names(row["covers"]):
                require(t in coverage,"unknown T label")
                coverage[t].append(name)
            if "shots" in row:
                require(name.startswith("EnglishStudioShellUITests/") and
                        all(pattern(r"P43-[A-Za-z0-9-]+",n) for n in unique_names(row["shots"])),"wrong named screenshots")
                shots[name]=row["shots"]
    for name,ts in doc.get("affectedIOS",{}).items():
        require(name in f["ios"],"unknown old affected case")
        if name not in ios:ios.append(name)
        for t in unique_names(ts):
            require(t in coverage,"unknown affected T label");coverage[t].append(name)
    unique_names(ios);unique_names(host);unique_names([n for names in shots.values() for n in names])
    require(all(coverage.values()),"incomplete T01-T28 mapping")
    return {"ios":sorted(ios),"host":sorted(host),"shots":shots,"coverage":coverage,"floor":f,
            "scopeDigest":sha256(canonical(doc))}


def inventory(s):
    targets=load(ROOT/"config/course-ai-ios-targets.json")
    all_ios=[t+"/"+c for t,ls in targets.items() for c in unique_names(ls)]
    required=unique_names(load(ROOT/"config/p1-required-xctests.json"))
    host=unique_names(load(ROOT/"config/p2-required-host-tests.json"))
    require(sorted(x.split("/",1)[1] for x in all_ios)==sorted(required),"Full target ownership mismatch")
    require(set(s["floor"]["ios"])<=set(all_ios) and set(s["ios"])<=set(all_ios),"Full or selected iOS inventory lost")
    require(set(s["host"])==set(host) and set(s["floor"]["shots"])<=SCREENSHOTS,"host/screenshot inventory changed")
    require(set(legacy.CASES)==set(s["floor"]["focused"]) and
            {k:list(v) for k,v in legacy.SHOTS.items()}==s["floor"]["focusedShots"],"previous 26 cases or 12 images changed")
    return {"remainingIOSTests":sorted(set(all_ios)-set(s["ios"])),"hostTestsRun":s["host"],
            "fullScreenshotGateNotRun":sorted(SCREENSHOTS),"fullRestartGateVerified":False,"physicalDeviceAccepted":False}


def verify_ios(tree,summary,udid,s):
    expected=s["ios"];n=len(expected)
    def counts(obj):
        for k,v in [("passedTests",n),("failedTests",0),("skippedTests",0),("expectedFailures",0)]:
            require(type(obj.get(k)) is int and obj[k]==v,"invalid XCTest "+k)
    counts(summary)
    require(type(summary.get("totalTestCount")) is int and summary["totalTestCount"]==n and
            summary.get("result")=="Passed" and summary.get("testFailures")==[] and summary.get("expectedFailureCount",0)==0,
            "incomplete XCTest summary")
    cfg,ds=summary["devicesAndConfigurations"],tree["devices"]
    require(len(cfg)==len(ds)==1 and legacy.check_device(cfg[0]["device"])==legacy.check_device(ds[0])==udid.lower(),
            "wrong simulator identity")
    counts(cfg[0]);seen=[]
    def visit(node,target=None):
        if node.get("nodeType","").lower().endswith("test bundle"):target=node["name"]
        if node.get("nodeType")=="Test Case":
            case=str(target)+"/"+node["nodeIdentifier"].removesuffix("()")
            require(case in expected and node.get("nodeIdentifierURL")==URL+case and node.get("result")=="Passed",
                    "wrong native case target or result")
            seen.append(case)
        for child in node.get("children",[]):visit(child,target)
    for root in tree["testNodes"]:visit(root)
    require(sorted(seen)==expected,"missing or repeated native test")
    return sorted(seen)


def parse_process_witness(log):
    lines=[x for x in log.splitlines() if x.startswith("P43_CROSS_PROCESS_RECEIPT")]
    require(len(lines)==1,"missing or repeated cross-process witness")
    m=re.fullmatch(r"P43_CROSS_PROCESS_RECEIPT parent=([1-9][0-9]*) child=([1-9][0-9]*) childExit=73 checkpointRestored=true deletionRecovered=true legacyPreserved=true",lines[0])
    require(m is not None and m[1]!=m[2],"cross-process test did not report two distinct PIDs and validated recovery")
    return {"childExit":73,"distinctProcesses":True,"checkpointRestored":True,"deletionRecovered":True,"legacyPreserved":True}


def verify_host_files(out,s):
    """Check started and passed Darwin XCTest rows, not just a test count or exit code."""
    raw=(out/"grdb.log").read_bytes()
    verify=runpy.run_path(str(ROOT/"scripts/p2-host-tests.py"))["verify"]
    result=verify(raw.decode("utf8"),s["host"])
    require(canonical(load(out/"grdb-tests.json"))==canonical(result),"host result/log disagreement")
    pins=load(ROOT/"config/p1-approved-pins.json")["approved"]
    expected=[{"identity":p["identity"],"revision":p["revision"],"officialOrigin":True} for p in pins]
    require(canonical(load(out/"grdb-host-checkout.json"))==canonical(expected),"unverified SwiftPM host dependency")
    return {"passed":s["host"],"failed":0,"skipped":0,"logSha256":sha256(raw),"crossProcess":parse_process_witness(raw.decode("utf8"))}


def prepare(out):
    udid=(out/"simulator-id.txt").read_text().strip()
    require(str(uuid.UUID(udid))==udid.lower() and (out/"simulator-model.txt").read_text().strip()=="iPhone 12",
            "unexpected focused simulator")
    inv=json.loads(subprocess.check_output(["xcrun","simctl","list","devices","available","--json"],timeout=90))
    ds=inv["devices"].get("com.apple.CoreSimulator.SimRuntime.iOS-18-5",[])
    require(sum(d.get("udid")==udid and d.get("isAvailable") is True and d.get("name") in ("iPhone 12","P41 iPhone 12")
                for d in ds)==1,"selected iPhone 12/18.5 unavailable")
    legacy.wait_for_focused_boot(udid,out)


def images_for(out,s):
    entries=runpy.run_path(str(ROOT/"scripts/p42-snapshots.py"))["entries"]
    dest=out/"p43-shots";dest.mkdir()
    results={}
    for case,names in s["shots"].items():
        with tempfile.TemporaryDirectory(prefix="p43-attach-",dir=out.parent) as td:
            subprocess.run(["xcrun","xcresulttool","export","attachments","--path",str(out/"AppTests.xcresult"),
                            "--test-id",URL+case,"--output-path",td],check=True,timeout=120)
            manifest=load(Path(td)/"manifest.json")
            require(isinstance(manifest,list) and manifest,"empty screenshot export")
            for group in manifest:
                require(isinstance(group,dict) and group.get("testIdentifierURL",URL+case)==URL+case,
                        "screenshot belongs to another target/case")
            for e in entries(manifest):
                # Xcode appends an underscore/time/UUID to the assigned attachment name.
                label=str(e.get("suggestedHumanReadableName",""))
                for name in names:
                    if not re.match(re.escape(name)+r"(?:[_.]|$)",label):continue
                    fn=e["exportedFileName"]
                    require(isinstance(fn,str) and Path(fn).name==fn and name not in results,
                            "duplicate or ambiguous attachment")
                    path=Path(td)/fn
                    require(path.is_file() and not path.is_symlink() and 32<=path.stat().st_size<=12_000_000,
                            "bad screenshot file")
                    b=path.read_bytes();legacy.verify_png(b)
                    (dest/(name+".png")).write_bytes(b);results[name]={"case":case,"sha256":sha256(b)}
    validate_images(results,s)
    return results


def validate_images(images,s):
    required={name:case for case,names in s["shots"].items() for name in names}
    require(isinstance(images,dict) and set(images)==set(required),"wrong screenshot set")
    for name,case in required.items():
        row=images[name]
        require(set(row)=={"case","sha256"} and row["case"]==case and good_digest(row["sha256"]),
                "wrong screenshot association or digest")
    require(len({r["sha256"] for r in images.values()})==len(images),"reused screenshot across named states")


def dump(path,obj):
    with path.open("x",encoding="utf8") as f:
        json.dump(obj,f,ensure_ascii=True,sort_keys=True,indent=2);f.write("\n")


def receipt(s,sha,run,host,images,support,finished):
    return {"schema":SCHEMA,"mode":"focused","kind":"native-speaking-experience-validation",
            "repository":REPO,"repositoryId":REPO_ID,"ownerId":OWNER_ID,"visibility":"public","ref":REF,
            "workflow":WORKFLOW,"workflowId":WF_ID,"sha":sha,"runId":run,"attempt":1,"runner":RUNNER,
            "device":"iPhone 12 / iOS 18.5 Simulator","scopeDigest":s["scopeDigest"],
            "passed":s["ios"],"failed":0,"skipped":0,"host":host,"screenshots":images,"evidence":support,
            "fullVerified":False,"physicalDeviceAccepted":False,"notVerified":UNVERIFIED,"finishedAt":finished}


def check_receipt(row,s,sha,run,support):
    require(good_sha(sha) and type(run) is int and run>0 and type(support.get("id")) is int and support["id"]>0
            and tag(support.get("digest")) and set(support)=={"id","digest"},"invalid source/evidence identity")
    host=row["host"]
    require(good_digest(host.get("logSha256")) and canonical(host)==canonical(
            {"passed":s["host"],"failed":0,"skipped":0,"logSha256":host["logSha256"],
             "crossProcess":{"childExit":73,"distinctProcesses":True,"checkpointRestored":True,"deletionRecovered":True,"legacyPreserved":True}}),"host proof mismatch")
    validate_images(row["screenshots"],s);parse_timestamp(row["finishedAt"])
    expected=receipt(s,sha,run,host,row["screenshots"],support,row["finishedAt"])
    require(canonical(row)==canonical(expected),"not an exact same-SHA P4.3 scoped receipt")


def official_repository(api):
    repo=api.get("")
    require(repository_visibility(repo)=="public" and repo.get("fork") is False and
            (repo.get("owner") or {}).get("id")==OWNER_ID,"incorrect current public repo/owner")
    w=api.get("/actions/workflows/p42-ios.yml")
    require(w.get("id")==WF_ID and w.get("state")=="active" and w.get("path")==WORKFLOW,"workflow mismatch")


def artifact(a,run,sha,now):
    w=a.get("workflow_run") or {}
    require(w.get("id")==run and w.get("head_sha")==sha and w.get("head_branch")==BRANCH and
            w.get("repository_id")==w.get("head_repository_id")==REPO_ID and a.get("expired") is False and
            parse_timestamp(a["expires_at"])>now and type(a.get("size_in_bytes")) is int and a["size_in_bytes"]>0 and
            type(a.get("id")) is int and a["id"]>0 and tag(a.get("digest")),"invalid official artifact")


def verify_focused(api,s,sha,run_id,now=None):
    now=now or dt.datetime.now(dt.timezone.utc)
    require(good_sha(sha) and type(run_id) is int and run_id>0,"bad requested proof identity")
    official_repository(api)
    run=api.get(f"/actions/runs/{run_id}")
    require(run.get("id")==run_id and run.get("workflow_id")==WF_ID and run.get("event")=="workflow_dispatch" and
            run.get("head_branch")==BRANCH and run.get("head_sha")==sha and run.get("path") in (WORKFLOW,WORKFLOW+"@"+REF) and
            run.get("display_title")==title("focused") and run.get("run_attempt")==1 and
            run.get("status")=="completed" and run.get("conclusion")=="success","invalid P4.3 workflow dispatch")
    for k in ("actor","triggering_actor"):
        a=run.get(k) or {};require(a.get("id")==OWNER_ID and a.get("login")==OWNER,"foreign run actor")
    for k in ("repository","head_repository"):
        repo=run.get(k) or {};require(repo.get("full_name")==REPO and repo.get("id")==REPO_ID,"foreign run repository")
    jobs=list_all(api,f"/actions/runs/{run_id}/attempts/1/jobs?per_page=100","jobs")
    verify_steps(jobs,"Preflight",PRE,"ubuntu-24.04")
    verify_steps(jobs,"Focused Regression",STEPS,RUNNER)
    arts=list_all(api,f"/actions/runs/{run_id}/artifacts?per_page=100","artifacts")
    def get(kind):
        rows=[a for a in arts if a.get("name")==f"p43-focused-{kind}-{run_id}-1"]
        require(len(rows)==1,"missing or duplicate "+kind);a=rows[0];artifact(a,run_id,sha,now);return a
    rec,ev=get("receipt"),get("evidence")
    require(rec["id"]!=ev["id"] and rec["size_in_bytes"]<=MAX_RECORD,"bad scoped receipt size or association")
    data=api.download(rec["id"])
    require(len(data)==rec["size_in_bytes"] and "sha256:"+sha256(data)==rec["digest"],"official receipt ZIP digest mismatch")
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        rows=z.infolist();require(len(rows)==1,"bad scoped receipt ZIP member count");i=rows[0]
        require(i.filename=="focused.json" and not i.flag_bits&1 and stat.S_IFMT(i.external_attr>>16) in (0,stat.S_IFREG)
                and 0<i.file_size<=MAX_RECORD,"bad scoped receipt ZIP member")
        row=json.loads(z.read(i),object_pairs_hook=unique)
    support={"id":ev["id"],"digest":ev["digest"]}
    check_receipt(row,s,sha,run_id,support)
    require(parse_timestamp(run["created_at"])<=parse_timestamp(row["finishedAt"])<=parse_timestamp(run["updated_at"])
            <=now+dt.timedelta(minutes=5),"receipt timestamp is outside official run")
    return {"scopeSchema":SCHEMA,"mode":"focused","sha":sha,"runId":run_id,"runAttempt":1,"runner":RUNNER,"ref":REF,
            "scopeDigest":s["scopeDigest"],"receiptId":rec["id"],"receiptDigest":rec["digest"],"evidence":support,
            "cases":s["ios"],"host":row["host"],"screenshots":row["screenshots"],"notVerified":UNVERIFIED}


def api_client():return GithubAPI(os.environ.get("GH_TOKEN"))


def verify_experience(s):
    _,evt=context(("experience","preflight"),("experience","experience"))
    run_id=int(evt["inputs"]["verification_run_id"].split(":")[1]);sha=os.environ["GITHUB_SHA"]
    require(run_id<int(os.environ["GITHUB_RUN_ID"]),"proof does not precede packaging job")
    return verify_focused(api_client(),s,sha,run_id)


def no_duplicate(api,mode,sha,run):
    require(mode in ("focused","experience") and good_sha(sha),"bad duplicate guard request")
    rows=list_all(api,"/actions/workflows/p42-ios.yml/runs?head_sha="+sha+"&event=workflow_dispatch&per_page=100","workflow_runs")
    require(not any(r.get("id")!=run and r.get("head_sha")==sha and r.get("head_branch")==BRANCH and
                    r.get("display_title")==title(mode) and (r.get("conclusion")=="success" or r.get("status")!="completed")
                    for r in rows),"same SHA/mode succeeded or is active; no duplicate or cancellation")


def diagnostics(out,s):
    # Do not reset/retry; incomplete or empty xcresults never produce a positive record.
    bundle=out/"AppTests.xcresult"
    if not bundle.is_dir():return
    for suffix,args in [("summary",["summary"]),("tree",["tests"])]+[
            ("actions-"+c.split("/")[-1],["activities","--test-id",URL+c]) for c in s["shots"]]:
        try:
            p=subprocess.run(["xcrun","xcresulttool","get","test-results",*args,"--path",str(bundle)],
                             capture_output=True,timeout=18)
            if p.returncode==0 and p.stdout:(out/("failed-"+suffix+".json")).write_bytes(p.stdout)
        except (OSError,subprocess.TimeoutExpired):pass


def main(action):
    s=scope(); inventory(s)
    if action=="authorize":
        context();official_repository(api_client());gate_contract();return
    if action=="verify-experience":
        verify_experience(s);return
    if action=="no-duplicate":
        mode,_=context(("focused","preflight"),("experience","preflight"))
        no_duplicate(api_client(),mode,os.environ["GITHUB_SHA"],int(os.environ["GITHUB_RUN_ID"]));return
    context(("focused","focused"));out=evidence()
    if action=="prepare":prepare(out)
    elif action=="count":print(len(s["ios"]))
    elif action=="selectors":print("\n".join(s["ios"]))
    elif action=="host":
        subprocess.run(["bash","scripts/ci-p0-ios.sh","data"],cwd=ROOT,check=True)
        dump(out/"p43-host.json",verify_host_files(out,s))
    elif action=="inspect":
        udid=(out/"simulator-id.txt").read_text().strip()
        passed=verify_ios(load(out/"focused-tree.json"),load(out/"focused-summary.json"),udid,s)
        host=verify_host_files(out,s)
        require(canonical(host)==canonical(load(out/"p43-host.json")),"host evidence changed")
        dump(out/"p43-result.json",{"cases":passed,"host":host,"screenshots":images_for(out,s)})
    elif action=="record":
        row=load(out/"p43-result.json");require(row["cases"]==s["ios"],"missing inspected cases")
        host=verify_host_files(out,s);require(canonical(row["host"])==canonical(host),"inspected host changed")
        for name,val in row["screenshots"].items():
            require(pattern(r"[A-Za-z0-9-]+",name) and sha256((out/"p43-shots"/(name+".png")).read_bytes())==val["sha256"],
                    "inspected image changed")
        support={"id":int(os.environ["FOCUSED_EVIDENCE_ID"]),"digest":"sha256:"+os.environ["FOCUSED_EVIDENCE_DIGEST"].removeprefix("sha256:")}
        sha=os.environ["GITHUB_SHA"];r=int(os.environ["GITHUB_RUN_ID"])
        rec=receipt(s,sha,r,host,row["screenshots"],support,utc_now());check_receipt(rec,s,sha,r,support)
        dest=out.parent/"p43-focused-receipt";dest.mkdir();dump(dest/"focused.json",rec)
    elif action=="diagnostics":diagnostics(out,s)
    else:raise VerificationError("unknown phase15 operation")


if __name__=="__main__":
    try:main(sys.argv[1])
    except (OSError,ValueError,KeyError,IndexError,TypeError,AttributeError,VerificationError,zipfile.BadZipFile,subprocess.SubprocessError) as exc:
        print(str(exc) if isinstance(exc,VerificationError) else type(exc).__name__,file=sys.stderr);sys.exit(1)
