import sys
import unittest
from pathlib import Path
from unittest.mock import patch
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from p42_simulator_recovery import eligible, prepare, EXPECTED_HOSTED
from test_p42_named_gate import registered

START = "Test Case '-[EnglishStudioSpikeTests.FixtureTests testA]' started."
PASS = "Test Case '-[EnglishStudioSpikeTests.FixtureTests testA]' passed (0.1 seconds)."
AX = '2026-12-24 05:20:08.916589+0000 EnglishStudioShellUITests-Runner[9921:35993] [Default] Failed to initialize for UI testing: Error Domain=XCTDaemonErrorDomain Code=18 "Timed out waiting for AX loaded notification" UserInfo={NSLocalizedDescription=Timed out waiting for AX loaded notification}'
END = "EnglishStudioShellUITests-Runner (9921) encountered an error (The test runner failed to initialize for UI testing. (Underlying Error: Timed out waiting for AX loaded notification))"
SUITE = "Test Suite 'EnglishStudioSpikeTests.xctest' passed"
FAILED = "** TEST FAILED **"
def log(*rows):
    return "\n".join((SUITE, FAILED, *rows))

class SimulatorRecoveryTests(unittest.TestCase):
    def test_hosted_inventory_matches_recovery_contract(self):
        root=Path(__file__).resolve().parents[2]
        self.assertEqual(len(registered(root,("ios/SpikeTests","ios/ResourceTests"))),EXPECTED_HOSTED)

    def test_only_exact_platform_initialization_error_is_retryable(self):
        self.assertTrue(eligible(log(START, PASS, AX, END),hosted=1))
        for rows in [(START, PASS), (AX, END), (START, AX, END), (START, PASS, AX),
                     (START, PASS, AX.replace("Code=18","Code=180"), END),
                     (START, PASS, AX, AX, END),
                     (START, PASS, AX, END+" -- error: independent failure"),
                     (START, PASS, AX+" -- error: independent failure", END),
                     (START, PASS, AX, END.replace("9921","9922")),
                     (START, PASS, AX, END, "[sensitive line omitted]"),
                     (START, PASS+" error: independent failure", AX, END),
                     (START, PASS, AX, END, "error: failed to write test results"),
                     (START, PASS, AX, END, "error: -[Fixture testB]"),
                     (START, PASS, AX, END, "XCTAssertEqual failed"),
                     (START, PASS, AX, END, "Executed 4 tests, with 1 failures"),
                     (START, PASS, AX, END, "Executed 4 tests, with 1 failure"),
                     (START, PASS, AX, END, "Executed 4 tests, with 0 failures, 1 skipped"),
                     (START, PASS, AX, END, "Test Case '-[EnglishStudioShellUITests.Form UITest]' started."),
                     (START, PASS, AX, END, "Test Case malformed unrecognized case"),
                     (START, PASS, AX, END, "Test Case '-[EnglishStudioSpikeTests.FixtureTests testB]' failed (0.1 seconds)."),
                     (START, PASS, START, PASS, AX, END)]:
            with self.subTest(rows=rows): self.assertFalse(eligible(log(*rows),hosted=1))

    def test_reset_denied_before_simctl_when_host_not_authorized(self):
        with patch("p42_simulator_recovery.verified_host", side_effect=SystemExit("denied")), patch("p42_simulator_recovery.run") as simctl:
            with self.assertRaises(SystemExit):
                prepare("01234567-89AB-CDEF-0123-456789ABCDEF", reset=True)
            simctl.assert_not_called()
