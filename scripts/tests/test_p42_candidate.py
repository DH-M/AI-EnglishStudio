"""Offline workflow contract and fail-closed provenance tests; no network."""
import datetime as dt
import io
import json
from pathlib import Path
import sys
import unittest
import zipfile
ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/"scripts"))
from p1_ci_context import CONFIG,REPO,authorized_event,p42_mode
from p42_build import BRANCH,WORKFLOW,SCHEMA,FULL_STEPS,PREFLIGHT_STEPS,TIMED_FULL,VerificationError,gate_contract,sha256,test_totals,verify_candidate,check_timing
SHA="a"*40
RUN,ATTEMPT=12345,1
NOW=dt.datetime(2026,12,24,10,tzinfo=dt.timezone.utc)

def event(mode="candidate",run="12345",private=True,runner="macos-15"):
    return {"repository":{"full_name":REPO,"id":CONFIG["repositoryId"],"private":private,"visibility":"private" if private else "public"},"inputs":{"build_mode":mode,"verification_run_id":run,"expected_sha":SHA,"confirm_free_quota":"true","mac_runner":runner}}

def env(mode="candidate",job=None,host="macOS",runner="macos-15"):
    return dict(GITHUB_ACTIONS="true",RUNNER_OS=host,RUNNER_ARCH="X64" if host=="Linux" else CONFIG["macRunners"][runner],RUNNER_ENVIRONMENT="github-hosted",
                GITHUB_REPOSITORY=REPO,GITHUB_REPOSITORY_ID=str(CONFIG["repositoryId"]),GITHUB_JOB=job or mode,GITHUB_EVENT_NAME="workflow_dispatch",
                GITHUB_REF=CONFIG["candidateRef"],GITHUB_WORKFLOW_REF=REPO+"/"+WORKFLOW+"@"+CONFIG["candidateRef"],
                GITHUB_SHA=SHA,GITHUB_WORKFLOW_SHA=SHA,GITHUB_RUN_ATTEMPT='1',GITHUB_ACTOR='DH-M',GITHUB_TRIGGERING_ACTOR='DH-M')

class P42CandidateContractTests(unittest.TestCase):
    def test_actual_workflow_json_yaml_manual_only_and_modes_exclusive(self):
        wf=json.loads((ROOT/WORKFLOW).read_bytes())
        self.assertEqual(set(wf["on"]),{"workflow_dispatch"})
        inputs=wf["on"]["workflow_dispatch"]["inputs"]
        self.assertEqual(inputs["build_mode"]["options"],CONFIG["buildModes"]+CONFIG["supplementalModes"])
        self.assertEqual(inputs["build_mode"]["default"],"quick")
        self.assertFalse(inputs["verification_run_id"]["required"])
        self.assertEqual(wf["permissions"],{"contents":"read","actions":"read"})
        self.assertFalse(wf["concurrency"]["cancel-in-progress"])
        self.assertEqual(wf["jobs"]["preflight"]["runs-on"],"ubuntu-24.04")
        for mode in CONFIG["buildModes"]:
            job=wf["jobs"][mode]
            self.assertEqual(job["runs-on"],"macos-15-intel")
            self.assertEqual(job["needs"],"preflight")
            for required in ("needs.preflight.result == 'success'",f"inputs.build_mode == '{mode}'",
                "github.event_name == 'workflow_dispatch'","github.repository_id == '1501670139'","github.event.repository.visibility == 'public'",
                "github.ref == '"+CONFIG["candidateRef"]+"'","github.repository == '"+REPO+"'"):
                self.assertIn(required,job["if"])
        self.assertEqual(CONFIG["bundle"],"com.dhm.aienglishstudio.spike")
        self.assertEqual(CONFIG["ipa"],"AI-English-Studio-Course-AI-unsigned.ipa")
        self.assertEqual((CONFIG["version"],CONFIG["build"]),("0.1","17"))
        self.assertIn("CURRENT_PROJECT_VERSION: '"+CONFIG["build"]+"'",(ROOT/"ios/project.yml").read_text(encoding="utf-8"))

    def test_steps_match_proof_and_only_mode_c_packages(self):
        wf=json.loads((ROOT/WORKFLOW).read_bytes())
        steps={k:{s["name"] for s in j["steps"]} for k,j in wf["jobs"].items()}
        self.assertTrue(set(FULL_STEPS)<=steps["full"])
        self.assertTrue(set(PREFLIGHT_STEPS)<=steps["preflight"])
        self.assertIn("Verify Mode B before allocating macOS",steps["preflight"])
        self.assertIn("Recheck trusted Mode B before packaging",steps["candidate"])
        self.assertIn("Package unsigned verified IPA",steps["candidate"])
        for mode in ("quick","candidate"):
            for omitted in ("Run native XCTest and UI tests","Run SwiftPM and GRDB","Verify all native screenshots","Publish validation record"):
                self.assertNotIn(omitted,steps[mode])
        for mode in ("quick","full"):self.assertNotIn("Package unsigned verified IPA",steps[mode])
        self.assertIn("Compile app and test targets without executing tests",steps["quick"])
        self.assertEqual(wf["jobs"]["full"]["name"],"Full Verification")
        self.assertEqual(wf["jobs"]["preflight"]["name"],"Preflight")
        for j in wf["jobs"].values():
            for step in j["steps"]:
                if "uses" in step:self.assertRegex(step["uses"],r"@[a-f0-9]{40}$")
                self.assertNotIn("$"+"{{ inputs.",step.get("run",""))

    def test_intel_simulator_closeout_timing_keeps_all_other_bounds(self):
        rows = [{"stage":x,"seconds":2,"startedAt":"2026-12-24T08:00:00Z","exitCode":0} for x in TIMED_FULL]
        simulator = next(r for r in rows if r["stage"] == "simulator")
        simulator["seconds"] = 8100
        check_timing(rows, runner_label="macos-15-intel", visibility="public")
        with self.assertRaises(VerificationError):
            check_timing(rows, runner_label="macos-15", visibility="public")
        simulator["seconds"] = 7201
        with self.assertRaises(VerificationError):
            check_timing(rows, runner_label="macos-15-intel", visibility="private")
        simulator["seconds"] = 8101
        with self.assertRaises(VerificationError):
            check_timing(rows, runner_label="macos-15-intel", visibility="public")
        simulator["seconds"] = 2
        rows[0]["seconds"] = 7201
        with self.assertRaises(VerificationError):
            check_timing(rows, runner_label="macos-15-intel", visibility="public")

    def test_mode_and_package_authorization(self):
        for mode in CONFIG["buildModes"]:
            ev=event(mode,"12345" if mode=="candidate" else "")
            self.assertEqual(p42_mode(env(mode),ev),mode)
            self.assertEqual(authorized_event(env(mode),ev,package=True),mode=="candidate")
            self.assertEqual(authorized_event(env(mode),ev),mode=="full")
            self.assertEqual(p42_mode(env(mode,"preflight","Linux"),ev),mode)
            self.assertFalse(authorized_event(env(mode,"preflight","Linux"),ev,package=True))
            self.assertIsNone(p42_mode(env(mode,"full" if mode!="full" else "quick"),ev))
        for bad in ("","0","-1","1;echo nope"," 12345","12345\n"):
            self.assertIsNone(p42_mode(env(),event(run=bad)))
        for mode in ("quick","full","invalid"):self.assertIsNone(p42_mode(env(mode),event(mode,"12345")))

    def test_legacy_push_pr_and_wrong_context_denied(self):
        for name in ("push","pull_request","workflow_run","repository_dispatch","schedule"):
            for marker in ("","[p42-native]","[p42-ipa]"):
                ev=event()|{"head_commit":{"message":marker}}
                self.assertFalse(authorized_event(env()|{"GITHUB_EVENT_NAME":name},ev,package=True))
                self.assertIsNone(p42_mode(env()|{"GITHUB_EVENT_NAME":name},ev))
        for patch in ({"GITHUB_REPOSITORY":"other/repo"},{"GITHUB_REF":"refs/heads/main"},
                      {"GITHUB_REF":"refs/tags/v1"},{"RUNNER_ENVIRONMENT":"self-hosted"},
                      {"GITHUB_WORKFLOW_SHA":"b"*40},{"GITHUB_WORKFLOW_REF":"evil"},
                      {"RUNNER_OS":"Linux"},{"GITHUB_ACTIONS":"false"}):
            self.assertIsNone(p42_mode(env()|patch,event()))
        for repo in ({"full_name":REPO,"id":CONFIG["repositoryId"],"private":False,"visibility":"private"},{"full_name":"fork/repo","id":CONFIG["repositoryId"],"private":True},{"full_name":REPO,"id":CONFIG["repositoryId"],"private":"true"},{"full_name":REPO,"id":999,"private":False}):
            self.assertIsNone(p42_mode(env(),event()|{"repository":repo}))

class FixtureAPI:
    def __init__(self):
        self.gates=gate_contract()
        source={"id":CONFIG["repositoryId"],"full_name":REPO}
        self.repo=source|{"private":True,"visibility":"private"}
        self.workflow={"id":200,"path":WORKFLOW,"state":"active"}
        self.run={"id":RUN,"workflow_id":200,"path":WORKFLOW,"event":"workflow_dispatch",
                  "head_branch":BRANCH,"head_sha":SHA,"status":"completed","conclusion":"success",
                  "repository":source.copy(),"head_repository":source.copy(),"run_attempt":ATTEMPT,
                  "actor":{"login":"DH-M"},"triggering_actor":{"login":"DH-M"},
                  "created_at":"2026-12-24T08:00:00Z","updated_at":"2026-12-24T09:00:00Z"}
        self.jobs=[self.job("Preflight",PREFLIGHT_STEPS),self.job("Full Verification",FULL_STEPS)]
        self.record={"schema":SCHEMA,"mode":"full","conclusion":"success","repository":REPO,"repositoryId":CONFIG["repositoryId"],"visibility":"private",
                     "branch":BRANCH,"sha":SHA,"workflow":WORKFLOW,"workflowSha":SHA,
                     "runId":RUN,"runAttempt":ATTEMPT,"finishedAt":"2026-12-24T08:55:00Z",
                     "runner":"macos-15","runnerArchitecture":"ARM64","image":"Runner image: macos-15 / fixture","xcode":"16.4","xcodeBuild":"16F6","sdk":"18.5",
                     "ios":test_totals(self.gates["ios"]),"host":test_totals(self.gates["host"]),
                     "screenshots":{"count":len(self.gates["screenshots"]),"simulator":"iPhone 12","sha256":{x+".png":"b"*64 for x in self.gates["screenshots"]}},
                     "resources":{"count":self.gates["resourceCount"],"bundleVerified":True},
                     "restartVerified":True,"gateSha256":self.gates["sha256"].copy(),
                     "stages":[{"stage":x,"startedAt":"2026-12-24T08:00:00Z","seconds":2.0,"exitCode":0} for x in TIMED_FULL],
                     "elapsedSeconds":2.0*len(TIMED_FULL),
                     "preflightStages":[{"stage":x,"startedAt":"2026-12-24T08:00:00Z","seconds":1.0,"exitCode":0} for x in ("basic","engineering")],
                     "preflightElapsedSeconds":2.0}
        self.record["courseIdentity"]={"sourceSha":SHA,"sourceShort":SHA[:12],"hostKind":"course-ai","scheme":"EnglishStudioSpike",
            "entry":"EnglishStudioSpikeApp","bundleId":CONFIG["bundle"],"version":CONFIG["version"],"build":CONFIG["build"],"sdk":"18.5","minimumOS":"17.0",
            "bundleFiles":self.gates["resourceCount"]+6,"courseAssets":self.gates["resourceCount"],"signing":"unsigned","executableSha256":"d"*64}
        self.artifacts=[{"id":300+i,"name":f"p42-{kind}-{RUN}-{ATTEMPT}","expired":False,
                         "expires_at":"2027-01-10T08:00:00Z","size_in_bytes":100,"digest":"sha256:"+"c"*64,
                         "workflow_run":{"id":RUN,"head_sha":SHA,"repository_id":CONFIG["repositoryId"]}}
                        for i,kind in enumerate(("full-verification","full-evidence","visual-review"))]
        self.record["supportingArtifacts"]={"reports":{"id":301,"digest":self.artifacts[1]["digest"]},"visual":{"id":302,"digest":self.artifacts[2]["digest"]}}
        self.sync_record();self.jobs_count=None;self.artifacts_count=None;self.downloads=0
    @staticmethod
    def job(name,steps):
        return {"name":name,"status":"completed","conclusion":"success","labels":["ubuntu-24.04" if name=="Preflight" else "macos-15"],"steps":[{"name":x,"status":"completed","conclusion":"success"} for x in steps]}
    def sync_record(self,name="verification.json"):
        buf=io.BytesIO()
        with zipfile.ZipFile(buf,"w",compression=zipfile.ZIP_DEFLATED) as z:z.writestr(name,json.dumps(self.record))
        self.zip=buf.getvalue()
        self.artifacts[0]["digest"]="sha256:"+sha256(self.zip)
        self.artifacts[0]["size_in_bytes"]=len(self.zip)
    def get(self,path):
        if path=="":return self.repo
        if path=="/actions/workflows/p42-ios.yml":return self.workflow
        if path==f"/actions/runs/{RUN}":return self.run
        if path==f"/actions/runs/{RUN}/attempts/{ATTEMPT}/jobs?per_page=100":
            return {"total_count":self.jobs_count if self.jobs_count is not None else len(self.jobs),"jobs":self.jobs}
        if path==f"/actions/runs/{RUN}/artifacts?per_page=100":
            return {"total_count":self.artifacts_count if self.artifacts_count is not None else len(self.artifacts),"artifacts":self.artifacts}
        raise VerificationError("unexpected API endpoint")
    def download(self,artifact_id):
        if artifact_id!=300:raise VerificationError("unexpected artifact ID")
        self.downloads+=1;return self.zip

class P42ProofTests(unittest.TestCase):
    def verify(self,a,dispatch_visibility=None,runner_label="macos-15"):
        state=dispatch_visibility or a.repo.get("visibility")
        return verify_candidate(a,SHA,RUN,a.gates,dispatch_visibility=state,runner_label=runner_label,now=NOW)

    def test_success_requires_official_metadata_and_digest_bound_record(self):
        a=FixtureAPI();proof=self.verify(a)
        self.assertEqual((proof["runId"],proof["runAttempt"],proof["sha"]),(RUN,ATTEMPT,SHA))
        self.assertEqual(a.downloads,1)

    def test_wrong_repo_workflow_and_run_fail_before_download(self):
        for target,key,value in [
            ("repo","private",False),("repo","id",999),("repo","full_name","other/repo"),("workflow","path","fake.yml"),("workflow","state","disabled_manually"),
            ("run","head_sha","b"*40),("run","head_branch","main"),("run","workflow_id",999),("run","path","other.yml"),
            ("run","event","push"),("run","status","in_progress"),("run","conclusion","failure"),("run","conclusion","cancelled"),
            ("run","conclusion","skipped"),("run","run_attempt",2),("run","actor",{"login":"other"}),("run","triggering_actor",{"login":"other"}),("run","head_repository",{"id":999,"full_name":REPO})]:
            with self.subTest(target=target,key=key,value=value):
                a=FixtureAPI();getattr(a,target)[key]=value
                with self.assertRaises(VerificationError):self.verify(a)
                self.assertEqual(a.downloads,0)

    def test_required_jobs_and_steps_cannot_skip_fail_or_disappear(self):
        for mutation in ("quick","missing","skipped","failed","cancelled","duplicate","partial"):
            with self.subTest(mutation=mutation):
                a=FixtureAPI()
                if mutation=="quick":a.jobs[1]["name"]="Quick Build"
                elif mutation=="missing":a.jobs[1]["steps"].pop()
                elif mutation=="duplicate":a.jobs.append(a.jobs[1])
                elif mutation=="partial":a.jobs_count=3
                else:a.jobs[1]["steps"][4]["conclusion"]=mutation
                with self.assertRaises(VerificationError):self.verify(a)

    def test_missing_expired_wrong_attempt_or_digest_artifact_fails_closed(self):
        for mutation in ("missing-report","missing-record","expired","past","wrong-attempt","duplicate","missing-digest","wrong-digest","wrong-source","partial","unsafe-zip"):
            with self.subTest(mutation=mutation):
                a=FixtureAPI()
                if mutation=="missing-report":a.artifacts.pop(1)
                elif mutation=="missing-record":a.artifacts.pop(0)
                elif mutation=="expired":a.artifacts[0]["expired"]=True
                elif mutation=="past":a.artifacts[0]["expires_at"]="2026-12-23T00:00:00Z"
                elif mutation=="wrong-attempt":a.artifacts[0]["name"]=f"p42-full-verification-{RUN}-2"
                elif mutation=="duplicate":a.artifacts.append(a.artifacts[0])
                elif mutation=="missing-digest":a.artifacts[0]["digest"]=None
                elif mutation=="wrong-digest":a.artifacts[0]["digest"]="sha256:"+"d"*64
                elif mutation=="wrong-source":a.artifacts[0]["workflow_run"]["head_sha"]="d"*40
                elif mutation=="partial":a.artifacts_count=4
                else:a.sync_record("../verification.json")
                with self.assertRaises(VerificationError):self.verify(a)

    def test_digest_valid_but_invalid_record_rejected(self):
        for key,value in [("mode","quick"),("conclusion","failure"),("runAttempt",2),("sha","c"*40),
                          ("ios",{"passed":145,"skipped":0}),("host",{"passed":52}),("screenshots",{"count":19,"sha256":{}}),
                          ("resources",{"count":109,"bundleVerified":False}),("restartVerified",False),("gateSha256",{}),("courseIdentity",{"hostKind":"synthetic-combination"}),
                          ("stages",[]),("finishedAt","2026-12-25T00:00:00Z")]:
            with self.subTest(key=key):
                a=FixtureAPI();a.record[key]=value;a.sync_record()
                with self.assertRaises(VerificationError):self.verify(a)

    def test_specific_missing_failed_or_skipped_case_rejected(self):
        for kind in ("ios","host"):
            for field in ("cases","failed","skipped","passed"):
                with self.subTest(kind=kind,field=field):
                    a=FixtureAPI();a.record[kind][field]=[] if field=="cases" else 1;a.sync_record()
                    with self.assertRaises(VerificationError):self.verify(a)

    def test_full_record_producer_and_consumer_share_real_report_contract(self):
        from tempfile import TemporaryDirectory
        from unittest.mock import patch
        import os
        import p42_build as build
        a=FixtureAPI()
        with TemporaryDirectory() as temp:
            out=Path(temp)/"p0-evidence";out.mkdir()
            def put(name,value):
                (out/name).write_text(json.dumps(value),encoding="utf-8")
            g=a.gates
            put("course-ai-device.json",a.record["courseIdentity"])
            put("simulator-summary.json",{"totalTestCount":len(g["ios"]),"passedTests":len(g["ios"]),"failedTests":0,"skippedTests":0})
            put("cases.json",{"passed":["Host/"+x for x in g["ios"]]})
            put("grdb-tests.json",{"requiredCount":len(g["host"]),"passedCount":len(g["host"]),"passedCases":g["host"]})
            shots=out/"p42-screenshots";shots.mkdir()
            # These are synthetic byte fixtures, not claimed screenshot images.
            for x in g["screenshots"]:(shots/(x+".png")).write_bytes(x.encode())
            put("p42-screenshots/metadata.json",{"pixels":{x+".png":[1170,2532] for x in g["screenshots"]},
                                                "source":SHA,"isPhysicalDevice":False,"deviceType":"iPhone 12"})
            restart={"result":"passed","label":"synthetic-cup","terminateBetweenLaunches":True,"rowCount":1,"rowID":1,"writePID":20,"readPID":21}
            put("simulator-restart.json",restart)
            put("timing.json",a.record["stages"])
            (out/"toolchain.log").write_text("Runner image: macos-15 / fixture\nXcode 16.4\nBuild version 16F6\n18.5\n",encoding="utf-8")
            (out/"bundle-audit.log").write_text(f"Course verify-bundle: {g['resourceCount']} approved course files verified.\n",encoding="utf-8")
            environment={"RUNNER_TEMP":temp,"GITHUB_JOB":"full","GITHUB_SHA":SHA,"GITHUB_WORKFLOW_SHA":SHA,"GITHUB_RUN_ID":str(RUN),
                         "GITHUB_RUN_ATTEMPT":str(ATTEMPT),"RUNNER_ARCH":"ARM64","P42_PREFLIGHT_TIMING":json.dumps(a.record["preflightStages"]),
                         "P42_REPORT_ID":"301","P42_REPORT_DIGEST":"c"*64,"P42_VISUAL_ID":"302","P42_VISUAL_DIGEST":"c"*64}
            with patch.dict(os.environ,environment),patch.object(build,"context",return_value=("full",event("full",""))),patch.object(build,"summary"):
                # A valid record must not get rejected by the consumer.
                build.make_record()
                record=json.loads((Path(temp)/"p42-verification/verification.json").read_bytes())
                build.check_record(record,SHA,RUN,ATTEMPT,g,runner_label="macos-15")
                # Invalid restart receipt fails before any credential can be issued.
                # Exact integer row contract from ci-p0-restart.py; no coercion of strings/bools.
                for changes in ({"rowID":"fixture"},{"rowID":"1"},{"rowID":True},{"rowID":0},
                                {"rowID":-1},{"rowID":2**63},{"rowID":1.0},{"rowCount":True},
                                {"label":"wrong"},{"readPID":20},{"readPID":2**31},
                                {"writePID":True},{"terminateBetweenLaunches":False},{"result":"failed"}):
                    with self.subTest(changes=changes):
                        put("simulator-restart.json",restart|changes)
                        with self.assertRaises(VerificationError):build.make_record()
                for missing in ("rowID","label","readPID"):
                    with self.subTest(missing=missing):
                        put("simulator-restart.json",{k:v for k,v in restart.items() if k!=missing})
                        with self.assertRaises(VerificationError):build.make_record()
                put("simulator-restart.json",restart)
                put("simulator-summary.json",{"totalTestCount":len(g["ios"]),"passedTests":len(g["ios"])-1,"failedTests":0,"skippedTests":1})
                with self.assertRaises(VerificationError):build.make_record()

    def test_full_retains_independent_failure_paths_and_raw_evidence(self):
        wf=json.loads((ROOT/WORKFLOW).read_bytes())
        full={s["name"]:s for s in wf["jobs"]["full"]["steps"]}
        for name in ("Verify cross-process persistence","Build Release iPhoneOS and verify bundle"):
            self.assertIn("steps.simulator.outcome == 'success'",full[name]["if"])
            self.assertIn("!cancelled()",full[name]["if"])
        self.assertIn("steps.visuals.outcome == 'success'",full["Upload native screenshots"]["if"])
        self.assertIn("p0-evidence/",full["Upload full verification reports"]["with"]["path"])
        self.assertIn("!cancelled()",full["Upload full verification reports"]["if"])
        self.assertIn("Run engineering checks on macOS",full)

    def test_owner_exact_sha_confirmation_and_new_dispatch_required(self):
        for patch in ({"GITHUB_ACTOR":"collaborator"},{"GITHUB_TRIGGERING_ACTOR":"collaborator"},
                      {"GITHUB_RUN_ATTEMPT":"2"},{"GITHUB_RUN_ATTEMPT":""}):
            self.assertIsNone(p42_mode(env()|patch,event()))
        for patch in ({"expected_sha":"b"*40},{"expected_sha":""},{"confirm_free_quota":"false"},{"confirm_free_quota":False}):
            e=event();e["inputs"].update(patch)
            self.assertIsNone(p42_mode(env(),e))
        w=json.loads((ROOT/WORKFLOW).read_bytes())
        for j in w["jobs"].values():
            for gate in ("github.actor == 'DH-M'","github.triggering_actor == 'DH-M'","github.run_attempt == '1'",
                         "inputs.expected_sha == github.sha","inputs.confirm_free_quota == true"):
                self.assertIn(gate,j["if"])

    def test_report_and_screenshot_artifact_ids_and_digests_are_receipt_bound(self):
        for index in (1,2):
            for key,value in (("id",999),("digest","sha256:"+"f"*64)):
                a=FixtureAPI();a.artifacts[index][key]=value
                with self.assertRaises(VerificationError):self.verify(a)

    def test_pagination_does_not_drop_current_attempt_or_cross_page_duplicates(self):
        a=FixtureAPI();get=a.get
        older=[{"id":9000+i,"name":"irrelevant-"+str(i)} for i in range(100)]
        def pages(path):
            if path==f"/actions/runs/{RUN}/artifacts?per_page=100":return {"total_count":103,"artifacts":older}
            if path==f"/actions/runs/{RUN}/artifacts?per_page=100&page=2":return {"total_count":103,"artifacts":a.artifacts}
            return get(path)
        a.get=pages
        self.assertEqual(self.verify(a)["runId"],RUN)
        older[0]=a.artifacts[0]
        with self.assertRaises(VerificationError):self.verify(a)

    def test_redirect_storage_request_never_receives_bearer_header(self):
        import urllib.error
        from p42_build import GithubAPI
        class Opener:
            def __init__(self,location):
                self.location=location;self.requests=[]
            def open(self,req,timeout):
                self.requests.append(req)
                if len(self.requests)==1:
                    raise urllib.error.HTTPError(req.full_url,302,"redirect",{"Location":self.location},None)
                return io.BytesIO(b"zip-bytes")
        for url in ("https://fixture.blob.core.windows.net/artifact?secret=synthetic","http://fixture.blob.core.windows.net/artifact","https://evil.invalid/zip"):
            with self.subTest(url=url):
                api=GithubAPI("synthetic-token-not-a-secret");op=Opener(url);api.opener=op
                if url.startswith("https://fixture"):
                    self.assertEqual(api.download(300),b"zip-bytes")
                    self.assertEqual(op.requests[0].get_header("Authorization"),"Bearer synthetic-token-not-a-secret")
                    self.assertIsNone(op.requests[1].get_header("Authorization"))
                else:
                    with self.assertRaises(VerificationError):api.download(300)
                    self.assertEqual(len(op.requests),1)

    def test_packager_rejects_proof_before_inspecting_bundle_or_writing_ipa(self):
        import os
        import runpy
        import tempfile
        from unittest.mock import patch
        import p42_build
        ns=runpy.run_path(str(ROOT/"scripts/ci-p0-ipa.py"))
        main=ns["main"]
        with tempfile.TemporaryDirectory() as tmp:
            ep=Path(tmp)/"event.json";ep.write_text(json.dumps(event()),encoding="utf-8")
            with patch.dict(os.environ,env()|{"GITHUB_EVENT_PATH":str(ep),"RUNNER_TEMP":tmp}),\
                 patch.object(sys,"platform","darwin"),\
                 patch.object(p42_build,"verify_from_environment",side_effect=VerificationError("bad evidence")),\
                 patch.dict(main.__globals__,{"app_tree":lambda *_:self.fail("bundle inspected without proof")}):
                with self.assertRaises(ns["PackageError"]):main()
            self.assertFalse((Path(tmp)/CONFIG["ipaDirectory"]).exists())

    def test_same_repo_public_and_private_modes_and_provenance(self):
        for private in (True, False):
            for mode in CONFIG["buildModes"]:
                with self.subTest(private=private,mode=mode):
                    ev=event(mode,"12345" if mode=="candidate" else "",private=private)
                    self.assertEqual(p42_mode(env(mode),ev),mode)
                    self.assertEqual(p42_mode(env(mode,"preflight","Linux"),ev),mode)
                    self.assertEqual(authorized_event(env(mode),ev,package=True),mode=="candidate")
                    self.assertEqual(authorized_event(env(mode),ev),mode=="full")
                    self.assertIsNone(p42_mode(env(mode)|{"GITHUB_REPOSITORY_ID":"999"},ev))
                    self.assertIsNone(p42_mode(env(mode)|{"GITHUB_EVENT_NAME":"pull_request"},ev))
                    forged=event(mode,"12345" if mode=="candidate" else "",private=private)
                    forged["repository"]["id"]=999
                    self.assertIsNone(p42_mode(env(mode),forged))
            a=FixtureAPI()
            a.repo["private"]=private;a.repo["visibility"]="private" if private else "public"
            a.record["visibility"]=a.repo["visibility"];a.sync_record()
            self.assertEqual(self.verify(a)["runId"],RUN)
            a.record["repositoryId"]=999;a.sync_record()
            with self.assertRaises(VerificationError):self.verify(a)

    def test_public_fork_or_internal_and_fake_visibility_denied(self):
        for visibility in ("internal","",None):
            ev=event(private=False);ev["repository"]["visibility"]=visibility
            self.assertIsNone(p42_mode(env(),ev))
            a=FixtureAPI();a.repo.update(private=False,visibility=visibility)
            with self.assertRaises(VerificationError):self.verify(a)
        a=FixtureAPI();a.repo.update(private=False,visibility="public")
        a.run["head_repository"]["id"]=999
        with self.assertRaises(VerificationError):self.verify(a)

    def test_visibility_must_be_explicit_and_match_current_mode_b_receipt(self):
        e=event();e["repository"].pop("visibility")
        self.assertIsNone(p42_mode(env(),e))
        a=FixtureAPI();a.repo.pop("visibility")
        with self.assertRaises(VerificationError):self.verify(a)
        for private in (True,False):
            a=FixtureAPI();a.repo.update(private=private,visibility="private" if private else "public")
            a.record["visibility"]="public" if private else "private";a.sync_record()
            with self.assertRaises(VerificationError):self.verify(a)

    def test_mode_b_proof_requires_standard_runner_job_labels(self):
        for index, label in ((0,"self-hosted"),(1,"macos-15-large"),(1,"ubuntu-24.04")):
            a=FixtureAPI();a.jobs[index]["labels"]=[label]
            with self.assertRaises(VerificationError):self.verify(a)

    def test_dispatch_live_and_full_visibility_must_all_match(self):
        from p42_build import verify_live_repository
        for private in (True,False):
            a=FixtureAPI()
            a.repo.update(private=private,visibility="private" if private else "public")
            a.record["visibility"]=a.repo["visibility"];a.sync_record()
            other="public" if private else "private"
            with self.assertRaises(VerificationError):self.verify(a,dispatch_visibility=other)
            self.assertEqual(verify_live_repository(a,event(private=private)),a.repo["visibility"])
            with self.assertRaises(VerificationError):verify_live_repository(a,event(private=not private))

    def test_standard_intel_fallback_only_and_proof_runner_bound(self):
        for mode in CONFIG["buildModes"]:
            ev=event(mode,"12345" if mode=="candidate" else "",private=False,runner="macos-15-intel")
            self.assertEqual(p42_mode(env(mode,runner="macos-15-intel"),ev),mode)
            self.assertEqual(p42_mode(env(mode,"preflight","Linux"),ev),mode)
            self.assertIsNone(p42_mode(env(mode),ev))
            wrong=event(mode,"12345" if mode=="candidate" else "",private=False,runner="macos-15-large")
            self.assertIsNone(p42_mode(env(mode),wrong))
        a=FixtureAPI();a.repo.update(private=False,visibility="public")
        a.record.update(visibility="public",runner="macos-15-intel",runnerArchitecture="X64")
        a.jobs[1]["labels"]=["macos-15-intel"];a.sync_record()
        self.assertEqual(self.verify(a,runner_label="macos-15-intel")["runner"],"macos-15-intel")
        with self.assertRaises(VerificationError):self.verify(a,runner_label="macos-15")
        with self.assertRaises(VerificationError):self.verify(a,runner_label="macos-15-large")
