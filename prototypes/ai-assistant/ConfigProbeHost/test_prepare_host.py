"""Read-only structural rejection checks; synthetic metadata/config mutations, no device/network."""
import json
import os
from pathlib import Path
import stat
from types import SimpleNamespace
import unittest
from unittest.mock import patch

import importlib.util
spec=importlib.util.spec_from_file_location("ai08_host_preparation",Path(__file__).with_name("prepare_host.py"))
h=importlib.util.module_from_spec(spec)
spec.loader.exec_module(h)

class PrepareHostTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.pkg,cls.host = h.inputs()

    def reject_settings(self, mutate):
        doc=json.loads(self.host["project.yml"])
        mutate(doc)
        with self.assertRaises(ValueError):
            h.check(self.pkg,{**self.host,"project.yml":json.dumps(doc).encode()})

    def test_real_frozen_inventory_and_host(self):
        h.check(self.pkg,self.host)
        self.assertEqual(len(self.pkg),10)
        self.assertEqual(len(self.host),3)

    def test_target_bundle_mismatch_rejected(self):
        for t in ("AI08ConfigProbe","AI08ConfigProbeTests","AI08ConfigProbeUITests"):
            with self.subTest(t=t):
                self.reject_settings(lambda doc:doc["targets"][t]["settings"]["base"].update(
                    PRODUCT_BUNDLE_IDENTIFIER="com.dhm.aienglishstudio.spike"))

    def test_active_arch_only_for_debug_simulator(self):
        self.reject_settings(lambda d:d["settings"]["configs"]["Debug"].pop("ONLY_ACTIVE_ARCH[sdk=iphonesimulator*]"))
        self.reject_settings(lambda d:d["settings"]["configs"]["Debug"].update(ONLY_ACTIVE_ARCH="YES"))
        self.reject_settings(lambda d:d["settings"]["configs"]["Release"].update(ARCHS="x86_64"))
        self.reject_settings(lambda d:d["settings"]["base"].update(ARCHS="x86_64"))
        self.reject_settings(lambda d:d["targets"]["AI08ConfigProbeTests"]["settings"]["base"].update(ARCHS="arm64"))

    def test_product_names_have_distinct_modules_and_outputs(self):
        for n in ("AI08ConfigProbe","AI08ConfigProbeTests","AI08ConfigProbeUITests"):
            for value in ("", "Shared", "$(PRODUCT_NAME)"):
                with self.subTest(n=n,value=value):
                    self.reject_settings(lambda d:d["targets"][n]["settings"]["base"].update(PRODUCT_NAME=value))
            self.reject_settings(lambda d:d["targets"][n]["settings"]["base"].pop("PRODUCT_NAME"))
        self.reject_settings(lambda d:d["targets"]["AI08ConfigProbeTests"]["settings"]["base"].update(TEST_HOST="unexpected"))
        self.reject_settings(lambda d:d["targets"]["AI08ConfigProbeTests"]["settings"]["base"].update(BUNDLE_LOADER="unexpected"))
        self.reject_settings(lambda d:d["targets"]["AI08ConfigProbeUITests"]["settings"]["base"].update(TEST_TARGET_NAME="other"))
        self.reject_settings(lambda d:d["schemes"]["AI08ConfigProbe"]["build"]["targets"].pop("AI08ConfigProbeTests"))

    def test_signing_overrides_rejected_at_target_and_configuration(self):
        self.reject_settings(lambda d:d["targets"]["AI08ConfigProbe"]["settings"]["base"].update(CODE_SIGNING_ALLOWED="YES"))
        self.reject_settings(lambda d:d["targets"]["AI08ConfigProbeTests"]["settings"].update(
            configs={"Debug":{"CODE_SIGNING_REQUIRED":"YES"}}))
        self.reject_settings(lambda d:d["settings"]["configs"]["Debug"].update({"CODE_SIGNING_ALLOWED[sdk=iphoneos*]":"YES"}))

    def test_plain_rejects_symlink_reparse_and_nonregular(self):
        path=h.HOST_DIR/"project.yml"
        for mode,flags,directory in [(stat.S_IFLNK,0,False),(stat.S_IFDIR,stat.FILE_ATTRIBUTE_REPARSE_POINT,True),
                                     (stat.S_IFREG,stat.FILE_ATTRIBUTE_REPARSE_POINT,False),(stat.S_IFDIR,0,False)]:
            with self.subTest(mode=mode,flags=flags):
                with patch.object(Path,"lstat",return_value=SimpleNamespace(st_mode=mode,st_file_attributes=flags)):
                    with self.assertRaises(ValueError): h.plain(path,directory)

    def test_all_inputs_checked_before_open(self):
        original=h.plain
        def fixture(path, want_dir):
            if path==h.HOST_DIR/"UITests" and want_dir: raise ValueError("test reparse directory")
            return original(path,want_dir)
        with patch.object(h,"plain",side_effect=fixture), patch.object(os,"open",side_effect=AssertionError("must not open")):
            with self.assertRaisesRegex(ValueError,"test reparse"): h.local_inputs(h.HOST_DIR,h.HOST_FILES)
        with self.assertRaises(ValueError): h.validated(h.HOST_DIR,"../outside")
        with self.assertRaises(ValueError): h.validated(h.HOST_DIR,str(h.REPO))

    def test_temp_root_inside_any_worktree_refused_before_creation(self):
        rows=h.git("worktree","list","--porcelain","-z").split(b"\0")
        roots=[Path(os.fsdecode(r[9:])) for r in rows if r.startswith(b"worktree ")]
        self.assertTrue(roots)
        for r in roots:
            if not r.is_dir(): continue
            with self.subTest(root=r), patch.dict(os.environ,{"TMPDIR":str(r)}), \
                 patch.object(h.tempfile,"mkdtemp",side_effect=AssertionError("created before check")):
                with self.assertRaisesRegex(ValueError,"inside a Git worktree"): h.stage({}, {}, None)

if __name__=="__main__": unittest.main(verbosity=2)
