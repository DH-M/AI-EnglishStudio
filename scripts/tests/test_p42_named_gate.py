"""The named native gate must not silently omit V2.0 tests.

Source inventory checks the project's simple XCTestCase declarations; this does
not execute Swift. Real CI compares the independently enumerated XCTest output.
"""
from collections import Counter
import json
from pathlib import Path
import re
import sys
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from p1_xctests import verify


def registered(root, directories):
    cases = []
    for directory in directories:
        for src in (root / directory).rglob("*.swift"):
            content = src.read_text(encoding="utf-8")
            suite = None
            # Current test targets use direct XCTestCase subclasses and zero-arg
            # test methods, including @MainActor. Fail closed on unknown ownership.
            for line in content.splitlines():
                cls = re.match(r"^\s*(?:@\w+\s+)*(?:final\s+)?class\s+(\w+)\s*:\s*XCTestCase\b", line)
                if cls:
                    suite = cls[1]
                method = re.match(r"^\s*(?:@\w+\s+)*(?:override\s+)?func\s+(test\w+)\s*\(\s*\)", line)
                if method:
                    if suite is None:
                        raise ValueError(f"unassigned test in {src.name}: {method[1]}")
                    cases.append(f"{suite}/{method[1]}")
    return cases


class P42NamedGateTests(unittest.TestCase):
    def test_each_native_test_definition_is_registered_exactly_once(self):
        for filename, directories in [
            ("p1-required-xctests.json", ("ios/SpikeTests", "ios/ResourceTests", "ios/ShellUITests", "packages/CourseAssistantKit/Tests/CourseAssistantKitTests")),
            ("p2-required-host-tests.json", ("packages/LocalDataSpike/Tests",)),
        ]:
            with self.subTest(manifest=filename):
                expected = json.loads((ROOT / "config" / filename).read_bytes())
                found = registered(ROOT, directories)
                self.assertEqual(len(expected), len(set(expected)), "duplicate required identity")
                self.assertEqual(len(found), len(set(found)), "duplicate Swift test identity")
                self.assertTrue(found)
                self.assertEqual(Counter(found), Counter(expected))

    def test_unified_targets_preserve_actual_test_bundle_ownership_and_package_inventory(self):
        targets=json.loads((ROOT/"config/course-ai-ios-targets.json").read_bytes())
        roots={"EnglishStudioSpikeTests":["ios/SpikeTests","ios/ResourceTests"],"EnglishStudioShellUITests":["ios/ShellUITests"],
               "CourseAssistantKitAcceptanceTests":["packages/CourseAssistantKit/Tests/CourseAssistantKitTests"]}
        self.assertEqual(set(targets),set(roots))
        for target,dirs in roots.items():
            self.assertEqual(targets[target],sorted(registered(ROOT,dirs)))
        pkg=json.loads((ROOT/"packages/CourseAssistantKit/Checks/native-cases.json").read_bytes())
        self.assertEqual(sorted(n.replace(".","/") for n in pkg),targets["CourseAssistantKitAcceptanceTests"])
        flat=[n for tests in targets.values() for n in tests]
        self.assertEqual(sorted(flat),sorted(json.loads((ROOT/"config/p1-required-xctests.json").read_bytes())))

    def test_xcresult_does_not_substitute_duplicate_suite_or_unregistered_passing_test(self):
        def report(ids, required):
            rows = [{"nodeType": "Test Case", "nodeIdentifier": x + "()", "result": "Passed"} for x in ids]
            return verify({"testNodes": rows}, {"passedTests": len(rows)}, required)

        self.assertEqual(report(["Host/Suite/testA"], ["Suite/testA"]), ["Host/Suite/testA"])
        with self.assertRaises(ValueError):
            report(["Host/Suite/testA", "Other/Suite/testA"], ["Suite/testA"])
        with self.assertRaises(ValueError):
            report(["Suite/testA", "Suite/testB"], ["Suite/testA"])
        with self.assertRaises(ValueError):
            report(["Suite/testA"], ["Suite/testA", "Suite/testA"])

if __name__ == "__main__":
    unittest.main()
