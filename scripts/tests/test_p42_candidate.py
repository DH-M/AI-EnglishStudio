"""Branch/ref, marker, build number and on-device package must travel together."""
from pathlib import Path
import sys
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from p1_ci_context import CONFIG, REPO, authorized_event


class P42CandidateContractTests(unittest.TestCase):
    def test_branch_marker_artifact_and_build_are_consistent(self):
        workflow = (ROOT / ".github/workflows/p42-ios.yml").read_text(encoding="utf-8")
        self.assertEqual(CONFIG["candidateRef"], "refs/heads/codex/p42-listening-integration")
        self.assertEqual(CONFIG["candidateMarker"], "[p42-ipa]")
        self.assertEqual(CONFIG["ipa"], "AI-English-Studio-P4.2-integration-unsigned.ipa")
        self.assertEqual((CONFIG["version"], CONFIG["build"]), ("0.1", "10"))
        self.assertIn("github.ref == '" + CONFIG["candidateRef"] + "'", workflow)
        self.assertIn("head_commit.message, '" + CONFIG["candidateMarker"] + "'", workflow)
        self.assertIn("}}/" + CONFIG["ipaDirectory"] + "/", workflow)
        self.assertIn("name: p42-iphone12-unsigned-ipa", workflow)
        self.assertIn("[p42-native]", workflow)
        self.assertIn("github.event_name != 'push'", workflow)
        self.assertEqual(workflow.count("branches: ['codex/p42-listening-integration']"), 2)
        self.assertNotIn("feat/p4-2-0-listening-prototype", workflow)
        self.assertIn("CURRENT_PROJECT_VERSION: '" + CONFIG["build"] + "'",
                      (ROOT / "ios/project.yml").read_text(encoding="utf-8"))

    def test_legacy_refs_and_markers_cannot_package_p42(self):
        env = dict(GITHUB_ACTIONS="true", RUNNER_OS="macOS", RUNNER_ENVIRONMENT="github-hosted",
                   GITHUB_REPOSITORY=REPO, GITHUB_JOB="simulator", GITHUB_EVENT_NAME="push",
                   GITHUB_REF=CONFIG["candidateRef"])
        event = {"repository": {"full_name": REPO, "private": True},
                 "head_commit": {"message": "candidate [p42-ipa]"}}
        for branch in ("feat/p4-2-0-listening-prototype", "feat/p4-1-native-my-room", "feat/p3-1-design-alignment", "feat/p3-offline-courses", "feat/p2-local-data", "main"):
            self.assertFalse(authorized_event(env | {"GITHUB_REF": "refs/heads/" + branch}, event, package=True))
        for marker in ("", "[p42-native]", "[p1-ipa]", "[p2-ipa]", "[p3-ipa]", "[p31-ipa]", "[p41-ipa]"):
            self.assertFalse(authorized_event(env, event | {"head_commit": {"message": marker}}, package=True))

    def test_integration_package_is_private_and_explicit(self):
        environment = dict(GITHUB_ACTIONS="true", RUNNER_OS="macOS", RUNNER_ENVIRONMENT="github-hosted",
                           GITHUB_REPOSITORY=REPO, GITHUB_JOB="simulator", GITHUB_EVENT_NAME="push",
                           GITHUB_REF=CONFIG["candidateRef"])
        event = {"repository": {"full_name": REPO, "private": True},
                 "head_commit": {"message": "verified [p42-ipa]"}}
        self.assertTrue(authorized_event(environment, event, package=True))
        self.assertFalse(authorized_event(environment, event | {"repository": {"full_name": REPO, "private": False}}, package=True))
        self.assertFalse(authorized_event(environment | {"RUNNER_ENVIRONMENT": "self-hosted"}, event, package=True))
        self.assertFalse(authorized_event(environment | {"GITHUB_EVENT_NAME": "pull_request"}, event, package=True))
        manual = environment | {"GITHUB_EVENT_NAME": "workflow_dispatch"}
        self.assertFalse(authorized_event(manual, event | {"inputs": {"unsigned_ipa": "false"}}, package=True))
        self.assertTrue(authorized_event(manual, event | {"inputs": {"unsigned_ipa": "true"}}, package=True))
