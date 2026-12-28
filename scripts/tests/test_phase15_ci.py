"""Offline fixtures for phase15 CI. These do not count as iOS, human or device evidence."""
import copy
import datetime as dt
import io
import json
from pathlib import Path
import sys
import tempfile
import unittest
from types import SimpleNamespace
from unittest.mock import patch
import zipfile

ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/"scripts"))
import phase15_ci as g
import phase15_package as pkg
from p1_assets import approvals

SHA="a"*40
UID="745207dc-b1bf-4001-bb05-acd3818783ac"
NOW=dt.datetime(2026,12,28,6,tzinfo=dt.timezone.utc)
FOCUS=1234
SUPPORT={"id":13,"digest":"sha256:"+"e"*64}
WITNESS="P43_CROSS_PROCESS_RECEIPT parent=300 child=301 childExit=73 checkpointRestored=true deletionRecovered=true legacyPreserved=true"


def reports(sc):
    device={"modelName":"iPhone 12","platform":"iOS Simulator","osVersion":"18.5","architecture":"x86_64","deviceId":UID}
    counts={"passedTests":len(sc["ios"]),"failedTests":0,"skippedTests":0,"expectedFailures":0}
    summary={"result":"Passed","testFailures":[],"totalTestCount":len(sc["ios"]),**counts,
             "devicesAndConfigurations":[{"device":device.copy(),**counts}]}
    bundles={}
    for c in sc["ios"]:
        target,id_=c.split("/",1)
        bundles.setdefault(target,{"nodeType":"Unit test bundle","name":target,"children":[]})["children"].append(
            {"nodeType":"Test Case","nodeIdentifier":id_+"()","nodeIdentifierURL":g.URL+c,"result":"Passed"})
    return {"devices":[device],"testNodes":[{"nodeType":"Test Plan","children":list(bundles.values())}]},summary


def env_event(mode="focused",job=None):
    job=job or mode
    env={"GITHUB_ACTIONS":"true","GITHUB_EVENT_NAME":"workflow_dispatch","RUNNER_ENVIRONMENT":"github-hosted",
         "RUNNER_ARCH":"X64","RUNNER_OS":"Linux" if job=="preflight" else "macOS","GITHUB_JOB":job,
         "GITHUB_ACTOR":"DH-M","GITHUB_TRIGGERING_ACTOR":"DH-M","GITHUB_ACTOR_ID":"62165304",
         "GITHUB_REPOSITORY":"DH-M/AI-EnglishStudio","GITHUB_REPOSITORY_ID":"1501670139",
         "GITHUB_REPOSITORY_OWNER_ID":"62165304","GITHUB_SHA":SHA,"GITHUB_WORKFLOW_SHA":SHA,
         "GITHUB_REF":g.REF,"GITHUB_WORKFLOW_REF":g.REPO+"/"+g.WORKFLOW+"@"+g.REF,"GITHUB_RUN_ATTEMPT":"1"}
    ev={"repository":{"full_name":g.REPO,"id":g.REPO_ID,"owner":{"login":g.OWNER,"id":g.OWNER_ID},
                    "private":False,"visibility":"public","fork":False},
        "inputs":{"expected_sha":SHA,"build_mode":mode,"confirm_free_quota":"true","mac_runner":g.RUNNER,
                  "verification_run_id":"reviewed-p43:1234" if mode=="experience" else ""}}
    return env,ev


class Fixture:
    def __init__(self,s):
        actor={"login":"DH-M","id":g.OWNER_ID};source={"id":g.REPO_ID,"full_name":g.REPO}
        self.repo=env_event()[1]["repository"]
        self.wf={"id":g.WF_ID,"path":g.WORKFLOW,"state":"active"}
        self.run={"id":FOCUS,"workflow_id":g.WF_ID,"event":"workflow_dispatch","path":g.WORKFLOW,
            "head_branch":g.BRANCH,"head_sha":SHA,"display_title":g.title("focused"),
            "status":"completed","conclusion":"success","run_attempt":1,"actor":actor.copy(),"triggering_actor":actor.copy(),
            "repository":source.copy(),"head_repository":source.copy(),"created_at":"2026-12-28T05:30:00Z",
            "updated_at":"2026-12-28T05:55:00Z"}
        def job(n,steps,runner):
            return {"name":n,"labels":[runner],"status":"completed","conclusion":"success",
                "steps":[{"name":k,"status":"completed","conclusion":"success"} for k in steps]}
        self.jobs=[job("Preflight",g.PRE,"ubuntu-24.04"),job("Focused Regression",g.STEPS,g.RUNNER)]
        self.arts=[]
        for id_,kind in [(12,"receipt"),(13,"evidence")]:
            self.arts.append({"id":id_,"name":f"p43-focused-{kind}-{FOCUS}-1","size_in_bytes":200,
               "expired":False,"expires_at":"2027-01-10T10:00:00Z","digest":SUPPORT["digest"],
               "workflow_run":{"id":FOCUS,"head_sha":SHA,"head_branch":g.BRANCH,"repository_id":g.REPO_ID,
                              "head_repository_id":g.REPO_ID}})
        imgs={n:{"case":c,"sha256":g.sha256(n.encode())} for c,ls in s["shots"].items() for n in ls}
        host={"passed":s["host"],"logSha256":"f"*64,"failed":0,"skipped":0,"crossProcess":g.parse_process_witness(WITNESS)}
        self.receipt=g.receipt(s,SHA,FOCUS,host,imgs,SUPPORT.copy(),"2026-12-28T05:52:00Z")
        self.sync()
    def sync(self,name="focused.json"):
        data=io.BytesIO()
        with zipfile.ZipFile(data,"w") as z:z.writestr(name,g.canonical(self.receipt))
        self.blob=data.getvalue();self.arts[0].update(size_in_bytes=len(self.blob),digest="sha256:"+g.sha256(self.blob))
    def get(self,path):
        if path=="":return self.repo
        if path=="/actions/workflows/p42-ios.yml":return self.wf
        if path==f"/actions/runs/{FOCUS}":return self.run
        if path==f"/actions/runs/{FOCUS}/attempts/1/jobs?per_page=100":return {"total_count":len(self.jobs),"jobs":self.jobs}
        if path==f"/actions/runs/{FOCUS}/artifacts?per_page=100":return {"total_count":len(self.arts),"artifacts":self.arts}
        raise AssertionError(path)
    def download(self,n):
        if n!=12:raise AssertionError(n)
        return self.blob


class SpeakingNativeGateTests(unittest.TestCase):
    def setUp(self): self.s=g.scope()

    def test_frozen_historical_full_and_regression_scopes(self):
        s=self.s;f=s["floor"]
        self.assertEqual([len(f[k]) for k in ("ios","host","shots","focused")],[264,59,27,26])
        self.assertEqual(sum(map(len,f["focusedShots"].values())),12)
        self.assertTrue(set(f["focused"])<set(s["ios"]));self.assertTrue(set(f["host"])<set(s["host"]))
        self.assertEqual(set(s["coverage"]),{f"T{x:02}" for x in range(1,29)})
        self.assertTrue(all(s["coverage"].values()))
        d=g.load(ROOT/"config/phase15-gates.json");d["preserve"]["shots"].pop()
        with self.assertRaises(g.VerificationError):g.scope(d)

    def test_document_cannot_repeat_a_selector_or_share_shot_name(self):
        d=g.load(ROOT/"config/phase15-gates.json");d["newIOS"].append(d["newIOS"][0])
        with self.assertRaises(g.VerificationError):g.scope(d)
        d=g.load(ROOT/"config/phase15-gates.json");rows=[x for x in d["newIOS"] if "shots" in x]
        rows[1]["shots"].append(rows[0]["shots"][0])
        with self.assertRaises(g.VerificationError):g.scope(d)

    def test_manual_public_only_feature_branch_and_reviewed_selector(self):
        for mode in ("focused","experience"):
            env,ev=env_event(mode)
            self.assertEqual(g.dispatch_mode(env,ev),mode)
            self.assertEqual(g.dispatch_mode(env|{"GITHUB_JOB":"preflight","RUNNER_OS":"Linux"},ev),mode)
            for k,v in (("GITHUB_REF",g.CONFIG["candidateRef"]),("GITHUB_JOB","full"),("RUNNER_ARCH","ARM64"),
                        ("GITHUB_ACTOR_ID","123"),("GITHUB_REPOSITORY_OWNER_ID","123"),("GITHUB_RUN_ATTEMPT","2"),
                        ("GITHUB_WORKFLOW_SHA","b"*40),("GITHUB_EVENT_NAME","pull_request"),("GITHUB_TRIGGERING_ACTOR","other")):
                with self.subTest(k=k):self.assertIsNone(g.dispatch_mode(env|{k:v},ev))
            for k,v in (("visibility","private"),("private",True),("fork",True),("id",7),("owner",{"id":7})):
                e=copy.deepcopy(ev);e["repository"][k]=v;self.assertIsNone(g.dispatch_mode(env,e))
            for k,v in (("confirm_free_quota","false"),("mac_runner","macos-15-xlarge"),("expected_sha","b"*40),
                        ("verification_run_id","reviewed-focused:1234"),("build_mode","candidate"),("build_mode","full")):
                e=copy.deepcopy(ev);e["inputs"][k]=v;self.assertIsNone(g.dispatch_mode(env,e))
        env,ev=env_event("experience")
        for bad in ("","1234","reviewed-p43:0123","reviewed-p43:1\n"):
            ev["inputs"]["verification_run_id"]=bad;self.assertIsNone(g.dispatch_mode(env,ev))

    def test_xcresult_target_device_exact_set_no_skip_no_expected_failures(self):
        sc=self.s;t,s=reports(sc)
        self.assertEqual(g.verify_ios(t,s,UID,sc),sc["ios"])
        for kind in ("url","drop","dup","status","skip","failure","expected","device","bool","count"):
            t,s=reports(sc);group=t["testNodes"][0]["children"][0]["children"];first=group[0]
            if kind=="url":first["nodeIdentifierURL"]=first["nodeIdentifierURL"].replace("EnglishStudioSpike/", "OtherApp/")
            if kind=="drop":group.pop()
            if kind=="dup":group.append(first.copy())
            if kind=="status":first["result"]="Expected Failure"
            if kind=="skip":s["skippedTests"]=1
            if kind=="failure":s["testFailures"]=[{}]
            if kind=="expected":s["devicesAndConfigurations"][0]["expectedFailures"]=1
            if kind=="device":t["devices"][0]["deviceId"]="645207dc-b1bf-4001-bb05-acd3818783ac"
            if kind=="bool":s["failedTests"]=False
            if kind=="count":s["totalTestCount"]=len(sc["ios"])-1
            with self.subTest(kind=kind),self.assertRaises(g.VerificationError):g.verify_ios(t,s,UID,sc)

    def test_official_proof_positive_has_phase15_identity_and_real_host(self):
        a=Fixture(self.s);r=g.verify_focused(a,self.s,SHA,FOCUS,NOW)
        self.assertEqual(r["scopeSchema"],g.SCHEMA);self.assertEqual(r["cases"],self.s["ios"])
        self.assertEqual(r["host"]["passed"],self.s["host"]);self.assertEqual(r["receiptId"],12)

    def test_official_proof_rejects_foreign_expired_legacy_synthetic_or_missing_steps(self):
        for label in ("repo","owner","workflow","failed","old-ref","sha","rerun","actor","receipt-bytes","expiry",
                      "association","duplicate","host-step","image-case","image-reuse","old-receipt","host-miss","host-bool",
                      "timestamp","zip","schema","unverified","formal"):
            a=Fixture(self.s)
            if label=="repo":a.repo["private"]=True
            if label=="owner":a.repo["owner"]["id"]=999
            if label=="workflow":a.wf["id"]=1
            if label=="failed":a.run["conclusion"]="failure"
            if label=="old-ref":a.run["head_branch"]="codex/integration-course-ai"
            if label=="sha":a.run["head_sha"]="d"*40
            if label=="rerun":a.run["run_attempt"]=2
            if label=="actor":a.run["triggering_actor"]["login"]="not-owner"
            if label=="receipt-bytes":a.arts[0]["digest"]="sha256:"+"0"*64
            if label=="expiry":a.arts[1]["expires_at"]="2026-12-20T00:00:00Z"
            if label=="association":a.arts[1]["workflow_run"]["repository_id"]=800
            if label=="duplicate":a.arts.append(copy.deepcopy(a.arts[0]))
            if label=="host-step":a.jobs[1]["steps"][-1]["conclusion"]="skipped"
            if label=="image-case":next(iter(a.receipt["screenshots"].values()))["case"]="wrong";a.sync()
            if label=="image-reuse":
                x,y,*_=a.receipt["screenshots"].values();x["sha256"]=y["sha256"];a.sync()
            if label=="old-receipt":a.arts[0]["name"]=f"course-ai-focused-receipt-{FOCUS}-1"
            if label=="host-miss":a.receipt["host"]["passed"]=a.receipt["host"]["passed"][1:];a.sync()
            if label=="host-bool":a.receipt["host"]["failed"]=False;a.sync()
            if label=="timestamp":a.receipt["finishedAt"]="2026-12-27T00:00:00Z";a.sync()
            if label=="zip":a.sync("verification.json")
            if label=="schema":a.receipt["schema"]=g.legacy.SCHEMA;a.sync()
            if label=="unverified":a.receipt["notVerified"]=[];a.sync()
            if label=="formal":a.receipt["fullVerified"]=True;a.sync()
            with self.subTest(label=label),self.assertRaises(g.VerificationError):g.verify_focused(a,self.s,SHA,FOCUS,NOW)

    def test_duplicate_only_exact_phase15_modes_not_failed_attempts(self):
        a=SimpleNamespace()
        run={"id":41,"display_title":g.title("experience"),"head_sha":SHA,"head_branch":g.BRANCH}
        for patchrow,bad in [({"status":"queued"},True),({"status":"completed","conclusion":"success"},True),
                             ({"status":"completed","conclusion":"failure"},False),({"id":1234},False),
                             ({"head_branch":"main"},False),({"display_title":g.title("focused")},False)]:
            a.get=lambda p:{"workflow_runs":[run|patchrow],"total_count":1}
            if bad:
                with self.assertRaises(g.VerificationError):g.no_duplicate(a,"experience",SHA,1234)
            else:g.no_duplicate(a,"experience",SHA,1234)

    def test_host_raw_log_requires_exact_started_and_passed_plus_checkout(self):
        with tempfile.TemporaryDirectory() as td:
            out=Path(td);s={"host":["SpeakingStoreTests/testReopen"]}
            good="Test Case '-[StudioDataTests.SpeakingStoreTests testReopen]' started.\nTest Case '-[StudioDataTests.SpeakingStoreTests testReopen]' passed (0.005 seconds).\n"+WITNESS+"\n"
            g.dump(out/"grdb-tests.json",{"requiredCount":1,"passedCount":1,"passedCases":s["host"]})
            pin=g.load(ROOT/"config/p1-approved-pins.json")["approved"][0]
            g.dump(out/"grdb-host-checkout.json",[{"identity":pin["identity"],"revision":pin["revision"],"officialOrigin":True}])
            for log,bad in ((good,False),(good+good,True),(good.splitlines()[1]+"\n",True),(good.replace("passed","skipped"),True)):
                (out/"grdb.log").write_text(log,encoding="utf8")
                if bad:
                    with self.assertRaises(ValueError):g.verify_host_files(out,s)
                else:self.assertEqual(g.verify_host_files(out,s)["passed"],s["host"])

    def test_real_child_exit_and_recovery_witness_required(self):
        self.assertEqual(g.parse_process_witness(WITNESS)["childExit"],73)
        for w in ("", WITNESS+"\n"+WITNESS, WITNESS.replace("301","300"), WITNESS.replace("73","0"),
                  WITNESS.replace("legacyPreserved=true","legacyPreserved=false")):
            with self.assertRaises(g.VerificationError):g.parse_process_witness(w)

    def test_payload_whitelist_retains_all_legacy_and_requires_new_approved_bytes(self):
        old={}
        for f in ("p1-course-assets","p3-course-assets","p41-room-assets","p420-listening-assets","p42-formal-assets"):
            old.update(approvals(ROOT/("config/"+f+".json")))
        n="p43-speaking/manifest.json";data=b"isolated fixture";approved={"Courses/"+n:data}
        pkg.check_assets(old|{n:g.sha256(data)},approved)
        for bad in ({},old,old|{n:"0"*64},old|{n:g.sha256(data),"p43-speaking/unexpected.json":"e"*64}):
            with self.assertRaises(g.VerificationError):pkg.check_assets(bad,approved)

    def test_cannot_package_before_official_proof_and_no_cached_default(self):
        with patch.object(sys,"platform","darwin"),patch.object(g,"context"),patch.object(g,"inventory"),\
             patch.object(g,"verify_experience",side_effect=g.VerificationError("no official proof")),patch.object(pkg,"device_path") as device:
            with self.assertRaisesRegex(g.VerificationError,"official proof"):pkg.package()
            device.assert_not_called()


    def test_real_feature_workflow_does_not_enable_full_and_checks_both_proofs(self):
        w=g.load(ROOT/g.WORKFLOW);j=w["jobs"]
        self.assertEqual(set(w["on"]),{"workflow_dispatch"})
        self.assertEqual(w["permissions"],{"actions":"read","contents":"read"})
        self.assertFalse(w["concurrency"]["cancel-in-progress"])
        for name in ("quick","full","candidate"):self.assertNotIn(g.REF,j[name]["if"])
        for name in ("preflight","focused","experience"):
            self.assertIn(g.REF,j[name]["if"]);self.assertIn("inputs.confirm_free_quota == true", j[name]["if"])
            self.assertIn("github.event.repository.visibility == 'public'",j[name]["if"])
        self.assertIn("macos-15-intel",j["focused"]["runs-on"])
        self.assertIn("macos-15-intel",j["experience"]["runs-on"])
        def steps(n):return {k["name"]:k for k in j[n]["steps"]}
        self.assertIn("phase15_ci.py",steps("preflight")["Check focused proof before experience macOS allocation"]["run"])
        self.assertIn("phase15_ci.py",steps("experience")["Recheck trusted focused evidence"]["run"])
        self.assertIn("scripts/phase15_ci.py host",steps("focused")[g.HOST_STEP]["run"])
        self.assertTrue(set(g.STEPS)<=set(steps("focused")))
        self.assertIn("phase15_package.py package",steps("experience")["Package limited-scope unsigned experience IPA"]["run"])
        self.assertIn("scripts/p1_dependency_pins.py",steps("preflight")["Check authorization, locks and resource inventory"]["run"])
        self.assertIn("git-audit",steps("preflight")["Check authorization, locks and resource inventory"]["run"])
        for job in j.values():
            for step in job["steps"]:
                if "uses" in step:self.assertRegex(step["uses"],r"@[0-9a-f]{40}$")

    def test_production_case_registration_and_verified_course_media(self):
        inv=g.inventory(self.s)
        self.assertLess(0,len(inv["remainingIOSTests"]))
        self.assertGreaterEqual(len(inv["fullScreenshotGateNotRun"]),27)
        self.assertFalse(inv["physicalDeviceAccepted"])
        self.assertGreater(len(pkg.assets()),109)

    def test_offline_delivery_binds_three_official_zips_and_scoped_payload(self):
        # Synthetic XCTest rows, solid images and serialised Mach-O/plists only;
        # no real audio, device, provider or signing. Never publish these fixtures.
        import struct
        import zlib
        import course_ai_identity as ident
        import test_course_ai_identity as fi
        f=fi.CourseIdentityTests();f.setUp()
        import plistlib
        f.files["Info.plist"]=plistlib.dumps(f.info|{"StudioSourceRevision":SHA})
        sc=self.s; tree,summary=reports(sc)
        def pack(rows):
            stream=io.BytesIO()
            with zipfile.ZipFile(stream,"w") as z:
                for k,v in rows.items():z.writestr(k,v)
            return stream.getvalue()
        def png(i):
            def chunk(k,data):return struct.pack(">I",len(data))+k+data+struct.pack(">I",zlib.crc32(k+data))
            return (b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",1170,2532,8,0,0,0,0))
                    +chunk(b"IDAT",zlib.compress((b"\0"+bytes([i])*1170)*2532))+chunk(b"IEND",b""))
        with tempfile.TemporaryDirectory() as tmp,patch.object(ident,"LEGAL_SHA256",g.sha256(b"license")),\
                patch.object(ident,"PRIVACY",g.sha256(b"privacy")),patch.object(pkg,"assets",return_value=f.allow):
            tmp=Path(tmp)
            t=SimpleNamespace(sha=SHA,focused_run=FOCUS,experience_run=5678,evidence_id=13,receipt_id=12,
                              focused_evidence=tmp/"evidence.zip",focused_receipt=tmp/"receipt.zip",delivery=tmp/"ipa.zip")
            lines=[]
            for c in sc["host"]:
                cls,m=c.split("/")
                for action in ("started.","passed (0.001 seconds)."):
                    lines.append(f"Test Case '-[StudioDataTests.{cls} {m}]' "+action)
            lines.append(WITNESS);log="\n".join(lines).encode()
            host={"passed":sc["host"],"failed":0,"skipped":0,"crossProcess":g.parse_process_witness(WITNESS),"logSha256":g.sha256(log)}
            ev={"AppTests.xcresult/Info.plist":b"isolated fixture","simulator-id.txt":UID.encode(),"grdb.log":log,
                "focused-tree.json":g.canonical(tree),"focused-summary.json":g.canonical(summary),
                "p43-host.json":g.canonical(host),"grdb-tests.json":g.canonical({"passedCases":sc["host"],
                    "requiredCount":len(sc["host"]),"passedCount":len(sc["host"])})}
            images={}
            for c,names in sc["shots"].items():
                for n in names:
                    b=png(len(images)+1);ev["p43-shots/"+n+".png"]=b;images[n]={"case":c,"sha256":g.sha256(b)}
            ev["p43-result.json"]=g.canonical({"host":host,"screenshots":images,"cases":sc["ios"]})
            eb=pack(ev);t.focused_evidence.write_bytes(eb);t.evidence_digest=g.sha256(eb)
            support={"id":13,"digest":"sha256:"+t.evidence_digest}
            rec=g.receipt(sc,SHA,FOCUS,host,images,support,"2026-12-28T05:52:00Z")
            rb=pack({"focused.json":g.canonical(rec)});t.focused_receipt.write_bytes(rb);t.receipt_digest=g.sha256(rb)
            proof={"scopeSchema":g.SCHEMA,"mode":"focused","sha":SHA,"runId":FOCUS,"runAttempt":1,"runner":g.RUNNER,
                   "ref":g.REF,"scopeDigest":sc["scopeDigest"],"receiptId":12,"receiptDigest":"sha256:"+t.receipt_digest,
                   "evidence":support,"cases":sc["ios"],"host":host,"screenshots":images,"notVerified":g.UNVERIFIED}
            ipadata=pack({"Payload/EnglishStudioSpike.app/"+k:v for k,v in f.files.items()})
            identrow=ident.validate_ipa(io.BytesIO(ipadata),SHA,f.allow)
            manifest=pkg.manifest(SHA,5678,proof,identrow,ipadata,sc)
            def zip_ipa(m):
                raw=pack({pkg.NAME:ipadata,pkg.NAME+".sha256":g.sha256(ipadata)+"  "+pkg.NAME,
                          "package.json":g.canonical(m),"BUILD-AND-INSTALL.txt":pkg.WARNING})
                t.delivery.write_bytes(raw);t.outer_digest=g.sha256(raw)
            zip_ipa(manifest);self.assertEqual(pkg.audit(t)["ipaSha256"],g.sha256(ipadata))
            for bad in ({"formalCandidate":True},{"fullVerified":True},{"sourceSha":"e"*40},
                        {"verification":proof|{"runId":FOCUS-1}},{"courseIdentity":identrow|{"build":"11"}}):
                zip_ipa(manifest|bad)
                with self.assertRaises(g.VerificationError):pkg.audit(t)
            zip_ipa(manifest);t.evidence_digest="0"*64
            with self.assertRaises(g.VerificationError):pkg.audit(t)
