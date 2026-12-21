"""P4.2.0 reuses a small allowlist of exact, already-reviewed P4.0 Sam recordings."""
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
    def test_new_audio_is_byte_identical_to_reviewed_p40_voice_and_keeps_39_prior_files(self):
        root = assets.ROOT
        approved = assets.rules(root)
        prior = {}
        for filename in ("config/p1-course-assets.json", assets.APPROVALS_P3, assets.APPROVALS_P41):
            prior.update(assets.approvals(root/filename))
        self.assertEqual(len(prior), 39)
        self.assertEqual({k: v for k, v in approved.items() if not k.startswith("p420-listening/")}, prior)
        for key, digest in prior.items():
            self.assertTrue(assets.verified(root/"ios/Resources/Courses"/key, digest))
        prototype = root/"prototypes/p4-0"
        voice = json.loads((prototype/"voice/audio-index.json").read_bytes())
        self.assertEqual((voice["voice"], voice["locale"]), ("en_US-ljspeech-high", "en-US"))
        self.assertIn("public domain", voice["licenseSource"].lower())
        lines = {c["id"]: c for c in voice["clips"]}
        embedded = json.loads((prototype/"audio.js").read_text(encoding="utf-8")
                              .split("window.P4AUDIO = ", 1)[1].strip().removesuffix(";"))
        for path in assets.P420_LINES:
            source = lines[Path(path).stem]
            self.assertEqual((source["codec"], source["container"]), ("AAC-LC", "M4A"))
            self.assertEqual(approved[path], source["sha256"])
            data = assets.verified(root/"ios/Resources/Courses"/path, approved[path])
            content_type, encoded = embedded[source["text"]].split(",", 1)
            self.assertEqual(content_type, "data:audio/mp4;base64")
            self.assertEqual(data, base64.b64decode(encoded, validate=True))
            self.assertEqual(len(data), source["bytes"])
        self.assertEqual(len(approved), 50)

    def test_missing_extra_or_mutated_p420_asset_is_rejected(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            cfg = root/"config"
            shutil.copytree(assets.ROOT/"config", cfg)
            p = root/assets.APPROVALS_P420
            approved = assets.approvals(p)
            key = "p420-listening/put-book.m4a"
            for bad in ({k: d for k, d in approved.items() if k != key},
                        {**approved, "p420-listening/learner.m4a": "0"*64}):
                p.write_text(json.dumps({"schema": 1, "files": bad}), encoding="utf-8")
                with self.assertRaisesRegex(ValueError, "approved resource set"):
                    assets.rules(root)
            broken = root/"mutated.m4a"
            broken.write_bytes((assets.ROOT/"ios/Resources/Courses"/key).read_bytes() + b"x")
            with self.assertRaisesRegex(ValueError, "hash mismatch"):
                assets.verified(broken, approved[key])
