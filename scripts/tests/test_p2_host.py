import importlib.util
from pathlib import Path
import unittest
p = Path(__file__).resolve().parents[1]/"p2-host-tests.py"
spec = importlib.util.spec_from_file_location("p2host",p)
mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
class HostEvidenceTests(unittest.TestCase):
    prefix = "Test Case '-[StudioDataTests.DatabaseTests testCreate]' "
    case = ["DatabaseTests/testCreate"]
    @property
    def log(self):
        return self.prefix+"started.\n"+self.prefix+"passed (0.001 seconds)."
    def test_requires_named_case_and_one_execution(self):
        self.assertEqual(mod.verify(self.log,self.case)["passedCount"],1)
        for evidence,required in [("",self.case),(self.log+"\n"+self.log,self.case),(self.log,["Other/testCreate"]),(self.log,self.case*2)]:
            with self.assertRaises(ValueError): mod.verify(evidence,required)
    def test_skips_and_unrecognized_results_are_not_passes(self):
        for outcome in ("skipped","failed","unknown"):
            with self.assertRaises(ValueError): mod.verify(self.log.replace("passed",outcome),self.case)
