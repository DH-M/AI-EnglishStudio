"""Offline simulations for the supplemental lanes; never evidence of iOS execution."""
import copy
import json
import os
from pathlib import Path
import runpy
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

from test_p42_candidate import FixtureAPI, NOW, RUN, SHA, env, event
ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/"scripts"))
import phase12_focused as f
from p1_ci_context import p42_mode, authorized_event
from p42_build import VerificationError, verify_candidate

UID="576ad35f-b201-478d-8e13-0bdc51e31d20"
def reports():
    d={"deviceId":UID.upper(),"modelName":"iPhone 12","platform":"iOS Simulator","osVersion":"18.5","architecture":"x86_64"}
    counts={"passedTests":len(f.CASES),"expectedFailures":0,"skippedTests":0,"failedTests":0}
    summary={"result":"Passed","testFailures":[],"totalTestCount":len(f.CASES),**counts,"devicesAndConfigurations":[{"device":d,**counts}]}
    bundles={}
    for case in f.CASES:
        target,rest=case.split("/",1)
        group=bundles.setdefault(target,{"nodeType":"Unit test bundle" if target=="EnglishStudioSpikeTests" else "UI test bundle",
                                         "name":target,"children":[]})
        group["children"].append({"nodeType":"Test Case","nodeIdentifier":rest+"()","result":"Passed",
                                  "nodeIdentifierURL":"test://com.apple.xcode/EnglishStudioSpike/"+case})
    return {"devices":[d],"testNodes":[{"nodeType":"Test Plan","children":list(bundles.values())}]},summary

def fake_api():
    api=FixtureAPI()
    api.repo.update(private=False,visibility="public",fork=False,owner={"id":62165304})
    api.workflow["id"]=api.run["workflow_id"]=462336863
    api.run.update(display_title="iOS focused · "+f.BRANCH)
    for k in ("actor","triggering_actor"):api.run[k]={"login":"DH-M","id":62165304}
    api.jobs=[api.job("Preflight",["Check out exact source","Check authorization, locks and resource inventory","Reject duplicate supplemental dispatch"]),
              api.job("Focused Regression",f.STEPS)]
    api.jobs[1]["labels"]=[f.RUNNER]
    api.artifacts=api.artifacts[:2]
    for a,kind in zip(api.artifacts,["receipt","evidence"]):
        a.update(name=f"course-ai-focused-{kind}-{RUN}-1",workflow_run={"id":RUN,"head_sha":SHA,"head_branch":f.BRANCH,
                 "repository_id":f.CONFIG["repositoryId"],"head_repository_id":f.CONFIG["repositoryId"]})
    result={"cases":sorted(f.CASES),"screenshots":{n:{"case":c,"sha256":f.sha256(n.encode())} for c,ns in f.SHOTS.items() for n in ns}}
    api.record=f.receipt(result,SHA,RUN,{"id":301,"digest":api.artifacts[1]["digest"]})
    api.record["finishedAt"]="2026-12-24T08:55:00Z";api.sync_record("focused.json")
    return api


class FocusedModes(unittest.TestCase):

    def test_boot_progress_uses_new_plugins_and_phase_not_repeated_elapsed(self):
        def stage(t, phase=2, plugin=None):
            return (f"[2026-12-27 09:{t} +0000] Status={phase}, isTerminal=NO, Elapsed=03:39.\n"
                    + (f"\t\tReason:Running plugin com.apple.{plugin} ({plugin}.migrator)\n" if plugin else ""))
        a = stage("11:10", plugin="LaunchServices")
        b = stage("14:50", plugin="Preferences")
        self.assertIsNone(f.migration_progress(a + stage("14:55", plugin="LaunchServices")))
        stamp = f.dt.datetime(2026, 12, 27, 9, 14, 50, tzinfo=f.dt.timezone.utc).timestamp()
        self.assertEqual(f.migration_progress(a + b + stage("15:00", plugin="LaunchServices")), stamp)
        self.assertEqual(f.migration_progress(a + b + stage("15:05", 4)), stamp + 15)
        self.assertIsNone(f.migration_progress(a + b + stage("15:05", 1)))
        self.assertIsNone(f.migration_progress(a + b + stage("15:05", 4) + stage("15:10", 3)))
        self.assertIsNone(f.migration_progress(a + b.rstrip("\n")))

    def boot_monitor(self, events, initial_log="", expected=None):
        """Simulated clock + real log file; never run xcrun nor represent native proof."""
        import subprocess
        clock = [0.0]
        uid = UID
        base = f.dt.datetime(2026,12,27,9,11,0,tzinfo=f.dt.timezone.utc).timestamp()
        with tempfile.TemporaryDirectory() as d:
            folder = Path(d); proc = Mock()
            proc.__enter__ = Mock(return_value=proc); proc.__exit__ = Mock(return_value=False)
            proc.poll.return_value = None
            def launch(cmd, stdout, stderr):
                self.assertEqual(cmd, ["xcrun","simctl","bootstatus",uid,"-b"])
                (folder/"focused-bootstatus.log").write_text(initial_log)
                return proc
            def wait(timeout=None):
                if timeout is None: return -9
                clock[0] += timeout
                value = events.pop(0)
                if isinstance(value, str):
                    with (folder/"focused-bootstatus.log").open("a") as p: p.write(value)
                    raise subprocess.TimeoutExpired("simctl",timeout)
                proc.poll.return_value=value
                return value
            proc.wait.side_effect = wait
            with patch.object(f.os, "openpty", side_effect=os.pipe, create=True), \
                 patch.object(f, "wait_boot_output", side_effect=lambda pr,rd,wr,t: pr.wait(timeout=t)), \
                 patch.object(f.subprocess, "Popen", side_effect=launch) as popen, \
                 patch.object(f.time, "monotonic", side_effect=lambda: clock[0]), \
                 patch.object(f.time, "time", side_effect=lambda: base + clock[0]):
                if expected:
                    with self.assertRaisesRegex(VerificationError, expected): f.wait_for_focused_boot(uid,folder)
                else: f.wait_for_focused_boot(uid,folder)
                popen.assert_called_once()
            self.assertFalse(events)
            return clock[0], proc.kill.call_count


    def test_boot_output_drains_partial_stream_and_eof_requires_child_result(self):
        # Use a socket stream as a portable select-able byte source. This tests the
        # actual drainer, not Apple's simctl or macOS PTY creation.
        import io, socket
        a,b=socket.socketpair()
        with a,b,a.makefile("rb",buffering=0) as read:
            b.sendall(b"Waiting on Data Migration\n"); b.shutdown(socket.SHUT_WR)
            proc=Mock(); proc.wait.return_value=9
            log=io.BytesIO()
            self.assertEqual(f.wait_boot_output(proc,read,log,2),9)
            self.assertEqual(log.getvalue(),b"Waiting on Data Migration\n")
            proc.wait.assert_called_once()

    def test_boot_success_and_process_failure_never_launch_a_second_boot(self):
        self.assertEqual(self.boot_monitor([0]), (240,0))
        self.assertEqual(self.boot_monitor([7],expected="exited 7"), (240,0))
        self.assertEqual(self.boot_monitor([""],expected="no recent"), (240,1))

    def test_boot_grace_requires_recent_progress_and_never_replaces_exit_zero(self):
        log = ("[2026-12-27 09:11:15 +0000] Status=2, isTerminal=NO, Elapsed=00:15.\n"
               "Reason:Running plugin com.apple.First\n"
               "[2026-12-27 09:14:45 +0000] Status=2, isTerminal=NO, Elapsed=03:45.\n"
               "Reason:Running plugin com.apple.Second\n")
        self.assertEqual(self.boot_monitor([log,0]), (315,0))
        stale = log.replace("09:14:45","09:12:00")
        self.assertEqual(self.boot_monitor([stale],expected="no recent"), (240,1))
        self.assertEqual(self.boot_monitor([log,""],expected="no recent"), (315,1))
        # Genuine progress up to the absolute cap never counts as boot success.
        step3="[2026-12-27 09:16:12 +0000] Status=3, isTerminal=NO, Elapsed=05:12.\n"
        step4="[2026-12-27 09:17:40 +0000] Status=4, isTerminal=NO, Elapsed=06:40.\n"
        self.assertEqual(self.boot_monitor([log,step3,step4,""],expected="hard limit"), (420,1))

    def test_empty_and_r5_only_selection_cannot_pass(self):
        for cases in ((),(f.SMOKE,f.JADE,f.SWITCH)):
            with patch.object(f,"CASES",cases),self.assertRaises(VerificationError):
                tree,summary=reports()
                f.verify_cases(tree,summary,UID)

    def test_fixed_selection_summary_and_target_urls(self):
        t,s=reports();self.assertEqual(f.verify_cases(t,s,UID),sorted(f.CASES));f.check_inventory()
        for change in ("wrong target","wrong URL","missing","duplicate","failed","skipped","unexpected"):
            tree=copy.deepcopy(t);groups=tree["testNodes"][0]["children"];cases=groups[1]["children"]
            if change=="wrong target": groups[1]["name"]="OtherUI"
            if change=="wrong URL": cases[0]["nodeIdentifierURL"]="test://fake/"+f.JADE
            if change=="missing":cases.pop()
            if change=="duplicate":cases.append(cases[0])
            if change in ("failed","skipped"):cases[0]["result"]=change
            if change=="unexpected":cases[0]["nodeIdentifier"]="Other/testOther()"
            with self.subTest(change=change),self.assertRaises(VerificationError):f.verify_cases(tree,s,UID)

    def test_bad_count_expected_fail_wrong_destination_rejected(self):
        for patchrow in ({"passedTests":2},{"skippedTests":1},{"expectedFailures":1},{"failedTests":True},
                         {"result":"Failed"},{"totalTestCount":4},{"testFailures":["wrong"]},{"devicesAndConfigurations":[]}):
            t,s=reports()
            with self.assertRaises(VerificationError):f.verify_cases(t,s|patchrow,UID)
        for key,val in (("platform","macOS"),("architecture","arm64"),("modelName","iPhone 16"),("osVersion","17.0"),("deviceId","a"*32)):
            t,s=reports();t["devices"][0][key]=val
            with self.assertRaises(VerificationError):f.verify_cases(t,s,UID)

    def test_dispatch_scope_and_post_review_token_not_generic_package_permission(self):
        for mode,sel in (("focused",""),("experience","reviewed-focused:12345")):
            e=env(mode,runner=f.RUNNER)|{"GITHUB_ACTOR_ID":"62165304","GITHUB_REPOSITORY_OWNER_ID":"62165304"}
            ev=event(mode,sel,private=False,runner=f.RUNNER);ev["repository"]["fork"]=False
            self.assertEqual(p42_mode(e,ev),mode);self.assertFalse(authorized_event(e,ev,package=True))
            for k,v in (("GITHUB_ACTOR_ID","2"),("GITHUB_REF","refs/heads/main"),("GITHUB_RUN_ATTEMPT","2"),("RUNNER_ARCH","ARM64"),
                        ("GITHUB_TRIGGERING_ACTOR","other"),("GITHUB_JOB","full")):
                with self.subTest(mode=mode,k=k):self.assertIsNone(p42_mode(e|{k:v},ev))
            for bad in (("12345","reviewed-focused:1") if mode=="focused" else ("12345","", "reviewed-focused:0","reviewed-focused:012")):
                invalid=copy.deepcopy(ev);invalid["inputs"]["verification_run_id"]=bad;self.assertIsNone(p42_mode(e,invalid))
            invalid=copy.deepcopy(ev);invalid["repository"]["fork"]=True;self.assertIsNone(p42_mode(e,invalid))
            invalid=copy.deepcopy(ev);invalid["inputs"]["expected_sha"]="0"*40;self.assertIsNone(p42_mode(e,invalid))
        ev=event("candidate","reviewed-focused:12345",private=False,runner=f.RUNNER)
        self.assertIsNone(p42_mode(env("candidate",runner=f.RUNNER),ev))

    def test_official_scoped_receipt_positive_and_full_rejects_it(self):
        api=fake_api();v=f.verify_focused(api,SHA,RUN,NOW);self.assertEqual(v["mode"],"focused")
        self.assertNotIn("fullCourseIdentity",v);self.assertEqual(v["cases"],sorted(f.CASES))
        with self.assertRaises(VerificationError): verify_candidate(api,SHA,RUN,api.gates,dispatch_visibility="public",runner_label=f.RUNNER,now=NOW)

    def test_reject_cross_mode_branch_repo_runner_and_non_success(self):
        for patchrow in ({"display_title":"iOS full · "+f.BRANCH},{"event":"push"},{"head_sha":"0"*40},{"run_attempt":2},
                         {"head_branch":"main"},{"conclusion":"failure"},{"status":"queued"},{"actor":{"login":"DH-M","id":1}}):
            a=fake_api();a.run.update(patchrow)
            with self.assertRaises(VerificationError):f.verify_focused(a,SHA,RUN,NOW)
        a=fake_api();a.jobs[1]["steps"][4]["conclusion"]="skipped"
        with self.assertRaises(VerificationError):f.verify_focused(a,SHA,RUN,NOW)
        a=fake_api();a.jobs[1]["labels"]=["macos-15-xlarge"]
        with self.assertRaises(VerificationError):f.verify_focused(a,SHA,RUN,NOW)
        a=fake_api();a.repo["private"]=True
        with self.assertRaises(VerificationError):f.verify_focused(a,SHA,RUN,NOW)

    def test_bytes_and_auditable_named_evidence_required(self):
        for kind in ("expired","foreign","wrong digest","wrong layout","missing case","wrong image owner","wrong evidence","full","record expired","duplicate"):
            a=fake_api()
            if kind=="expired":a.artifacts[1]["expired"]=True
            if kind=="foreign":a.artifacts[0]["workflow_run"]["head_sha"]="0"*40
            if kind=="wrong digest":a.artifacts[0]["digest"]="sha256:"+"0"*64
            if kind=="wrong layout":a.sync_record("verification.json")
            if kind=="missing case":a.record["passed"].pop();a.sync_record("focused.json")
            if kind=="wrong image owner":
                a.record["screenshots"]["Course12-JadeOrb"]["case"]=f.SWITCH;a.sync_record("focused.json")
            if kind=="wrong evidence":a.record["evidence"]["id"]=4;a.sync_record("focused.json")
            if kind=="full":a.record["fullVerified"]=True;a.sync_record("focused.json")
            if kind=="record expired":a.record["finishedAt"]="2026-12-01T00:00:00Z";a.sync_record("focused.json")
            if kind=="duplicate":a.artifacts.append(copy.deepcopy(a.artifacts[0]))
            with self.subTest(kind=kind),self.assertRaises(VerificationError):f.verify_focused(a,SHA,RUN,NOW)

    def test_reuse_existing_exact_scope_no_duplicate_or_cancellation(self):
        a=Mock();entry={"id":44,"head_sha":SHA,"head_branch":f.BRANCH,"display_title":"iOS focused · "+f.BRANCH}
        for v in ({"status":"completed","conclusion":"success"},{"status":"queued"},{"status":"in_progress"}):
            a.get.return_value={"total_count":1,"workflow_runs":[entry|v]}
            with self.assertRaises(VerificationError):f.no_duplicate(a,"focused",SHA,55)
        for v in ({"id":55},{"display_title":"iOS quick · "+f.BRANCH},{"status":"completed","conclusion":"failure"}):
            a.get.return_value={"total_count":1,"workflow_runs":[entry|v]};f.no_duplicate(a,"focused",SHA,55)

    def test_lanes_separate_outputs_modes_and_no_tests_filtered_from_full(self):
        wf=json.loads((ROOT/f.WORKFLOW).read_bytes());jobs=wf["jobs"]
        self.assertEqual(set(wf["on"]),{"workflow_dispatch"});self.assertFalse(wf["concurrency"]["cancel-in-progress"])
        for mode in ("focused","experience"):
            job=jobs[mode];self.assertEqual(job["runs-on"],f.RUNNER)
            self.assertEqual(job["needs"],"preflight");self.assertIn("inputs.build_mode == '"+mode+"'",job["if"])
        focus=json.dumps(jobs["focused"]);exp=json.dumps(jobs["experience"])
        self.assertNotIn("ci-p0-ipa",focus);self.assertNotIn("full-verification",focus);self.assertNotIn("verify-candidate",exp)
        self.assertIn("--experience",exp);self.assertIn("device-audit",exp);self.assertIn("verify-bundle",exp)
        self.assertTrue(set(f.STEPS)<={s["name"] for s in jobs["focused"]["steps"]})
        shell=(ROOT/"scripts/ci-p0-ios.sh").read_text()
        focused=shell.split("\n  focused)")[1].split("\n  simulator)")[0]
        self.assertIn('scoped=scripts/phase12_focused.py',focused);self.assertIn('python3 "$scoped" selectors',focused);self.assertIn('"-only-testing:$test"',focused)
        self.assertNotIn("-skip-testing",shell);self.assertNotIn("-only-testing",shell.split("\n  simulator)")[1])
        self.assertNotIn("reset",focused);self.assertNotIn("retry",focused.lower())
        for name in f.SHOTS[f.SWITCH]:
            self.assertIn('"'+name+'"',(ROOT/"ios/ShellUITests/P42PrototypeUITests.swift").read_text('utf8'))

    def test_packaging_cannot_open_app_without_official_focus_verification(self):
        ns=runpy.run_path(str(ROOT/"scripts/ci-p0-ipa.py"));main=ns["main"]
        e=env("experience",runner=f.RUNNER)|{"GITHUB_ACTOR_ID":"62165304","GITHUB_REPOSITORY_OWNER_ID":"62165304"}
        ev=event("experience","reviewed-focused:12345",private=False,runner=f.RUNNER);ev["repository"]["fork"]=False
        with tempfile.TemporaryDirectory() as d:
            ep=Path(d)/"event";ep.write_text(json.dumps(ev))
            with patch.dict(os.environ,e|{"GITHUB_EVENT_PATH":str(ep)}),patch.object(sys,"platform","darwin"),\
                 patch.object(f,"verify_experience",side_effect=VerificationError("invalid")) as verify,\
                 patch.dict(main.__globals__,{"app_tree":lambda *_:self.fail("app inspected without official proof")}):
                with self.assertRaises(ns["PackageError"]):main(["--experience"])
                verify.assert_called_once()
                with self.assertRaises(ns["PackageError"]):main([])

    def test_export_is_test_scoped_and_rejects_foreign_attachment_metadata(self):
        t,s=reports()
        with tempfile.TemporaryDirectory() as d:
            out=Path(d)/"evidence";out.mkdir()
            (out/"focused-tree.json").write_text(json.dumps(t));(out/"focused-summary.json").write_text(json.dumps(s))
            (out/"simulator-id.txt").write_text(UID)
            def export(cmd,**kw):
                uri=cmd[cmd.index("--test-id")+1];case=uri.removeprefix("test://com.apple.xcode/EnglishStudioSpike/")
                self.assertIn(case,f.SHOTS);self.assertTrue(kw["check"])
                dest=Path(cmd[cmd.index("--output-path")+1]);rows=[]
                for n in f.SHOTS[case]:
                    import struct, zlib
                    def chunk(kind,data):
                        return struct.pack(">I",len(data))+kind+data+struct.pack(">I",zlib.crc32(kind+data))
                    raw=(b"\0"+bytes([sum(n.encode())%256])*1170)*2532
                    image=b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",1170,2532,8,0,0,0,0))+chunk(b"IDAT",zlib.compress(raw))+chunk(b"IEND",b"")
                    (dest/(n+".png")).write_bytes(image)
                    rows.append({"suggestedHumanReadableName":n,"exportedFileName":n+".png"})
                (dest/"manifest.json").write_text(json.dumps([{"testIdentifierURL":uri,"attachments":rows}]))
            with patch.object(f,"focused_context"),patch.object(f,"evidence",return_value=out),patch.object(f.subprocess,"run",side_effect=export) as tool:
                f.inspect();self.assertEqual(tool.call_count,len(f.SHOTS))
                self.assertEqual(len(json.loads((out/"focused-result.json").read_bytes())["screenshots"]),12)
            (out/"focused-shots").rename(out/"prior")
            def foreign(cmd,**kw):
                export(cmd,**kw)
                p=Path(cmd[cmd.index("--output-path")+1])/"manifest.json";g=json.loads(p.read_bytes())
                g[0]["testIdentifierURL"]="test://wrong/test";p.write_text(json.dumps(g))
            with patch.object(f,"focused_context"),patch.object(f,"evidence",return_value=out),patch.object(f.subprocess,"run",side_effect=foreign):
                with self.assertRaises(VerificationError):f.inspect()

    def test_experience_delivery_checks_official_digest_and_actual_payload(self):
        import hashlib, zipfile
        import phase12_experience_audit as ea
        a=fake_api();proof=f.verify_focused(a,SHA,RUN,NOW);raw=b"synthetic-test-only"
        filehash=hashlib.sha256(raw).hexdigest();identity={"executableSha256":"a"*64,"bundleFiles":115}
        row={"sourceSha":SHA,"sourceShort":SHA[:12],"courseIdentity":identity,"repository":f.REPO,
             "ref":f.CONFIG["candidateRef"],"runId":str(RUN+1),"runAttempt":"1","filename":ea.FILENAME,"sha256":filehash,
             "sizeBytes":len(raw),"bundleId":ea.BUNDLE,"platform":"iphoneos","architectures":["arm64"],"minimumOSVersion":"17.0",
             "signing":"unsigned","requiresLocalSigning":True,"marketingVersion":f.CONFIG["version"],"buildNumber":f.CONFIG["build"],
             "sdkVersion":"18.5","executableSha256":identity["executableSha256"],"packageFiles":115,
             "artifactKind":"focused-experience-only","formalCandidate":False,"fullVerified":False,"notVerified":f.UNVERIFIED,"notVerifiedInventory":f.unverified_inventory(),"verification":proof}
        with tempfile.TemporaryDirectory() as d,patch.object(ea,"validate_ipa",return_value=identity) as check:
            dest=Path(d)/"fixture.zip"
            def write(m):
                with zipfile.ZipFile(dest,"w") as z:
                    z.writestr(ea.FILENAME,raw);z.writestr(ea.FILENAME+".sha256",filehash+"  "+ea.FILENAME)
                    z.writestr("package.json",json.dumps(m));z.writestr("BUILD-AND-INSTALL.txt","EXPERIENCE ONLY, NOT A FULL-VERIFIED CANDIDATE. fixture")
                return hashlib.sha256(dest.read_bytes()).hexdigest()
            def run(outer):return ea.audit(dest,SHA,outer,RUN,RUN+1,proof["receiptDigest"][7:],proof["evidence"]["digest"][7:],{})
            self.assertFalse(run(write(row))["fullVerified"]);check.assert_called_once()
            self.assertEqual(check.call_args.args[0].getvalue(),raw)
            for bad in ({"fullVerified":True},{"formalCandidate":True},{"notVerified":[]},{"sha256":"0"*64},{"verification":proof|{"mode":"full"}},
                        {"verification":proof|{"receiptDigest":"sha256:"+"a"*64}}):
                with self.subTest(bad=bad),self.assertRaises(ValueError):run(write(row|bad))
            with self.assertRaises(ValueError):run("0"*64)
