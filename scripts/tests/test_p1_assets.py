import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
import p1_assets as assets


class AssetTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root=Path(self.temp.name)
        self.src=self.root/"ios/Resources/Courses"
        shutil.copytree(assets.ROOT/"ios/Resources/Courses/p1-probe",self.src/"p1-probe")
        (self.root/"config").mkdir()
        shutil.copyfile(assets.ROOT/"config/p1-course-assets.json",self.root/"config/p1-course-assets.json")
        self.approved=assets.rules(self.root)
        self.license=assets.ROOT/"ios/Resources/Legal/GRDB-LICENSE.txt"

    def app(self):
        path=self.root/"device.app"
        shutil.copytree(self.root/"ios/.p1-resource-stage",path)
        shutil.copyfile(self.license,path/assets.LEGAL_FILE)
        return path

    def test_stages_only_approved_original_bytes_and_is_repeatable(self):
        self.assertEqual(assets.stage(self.root),3)
        self.assertEqual(assets.stage(self.root),3)
        self.assertEqual(assets.verify_bundle(self.root,self.app()),3)

    def test_rejects_deleted_or_modified_resources(self):
        path=self.src/"p1-probe/tone.m4a"
        data=path.read_bytes()
        path.unlink()
        with self.assertRaises(ValueError):
            assets.stage(self.root)
        path.write_bytes(data+b"modified")
        with self.assertRaises(ValueError):
            assets.stage(self.root)

    def test_reviewed_update_changes_stage_without_publishing_stale_bytes(self):
        assets.stage(self.root)
        rel="p1-probe/probe.json"
        changed=(self.src/rel).read_bytes()+b"\n"
        (self.src/rel).write_bytes(changed)
        self.approved[rel]=hashlib.sha256(changed).hexdigest()
        (self.root/"config/p1-course-assets.json").write_text(json.dumps({"files":self.approved,"schema":1}),encoding="utf8")
        assets.stage(self.root)
        self.assertEqual((self.root/"ios/.p1-resource-stage/Courses"/rel).read_bytes(),changed)

    def test_ignore_private_source_outside_tree_but_reject_asset_in_wrong_location(self):
        private=self.root/"ios/SpikeApp/excluded-p1-recording.m4a"
        private.parent.mkdir()
        shutil.copyfile(self.src/"p1-probe/tone.m4a",private)
        assets.stage(self.root)
        app=self.app()
        self.assertFalse((app/private.name).exists())
        shutil.copyfile(private,app/private.name)
        with self.assertRaises(ValueError):
            assets.verify_bundle(self.root,app)

    def test_unknown_file_never_published(self):
        (self.src/"p1-probe/not-approved.m4a").write_bytes(b"synthetic")
        with self.assertRaises(ValueError):
            assets.stage(self.root)
        self.assertFalse((self.root/"ios/.p1-resource-stage").exists())

    def test_colliding_or_unsafe_asset_paths_are_rejected(self):
        manifest=self.root/"config/p1-course-assets.json"
        for key in ["P1-Probe/tone.m4a","p1-probe/../tone.m4a","p1-probe\\tone.m4a","/private.m4a","p1-probe/file.swift"]:
            with self.subTest(path=key):
                manifest.write_text(json.dumps(dict(schema=1,files={**self.approved,key:"0"*64})),encoding="utf8")
                with self.assertRaises(ValueError):
                    assets.rules(self.root)

    def test_conflicting_local_stage_is_neither_removed_nor_packaged(self):
        assets.stage(self.root)
        stranger=self.root/"ios/.p1-resource-stage/Courses/p1-probe/unknown.m4a"
        stranger.write_bytes(b"synthetic extra")
        with self.assertRaises(ValueError):
            assets.stage(self.root)
        self.assertTrue(stranger.is_file())

    def test_ipa_contains_exact_originals_and_negative_injection_fails(self):
        uri=self.root/"test.ipa"
        def make(mode):
            with zipfile.ZipFile(uri,"w") as z:
                z.writestr("Payload/Fixture.app/Info.plist",b"stub")
                if mode != "no-license":
                    z.writestr("Payload/Fixture.app/"+assets.LEGAL_FILE,self.license.read_bytes() if mode!="wrong-license" else b"bad")
                for rel in self.approved:
                    if mode!="missing" or not rel.endswith(".m4a"):
                        data=(self.src/rel).read_bytes()
                        z.writestr("Payload/Fixture.app/Courses/"+rel,data if mode!="changed" else data+b"x")
                if mode=="wrong-owner":
                    z.writestr("Payload/Fixture.app/Private/excluded-p1-recording.m4a",b"synthetic")
                elif mode=="case-collision":
                    z.writestr("Payload/Fixture.app/COURSES/P1-PROBE/TONE.M4A",b"synthetic")
        make("ok")
        self.assertEqual(assets.verify_ipa(self.root,uri),3)
        for mode in ("missing","changed","wrong-owner","case-collision","no-license","wrong-license"):
            with self.subTest(mode=mode),self.assertRaises(ValueError):
                make(mode)
                assets.verify_ipa(self.root,uri)

    def test_app_must_contain_exact_pinned_license(self):
        assets.stage(self.root)
        app=self.app()
        (app/assets.LEGAL_FILE).write_bytes(b"another license")
        with self.assertRaises(ValueError):
            assets.verify_bundle(self.root,app)
        (app/assets.LEGAL_FILE).unlink()
        with self.assertRaises(ValueError):
            assets.verify_bundle(self.root,app)

    def test_git_approved_file_tracking_and_real_ignored_negative(self):
        shutil.copyfile(assets.ROOT/".gitignore",self.root/".gitignore")
        (self.root/"ios/SpikeApp").mkdir()
        def git(*args,**kwargs):
            return subprocess.run(["git",*args],cwd=self.root,capture_output=True,check=kwargs.get("check",True))
        git("init","-q")
        git("add","--",".gitignore","ios/Resources")
        with patch.dict(os.environ,{"GITHUB_ACTIONS":"true"}):
            self.assertEqual(assets.ci_sentinel(self.root),3)
            self.assertTrue((self.root/"ios/SpikeApp/excluded-p1-recording.m4a").is_file())
            for name in ["recordings/personal.m4a","ios/Resources/Courses/p1-probe/personal.m4a",
                         "elsewhere/tone.m4a","elsewhere/voice.M4A",
                         "ios/Resources/Courses/starter-en/assets/audio/unknown.m4a","elsewhere/voice.WAV"]:
                self.assertEqual(git("check-ignore","--no-index","-q",name,check=False).returncode,0)
            git("add","-f","--","ios/SpikeApp/excluded-p1-recording.m4a")
            with self.assertRaises(ValueError):
                assets.git_audit(self.root)
            git("rm","--cached","--","ios/SpikeApp/excluded-p1-recording.m4a")
            git("rm","--cached","--","ios/Resources/Courses/p1-probe/tone.m4a")
            with self.assertRaises(ValueError):
                assets.ci_sentinel(self.root)

    def test_p3_reviews_manifest_and_rejects_unapproved_course_audio(self):
        pack=self.src/"starter-en"
        clip=pack/"assets/audio/listen.m4a"
        clip.parent.mkdir(parents=True)
        clip.write_bytes(b"synthetic course media")
        checksum=hashlib.sha256(clip.read_bytes()).hexdigest()
        p3=self.root/assets.APPROVALS_P3
        media={"path":"assets/audio/listen.m4a","sha256":checksum}
        def publish(index):
            data=json.dumps({"assets":index}).encode("utf-8")
            (pack/"manifest.json").write_bytes(data)
            p3.write_text(json.dumps({"schema":1,"files":{
                "starter-en/manifest.json":hashlib.sha256(data).hexdigest(),
                "starter-en/assets/audio/listen.m4a":checksum}}),encoding="utf-8")
        publish([media])
        self.assertEqual(assets.stage(self.root),5)
        self.assertEqual(assets.verify_bundle(self.root,self.app()),5)
        ipa=self.root/"p3-course.ipa"
        def write_ipa(include_media):
            prefix="Payload/Fixture.app/"
            with zipfile.ZipFile(ipa,"w") as z:
                z.writestr(prefix+"Info.plist",b"stub")
                z.writestr(prefix+assets.LEGAL_FILE,self.license.read_bytes())
                for rel in assets.rules(self.root):
                    if include_media or rel != "starter-en/assets/audio/listen.m4a":
                        z.write(self.src/rel,prefix+"Courses/"+rel)
        write_ipa(True)
        self.assertEqual(assets.verify_ipa(self.root,ipa),5)
        write_ipa(False)
        with self.assertRaises(ValueError):
            assets.verify_ipa(self.root,ipa)
        for bad in ([media,media], [media | {"sha256":"0"*64}], [media | {"path":"assets/audio/unapproved.m4a"}]):
            with self.subTest(index=bad),self.assertRaises(ValueError):
                publish(bad)
                assets.stage(self.root)
        publish([media])
        clip.with_name("unapproved.m4a").write_bytes(b"must not publish")
        with self.assertRaises(ValueError):
            assets.stage(self.root)
