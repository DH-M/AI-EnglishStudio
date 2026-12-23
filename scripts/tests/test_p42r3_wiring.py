"""Windows wiring checks, not Swift execution or physical audio-route tests."""
from pathlib import Path
import re
import unittest

ROOM = Path(__file__).resolve().parents[2] / "ios/SpikeApp/Features/Room"


def has_live_output_handler(source, action):
    # The learner path must not bypass the shared actual-output comparison or also
    # stop on an input/category notification whose output did not change.
    return bool(re.search(r"\.onP42OutputChange\s*\{\s*" + re.escape(action) + r"\s*\}", source)) and (
        "AVAudioSession.routeChangeNotification" not in source)


class P42R3WiringTests(unittest.TestCase):
    def test_practice_exploration_and_saved_recap_share_output_observation(self):
        for filename, action in {
            "P42ListeningView.swift": 'model.systemStop("outputChanged")',
            "P42FreeExploration.swift": "invalidate()",
            "P42ListeningMenu.swift": "voice.stop()",
        }.items():
            with self.subTest(path=filename):
                source = (ROOM / filename).read_text(encoding="utf-8")
                self.assertTrue(has_live_output_handler(source, action))
                self.assertFalse(has_live_output_handler(source.replace(".onP42OutputChange", ".onAppear"), action))
                self.assertFalse(has_live_output_handler(source+"\n// AVAudioSession.routeChangeNotification", action))

    def test_review_and_two_nested_reference_sheets_have_distinct_home_actions(self):
        modes = (ROOM / "P42LessonModes.swift").read_text(encoding="utf-8")
        guide = (ROOM / "P42GuidedChoice.swift").read_text(encoding="utf-8")
        for src, ident in [(modes,"p42h.review.home"),(modes,"p42h.review.close"),
                           (guide,"p42h.guide.home"),(guide,"p42h.caption.home")]:
            self.assertEqual(src.count('accessibilityIdentifier("'+ident+'")'),1,ident)
        self.assertIn("requestHome()",modes)
        self.assertIn("requestHome()",guide)
