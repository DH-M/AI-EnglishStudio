"""Host-side source contracts only. These checks do not execute SwiftUI or assert visual fit."""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2] / "ios/SpikeApp"
ROOM = ROOT / "Features/Room"


def contents(path):
    return path.read_text(encoding="utf-8-sig")


def assert_read_only(case, part):
    # Opening a hub/history page must not invoke a writer or start a playback engine.
    for token in ("listeningSave(", "courseStore(", "beginLinkedRoomPractice(",
                  "markAid(", "changeDeck(", "playLine(", "UserDefaults.standard.set("):
        case.assertNotIn(token, part)


class NativeNavigationContract(unittest.TestCase):
    def test_release_modes_and_preview_are_separate(self):
        source = contents(ROOM / "P42ModeHub.swift")
        live, preview = source.split("#if DEBUG", 1)
        released = re.search(r"static let released:\[Self\]\s*=\s*\[([^\]]+)\]", live)
        self.assertIsNotNone(released)
        self.assertEqual(re.findall(r"\.(\w+)", released.group(1)), ["listening", "explore"])
        self.assertNotRegex(live, r"previewOnly:\s*true")
        self.assertRegex(preview, r"previewOnly:\s*true")
        self.assertNotIn("WKWebView", source)
        self.assertNotIn("Image(uiImage:", source)

    def test_navigation_destinations_restore_original_capabilities(self):
        nav = contents(ROOT / "App/StudioNavigation.swift")
        self.assertRegex(nav, r"case \.roomExploreSix:\s*P42FreeExploration")
        self.assertRegex(nav, r"case \.roomListening:\s*P42ListeningView")
        self.assertRegex(nav, r"case \.roomPractice\(let entry\):\s*P42ListeningView\(workspace:container\.workspace,entry:entry\)")
        self.assertRegex(nav, r"case \.roomModes:\s*P42ModeHub")
        self.assertIn("P42TabNavigator(container:container,page:page)", nav)
        self.assertIn("NavigationStack(path:$path)", nav)
        today = contents(ROOT / "Features/Today/TodayFeature.swift")
        for identifier in ("p42f.entry", "p42f.explore.entry", "p42h.explore.direct",
                           "p41.explore.free", "route.learning", "route.speechCapture"):
            self.assertIn('"' + identifier + '"', today)

    def test_mode_summary_and_list_probes_are_not_writes(self):
        home = contents(ROOM / "P42ModeHub.swift")
        assert_read_only(self, home.split("@MainActor struct P42ModeHub", 1)[1].split("enum P42RoomRead", 1)[0])
        page = contents(ROOM / "P42ListeningMenu.swift")
        refresh = page.split("private func refresh() async", 1)[1].split("private func remove(", 1)[0]
        self.assertIn("workspace.listeningLoad()", refresh)
        self.assertIn("workspace.listeningReviewQueue(", refresh)
        assert_read_only(self, refresh)
        # A read-only guarantee must reject a write even if the read queries still exist.
        with self.assertRaises(AssertionError):
            assert_read_only(self, refresh + "\ntry await workspace.listeningSave(")

    def test_home_and_sources_expose_no_speech_capture_or_external_service(self):
        for path in (ROOM / "P42ModeHub.swift", ROOM / "P42ListeningMenu.swift"):
            s = contents(path)
            for token in ("requestRecordPermission", "SFSpeechRecognizer", "AVAudioRecorder(",
                          "URLSession", "WKWebView", "import WebKit"):
                self.assertNotIn(token, s)
        nav = contents(ROOT / "App/StudioNavigation.swift")
        self.assertIn("path.firstIndex(of:.roomModes)", nav)
        self.assertIn("Array(path.prefix(through:i))", nav)
        self.assertIn("return [.roomModes]", nav)
        self.assertIn("path.firstIndex(of:r)", nav)
