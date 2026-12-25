"""Offline/synthetic CI policy and evidence checks. No network or Apple tool invocation."""
import importlib.util
import json
from pathlib import Path
import re
import struct
import unittest
HERE=Path(__file__).resolve().parent
ROOT=HERE.parents[2]
spec=importlib.util.spec_from_file_location("ai02_gate",HERE/"gate.py")
g=importlib.util.module_from_spec(spec); spec.loader.exec_module(g)
def sample():
    sha="a"*40; ref="refs/heads/"+g.BRANCH
    r={"id":g.REPO_ID,"full_name":g.REPO,"owner":{"id":g.OWNER_ID,"login":g.OWNER},"private":False,"visibility":"public"}
    e={"repository":r,"sender":{"id":g.OWNER_ID,"login":g.OWNER},"created":True,"deleted":False,"forced":False,
       "before":"0"*40,"after":sha,"ref":ref,"head_commit":{"id":sha,"message":g.MARKER}}
    env={"GITHUB_SHA":sha,"GITHUB_REPOSITORY":g.REPO,"GITHUB_REPOSITORY_ID":str(g.REPO_ID),"GITHUB_ACTOR_ID":str(g.OWNER_ID),
         "GITHUB_ACTOR":g.OWNER,"GITHUB_TRIGGERING_ACTOR":g.OWNER,"GITHUB_EVENT_NAME":"push","GITHUB_REF":ref,
         "GITHUB_RUN_ATTEMPT":"1","GITHUB_WORKFLOW_REF":g.REPO+"/"+g.WF+"@"+ref}
    return e,env
class GuardTests(unittest.TestCase):
    def test_only_authorized_public_branch_creation(self):
        e,env=sample(); self.assertEqual(g.event_gate(e,env),env["GITHUB_SHA"])
        for k,value in [("created",False),("before","1"*40),("deleted",True),("forced",True),("after","b"*40),
                        ("ref","refs/heads/main"),("sender",{"id":1,"login":"other"})]:
            with self.subTest(k=k),self.assertRaises(ValueError): g.event_gate({**e,k:value},env)
        for k,v in [("GITHUB_RUN_ATTEMPT","2"),("GITHUB_EVENT_NAME","pull_request"),("GITHUB_TRIGGERING_ACTOR","other"),
                    ("GITHUB_SHA","b"*40),("GITHUB_WORKFLOW_REF","wrong"),("GITHUB_REPOSITORY_ID","2")]:
            with self.subTest(k=k),self.assertRaises(ValueError): g.event_gate(e,{**env,k:v})
        for k,v in [("private",True),("visibility","internal"),("full_name","other/test"),("id",g.REPO_ID+1)]:
            with self.subTest(k=k),self.assertRaises(ValueError): g.event_gate({**e,"repository":{**e["repository"],k:v}},env)
        with self.assertRaises(ValueError): g.event_gate({**e,"head_commit":{**e["head_commit"],"message":"ordinary push"}},env)
    def test_workflow_free_gate_and_evidence(self):
        w=json.loads((ROOT/g.WF).read_bytes())
        self.assertEqual(w["on"],{"push":{"branches":[g.BRANCH],"paths":[g.WF]}})
        self.assertEqual(w["permissions"],{"contents":"read","actions":"read"})
        self.assertEqual(set(w["jobs"]),{"preflight","probe"})
        a,b=w["jobs"]["preflight"],w["jobs"]["probe"]
        self.assertEqual((a["runs-on"],b["runs-on"]),("ubuntu-24.04","macos-15-intel"))
        self.assertEqual(b["needs"],"preflight"); self.assertEqual(a["if"],b["if"])
        for s in ["github.event.created == true","github.event.repository.private == false","github.event.before == ",
                  "github.repository_id == '1501670139'","github.actor_id == '62165304'","github.run_attempt == '1'",g.BRANCH,g.MARKER]:
            self.assertIn(s,b["if"])
        for job in [a,b]:
            steps=job["steps"]; self.assertEqual(steps[0]["with"]["ref"],"${{ github.sha }}")
            self.assertIs(steps[0]["with"]["persist-credentials"],False)
            self.assertEqual(steps[0]["uses"],"actions/checkout@11bd71901bbe5b1630ceea73d27597364c9af683")
            self.assertTrue(steps[1]["run"].endswith("/gate.py authorize"))
            self.assertEqual(steps[1]["env"],{"AI02_REPO_TOKEN":"${{ github.token }}"})
        self.assertNotIn("secrets.",json.dumps(w)); self.assertLessEqual(b["timeout-minutes"],50)
        for step in b["steps"][-2:]:
            self.assertEqual(step["uses"],"actions/upload-artifact@ea165f8d65b6e75b540449e92b4886f43607fa02")
        self.assertEqual(b["steps"][-1]["if"],"${{ success() }}")
        self.assertEqual(b["steps"][-2]["if"],"${{ always() }}")
    def test_frozen_tests_and_only_probe_native_pipeline(self):
        host=ROOT/"prototypes/ai-assistant/ConfigProbeHost"
        f=(host.parent/"Tests/AI08CoreTests/AI08DeepSeekTests.swift").read_text(encoding="utf-8")
        t=(host/"UITests/AI08ColdStartUITests.swift").read_text(encoding="utf-8")
        rx=r"\bfunc (test[A-Za-z0-9_]+)\("
        self.assertEqual(g.EXPECTED,{"AI08DeepSeekTests/"+n for n in re.findall(rx,f)}
                         | {"AI08ColdStartUITests/"+n for n in re.findall(rx,t)})
        self.assertEqual(len(g.EXPECTED),14)
        shell=(HERE/"native.sh").read_text(encoding="utf-8")
        for s in [g.HOST,"--detach","--host-sha","CODE_SIGNING_ALLOWED=NO","CODE_SIGNING_REQUIRED=NO",
                  "-parallel-testing-enabled NO","test-without-building","get test-results summary","get test-results tests",
                  "-configuration Release","generic/platform=iOS"]:
            self.assertIn(s,shell)
        self.assertLess(shell.index('gate.py" cases'),shell.index("-configuration Release"))
        for unsafe in ("p42_build","DEEPSEEK_API_KEY","-allowProvisioningUpdates","xcodebuild -exportArchive"):
            self.assertNotIn(unsafe,shell)
    def test_actual_target_build_settings_separate_products_and_hosts(self):
        from copy import deepcopy
        rows={}
        for name,suffix in [(g.APP,""),(g.APP+"Tests",".tests"),(g.APP+"UITests",".uitests")]:
            fn=name+(".app" if name==g.APP else ".xctest")
            s={"PRODUCT_NAME":name,"PRODUCT_MODULE_NAME":name,"EXECUTABLE_NAME":name,"FULL_PRODUCT_NAME":fn,
               "WRAPPER_NAME":fn,"EXECUTABLE_PATH":fn+"/"+name,"PRODUCT_BUNDLE_IDENTIFIER":g.BUNDLE+suffix,
               "CODE_SIGNING_ALLOWED":"NO","CODE_SIGNING_REQUIRED":"NO","PLATFORM_NAME":"iphonesimulator","CONFIGURATION":"Debug","ARCHS":"x86_64","ONLY_ACTIVE_ARCH":"YES"}
            if suffix==".uitests": s["TEST_TARGET_NAME"]=g.APP
            rows[name]=[{"target":name,"buildSettings":s}]
        self.assertEqual(len(g.effective(rows)),3)
        for name,k,v in [(g.APP+"Tests","PRODUCT_NAME",""),(g.APP+"UITests","PRODUCT_MODULE_NAME",g.APP+"Tests"),
                         (g.APP+"Tests","FULL_PRODUCT_NAME",".xctest"),(g.APP+"Tests","EXECUTABLE_PATH",".xctest/"),
                         (g.APP+"Tests","TEST_HOST","/Apps/EnglishStudioSpike.app/EnglishStudioSpike"),
                         (g.APP+"Tests","BUNDLE_LOADER","/some/other"),(g.APP+"UITests","TEST_TARGET_NAME","EnglishStudioSpike"),
                         (g.APP,"CODE_SIGNING_ALLOWED","YES"),(g.APP+"Tests","ARCHS","arm64 x86_64"),(g.APP+"UITests","ONLY_ACTIVE_ARCH","NO")]:
            with self.subTest(name=name,key=k),self.assertRaises(ValueError):
                wrong=deepcopy(rows);wrong[name][0]["buildSettings"][k]=v;g.effective(wrong)
        shell=(HERE/"native.sh").read_text(encoding="utf-8")
        self.assertLess(shell.index("-showBuildSettings -json"),shell.index("build-for-testing"))
        self.assertIn('gate.py" settings "$work/settings" "$ev/target-settings.json"',shell)
    def test_intel_simulator_artifacts_and_release_arm64_are_independent(self):
        def binary(cpu=0x01000007,kind=2,platform=7):
            cmd=struct.pack("<6I",0x32,24,platform,17<<16,18<<16|5<<8,0)
            return struct.pack("<8I",0xfeedfacf,cpu,0,kind,1,len(cmd),0,0)+cmd
        g.x86_sim_binary(binary());g.x86_sim_binary(binary(kind=8))
        for bad in [binary(cpu=0x0100000c),binary(platform=2),binary(kind=6),binary()[:-4],b"invalid"]:
            with self.assertRaises(ValueError): g.x86_sim_binary(bad)
        g.assert_module_inventory(["x86_64-apple-ios-simulator.swiftmodule"])
        for mods in [[],["arm64-apple-ios-simulator.swiftmodule"],["x86_64.swiftmodule","arm64.swiftmodule"]]:
            with self.assertRaises(ValueError): g.assert_module_inventory(mods)
        release={"PRODUCT_NAME":g.APP,"PRODUCT_BUNDLE_IDENTIFIER":g.BUNDLE,"CONFIGURATION":"Release","PLATFORM_NAME":"iphoneos",
                 "ARCHS":"arm64","CODE_SIGNING_ALLOWED":"NO","CODE_SIGNING_REQUIRED":"NO","ONLY_ACTIVE_ARCH":"NO"}
        self.assertEqual(g.release_settings([{"target":g.APP,"buildSettings":release}])["ARCHS"],"arm64")
        for k,v in [("ARCHS","x86_64"),("CONFIGURATION","Debug"),("PLATFORM_NAME","iphonesimulator"),("CODE_SIGNING_ALLOWED","YES")]:
            with self.assertRaises(ValueError): g.release_settings([{"target":g.APP,"buildSettings":{**release,k:v}}])
        shell=(HERE/"native.sh").read_text(encoding="utf-8")
        self.assertIn('simarch=(ARCHS=x86_64 ONLY_ACTIVE_ARCH=YES)',shell)
        self.assertIn('simopts=("${simarch[@]}" -configuration Debug',shell)
        self.assertNotIn("simarch",shell.split('gate.py" cases "$ev"',1)[1])
        self.assertLess(shell.index('gate.py" sim-products'),shell.index("test-without-building"))
    def test_r4_default_single_pass_no_retry_or_repeat_flag(self):
        shell=(HERE/"native.sh").read_text(encoding="utf-8")
        launches=[line.strip() for line in shell.splitlines() if line.lstrip().startswith("xcodebuild ") and "test-without-building" in line]
        self.assertEqual(len(launches),1)
        self.assertIn("-resultBundlePath",launches[0]); self.assertIn("-parallel-testing-enabled NO",shell)
        for flag in ("-test-iterations", "-retry-tests-on-failure", "-run-tests-until-failure", "-test-repetition-relaunch-enabled", "-skip-testing", "-only-testing"):
            self.assertNotIn(flag,shell)
        self.assertEqual(len(g.EXPECTED),14)
    def test_exact_named_results_no_skip_no_extra(self):
        def leaf(n): return {"nodeType":"Test Case","nodeIdentifier":n+"()","result":"Passed"}
        nodes=[leaf(n) for n in sorted(g.EXPECTED)]; tree={"testNodes":[{"children":nodes}]}
        summary={"totalTestCount":14,"passedTests":14,"failedTests":0,"skippedTests":0}
        self.assertEqual(g.cases(summary,tree),sorted(g.EXPECTED))
        for x in [nodes[:-1],nodes+[nodes[0]],nodes[:-1]+[leaf("Other/testExtra")],
                  nodes[:-1]+[{**nodes[-1],"result":"Skipped"}]]:
            with self.assertRaises(ValueError): g.cases(summary,{"testNodes":x})
        for k,v in [("totalTestCount",15),("passedTests",13),("failedTests",1),("skippedTests",1),("passedTests","14")]:
            with self.assertRaises(ValueError): g.cases({**summary,k:v},tree)
    def test_thin_unsigned_unencrypted_device_fixture(self):
        def fixture(platform=2,cmd=None):
            c=struct.pack("<6I",0x32,24,platform,17<<16,18<<16|5<<8,0)
            if cmd==0x1d: c+=struct.pack("<4I",cmd,16,0,0)
            if cmd==0x2c: c+=struct.pack("<6I",cmd,24,0,0,1,0)
            return struct.pack("<8I",0xfeedfacf,0x100000c,0,2,1+(cmd is not None),len(c),0,0)+c
        g.macho(fixture())
        for binary in [fixture(7),fixture(cmd=0x1d),fixture(cmd=0x2c),b"not-a-binary",fixture()[:-4]]:
            with self.assertRaises(ValueError): g.macho(binary)
    def test_other_workflows_do_not_match(self):
        p=ROOT/".github/workflows"
        self.assertEqual({i.name for i in p.glob("*.yml")},{"p31-ios.yml","p41-ios.yml","p42-ios.yml",Path(g.WF).name})
        self.assertEqual(set(json.loads((p/"p42-ios.yml").read_bytes())["on"]),{"workflow_dispatch"})
        for name,require in [("p31-ios.yml","branches: ['feat/p3-1-design-alignment', 'main']"),
                             ("p41-ios.yml","branches: ['feat/p4-1-native-my-room']")]:
            v=(p/name).read_text(encoding="utf-8"); self.assertIn("push:\n    "+require,v); self.assertNotIn(g.BRANCH,v)
if __name__=="__main__": unittest.main(verbosity=2)
