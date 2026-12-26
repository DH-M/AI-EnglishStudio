"""Portable checks of the real membership parser; actual XcodeGen remains a native gate."""
import collections
import importlib.util
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
spec = importlib.util.spec_from_file_location("member_proof", Path(__file__).resolve().parents[1] / "p1-member-proof.py")
proof = importlib.util.module_from_spec(spec)
spec.loader.exec_module(proof)


class MemberPathTests(unittest.TestCase):
    def setUp(self):
        # Exercise the actual Darwin /var -> /private/var alias when available.
        self.tmp = tempfile.TemporaryDirectory(dir="/var/tmp" if sys.platform == "darwin" else None)
        self.addCleanup(self.tmp.cleanup)
        self.lexical = Path(self.tmp.name)
        self.base = self.lexical.resolve(strict=True)
        self.root = self.base / "repo"
        self.ios = self.root / "ios"
        self.assistant = self.root / "packages/CourseAssistantKit/Tests/CourseAssistantKitTests"
        self.project = self.ios / "Fixture.xcodeproj/project.pbxproj"
        self.project.parent.mkdir(parents=True)
        self.project.touch()
        self.assistant.mkdir(parents=True)
        (self.ios / "App.swift").touch()
        (self.ios / "Test.swift").touch()
        (self.ios / "UI.swift").touch()
        (self.assistant / "Assistant.swift").touch()
        self.doc = {"rootObject": "root", "objects": {"root": {"targets": []}}}
        for kind, name, product, source in [
            ("app", "EnglishStudio", "application", "App.swift"),
            ("test", "EnglishStudioTests", "bundle.unit-test", "Test.swift"),
            ("ui", "EnglishStudioShellUITests", "bundle.ui-testing", "UI.swift"),
            ("ai", "CourseAssistantKitAcceptanceTests", "bundle.unit-test",
             "../packages/CourseAssistantKit/Tests/CourseAssistantKitTests/Assistant.swift"),
        ]:
            obj = self.doc["objects"]
            obj["root"]["targets"].append(kind)
            obj[kind] = {"name": name, "productType": "com.apple.product-type." + product,
                         "buildPhases": [kind + "phase"]}
            obj[kind + "phase"] = {"isa": "PBXSourcesBuildPhase", "files": [kind + "build"]}
            obj[kind + "build"] = {"fileRef": kind + "file"}
            obj[kind + "file"] = {"path": source, "sourceTree": "SOURCE_ROOT"}

    def parse(self, root=None):
        with patch.object(proof.subprocess, "run") as generate, patch.object(
            proof.subprocess, "check_output", return_value=json.dumps(self.doc).encode()
        ):
            result = proof.memberships("fake-xcodegen", root or self.root)
            self.assertEqual(generate.call_args.kwargs["cwd"], self.root)
            return result

    def test_root_alias_same_membership(self):
        expected = self.parse()
        self.assertEqual(expected["assistantTests"], collections.Counter({
            "packages/CourseAssistantKit/Tests/CourseAssistantKitTests/Assistant.swift": 1}))
        if sys.platform == "darwin":
            alias = self.lexical / "repo"
            self.assertNotEqual(alias, self.root)
            self.assertEqual(alias.resolve(strict=True), self.root)
            self.assertEqual(self.parse(alias), expected)
        elif sys.platform != "win32":
            alias = self.base / "root-alias"
            alias.symlink_to(self.root, target_is_directory=True)
            self.assertEqual(self.parse(alias), expected)
        else:
            # Windows tests the mixed spelling logic without needing Windows
            # Developer Mode or granting symlink privileges.
            alias = self.base / "synthetic-root-alias"
            real_resolve = Path.resolve
            def resolve(path, *args, **kwargs):
                return self.root if path == alias else real_resolve(path, *args, **kwargs)
            with patch.object(Path, "resolve", resolve):
                self.assertEqual(self.parse(alias), expected)

    def test_reject_sibling_prefix(self):
        sibling = self.root / "ios-other"
        sibling.mkdir()
        (sibling / "App.swift").touch()
        self.doc["objects"]["appfile"]["path"] = "../ios-other/App.swift"
        with self.assertRaisesRegex(RuntimeError, "target source scope"):
            self.parse()

    def test_reject_escape_from_root(self):
        (self.base / "Outside.swift").touch()
        self.doc["objects"]["appfile"]["path"] = "../../Outside.swift"
        with self.assertRaisesRegex(RuntimeError, "escapes root"):
            self.parse()

    def test_reject_wrong_target(self):
        self.doc["objects"]["aifile"]["path"] = "App.swift"
        with self.assertRaisesRegex(RuntimeError, "target source scope"):
            self.parse()

    def test_reject_absolute(self):
        self.doc["objects"]["appfile"]["path"] = str(self.ios / "App.swift")
        with self.assertRaisesRegex(RuntimeError, "absolute source"):
            self.parse()

    def test_reject_missing_file(self):
        self.doc["objects"]["appfile"]["path"] = "Missing.swift"
        with self.assertRaises(FileNotFoundError):
            self.parse()

    def test_reject_file_and_directory_links_inside_root(self):
        for directory in (False, True):
            with self.subTest(directory=directory):
                link = self.ios / ("LinkDir" if directory else "Link.swift")
                target = self.ios if directory else self.ios / "App.swift"
                source = "LinkDir/App.swift" if directory else "Link.swift"
                self.doc["objects"]["appfile"]["path"] = source
                if sys.platform == "win32":
                    # Mock only the link classification; native POSIX jobs
                    # exercise real source links, including same-root links.
                    real_is_link = Path.is_symlink
                    with patch.object(Path, "is_symlink", lambda path: path == link or real_is_link(path)):
                        with self.assertRaisesRegex(RuntimeError, "source link"):
                            self.parse()
                else:
                    link.symlink_to(target, target_is_directory=directory)
                    with self.assertRaisesRegex(RuntimeError, "source link"):
                        self.parse()

    def test_reject_directory_as_file(self):
        self.doc["objects"]["appfile"]["path"] = "."
        with self.assertRaisesRegex(RuntimeError, "source input"):
            self.parse()


if __name__ == "__main__":
    unittest.main()
