"""Exact, manual Phase 12 regression scope. Never a Full record or release authorization."""
import datetime as dt
import errno
import select
import io
import json
import os
from pathlib import Path
import re
import runpy
import subprocess
import sys
import tempfile
import time
import uuid
import zipfile
import zlib

from p42_build import (BRANCH, CONFIG, GithubAPI, MAX_RECORD, REPO, ROOT, WORKFLOW, VerificationError,
                       context, evidence, gate_contract, list_all, parse_timestamp, read_json, require, sha256, unique,
                       utc_now, verify_steps, repository_visibility)

RUNNER = "macos-15-intel"
SMOKE = "EnglishStudioSpikeTests/LaunchProbeTests/testSpikeEntryLoadsInNativeAppHost"
JADE = "EnglishStudioShellUITests/CourseAIJourneyUITests/testJadeDockThreeFormsKeepCourseNavigationReachable"
SWITCH = "EnglishStudioShellUITests/P42PrototypeUITests/testListeningAssistanceAndTapPlacementPersistAcrossRelaunch"
KEYBOARD = "EnglishStudioShellUITests/CourseAIJourneyUITests/testConfiguredKeyboardAndLongReply"
LARGE = "EnglishStudioShellUITests/CourseAIJourneyUITests/testConfiguredLargeVoiceSwitchAndReopen"
RESTRICTED = "EnglishStudioShellUITests/CourseAIJourneyUITests/testConfiguredRestrictedListeningHelp"
LIFECYCLE = "EnglishStudioSpikeTests/CourseAIEndToEndTests/testDockPermissionInactiveBackgroundAndFreshReopen"
SESSION = "EnglishStudioSpikeTests/CourseAIEndToEndTests/testDockCollapseAndRetargetPreserveSessionWithoutSendingOldContext"
PACKAGE = (
    "AI08KnowledgeTests/testEndToEndSameModelExtractionWritesOnlyValidatedCardsAndTrueStatus",
    "AI08SessionTests/testDeniedCancelledAndStaleHelpNeverBecomeRenderableOrRecorded",
    "AI08SessionTests/testRevokedExtractionConsentSurvivesReopenManualAndExpiryWithoutCall",
    "CourseVoice12Tests/testApprovedHumanContextMatchesPreviewAndCannotLeakIDsAfterWithdrawalOrRestriction",
    "CourseVoice12Tests/testClearExitStopsOnceAndDiscussionOfCommandIsAnOrdinaryQuestion",
    "CourseVoice12Tests/testCoursePlaybackAndRecordingHaveIndependentPriorityAndRejectCapturedAudio",
    "CourseVoice12Tests/testEarlySystemFinalPreservesThinkingPauseAndAppendsFollowingSegment",
    "CourseVoice12Tests/testLocalLanguageFailureKeepsTextAvailable",
    "CourseVoice12Tests/testMissingReferenceAndRestrictedPageCannotReuseOldAnswerOrLateSpeech",
    "CourseVoice12Tests/testModeSwitchAndCancelIgnoreStaleSpeechAndLateProviderCompletion",
    "CourseVoice12Tests/testNoGrantNoDevicePermissionAndLatePermissionCannotStartAfterBackground",
    "CourseVoice12Tests/testNoisePartialAndLowConfidenceNeverSendOrSilentlyEnd",
    "CourseVoice12Tests/testPermissionDeniedLeavesDeviceSilentAndTextStillUsesOriginalEngine",
    "CourseVoice12Tests/testRestrictedStrategyReadSwitchAndLateCancellation",
    "CourseVoice12Tests/testRevokingModelOrSendingConsentNeverAllowsAutoResume",
    "CourseVoice12Tests/testSynthesisCancellationAndAudioInterruptionRequireExplicitRecovery",
    "CourseVoice12Tests/testTwoHandsFreeTurnsWaitForCompletedReplyThenSpeechFinishBeforeMicRearms",
    "CourseVoice12Tests/testWaitAndAmbiguousExitStayLocalUntilExplicitContinueOrEnd",
)
CASES = (SMOKE, JADE, SWITCH, KEYBOARD, LARGE, RESTRICTED, LIFECYCLE, SESSION,
         *("CourseAssistantKitAcceptanceTests/"+case for case in PACKAGE))
SHOTS = {JADE: ("Course12-JadeOrb", "Course12-Compact", "Course12-Expanded"),
         KEYBOARD: ("Dock14-Keyboard","Dock14-LongReply","Dock14-Dismissed"),
         LARGE: ("Dock14-LargeKeyboard","Dock14-Reopened"),
         RESTRICTED: ("Dock14-Restricted",),
         SWITCH: ("Focused-Reward-On", "Focused-Reward-Off", "Focused-Reward-AfterRelaunch")}
SCHEMA = "course-ai.focused.v2"
UNVERIFIED = ["Full 264-case iOS suite", "59 SwiftPM/GRDB host tests", "27-image Full visual inventory",
              "Full cross-process restart gate", "remaining course and voice regression",
              "physical device installation, permissions, live conversation and provider requests"]
STEPS = ("Check out exact source", "Check authorization and toolchain", "Generate and validate project",
         "Resolve pinned dependencies", "Run fixed native regression scope", "Upload focused evidence",
         "Publish scoped receipt", "Upload focused receipt")


def focused_context():
    mode, _ = context()
    require(mode == "focused" and os.environ["GITHUB_JOB"] == "focused", "focused hosted Mac only")


def check_inventory():
    require(len(CASES)==len(set(CASES))==26 and set(SHOTS)=={JADE, SWITCH, KEYBOARD, LARGE, RESTRICTED}
            and len({s for names in SHOTS.values() for s in names})==12, "incomplete focused scope")
    inventory = read_json(ROOT / "config/course-ai-ios-targets.json")
    for case in CASES:
        target, ident = case.split("/", 1)
        require(inventory[target].count(ident) == 1, "fixed case missing from original Full inventory")


def unverified_inventory():
    """Exact original cases omitted from this simulator-only scope, for the delivered experience manifest."""
    gates=gate_contract()
    targets=read_json(ROOT/"config/course-ai-ios-targets.json")
    all_ios={target+"/"+case for target,names in targets.items() for case in names}
    require(set(CASES)<=all_ios,"focused names no longer in Full")
    return {"remainingIOSTests":sorted(all_ios-set(CASES)),"macOSSwiftPMHostTestsNotRun":gates["host"],
            "fullScreenshotGateNotRun":gates["screenshots"],"fullRestartGateVerified":False,
            "physicalDeviceAccepted":False}


def check_device(row):
    require(isinstance(row, dict) and row.get("modelName") == "iPhone 12"
            and row.get("platform") == "iOS Simulator" and row.get("osVersion") == "18.5"
            and row.get("architecture") == "x86_64", "unexpected focused simulator identity")
    return str(uuid.UUID(row["deviceId"])).lower()


def verify_cases(tree, summary, udid):
    check_inventory()
    expected = len(CASES)
    counts=("passedTests","totalTestCount","skippedTests","failedTests","expectedFailures")
    require(all(type(summary.get(k)) is int for k in counts),"missing or invalid exact counts")
    require(summary.get("result") == "Passed" and summary.get("testFailures") == []
            and summary.get("totalTestCount") == summary.get("passedTests") == expected
            and all(summary.get(k) == 0 for k in ("skippedTests","expectedFailures","failedTests"))
            and summary.get("expectedFailureCount",0) == 0, "incomplete focused XCTest summary")
    devices = tree.get("devices", [])
    cfg = summary.get("devicesAndConfigurations", [])
    require(len(devices) == len(cfg) == 1 and check_device(devices[0]) == check_device(cfg[0]["device"]) == udid.lower(),
            "focused summary/tree not from the selected simulator")
    ck=cfg[0]
    require(ck.get("passedTests")==expected and all(ck.get(k)==0 for k in ("skippedTests","failedTests","expectedFailures")),
            "inconsistent single-device summary")
    found = []
    def visit(node, target=None):
        kind = node.get("nodeType", "")
        if kind.lower().endswith("test bundle"):
            target = node.get("name")
        if kind == "Test Case":
            ident = node["nodeIdentifier"].removesuffix("()")
            name = str(target) + "/" + ident
            require(name in CASES and node.get("result") == "Passed" and
                    node.get("nodeIdentifierURL") == "test://com.apple.xcode/EnglishStudioSpike/" + name,
                    "wrong target/function, unpassed or unexpected case")
            found.append(name)
        for child in node.get("children",[]): visit(child, target)
    for n in tree["testNodes"]: visit(n)
    require(sorted(found) == sorted(CASES), "focused exact case set or multiplicity mismatch")
    return sorted(found)


def verify_png(data):
    require(data.startswith(b"\x89PNG\r\n\x1a\n") and data[8:16]==b"\0\0\0\rIHDR"
            and int.from_bytes(data[16:20],"big")==1170 and int.from_bytes(data[20:24],"big")==2532,
            "expected iPhone 12 portrait PNG")
    offset=8;has_image=False
    while offset+12<=len(data):
        length=int.from_bytes(data[offset:offset+4],"big");end=offset+length+12;kind=data[offset+4:offset+8]
        require(end<=len(data) and zlib.crc32(data[offset+4:end-4])==int.from_bytes(data[end-4:end],"big"),
                "truncated PNG or bad CRC")
        if kind==b"IDAT" and length: has_image=True
        if kind==b"IEND":
            require(length==0 and end==len(data) and has_image,"incomplete PNG");return
        offset=end
    raise VerificationError("missing PNG terminator")


def diagnostics():
    """Recovery only of artifacts, never of test status. No rerun, boot, reset or local device."""
    focused_context();out=evidence();bundle=out/"AppTests.xcresult"
    if not bundle.is_dir(): return
    for suffix,args in [("summary",["summary"]),("tree",["tests"])]+[
            ("actions-"+c.split("/")[-1],["activities","--test-id","test://com.apple.xcode/EnglishStudioSpike/"+c])
            for c in (JADE,SWITCH)]:
        try:
            result=subprocess.run(["xcrun","xcresulttool","get","test-results",*args,"--path",str(bundle)],
                                  stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,timeout=25)
            if result.returncode==0 and result.stdout:
                (out/("failed-"+suffix+".json")).write_bytes(result.stdout)
        except (OSError,subprocess.TimeoutExpired):
            pass  # Preserve original xcresult/log and already-red job, even if result bundle is incomplete.


def inspect():
    focused_context()
    out = evidence()
    passed = verify_cases(read_json(out/"focused-tree.json"),read_json(out/"focused-summary.json"),
                          (out/"simulator-id.txt").read_text().strip())
    # Scope export by the exact test as well as matching the name. All attachments
    # (including diagnostic video and action history) remain in original xcresult.
    helpers = runpy.run_path(str(ROOT/"scripts/p42-snapshots.py"))
    directory = out/"focused-shots"; directory.mkdir()
    hashes = {}
    for case, names in SHOTS.items():
        with tempfile.TemporaryDirectory(prefix="focused-attachments-",dir=out.parent) as tmp:
            subprocess.run(["xcrun","xcresulttool","export","attachments","--path",str(out/"AppTests.xcresult"),
                            "--test-id","test://com.apple.xcode/EnglishStudioSpike/" + case, "--output-path",tmp],check=True)
            exported=read_json(Path(tmp)/"manifest.json")
            require(isinstance(exported,list) and exported,"missing per-test attachment manifest")
            for group in exported:
                require(isinstance(group,dict) and
                        ("testIdentifierURL" not in group or group["testIdentifierURL"]=="test://com.apple.xcode/EnglishStudioSpike/"+case),
                        "attachments are associated with another native test")
            for entry in helpers["entries"](exported):
                label = str(entry.get("suggestedHumanReadableName",""))
                for name in names:
                    if not re.match(re.escape(name)+r"(?:[^A-Za-z0-9]|$)",label): continue
                    fn=entry["exportedFileName"]
                    require(isinstance(fn,str) and Path(fn).name==fn and name not in hashes,"ambiguous focused attachment")
                    file=Path(tmp)/fn
                    require(file.is_file() and not file.is_symlink() and 24 <= file.stat().st_size <= 12_000_000,
                            "invalid focused image file")
                    data=file.read_bytes()
                    verify_png(data)
                    (directory/(name+".png")).write_bytes(data)
                    hashes[name]={"case":case,"sha256":sha256(data)}
    require(set(hashes)=={n for names in SHOTS.values() for n in names},"scoped screenshot missing")
    (out/"focused-result.json").write_text(json.dumps({"cases":passed,"screenshots":hashes},indent=2)+"\n","utf8")


def receipt(result,sha,run,support):
    return {"schema":SCHEMA,"mode":"focused","kind":"limited-simulator-regression","fullVerified":False,
            "sha":sha,"runId":run,"attempt":1,"repository":REPO,"repositoryId":CONFIG["repositoryId"],
            "workflow":WORKFLOW,"ref":CONFIG["candidateRef"],"runner":RUNNER,"device":"iPhone 12 / iOS 18.5 Simulator",
            "passed":result["cases"],"screenshots":result["screenshots"],"failed":0,"skipped":0,
            "evidence":support,"notVerified":UNVERIFIED,"finishedAt":utc_now()}


def check_receipt(row,sha,run,support):
    check_inventory()
    require(re.fullmatch("[0-9a-f]{40}",sha) and type(run) is int and run>0,"invalid requested source/run")
    ref=receipt({"cases":sorted(CASES),"screenshots":{}},sha,run,support)
    for key in ("screenshots","finishedAt"): del ref[key]
    require(isinstance(row,dict) and set(row)==set(ref)|{"screenshots","finishedAt"} and
            all(row[k]==v for k,v in ref.items()),"not an exact same-SHA focused receipt")
    images=row["screenshots"]
    require(isinstance(images,dict) and set(images)=={n for ns in SHOTS.values() for n in ns},"wrong focused screenshots")
    for case,ns in SHOTS.items():
        for n in ns:
            image=images[n]
            require(set(image)=={"case","sha256"} and image["case"]==case and re.fullmatch("[0-9a-f]{64}",image["sha256"]),
                    "screenshot provenance mismatch")
    require(len({img["sha256"] for img in images.values()})==len(images),"focused evidence reused across different states")
    parse_timestamp(row["finishedAt"])


def check_artifact(item,run,sha,now):
    assoc=item.get("workflow_run") or {}
    require(assoc.get("id")==run and assoc.get("head_sha")==sha and assoc.get("repository_id")==
            assoc.get("head_repository_id")==CONFIG["repositoryId"] and assoc.get("head_branch")==BRANCH and
            item.get("expired") is False and parse_timestamp(item["expires_at"])>now and
            type(item.get("id")) is int and item["id"]>0 and type(item.get("size_in_bytes")) is int and
            item["size_in_bytes"]>0 and re.fullmatch("sha256:[a-f0-9]{64}",str(item.get("digest"))),"invalid official artifact")


def verify_focused(api,sha,run_id,now=None):
    now=now or dt.datetime.now(dt.timezone.utc)
    require(re.fullmatch("[a-f0-9]{40}",sha) and type(run_id) is int and run_id>0,"bad proof selector")
    repo=api.get("")
    require(repository_visibility(repo)=="public" and repo.get("fork") is False
            and repo.get("owner",{}).get("id")==62165304,"wrong public repository")
    wf=api.get("/actions/workflows/p42-ios.yml")
    require(wf.get("id")==462336863 and wf.get("path")==WORKFLOW and wf.get("state")=="active","wrong workflow")
    run=api.get(f"/actions/runs/{run_id}")
    require(run.get("id")==run_id and run.get("workflow_id")==wf["id"] and run.get("event")=="workflow_dispatch" and
            run.get("path") in (WORKFLOW,WORKFLOW+"@"+CONFIG["candidateRef"]) and run.get("head_sha")==sha and
            run.get("head_branch")==BRANCH and run.get("display_title")=="iOS focused · "+BRANCH and
            run.get("run_attempt")==1 and run.get("status")=="completed" and run.get("conclusion")=="success",
            "not an exact successful focused workflow dispatch")
    for k in ("actor","triggering_actor"):
        require((run.get(k) or {}).get("id")==62165304 and (run.get(k) or {}).get("login")=="DH-M","wrong proof actor")
    for k in ("repository","head_repository"):
        require((run.get(k) or {}).get("id")==CONFIG["repositoryId"] and (run.get(k) or {}).get("full_name")==REPO,"wrong source repository")
    jobs=list_all(api,f"/actions/runs/{run_id}/attempts/1/jobs?per_page=100","jobs")
    verify_steps(jobs,"Preflight",("Check out exact source","Check authorization, locks and resource inventory","Reject duplicate supplemental dispatch"),"ubuntu-24.04")
    verify_steps(jobs,"Focused Regression",STEPS,RUNNER)
    arts=list_all(api,f"/actions/runs/{run_id}/artifacts?per_page=100","artifacts")
    def artifact(kind):
        matches=[a for a in arts if a.get("name")==f"course-ai-focused-{kind}-{run_id}-1"]
        require(len(matches)==1,"missing/duplicate focused artifact")
        check_artifact(matches[0],run_id,sha,now);return matches[0]
    proof=artifact("receipt");ev=artifact("evidence")
    require(proof["id"]!=ev["id"] and proof["size_in_bytes"]<=MAX_RECORD,"invalid receipt size or evidence ID")
    data=api.download(proof["id"])
    require(len(data)==proof["size_in_bytes"] and "sha256:"+sha256(data)==proof["digest"],"wrong official receipt bytes")
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        rows=z.infolist()
        require(len(rows)==1 and rows[0].filename=="focused.json" and not rows[0].flag_bits&1 and 0<rows[0].file_size<=MAX_RECORD,
                "wrong focused ZIP layout")
        rec=json.loads(z.read(rows[0]),object_pairs_hook=unique)
    support={"id":ev["id"],"digest":ev["digest"]};check_receipt(rec,sha,run_id,support)
    require(parse_timestamp(run["created_at"])<=parse_timestamp(rec["finishedAt"])<=parse_timestamp(run["updated_at"])<=now+dt.timedelta(minutes=5),
            "unbound proof time")
    return {"scopeSchema":SCHEMA,"screenshots":rec["screenshots"],"mode":"focused","runId":run_id,"runAttempt":1,"sha":sha,"runner":RUNNER,"receiptId":proof["id"],
            "receiptDigest":proof["digest"],"evidence":support,"cases":sorted(CASES),"notVerified":UNVERIFIED}


def verify_experience():
    mode,event=context()
    require(mode=="experience" and os.environ["GITHUB_JOB"] in ("preflight","experience"),"experience dispatch only")
    # p42_mode checks this owner's distinct post-review input; do not accept a bare Full ID.
    run=int(event["inputs"]["verification_run_id"].removeprefix("reviewed-focused:"))
    return verify_focused(GithubAPI(os.environ.get("GH_TOKEN")),os.environ["GITHUB_SHA"],run)


def no_duplicate(api,mode,sha,run):
    require(mode in ("focused","experience"),"unexpected supplemental mode")
    rows=list_all(api,"/actions/workflows/p42-ios.yml/runs?head_sha="+sha+"&event=workflow_dispatch&per_page=100","workflow_runs")
    prior=[r for r in rows if r.get("id")!=run and r.get("head_sha")==sha and r.get("head_branch")==BRANCH
           and r.get("display_title")=="iOS "+mode+" · "+BRANCH and
           (r.get("conclusion")=="success" or r.get("status")!="completed")]
    require(not prior,"active or successful same-SHA/mode already exists; inspect and reuse, do not redispatch")


# Only the focused simulator bootstrap gets a conditional migration grace period.
# The surrounding 38-minute native step and 55-minute job stay unchanged.
BOOT_NORMAL, BOOT_STALE, BOOT_HARD = 240, 90, 420


def migration_progress(log):
    """Return the latest *new* Apple migration/plugin or later phase, never a heartbeat."""
    stamp = phase = progress = None
    highest_phase = -1
    plugins = set()
    for line in log.splitlines(keepends=True):
        if not line.endswith("\n"): continue  # Do not count an incompletely written plugin ID.
        m = re.match(r"^\[([\d-]+ [\d:]+ [+-]\d{4})\] Status=(\d+), isTerminal=(YES|NO),", line)
        if m:
            stamp = dt.datetime.strptime(m[1], "%Y-%m-%d %H:%M:%S %z").timestamp()
            phase = int(m[2])
            if m[3] != "NO" or phase < highest_phase: return None
            if phase in (3, 4) and len(plugins) >= 2 and phase > highest_phase:
                progress = stamp
            highest_phase = phase
        elif phase == 2:
            plugin = re.fullmatch(r"\s*Reason:Running plugin (com\.apple\.[\w.-]+)(?: \([^\r\n]*\))?\s*", line)
            if plugin and plugin[1] not in plugins:
                plugins.add(plugin[1])
                if len(plugins) >= 2:
                    progress = stamp
    return progress if phase in (2, 3, 4) else None


def wait_boot_output(proc, reader, log, timeout):
    # Drain a TTY continuously so libc's block buffering cannot hide new migration
    # stages at the deadline. A closed TTY is not a successful boot: wait for simctl.
    until = time.monotonic() + timeout
    while True:
        left = until - time.monotonic()
        if left <= 0:
            return proc.wait(timeout=0)
        if select.select([reader], [], [], min(left, 1))[0]:
            try:
                data = reader.read(16384)
            except OSError as exc:
                if exc.errno != errno.EIO: raise
                data = b""  # macOS/BSD may signal TTY hangup this way instead of EOF.
            if not data:
                return proc.wait(timeout=max(0, until - time.monotonic()))
            log.write(data)
            require(log.tell() <= 2 * 1024 * 1024, "unexpected simulator boot log size")
        elif proc.poll() is not None:
            return proc.returncode


def wait_for_focused_boot(udid, out):
    """One bootstatus process. Fail closed without recent progress or at the absolute limit."""
    path = out / "focused-bootstatus.log"
    cmd = ["xcrun", "simctl", "bootstatus", udid, "-b"]
    start = time.monotonic()
    # Only this macOS-only path needs POSIX PTYs; Windows can still import/run all guards.
    master, slave = os.openpty()
    with os.fdopen(master, "rb", buffering=0) as reader, os.fdopen(slave, "wb", buffering=0) as tty, \
            path.open("wb", buffering=0) as log, subprocess.Popen(cmd, stdout=tty, stderr=subprocess.STDOUT) as proc:
        tty.close()  # Keep only the child writer: true EOF/hangup becomes observable.
        try:
            limit = BOOT_NORMAL
            while True:
                try:
                    rc = wait_boot_output(proc, reader, log, max(0, start + limit - time.monotonic()))
                except subprocess.TimeoutExpired:
                    elapsed = time.monotonic() - start
                    if elapsed >= BOOT_HARD:
                        raise VerificationError("simulator boot hard limit reached; see focused-bootstatus.log")
                    # simctl's source timestamp, not the time delayed/buffered output was delivered.
                    require(path.stat().st_size <= 2 * 1024 * 1024, "unexpected simulator boot log size")
                    last = migration_progress(path.read_text(encoding="utf-8", errors="replace"))
                    age = time.time() - last if last is not None else None
                    require(age is not None and 0 <= age < BOOT_STALE,
                            "no recent distinct simulator migration progress; see focused-bootstatus.log")
                    limit = min(BOOT_HARD, elapsed + BOOT_STALE - age)
                    print(f"Focused boot: migration progressed; still waiting on the same device "
                          f"(elapsed {elapsed:.0f}s, deadline {limit:.0f}s).", flush=True)
                    continue
                require(rc == 0, f"simctl bootstatus exited {rc}; see focused-bootstatus.log")
                print("Focused simulator ready: simctl bootstatus exited 0.", flush=True)
                return
        finally:
            if proc.poll() is None:
                proc.kill()  # Stop the monitor, not the simulator; preserve the original failure evidence.
                proc.wait()


def main(action):
    if action=="verify-experience":
        verify_experience();return
    if action=="no-duplicate":
        mode,_=context();require(os.environ["GITHUB_JOB"]=="preflight","Linux preflight only")
        no_duplicate(GithubAPI(os.environ.get("GH_TOKEN")),mode,os.environ["GITHUB_SHA"],int(os.environ["GITHUB_RUN_ID"]));return
    focused_context();check_inventory();out=evidence()
    if action=="prepare":
        udid=(out/"simulator-id.txt").read_text().strip()
        require(str(uuid.UUID(udid)).lower()==udid.lower() and (out/"simulator-model.txt").read_text().strip()=="iPhone 12",
                "focused scope requires the selected iPhone 12")
        inventory=json.loads(subprocess.check_output(["xcrun","simctl","list","devices","available","--json"],timeout=90))
        rows=inventory["devices"].get("com.apple.CoreSimulator.SimRuntime.iOS-18-5",[])
        require(len([x for x in rows if x.get("udid")==udid and x.get("isAvailable") is True and
                     x.get("name") in ("iPhone 12","P41 iPhone 12")])==1,"selected simulator no longer available")
        wait_for_focused_boot(udid, out)
    elif action=="selectors": print("\n".join(CASES))
    elif action=="inspect": inspect()
    elif action=="diagnostics": diagnostics()
    elif action=="record":
        support={"id":int(os.environ["FOCUSED_EVIDENCE_ID"]),"digest":"sha256:"+os.environ["FOCUSED_EVIDENCE_DIGEST"].removeprefix("sha256:")}
        require(support["id"]>0 and re.fullmatch("sha256:[a-f0-9]{64}",support["digest"]),"missing evidence digest")
        sha=os.environ["GITHUB_SHA"];run=int(os.environ["GITHUB_RUN_ID"])
        row=receipt(read_json(out/"focused-result.json"),sha,run,support);check_receipt(row,sha,run,support)
        folder=out.parent/"course-ai-focused-receipt";folder.mkdir()
        (folder/"focused.json").write_text(json.dumps(row,indent=2)+"\n","utf8")
    else: raise VerificationError("unknown focused command")


if __name__=="__main__":
    try: main(sys.argv[1])
    except (OSError,ValueError,KeyError,TypeError,VerificationError,zipfile.BadZipFile,subprocess.SubprocessError) as exc:
        print(str(exc) if isinstance(exc,VerificationError) else type(exc).__name__,file=sys.stderr);sys.exit(1)
