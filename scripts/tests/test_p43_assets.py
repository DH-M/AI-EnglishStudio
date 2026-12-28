"""Factual, isolated P4.3 bundle and shadowing regressions. Never open a user database."""
from pathlib import Path
import hashlib
import json
import shutil
import tempfile
import unittest
import sys

ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/"scripts"))
import p43_assets as p43

def read(path): return json.loads(path.read_bytes())
def write(path,obj): path.write_text(json.dumps(obj,ensure_ascii=False),encoding="utf-8")

class P43AssetsTests(unittest.TestCase):
    def setUp(self):
        t=tempfile.TemporaryDirectory(prefix="p43-public-assets-");self.addCleanup(t.cleanup)
        self.r=Path(t.name)
        paths=["scripts/p43_asset_edition.json","config/p43-speaking-assets.json","prototypes/p4-0/voice/audio-index.json",
               "ios/Resources/Courses/p42-formal/course.json"]
        self.c=self.r/"ios/Resources/Courses";self.m=self.c/"p43-speaking/manifest.json"
        self.a=self.r/"config/p43-speaking-assets.json"
        actual=read(ROOT/"ios/Resources/Courses/p43-speaking/manifest.json")
        paths.extend("ios/Resources/Courses/"+p for p in read(ROOT/"config/p43-speaking-assets.json")["files"])
        paths.extend("ios/Resources/Courses/"+a["path"] for a in actual["audio"] if not a["path"].startswith("p43-speaking/"))
        for rel in paths:
            q=self.r/rel;q.parent.mkdir(parents=True,exist_ok=True);shutil.copyfile(ROOT/rel,q)
    def change(self,fun):
        m=read(self.m);fun(m);write(self.m,m)
        a=read(self.a);a["files"]["p43-speaking/manifest.json"]=hashlib.sha256(self.m.read_bytes()).hexdigest();write(self.a,a)
    def bad(self):
        with self.assertRaises((ValueError,OSError,KeyError)):p43.approved_files(self.r)
    def test_complete_assets_and_no_duplicate_old_bundle_members(self):
        result=p43.approved_files(self.r)
        self.assertEqual(len(result),67)
        self.assertEqual(sum(n.endswith(".m4a") for n in result),60)
        self.assertEqual(sum(n.endswith(".png") for n in result),6)
        self.assertTrue(all(n.startswith("Courses/p43-speaking/") for n in result))
    def test_wrong_sam_kristin_binding_fails_even_if_manifest_rehashed(self):
        self.change(lambda m:m["audio"][2].update(voice="Sam"));self.bad()
    def test_discovery_and_confirmed_finding_not_interchangeable(self):
        m=read(self.m);line=lambda k:next(a for a in m["audio"] if a["id"]==k)
        self.assertEqual(line("Q04")["text"],"Oh, there it is!");self.assertEqual(line("Q18")["text"],"There it is!")
        self.assertNotEqual(line("Q04")["sha256"],line("Q18")["sha256"])
        def swap(x):
            a=next(a for a in x["audio"] if a["id"]=="Q04");a["path"]=line("Q18")["path"]
        self.change(swap);self.bad()
    def test_wrong_object_position_fails_even_if_manifest_rehashed(self):
        def move(m):next(o for o in next(p for p in m["images"] if p["id"]=="morning")["objects"] if o["id"]=="book")["placement"]="on-desk"
        self.change(move);self.bad()
    def test_legacy_audio_cannot_be_replaced_with_new_bytes(self):
        old=next(a for a in read(self.m)["audio"] if a["id"]=="W03");dest=self.c/old["path"]
        dest.write_bytes(dest.read_bytes()+b"x");self.bad()
    def test_missing_required_audio_and_unknown_file_rejected(self):
        obj=self.c/"p43-speaking/unwanted.tmp";obj.write_text("extra");self.bad();obj.unlink()
        (self.c/"p43-speaking/audio/w07.m4a").unlink();self.bad()
    def test_practice_layout_cannot_change_second_object(self):
        def move(m):next(o for o in next(p for p in m["images"] if p["id"]=="under-desk-drill")["objects"] if o["id"]=="book")["rect"][0]-=.01
        self.change(move);self.bad()
    def test_incomplete_edition_and_duplicate_line_rejected(self):
        self.change(lambda m:m["audio"].append(dict(m["audio"][0])));self.bad()
    def test_source_identity_and_missing_license_rejected(self):
        self.change(lambda m:m["sources"][0].update(license="unreviewed"));self.bad()
    def test_path_traversal_and_absolute_path_rejected(self):
        for p in ["../secret","/tmp/a","p43-speaking/../foo","p43-speaking//x","C:/Users/a"]:
            with self.assertRaises((ValueError,OSError)): p43.resolve(self.c,p)

if __name__=="__main__":unittest.main()
