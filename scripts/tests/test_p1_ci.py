import json
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from p1_ci_context import CONFIG, REPO, authorized_event
from p1_xctests import verify


class RunnerTests(unittest.TestCase):
    def setUp(self):
        self.env = {"GITHUB_ACTIONS":"true","RUNNER_OS":"macOS","RUNNER_ENVIRONMENT":"github-hosted",
                    "GITHUB_REPOSITORY":REPO,"GITHUB_JOB":"simulator","GITHUB_EVENT_NAME":"push",
                    "GITHUB_REF":CONFIG["candidateRef"]}
        self.event = {"repository":{"full_name":REPO,"private":True},"head_commit":{"message":"build " + CONFIG["candidateMarker"]}}

    def test_candidate_requires_opt_in_and_correct_ref(self):
        self.assertTrue(authorized_event(self.env, self.event, package=True))
        self.assertFalse(authorized_event(self.env, self.event | {"head_commit":{"message":"old [p3-ipa]"}}, package=True))
        self.assertFalse(authorized_event(self.env, self.event | {"head_commit":{}}, package=True))
        self.assertFalse(authorized_event(self.env | {"GITHUB_REF":"refs/heads/main"}, self.event, package=True))
        self.assertTrue(authorized_event(self.env | {"GITHUB_EVENT_NAME":"workflow_dispatch"},
                                        self.event | {"inputs":{"unsigned_ipa":"true"}}, package=True))

    def test_pr_test_only_own_private_repository(self):
        env = self.env | {"GITHUB_EVENT_NAME":"pull_request","GITHUB_REF":"refs/pull/5/merge"}
        pr = {"base":{"ref":"spike/p0-ios","repo":{"full_name":REPO}},"head":{"repo":{"full_name":REPO}}}
        event = self.event | {"pull_request":pr}
        self.assertTrue(authorized_event(env,event))
        self.assertFalse(authorized_event(env,event,package=True))
        pr["head"]["repo"]["full_name"] = "some/fork"
        self.assertFalse(authorized_event(env,event))
        self.assertFalse(authorized_event(self.env,self.event | {"repository":{"full_name":REPO,"private":False}}))

    def test_named_cases_not_replaceable_by_passing_aggregate(self):
        node = {"nodeType":"Test Case","nodeIdentifier":"HostTests/testRequired()","result":"Passed"}
        tree = {"testNodes":[{"children":[node]}]}
        self.assertEqual(verify(tree,{"passedTests":1},["HostTests/testRequired"]),["HostTests/testRequired"])
        with self.assertRaises(ValueError): verify(tree,{"passedTests":1},["HostTests/testOther"])
        node["result"] = "Skipped"
        with self.assertRaises(ValueError): verify(tree,{"passedTests":1},["HostTests/testRequired"])
