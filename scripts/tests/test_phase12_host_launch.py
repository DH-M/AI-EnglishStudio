"""R1 pre-test stall and cold-launch boundaries. These never initiate a native run."""
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch
import json

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import p42_host_launch_guard as guard

ROOT = Path(__file__).resolve().parents[2]
LOG = (
    "03:29:03.514 xcodebuild[12687:86767] Installed app at path: /tmp/EnglishStudioSpike.app\n"
    "03:29:03.516 xcodebuild[12687:86767] Launching app with identifier: com.dhm.aienglishstudio.spike and options: {\n"
    '    "wait_for_debugger" = 1;\n}\n'
)


class TestHostLaunch(unittest.TestCase):
    def setUp(self):
        d=tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup); self.out=Path(d.name)
        self.diag=self.out/"AppTests.xcresult/Staging/1_Test/Diagnostics"
        self.session=self.diag/"EnglishStudioSpikeTests-A/EnglishStudioSpikeTests-B/Session-EnglishStudioSpikeTests-C.log"
        self.session.parent.mkdir(parents=True)
        self.session.write_text(LOG,encoding="utf-8")
        self.stdout=self.session.parent/"StandardOutputAndStandardError.txt"
        self.stdout.touch()
        self.log=self.out/"simulator.log"; self.log.write_bytes(b"compile complete\n")

    def test_exact_signature_not_merely_debugger_flag_or_compile_silence(self):
        self.assertIsInstance(guard.pending(self.out),tuple)
        for text in [LOG.replace("com.dhm.aienglishstudio.spike","other"),LOG.replace('Installed app at path:', 'Install pending:'),LOG.rstrip()[:-1],LOG+"03:29:04.123 xcodebuild[12687:1] Launched PID 123",LOG.splitlines()[-2]]:
            with self.subTest(text=text):
                self.session.write_text(text,encoding="utf-8")
                self.assertIsNone(guard.pending(self.out))

    def test_other_target_nonempty_host_output_or_xctest_progress_disarms(self):
        self.stdout.write_bytes(b"host has output")
        self.assertIs(guard.pending(self.out),guard.STARTED)
        self.stdout.write_bytes(b""); self.log.write_bytes(b"Test Suite 'All tests' started")
        self.assertIs(guard.pending(self.out),guard.STARTED)
        self.log.write_bytes(b""); p=self.diag/"EnglishStudioShellUITests-ABC/scheduling.log"
        p.parent.mkdir(); p.write_bytes(b"worker assigned")
        self.assertIs(guard.pending(self.out),guard.STARTED)

    def test_no_timeout_during_build_then_exact_six_minutes_fails_without_recovery(self):
        proc=Mock(); proc.poll.return_value=None
        probe=Mock(side_effect=[None,None,("session",1,1),("session",1,1),("session",1,1)])
        clock=Mock(side_effect=[0,5000,5200,5559,5560])
        with patch('builtins.print') as notice:
            self.assertEqual(guard.monitor(proc,self.out,clock,lambda _:None,probe),124)
            notice.assert_called_once()
        receipt=json.loads((self.out/"host-launch-stall.json").read_bytes())
        self.assertEqual(receipt["status"],"incomplete"); self.assertEqual(receipt["observedSeconds"],360)
        self.assertIsNone(receipt["verifiedIOSTestCount"])
        proc.wait.assert_not_called()

    def test_transition_permanently_disarms_and_retains_xcodebuild_exit_code(self):
        for result in [0,65]:
            for next_value in [guard.STARTED,None,("session",2,2)]:
                proc=Mock();proc.poll.return_value=None;proc.wait.return_value=result
                self.assertEqual(guard.monitor(proc,self.out,lambda:0,lambda _:None,
                                               Mock(side_effect=[("session",1,1),next_value])),result)
                proc.wait.assert_called_once(); self.assertFalse((self.out/"host-launch-stall.json").exists())

    def test_root_keeps_same_course_tree_and_defers_audio_hardware(self):
        nav=(ROOT/"ios/SpikeApp/App/StudioNavigation.swift").read_text(encoding="utf-8")
        shell=nav.split("struct StudioShell: View {",1)[1].split("struct StudioVoiceRouteWatch12",1)[0]
        self.assertNotIn(".onP42OutputChange",shell); self.assertNotIn("AVAudioSession.",shell)
        self.assertIn(".background {",shell); self.assertIn("StudioVoiceRouteWatch12(dock:container.assistant.dock)",shell)
        observer=nav.split("struct StudioVoiceRouteWatch12",1)[1].split("enum P42PracticeEntry",1)[0]
        self.assertLess(observer.index("if dock.voice != nil"),observer.index(".onP42OutputChange { dock.interrupt() }"))
        self.assertIn("AVAudioSession.interruptionNotification",observer); self.assertIn(".receive(on:DispatchQueue.main)",observer)
        dock=(ROOT/"ios/SpikeApp/AI/StudioDock12.swift").read_text(encoding="utf-8")
        self.assertLess(dock.index("guard rt.availability == .ready"),dock.index("attachVoice(CourseVoice12(runtime:rt))"))
        ci=(ROOT/"scripts/ci-p0-ios.sh").read_text(encoding="utf-8")
        self.assertIn('[[ "${P42_BUILD_MODE:-}" == "full" ]]',ci)
        self.assertIn('launch=(python3 scripts/p42_host_launch_guard.py "$out" xcodebuild)',ci)
        self.assertIn('"${launch[@]}" -project "$proj" -scheme "$scheme"',ci)
        self.assertIn('[[ "$status" != 65 ]]',ci)
        self.assertIn('CODE_SIGNING_ALLOWED=NO test 2>&1 | sanitize | tee',ci)
