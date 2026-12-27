"""The 07H evidence list must not silently replace V2 or R2 captures."""
import json
from pathlib import Path
import runpy
import unittest

ROOT = Path(__file__).resolve().parents[2]
GATE = runpy.run_path(str(ROOT / "scripts/p42-snapshots.py"))
EXPECTED = set("""
P42-Listen P42-PlaceA P42-PlaceA1 P42-Help P42-WordCard P42-CloseListening P42-Summary
P42-FormalListen P42-FormalPlace P42-FormalHelp P42-FormalSummary P42-FormalLarge
P42H-Home-Fresh P42H-Home-Resume P42H-Home-Large P42H-Listening-Menu P42H-Word
P42H-ExploreCard P42H-SummaryHome
P42H-DeskCard-Translations P42H-EmbeddedCard-Large P42H-Recap-Translation
CourseAI-BuildIdentityLarge CourseAI-OfflineGuidance
Course12-JadeOrb Course12-Compact Course12-Expanded
""".split())


class SnapshotGate07HTests(unittest.TestCase):
    def test_named_production_captures_preserve_every_legacy_artifact_and_exclude_preview(self):
        self.assertEqual(GATE["NAMES"], EXPECTED)
        for name in EXPECTED:
            with self.subTest(name=name):
                self.assertEqual(GATE["LABEL"].match(name + "_0.png")[1], name)
        for irrelevant in ["P42H-FourCardPreview", "P42H-WordCard", "P42-FormalLargeSpoof", "P42-PlaceA2"]:
            self.assertIsNone(GATE["LABEL"].match(irrelevant))

    def test_new_captures_are_emitted_by_registered_ui_tests(self):
        required = set(json.loads((ROOT / "config/p1-required-xctests.json").read_bytes()))
        found = {}
        import re
        for src in (ROOT / "ios/ShellUITests").glob("*.swift"):
            suite = case = None
            for line in src.read_text(encoding="utf-8").splitlines():
                s = re.search(r"\bclass\s+(\w+)\s*:\s*XCTestCase", line)
                if s: suite, case = s[1], None
                t = re.search(r"\bfunc\s+(test\w+)\(", line)
                if t: case = t[1]
                for name in re.findall(r'\bsnap\(\s*\w+\s*,\s*"((?:P42H|Course12)-[A-Za-z-]+)"\s*\)',line):
                    if name not in EXPECTED: continue
                    self.assertNotIn(name,found, "duplicate evidence label")
                    found[name] = f"{suite}/{case}"
        self.assertEqual(set(found),{x for x in EXPECTED if x.startswith(("P42H-","Course12-"))})
        self.assertTrue(set(found.values()) <= required, found)
