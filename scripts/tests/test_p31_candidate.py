"""Branch/ref, marker, build number and on-device package must travel together."""
from pathlib import Path
import sys
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from p1_ci_context import CONFIG, REPO, authorized_event


class CandidateContractTests(unittest.TestCase):
    def test_branch_marker_artifact_and_build_are_consistent(self):
        workflow = (ROOT / ".github/workflows/p31-ios.yml").read_text(encoding="utf-8")
        self.assertEqual(CONFIG["candidateRef"], "refs/heads/feat/p3-1-design-alignment")
        self.assertEqual(CONFIG["candidateMarker"], "[p31-ipa]")
        self.assertEqual(CONFIG["ipa"], "AI-English-Studio-P3.1-unsigned.ipa")
        self.assertEqual((CONFIG["version"], CONFIG["build"]), ("0.1", "6"))
        self.assertIn("github.ref == '" + CONFIG["candidateRef"] + "'", workflow)
        self.assertIn("head_commit.message, '" + CONFIG["candidateMarker"] + "'", workflow)
        self.assertIn("}}/" + CONFIG["ipaDirectory"] + "/", workflow)
        self.assertIn("name: p31-iphone12-unsigned-ipa", workflow)
        self.assertIn("CURRENT_PROJECT_VERSION: '" + CONFIG["build"] + "'",
                      (ROOT / "ios/project.yml").read_text(encoding="utf-8"))

    def test_legacy_refs_and_markers_cannot_package_p31(self):
        env = dict(GITHUB_ACTIONS="true", RUNNER_OS="macOS", RUNNER_ENVIRONMENT="github-hosted",
                   GITHUB_REPOSITORY=REPO, GITHUB_JOB="simulator", GITHUB_EVENT_NAME="push",
                   GITHUB_REF=CONFIG["candidateRef"])
        event = {"repository": {"full_name": REPO, "private": True},
                 "head_commit": {"message": "candidate [p31-ipa]"}}
        for branch in ("feat/p3-offline-courses", "feat/p2-local-data", "main"):
            self.assertFalse(authorized_event(env | {"GITHUB_REF": "refs/heads/" + branch}, event, package=True))
        for marker in ("", "[p1-ipa]", "[p2-ipa]", "[p3-ipa]"):
            self.assertFalse(authorized_event(env, event | {"head_commit": {"message": marker}}, package=True))
