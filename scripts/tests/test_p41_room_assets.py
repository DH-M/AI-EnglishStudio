"""P4.1 ships the exact seven approved prototype Sam lines, not the prototype or a voice model."""
import hashlib
import json
from pathlib import Path
import shutil
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import p1_assets as assets


class RoomAssetsTests(unittest.TestCase):
    def test_p41_line_bytes_are_exact_p40_sources(self):
        base = assets.ROOT
        all_rules = assets.rules(base)
        lines = {x["id"]: x for x in json.loads((base/"prototypes/p4-0/voice/audio-index.json").read_bytes())["clips"]}
        expected = {"welcome", "room", "help", "look", "cup", "book", "desk"}
        self.assertEqual({p for p in all_rules if p.startswith("p41-room/")},
                         {f"p41-room/{x}.m4a" for x in expected})
        for la in expected:
            key = f"p41-room/{la}.m4a"
            content = (base/"ios/Resources/Courses"/key).read_bytes()
            self.assertEqual(len(content), lines[la]["bytes"])
            self.assertEqual(hashlib.sha256(content).hexdigest(), all_rules[key])
            self.assertEqual(all_rules[key], lines[la]["sha256"])

    def test_p41_rejects_missing_or_additional_approved_media_name(self):
        with tempfile.TemporaryDirectory() as t:
            root = Path(t)
            cfg = root/"config"
            cfg.mkdir()
            for n in ("p1-course-assets.json", "p3-course-assets.json"):
                shutil.copyfile(assets.ROOT/"config"/n, cfg/n)
            path = root/assets.APPROVALS_P41
            expected = assets.approvals(assets.ROOT/assets.APPROVALS_P41)
            for bad in ({k: v for k, v in expected.items() if not k.endswith("/cup.m4a")},
                        dict(expected, **{"p41-room/learner.m4a": "0"*64})):
                path.write_text(json.dumps({"schema": 1, "files": bad}), encoding="utf-8")
                with self.assertRaises(ValueError):
                    assets.rules(root)
