"""Exact approvals for preserved P4.0 Sam clips and three user-selected Kristin word clips."""
import base64
import json
from pathlib import Path
import shutil
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import p1_assets as assets


class ListeningAssetTests(unittest.TestCase):
    def test_eight_sam_clips_are_byte_identical_to_p40_and_keep_39_prior_files(self):
        root = assets.ROOT
        approved = assets.rules(root)
        prior = {}
        for filename in ("config/p1-course-assets.json", assets.APPROVALS_P3, assets.APPROVALS_P41):
            prior.update(assets.approvals(root/filename))
        self.assertEqual(len(prior), 39)
        self.assertEqual({k: v for k, v in approved.items() if not k.startswith(("p420-listening/", "p42-formal/", "p43-speaking/"))}, prior)
        for key, digest in prior.items():
            self.assertTrue(assets.verified(root/"ios/Resources/Courses"/key, digest))
        prototype = root/"prototypes/p4-0"
        voice = json.loads((prototype/"voice/audio-index.json").read_bytes())
        self.assertEqual((voice["voice"], voice["locale"]), ("en_US-ljspeech-high", "en-US"))
        self.assertIn("public domain", voice["licenseSource"].lower())
        lines = {c["id"]: c for c in voice["clips"]}
        embedded = json.loads((prototype/"audio.js").read_text(encoding="utf-8")
                              .split("window.P4AUDIO = ", 1)[1].strip().removesuffix(";"))
        self.assertEqual(len(assets.P420_SAM_LINES), 8)
        for path in assets.P420_SAM_LINES:
            source = lines[Path(path).stem]
            self.assertEqual((source["codec"], source["container"]), ("AAC-LC", "M4A"))
            self.assertEqual(approved[path], source["sha256"])
            data = assets.verified(root/"ios/Resources/Courses"/path, approved[path])
            content_type, encoded = embedded[source["text"]].split(",", 1)
            self.assertEqual(content_type, "data:audio/mp4;base64")
            self.assertEqual(data, base64.b64decode(encoded, validate=True))
            self.assertEqual(len(data), source["bytes"])
        self.assertEqual(sum(not k.startswith(("p42-formal/","p43-speaking/")) for k in approved), 50)

    def test_r2_whole_words_match_exact_approved_audition_and_keep_old_course_cup(self):
        root = assets.ROOT
        approved = assets.rules(root)
        courses = root/"ios/Resources/Courses"
        prov = json.loads((root/"config/p420-r2-kristin-provenance.json").read_bytes())
        clip_hashes = {
            "book": "2c73cc6776ad3819aeb7430e616ab6afecfd2d89bd21ba531fae6250c535b2ee",
            "cup": "448471dbbd23325d614d8d4c477f32b213c95b7859909773ebfa41334405f8a4",
            "desk": "b449a717b8d5949510eec14eae5f15573b95669612b89feb63aef1ba28d10ade",
        }
        self.assertEqual(prov["selectedSource"], "B")
        self.assertEqual(prov["source"]["model"], "en_US-kristin-medium")
        self.assertEqual(prov["source"]["revision"], "bae641dcb5a608cff81ccaf7ff018baaca1a33e1")
        self.assertEqual(prov["previewZipSha256"], "22f3220ee1ff6312f2e4484f7993e00f363bef71f1d756e2ad5de49af632e2c9")
        self.assertEqual(len(prov["clips"]), 3)
        self.assertEqual({x["approvedPath"] for x in prov["clips"]}, assets.P420_KRISTIN_WORDS)
        self.assertEqual(set(assets.read_courses(courses, approved)), set(approved))
        old_sam = {c["id"]: c["sha256"] for c in json.loads(
            (root/"prototypes/p4-0/voice/audio-index.json").read_bytes())["clips"]}
        for clip in prov["clips"]:
            word = clip["word"]
            self.assertEqual(clip["approvedPath"], f"p420-listening/word-{word}-kristin-r2-v1.m4a")
            self.assertEqual(clip["renderedText"], word.capitalize()+".")
            self.assertEqual(clip["approvedSha256"], clip_hashes[word])
            self.assertEqual(approved[clip["approvedPath"]], clip_hashes[word])
            self.assertEqual(clip["previousSamSha256"], old_sam["word-"+word])
            self.assertNotEqual(clip_hashes[word], old_sam["word-"+word])
            self.assertEqual(len(assets.verified(courses/clip["approvedPath"], clip_hashes[word])), clip["bytes"])
            self.assertFalse((courses/f"p420-listening/word-{word}.m4a").exists())
        old_course_cup = "starter-en/assets/audio/cup.m4a"
        self.assertEqual(approved[old_course_cup], old_sam["word-cup"])
        self.assertTrue(assets.verified(courses/old_course_cup, old_sam["word-cup"]))

    def test_missing_extra_or_mutated_p420_asset_is_rejected(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            cfg = root/"config"
            shutil.copytree(assets.ROOT/"config", cfg)
            p = root/assets.APPROVALS_P420
            approved = assets.approvals(p)
            key = "p420-listening/word-book-kristin-r2-v1.m4a"
            for bad in ({k: d for k, d in approved.items() if k != key},
                        {**approved, "p420-listening/learner.m4a": "0"*64},
                        {**{k: d for k, d in approved.items() if k != key},
                         "p420-listening/word-book.m4a": approved[key]}):
                p.write_text(json.dumps({"schema": 1, "files": bad}), encoding="utf-8")
                with self.assertRaisesRegex(ValueError, "approved resource set"):
                    assets.rules(root)
            broken = root/"mutated.m4a"
            broken.write_bytes((assets.ROOT/"ios/Resources/Courses"/key).read_bytes() + b"x")
            with self.assertRaisesRegex(ValueError, "hash mismatch"):
                assets.verified(broken, approved[key])

            courses = root/"Courses"
            shutil.copytree(assets.ROOT/"ios/Resources/Courses", courses)
            allowed = assets.rules(assets.ROOT)
            original = (courses/key).read_bytes()
            (courses/key).unlink()
            with self.assertRaisesRegex(ValueError, "missing"):
                assets.read_courses(courses, allowed)
            (courses/key).write_bytes(original + b"x")
            with self.assertRaisesRegex(ValueError, "hash mismatch"):
                assets.read_courses(courses, allowed)
            (courses/key).write_bytes(original)
            (courses/"p420-listening/word-book.m4a").write_bytes(original)
            with self.assertRaisesRegex(ValueError, "unexpected"):
                assets.read_courses(courses, allowed)
