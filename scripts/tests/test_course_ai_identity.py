import io
import json
from pathlib import Path
import plistlib
import tempfile
import zipfile
import struct
import sys
import unittest
from unittest.mock import patch

ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/"scripts"))
import course_ai_identity as I
from p42_build import check_course_identity, VerificationError
SH="4"*40
def binary(platform=2, signature=False, crypt=0):
    commands=struct.pack("<6I",0x32,24,platform,17<<16,18<<16|5<<8,0)+struct.pack("<6I",0x2c,24,1024,2048,crypt,0)
    if signature:commands+=struct.pack("<4I",0x1d,16,0,0)
    return struct.pack("<8I",0xfeedfacf,0x100000c,0,2,3 if signature else 2,len(commands),0,0)+commands

class CourseIdentityTests(unittest.TestCase):
    def test_no_configured_simulator_entry_in_device_binary(self):
        for marker in (b"--configured-dock14", b"FixtureTransport14", b"configuredDock14"):
            with self.assertRaisesRegex(ValueError,"simulator fixture"):
                I.executable(binary()+marker)
    def setUp(self):
        self.info={"CFBundleIdentifier":I.BUNDLE, "CFBundleExecutable":I.PRODUCT,"CFBundleVersion":"15","CFBundleShortVersionString":"0.1",
        "CFBundleDisplayName":"AI English Studio","CFBundlePackageType":"APPL","DTSDKName":"iphoneos18.5","DTPlatformName":"iphoneos",
        "MinimumOSVersion":"17.0","StudioHostKind":"course-ai","StudioSourceRevision":SH,"UIDeviceFamily":[1],
        "CFBundleSupportedPlatforms":["iPhoneOS"],"NSMicrophoneUsageDescription":"explicit","NSSpeechRecognitionUsageDescription":"on device"}
        self.files={"PkgInfo":b"APPL????","Info.plist":plistlib.dumps(self.info),I.PRODUCT:binary(),
            "GRDB-LICENSE.txt":b"license","GRDB_GRDB.bundle/PrivacyInfo.xcprivacy":b"privacy","GRDB_GRDB.bundle/Info.plist":plistlib.dumps({"CFBundleIdentifier":"grdb.swift.GRDB.resources",
            "CFBundleName":"GRDB_GRDB","CFBundlePackageType":"BNDL","CFBundleSupportedPlatforms":["iPhoneOS"],"DTSDKName":"iphoneos18.5"}),
            "Courses/x":b"asset"}
        self.allow={"x":I.digest(b"asset")}
    def verify(self, *, filepatch=None, plistpatch=None, remove=None):
        files=dict(self.files)
        if filepatch: files.update(filepatch)
        if plistpatch:files["Info.plist"]=plistlib.dumps(self.info|plistpatch)
        if remove:del files[remove]
        with patch.object(I,"LEGAL_SHA256",I.digest(b"license")), patch.object(I,"PRIVACY",I.digest(b"privacy")):
            return I.validate_payload(list(files), files.__getitem__,SH,self.allow)
    def test_unified_identity_refuses_probes_wrong_bundle_or_old_build(self):
        self.assertEqual(self.verify()["bundleFiles"],7)
        for patchval in ({"CFBundleExecutable":"StudioCombinationLab"},{"StudioHostKind":"synthetic-combination"},{"CFBundleIdentifier":I.BUNDLE+".ai08probe"},
            {"CFBundleVersion":"10"},{"CFBundleVersion":"11"},{"CFBundleVersion":"12"},{"StudioSourceRevision":"LOCAL-UNVERIFIED"},{"StudioSourceRevision":"4"*12},{"StudioSourceRevision":"a"*40},
            {"DTPlatformName":"iphonesimulator"},{"DTSDKName":"iphonesimulator18.5"},{"UIBackgroundModes":["audio"]}):
            with self.subTest(patch=patchval), self.assertRaises(ValueError):self.verify(plistpatch=patchval)
    def test_payload_allowlist_refuses_user_and_probe_bytes(self):
        for args in ({"filepatch":{"secret.txt":b"test"}},{"filepatch":{"Foo.app/Info.plist":b"bad"}},
                {"filepatch":{"GRDB_GRDB.bundle/Info.plist":plistlib.dumps({"CFBundleName":"Foreign"})}},{"filepatch":{"Courses/x":b"old"}},{"filepatch":{"PkgInfo":b"bad!"}}, {"remove":"GRDB_GRDB.bundle/PrivacyInfo.xcprivacy"}):
            with self.subTest(args=args), self.assertRaises(ValueError):self.verify(**args)
    def test_macho_platform_cryptid_and_signature_enforced(self):
        for bad in (binary(7),binary(signature=True),binary(crypt=1),binary()[:-3],b"not-macho",b""):
            with self.subTest(bad=bad[:8]), self.assertRaises(ValueError):self.verify(filepatch={I.PRODUCT:bad})
    def test_actual_zip_read_and_reject_extra_empty_or_simulator_directory(self):
        with tempfile.TemporaryDirectory() as d, patch.object(I,"LEGAL_SHA256",I.digest(b"license")), patch.object(I,"PRIVACY",I.digest(b"privacy")):
            path=Path(d)/"candidate.ipa"
            prefix="Payload/EnglishStudioSpike.app/"
            with zipfile.ZipFile(path,"w") as z:
                for n,raw in self.files.items():z.writestr(prefix+n,raw)
            self.assertEqual(I.validate_ipa(path,SH,self.allow)["executableSha256"],I.digest(binary()))
            with zipfile.ZipFile(path,"a") as z:z.writestr(prefix+"unapproved-tests/",b"")
            with self.assertRaisesRegex(ValueError,"alien IPA directory"):I.validate_ipa(path,SH,self.allow)

    def test_offline_delivery_requires_expected_official_digest_runs_and_inner_identity(self):
        with tempfile.TemporaryDirectory() as d, patch.object(I,"LEGAL_SHA256",I.digest(b"license")), patch.object(I,"PRIVACY",I.digest(b"privacy")):
            inner=io.BytesIO()
            with zipfile.ZipFile(inner,"w") as z:
                for n,raw in self.files.items():z.writestr("Payload/EnglishStudioSpike.app/"+n,raw)
            data=inner.getvalue(); identity=I.validate_ipa(io.BytesIO(data),SH,self.allow)
            ipa=I.CONFIG["ipa"]; path=Path(d)/"download.zip"; sha=I.digest(data)
            manifest={"sourceSha":SH,"sourceShort":SH[:12],"hostKind":I.HOST,"scheme":I.PRODUCT,"repository":"DH-M/AI-EnglishStudio",
                      "ref":I.CONFIG["candidateRef"],"runId":"12","runAttempt":"1","bundleId":I.BUNDLE,"marketingVersion":"0.1","buildNumber":"15",
                      "sha256":sha,"sizeBytes":len(data),"filename":ipa,"courseIdentity":identity,"executableSha256":identity["executableSha256"],
                      "signing":"unsigned","requiresLocalSigning":True,"verification":{"fullCourseIdentity":identity,"runId":8,"runAttempt":1,"sha":SH,"runner":"macos-15-intel"}}
            def write(m):
                with zipfile.ZipFile(path,"w") as z:
                    z.writestr(ipa,data);z.writestr(ipa+".sha256",sha+"  "+ipa);z.writestr("package.json",json.dumps(m));z.writestr("BUILD-AND-INSTALL.txt","test")
                return I.digest(path.read_bytes())
            good=write(manifest); self.assertEqual(I.check_delivery(path,SH,good,8,12,self.allow)["ipaSha256"],sha)
            for dig,b,c in [("0"*64,8,12),(good,9,12),(good,8,14)]:
                with self.assertRaises(ValueError):I.check_delivery(path,SH,dig,b,c,self.allow)
            for key,value in [("executableSha256","a"*64),("bundleId","other"),("runAttempt","2")]:
                bad=write(manifest|{key:value})
                with self.assertRaises(ValueError):I.check_delivery(path,SH,bad,8,12,self.allow)

    def test_full_requires_real_release_identity_not_just_sim_tests(self):
        row=self.verify()
        self.assertEqual(check_course_identity(row,SH,1),row)
        for bad in (None,{},row|{"sourceShort":"no"},row|{"courseAssets":0},row|{"executableSha256":"invalid"},row|{"signing":"adhoc"}):
            with self.assertRaises(VerificationError):check_course_identity(bad,SH,1)
    def test_build_stamp_and_exact_public_dispatch(self):
        w=json.loads((ROOT/".github/workflows/p42-ios.yml").read_bytes())
        self.assertEqual(set(w["on"]),{"workflow_dispatch"})
        self.assertEqual(w["on"]["workflow_dispatch"]["inputs"]["mac_runner"]["options"],["macos-15-intel"])
        for j in w["jobs"].values():
            for s in ["refs/heads/codex/integration-course-ai","github.event.repository.visibility == 'public'","github.event.repository.private == false",
                      "github.event.repository.fork == false","github.repository_owner_id == '62165304'","inputs.expected_sha == github.sha","github.run_attempt == '1'","inputs.confirm_free_quota == true"]:
                self.assertIn(s,j["if"])
        self.assertEqual(plistlib.loads((ROOT/"ios/ResourcesSupport/CourseBuildInfo.plist").read_bytes()),
            {"StudioHostKind":"course-ai","StudioSourceRevision":"$(STUDIO_SOURCE_REVISION)"})
        self.assertIn('STUDIO_SOURCE_REVISION="$source_revision"',(ROOT/"scripts/ci-p0-ios.sh").read_text())
    def test_embedded_strip_protection_is_present_in_both_modes(self):
        w=json.loads((ROOT/".github/workflows/p42-ios.yml").read_bytes())
        for job in ("full","candidate"):
            steps=w["jobs"][job]["steps"]
            build=next(s for s in steps if s["name"]=="Build Release iPhoneOS and verify bundle")
            self.assertIn("scripts/course_ai_identity.py device-audit",build["run"])
        self.assertIn("validate_ipa(archive,sha",(ROOT/"scripts/ci-p0-ipa.py").read_text())

if __name__=="__main__":unittest.main()
