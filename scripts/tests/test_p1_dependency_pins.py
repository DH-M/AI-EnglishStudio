import copy
import json
from pathlib import Path
import sys
import unittest
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
import p1_dependency_pins as pins


class PinTests(unittest.TestCase):
    def setUp(self):
        self.inventory=pins.load(pins.APPROVALS)
        self.approved=pins.approved(self.inventory)
        src=self.inventory["approved"][0]
        self.row=dict(identity=src["identity"],kind=src["kind"],location=src["location"],
                      state={"version":src["version"],"revision":src["revision"]})
        self.lock={"version":3,"pins":[self.row]}

    def test_canonical_checked_in_pin_and_workspace_url_variant(self):
        self.assertEqual(pins.check(self.lock,self.approved),1)
        self.lock["version"]=2
        self.row["location"]=self.row["location"].removesuffix(".git").lower()
        self.assertEqual(pins.check(self.lock,self.approved),1)

    def test_unapproved_or_missing_identity_fails(self):
        for entries in [[],[self.row,dict(self.row,identity="another")]]:
            with self.subTest(entries=len(entries)), self.assertRaises(ValueError):
                pins.check(dict(version=3,pins=entries),self.approved)

    def test_new_explicitly_approved_dependency_is_supported(self):
        candidate=dict(self.inventory["approved"][0],identity="second",location="https://github.com/example/second.git")
        self.inventory["approved"].append(candidate)
        second=dict(self.row,identity=candidate["identity"],location=candidate["location"])
        self.lock["pins"].insert(0,second)
        self.assertEqual(pins.check(self.lock,pins.approved(self.inventory)),2)

    def test_mismatched_hash_version_branch_and_source_fail(self):
        for changes in [{"revision":"0"*40},{"revision":"123"},{"version":"7.6.2"},{"branch":"main"}]:
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                x=copy.deepcopy(self.lock)
                x["pins"][0]["state"].update(changes)
                pins.check(x,self.approved)
        for location in ["https://example.invalid/groue/GRDB.swift.git",
                         "http://github.com/groue/GRDB.swift.git","https://github.com/groue/GRDB.swift.git?x=y",
                         "https://not-github.com/groue/GRDB.swift.git"]:
            with self.subTest(location=location), self.assertRaises(ValueError):
                pins.check(dict(version=3,pins=[dict(self.row,location=location)]),self.approved)

    def test_duplicate_approvals_pins_or_json_keys_fail(self):
        with self.assertRaises(ValueError):
            pins.approved(dict(schema=1,approved=self.inventory["approved"]*2))
        with self.assertRaises(ValueError):
            pins.check(dict(version=3,pins=[self.row,self.row]),self.approved)
        with self.assertRaises(ValueError):
            json.loads('{"pins":[],"pins":[]}',object_pairs_hook=pins.unique)

    def test_unpinned_local_registry_or_lock_format_fails(self):
        for kind in ["fileSystem","registry",None]:
            with self.subTest(kind=kind), self.assertRaises(ValueError):
                pins.check(dict(version=3,pins=[dict(self.row,kind=kind)]),self.approved)
        for version in [None,True,1,4]:
            with self.subTest(version=version), self.assertRaises(ValueError):
                pins.check(dict(version=version,pins=[self.row]),self.approved)
