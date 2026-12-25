"""Local negative guards; synthetic dictionaries, XML-free XCTest text, no GitHub or Xcode calls."""
import copy,importlib.util,json,os,sys,unittest
from pathlib import Path
from unittest.mock import patch
ROOT=Path(__file__).resolve().parents[3]
sys.path.insert(0,str(Path(__file__).parent))
import gate as g

def event():
    head="a"*40
    env={"GITHUB_SHA":head,"GITHUB_REPOSITORY":g.REPO,"GITHUB_REPOSITORY_ID":str(g.REPO_ID),
         "GITHUB_ACTOR":g.OWNER,"GITHUB_ACTOR_ID":str(g.OWNER_ID),"GITHUB_TRIGGERING_ACTOR":g.OWNER,
         "GITHUB_EVENT_NAME":"push","GITHUB_REF":"refs/heads/"+g.BRANCH,"GITHUB_RUN_ATTEMPT":"1",
         "GITHUB_WORKFLOW_REF":g.REPO+"/"+g.WF+"@refs/heads/"+g.BRANCH}
    ev={"repository":{"id":g.REPO_ID,"full_name":g.REPO,"owner":{"id":g.OWNER_ID,"login":g.OWNER},
                      "private":False,"visibility":"public"},"sender":{"id":g.OWNER_ID,"login":g.OWNER},
        "head_commit":{"id":head,"message":g.MARKER},"ref":env["GITHUB_REF"],"created":True,"deleted":False,
        "forced":False,"before":"0"*40,"after":head}
    return ev,env
class LocalGuards(unittest.TestCase):
    def test_only_first_owner_public_create_and_one_attempt(self):
        ev,env=event(); self.assertEqual(g.event_gate(ev,env),env['GITHUB_SHA'])
        for path,value in (('repository.private',True),('repository.visibility','private'),('repository.id',1),
                           ('sender.id',1),('head_commit.id','f'*40),('head_commit.message','other'),
                           ('created',False),('deleted',True),('forced',True),('before','1'*40),('ref','refs/heads/main')):
            e=copy.deepcopy(ev); d=e; bits=path.split('.')
            for key in bits[:-1]:d=d[key]
            d[bits[-1]]=value
            with self.subTest(path=path),self.assertRaises(ValueError):g.event_gate(e,env)
        for k,v in [('GITHUB_RUN_ATTEMPT','2'),('GITHUB_EVENT_NAME','workflow_dispatch'),('GITHUB_ACTOR','another')]:
            with self.assertRaises(ValueError):g.event_gate(ev,env|{k:v})
    def test_exact_frozen_input_set_and_test_contract(self):
        host, extra=g.build_paths()
        self.assertEqual(len(host),33)
        self.assertTrue(len(set(host+extra))==len(host+extra))
        self.assertEqual(len(set(g.expected_tests())),62)
        self.assertEqual(sum(x.startswith(g.UI+'/') for x in g.expected_tests()),3)
        self.assertEqual(extra,[g.PROJECT+'/named-tests.json'])
    def test_pipeline_is_explicit_free_no_other_refs_or_writes(self):
        wf=json.loads((ROOT/g.WF).read_bytes())
        self.assertEqual(wf['on'],{'push':{'branches':[g.BRANCH],'paths':[g.WF]}})
        self.assertEqual(wf['permissions'],{'contents':'read','actions':'read'})
        self.assertEqual(wf['jobs']['probe']['runs-on'],'macos-15-intel')
        self.assertIn('preflight',wf['jobs']['probe']['needs'])
        self.assertEqual(wf['jobs']['preflight']['if'],wf['jobs']['probe']['if'])
        self.assertNotIn('secrets.',json.dumps(wf))
        self.assertNotIn('pull_request',wf['on'])
        ups=[s for s in wf['jobs']['probe']['steps'] if s.get('uses','').startswith('actions/upload-artifact@')]
        self.assertEqual(len(ups),2)
        self.assertEqual(ups[-1]['if'],'\x24{{ success() }}')
    def test_test_tree_rejects_partial_skip_and_substituted_same_count(self):
        keys=g.expected_tests();dev={'modelName':'iPhone 12','osVersion':'18.5','platform':'iOS Simulator','architecture':'x86_64'}
        s={'result':'Passed','testFailures':[],'totalTestCount':62,'passedTests':62,'failedTests':0,
           'skippedTests':0,'expectedFailures':0,'devicesAndConfigurations':[{'device':dev}]}
        tree={'devices':[dev],'testNodes':[{'nodeType':'Test Case','result':'Passed','nodeIdentifier':k.split('/',1)[1]+'()',
            'nodeIdentifierURL':'test://com.apple.xcode/'+g.APP+'/'+k} for k in keys]}
        self.assertEqual(g.cases(s,tree),sorted(keys))
        for sub in [s|{'failedTests':1},s|{'expectedFailures':1},s|{'skippedTests':1}]:
            with self.assertRaises(ValueError):g.cases(sub,tree)
        for which in ('duplicate','bad-target','skip','missing'):
            t=copy.deepcopy(tree); n=t['testNodes']
            if which=='duplicate':n[0]=n[1]
            elif which=='missing':n.pop()
            elif which=='skip':n[0]['result']='Skipped'
            else:n[0]['nodeIdentifierURL']=n[0]['nodeIdentifierURL'].replace(g.APP,'old-scheme',1)
            with self.assertRaises(ValueError):g.cases(s,t)
    def test_native_separates_actual_sources_locks_and_sdk(self):
        script=(ROOT/g.CI/'native.sh').read_text(encoding='utf8')
        self.assertNotIn('-test-iterations',script)
        self.assertNotIn('-retry-tests-on-failure',script)
        self.assertNotIn('-only-testing',script)
        self.assertNotIn('-skip-testing',script)
        self.assertIn('SIM',script.upper());self.assertIn('build-for-testing',script)
        self.assertIn('test-without-building',script);self.assertIn('sim-products',script)
        self.assertIn('CODE_SIGNING_ALLOWED=NO',script)
        self.assertIn('generic/platform=iOS',script)
        self.assertNotIn('host-cases',script)
        self.assertTrue(script.index('gate.py" cases')<script.index('generic/platform=iOS')<script.index('gate.py" package'))
        self.assertNotIn('simarch',script[script.index('cmp "$ev/source-receipt.json"'):])

class PackagingGuards(unittest.TestCase):
    def release(self):
        return {"PRODUCT_NAME":g.APP,"PRODUCT_BUNDLE_IDENTIFIER":g.BUNDLE,"CONFIGURATION":"Release",
                "PLATFORM_NAME":"iphoneos","ARCHS":"arm64","ONLY_ACTIVE_ARCH":"NO",
                "CODE_SIGNING_ALLOWED":"NO","CODE_SIGNING_REQUIRED":"NO",
                "IPHONEOS_DEPLOYMENT_TARGET":"17.0","TARGETED_DEVICE_FAMILY":"1"}
    def test_b_knowledge_state_declarations_guard_actual_frozen_swift_source(self):
        # On Windows SwiftUI is conditional. Catch the exact native-only blocker observed
        # in 51814438588 without mistaking this source check for compiling on Xcode.
        import re, subprocess
        path="prototypes/ai-assistant/Sources/AI08Core/AI08KnowledgeView.swift"
        before=subprocess.check_output(["git","-c","safe.directory="+ROOT.as_posix(),"-C",str(ROOT),
                                        "cat-file","blob","d9bd6cb36049b5ced91447551e2521c2151984e1:"+path]).decode()
        after=g.readblob(path).decode()
        ids="query notice editing confirmDelete title explanation word phrase example caveat".split()
        def counts(source):
            result={}
            for name in ids:
                pattern=r"(?m)^\s*@State\s+private\s+var\s+"+re.escape(name)+r"(?:\s*:\s*(?:String|Bool))?\s*=\s*(?:\"\"|false)\s*$"
                result[name]=len(re.findall(pattern,source))
            return result
        self.assertFalse(all(n==1 for n in counts(before).values()))
        self.assertEqual(counts(after),dict.fromkeys(ids,1))
    def test_release_setting_negatives(self):
        ok=self.release()
        self.assertEqual(g.release_settings([{"target":g.APP,"buildSettings":ok}]),ok)
        for key,val in (("PLATFORM_NAME","iphonesimulator"),("ARCHS","x86_64"),("CODE_SIGNING_ALLOWED","YES"),
                        ("TARGETED_DEVICE_FAMILY","2"),("PRODUCT_BUNDLE_IDENTIFIER",g.BUNDLE+".tests"),
                        ("IPHONEOS_DEPLOYMENT_TARGET","18.0"),("CONFIGURATION","Debug")):
            with self.subTest(key=key),self.assertRaises(ValueError):
                g.release_settings([{"target":g.APP,"buildSettings":ok|{key:val}}])
    def binary(self,cpu=0x100000c,kind=2,platform=2,minimum=17<<16,sdk=0x120500,extra=b""):
        import struct
        cmds=struct.pack("<6I",0x32,24,platform,minimum,sdk,0)+extra
        return struct.pack("<8I",0xfeedfacf,cpu,0,kind,1+bool(extra),len(cmds),0,0)+cmds
    def test_refuse_simulator_signed_encrypted_and_other_platforms(self):
        import struct
        g.macho(self.binary())
        fixture=[self.binary(cpu=0x1000007),self.binary(kind=8),self.binary(platform=7),self.binary(minimum=16<<16),
                 self.binary(sdk=0x120400),self.binary(extra=struct.pack("<4I",0x1d,16,0,0)),
                 self.binary(extra=struct.pack("<6I",0x2c,24,0,0,1,0)),self.binary()[:-1],b"not Mach-O"]
        for i,data in enumerate(fixture):
            with self.subTest(i=i),self.assertRaises(ValueError):g.macho(data)
    def test_actual_package_entry_point_refuses_lookalikes_and_hashes_the_zip(self):
        # Only the external macOS codesign diagnostic is replaced; real filesystem, plist,
        # byte parser, frozen input hashes, 62-name tree, permissions and ZIP code all run.
        import functools,plistlib,tempfile,zipfile
        from types import SimpleNamespace
        frozen=g.readblob; real_run=g.subprocess.run
        env={"GITHUB_RUN_ID":"123456","GITHUB_SHA":"b"*40,"GITHUB_RUN_ATTEMPT":"1"}
        def codesign(args,*a,**k):
            if args[:2]==["/usr/bin/codesign","-dvv"]:
                return SimpleNamespace(returncode=1,stderr=b"code object is not signed at all")
            return real_run(args,*a,**k)
        with tempfile.TemporaryDirectory() as t, patch.dict(os.environ,env), patch.object(g,"readblob",functools.lru_cache(None)(frozen)),patch.object(g.subprocess,"run",side_effect=codesign):
            root=Path(t);app=root/"Release-iphoneos"/(g.APP+".app");ev=root/"evidence";out=root/"package"
            app.mkdir(parents=True);ev.mkdir();binary=app/g.APP;binary.write_bytes(self.binary());binary.chmod(0o755)
            pl={"CFBundleIdentifier":g.BUNDLE,"CFBundleExecutable":g.APP,"CFBundlePackageType":"APPL","DTPlatformName":"iphoneos",
                "DTSDKName":"iphoneos18.5","DTXcodeBuild":"16F6","CFBundleSupportedPlatforms":["iPhoneOS"],"MinimumOSVersion":"17.0",
                "CFBundleVersion":"1","CFBundleShortVersionString":"0.1","UIDeviceFamily":[1],
                "CFBundleDisplayName":json.loads(g.readblob(g.PROJECT+"/project.yml"))["targets"][g.APP]["settings"]["base"]["INFOPLIST_KEY_CFBundleDisplayName"]}
            pp=app/"Info.plist"; pp.write_bytes(plistlib.dumps(pl)); keys=g.expected_tests()
            dev={"modelName":"iPhone 12","osVersion":"18.5","platform":"iOS Simulator","architecture":"x86_64"}
            summary={"result":"Passed","testFailures":[],"totalTestCount":62,"passedTests":62,"failedTests":0,"skippedTests":0,"expectedFailures":0,"devicesAndConfigurations":[{"device":dev}]}
            tree={"devices":[dev],"testNodes":[{"nodeType":"Test Case","result":"Passed","nodeIdentifier":k.split("/",1)[1]+"()","nodeIdentifierURL":"test://com.apple.xcode/"+g.APP+"/"+k} for k in keys]}
            names=g.cases(summary,tree)
            paths,aux=g.build_paths()
            def rec(ns):return [{"path":n,"sha256":g.sha(g.readblob(n))} for n in sorted(ns)]
            receipt={"scheme":g.APP,"source":g.SOURCE,"verify_sha":env["GITHUB_SHA"],"repo_id":g.REPO_ID,"host_inputs":rec(paths),
                     "other_inputs":rec(aux),"synthetic_only":True,"test_manifest_sha256":g.sha(json.dumps(names).encode())}
            for n,o in [("summary",summary),("tree",tree),("source-receipt",receipt),("release-settings",self.release()),
                        ("target-settings",{}),("simulator-products",{}),("named-tests",names)]:g.dump(ev/(n+".json"),o)
            for key,val in (("NSMicrophoneUsageDescription","denied"),("NSCameraUsageDescription","denied"),
                            ("CFBundleIdentifier","com.example.other"),("UIDeviceFamily",[1,2]),("CFBundleVersion","2")):
                pp.write_bytes(plistlib.dumps(pl|{key:val}))
                with self.subTest(key=key),self.assertRaises(ValueError):g.package(app,ev,out)
                self.assertFalse(out.exists())
            pp.write_bytes(plistlib.dumps(pl))
            for extra in ("embedded.mobileprovision","real.sqlite","_CodeSignature","DeepSeek.key"):
                resource=app/extra;resource.write_bytes(b"synthetic rejection fixture")
                with self.assertRaises(ValueError):g.package(app,ev,out)
                resource.unlink()
            g.dump(ev/"summary.json",summary|{"skippedTests":1})
            with self.assertRaises(ValueError):g.package(app,ev,out)
            g.dump(ev/"summary.json",summary)
            g.dump(ev/"source-receipt.json",receipt|{"host_inputs":receipt["host_inputs"][:-1]})
            with self.assertRaises(ValueError):g.package(app,ev,out)
            g.dump(ev/"source-receipt.json",receipt)
            from contextlib import redirect_stdout
            from io import StringIO
            with redirect_stdout(StringIO()):g.package(app,ev,out)  # topology fixture; not a real device IPA
            man=json.loads((out/"manifest.json").read_bytes());zfile=out/g.IPA
            self.assertEqual(man["sha256"],g.sha(zfile.read_bytes()));self.assertEqual(man["size"],zfile.stat().st_size)
            self.assertEqual(man["github_artifact"],"ab11-package-r3-unsigned-123456-1")
            self.assertEqual(man["passed_tests"],names);self.assertFalse(man["signed"] or man["device_tested"] or man["provider_tested"])
            with zipfile.ZipFile(zfile) as z:
                self.assertEqual(man["members"],{n:g.sha(z.read(n)) for n in z.namelist()})
            with self.assertRaises(ValueError):g.package(app,ev,out)



class GateFailureEvidenceTests(unittest.TestCase):
    def test_only_one_named_png_from_the_failed_synthetic_control_test_is_public(self):
        import json,os,struct,tempfile,zlib
        from unittest.mock import patch
        def chunk(typ,data):
            return struct.pack(">I",len(data))+typ+data+struct.pack(">I",zlib.crc32(typ+data))
        ihdr=chunk(b"IHDR",struct.pack(">IIBBBBB",390,844,8,0,0,0,0))
        body=chunk(b"IDAT",zlib.compress(bytes(391*844))); tail=chunk(b"IEND",b"")
        magic=b"\x89PNG\r\n\x1a\n"; good=magic+ihdr+body+tail
        dev={"modelName":"iPhone 12","osVersion":"18.5","platform":"iOS Simulator","architecture":"x86_64"}
        failed={"nodeType":"Test Case","nodeIdentifierURL":g.FAILED_URI,"result":"Failed","children":[
                {"name":"CombinationTests.swift:88: error: AB11R3 phase=unlocked-translation","nodeType":"Failure Message"}]}
        with tempfile.TemporaryDirectory() as t,patch.dict(os.environ,{"GITHUB_SHA":"c"*40}):
            root=Path(t);export=root/"xcode-export";ev=root/"evidence";export.mkdir();ev.mkdir()
            img=export/"unique.png";img.write_bytes(good);auto=export/"private-auto.png";auto.write_bytes(b"never copy")
            def tree(case):g.dump(ev/"tree.json",{"devices":[dev],"testNodes":[case]})
            def manifest(name="unique.png",label="AB11R3GateFailure.png",duplicates=1):
                entries=[{"exportedFileName":name,"suggestedHumanReadableName":label}]*duplicates
                entries += [{"exportedFileName":auto.name,"suggestedHumanReadableName":"Automatic screenshot.png"}]
                g.dump(export/"manifest.json",[{"attachments":entries}])
            tree(failed);manifest()
            for why in ("wrong-test","passing","no-ax-failure","ambiguous","unrelated","external","crc","text"):
                tree(failed);manifest();img.write_bytes(good)
                if why=="wrong-test":tree(failed|{"nodeIdentifierURL":"another"})
                elif why=="passing":tree(failed|{"result":"Passed"})
                elif why=="no-ax-failure":tree(failed|{"children":[]})
                elif why=="ambiguous":manifest(duplicates=2)
                elif why=="unrelated":manifest(label="DefaultScreenshot.png")
                elif why=="external":manifest(name="../private-auto.png")
                elif why=="crc":img.write_bytes(good[:-1]+bytes([good[-1]^1]))
                else:img.write_bytes(magic+ihdr+chunk(b"tEXt",b"metadata never uploaded")+body+tail)
                with self.subTest(why=why),self.assertRaises(ValueError):g.export_gate_png(ev,export)
                self.assertEqual(set(p.name for p in ev.iterdir()),{"tree.json"})
            tree(failed);manifest();img.write_bytes(good);g.export_gate_png(ev,export)
            self.assertEqual((ev/"AB11R3GateFailure.png").read_bytes(),good)
            self.assertEqual(json.loads((ev/"gate-failure-screenshot.json").read_bytes())["sha256"],g.sha(good))
            self.assertFalse((ev/auto.name).exists())

if __name__=='__main__':unittest.main(verbosity=2)
