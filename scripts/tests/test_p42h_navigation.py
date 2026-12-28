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
        self.assertEqual(re.findall(r"\.(\w+)", released.group(1)), ["listening","guidedSpeech","freeSpeech","explore"])
        self.assertIn("case .guidedSpeech: return .speaking(.init(mode:.guided,source:.hub))", live)
        self.assertIn("case .freeSpeech: return .speaking(.init(mode:.free,source:.hub))", live)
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

    def test_unified_landing_gestures_and_hidden_toolbar_fallback(self):
        today = contents(ROOT / "Features/Today/TodayFeature.swift")
        self.assertIn(".toolbar(.hidden, for: .navigationBar)", today)
        self.assertIn("StudioRoute.listeningLab", today)
        self.assertIn("StudioRoute.roomGuided", today)
        nav = contents(ROOT / "App/StudioNavigation.swift")
        # 12 replaces the R4 fixed white strip, not its accessibility guarantees.
        surface = contents(ROOT / "AI/StudioAssistantSurface.swift")
        render = contents(ROOT / "AI/StudioDockRenderer12.swift")
        dock = contents(ROOT / "AI/StudioDock12.swift")
        self.assertIn('.courseAssistantLanding(page == .today ? "今天" : "探索")', nav)
        self.assertIn("StudioDockRenderer12(dock:center.dock,page:host.pageID)", surface)
        self.assertIn("dock.visible==page", render)
        self.assertIn('accessibilityIdentifier("courseAI.open")', render)
        self.assertIn(".frame(width:52,height:52)", render)
        self.assertIn("AI08OverlayGeometry.origin", render)
        self.assertIn("if active && fallback && dock.form == .ball", render)
        self.assertIn("ep.admit()", dock)
        self.assertIn("if recording", dock)
        self.assertNotIn(".frame(height:72)",surface)
        for source, entry, destination in (
            ("P41RoomUITests.swift", "p41.today.guided", "p41.room.step"),
            ("P42PrototypeUITests.swift", "p42.entry", "p42.lesson"),
        ):
            test = contents(ROOT.parent / "ShellUITests" / source)
            self.assertIn(f'id == "{entry}"', test)
            self.assertIn("app.scrollViews.containing(.button, identifier: id)", test)
            self.assertEqual(test.count("surface.coordinate(withNormalizedOffset:"), 2)
            self.assertIn("start.press(forDuration: 0.1, thenDragTo: end)", test)
            self.assertIn("assistant.isHittable", test)
            self.assertIn(f'"{destination}"', test.split(f'tap(app, "{entry}")', 1)[1])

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

    def test_random_picker_routes_through_shared_lease_and_cancels_its_read(self):
        picker = contents(ROOM / "P42LessonModes.swift")
        self.assertNotIn("workspace.listeningPracticedTaskIDs(", picker)
        self.assertIn("await model.openEntry(.random,origin:.picker,expectedLease:lease)", picker)
        self.assertIn(".onDisappear {invalidateRandom()}", picker)
        self.assertIn("randomTask?.cancel()", picker)
        self.assertIn("model.cancelEntry(.picker)", picker)
        launch = contents(ROOM / "P42PracticeLauncher.swift")
        post_read = launch.split("let known=try await queryKnown", 1)[1].split("changeDeck(group", 1)[0]
        self.assertIn("guard mayCommit()", post_read)
        gate = launch.split("func mayCommit()", 1)[1].split("var target:", 1)[0]
        for proof in ("!Task.isCancelled", "stillRequested()", "mounted", "visible", "revision==rev",
                      "presentation==lease", "state?.session==current.session", "state?.attempt.id==current.attempt.id"):
            self.assertIn(proof, gate)
        queued = picker.split("submit(entryOrigin:entryOrigin,{ s, facts in", 1)[1].split("if s.switchMode", 1)[0]
        for proof in ("stillRequested()", "self.mounted", "self.visible", "self.presentation == lease",
                      "s.session == old.session", "s.attempt.id == old.attempt.id"):
            self.assertIn(proof, queued)

    def test_review_sheet_close_and_home_are_distinct_and_share_transaction_exit(self):
        picker = contents(ROOM / "P42LessonModes.swift")
        sheet = picker.split(".sheet(isPresented:$review)", 1)[1].split("private func invalidateRandom", 1)[0]
        self.assertIn("p42h.review.close", sheet)
        self.assertIn("p42h.review.home", sheet)
        self.assertIn("review=false;requestHome()", sheet)
        self.assertNotIn("goHome()", sheet)
        view = contents(ROOM / "P42ListeningView.swift")
        self.assertIn(r".environment(\.p42RequestPracticeHome,requestHome)", view)
        exit_handler = view.split("private func requestHome()", 1)[1].split("private var title", 1)[0]
        self.assertIn('model.leavePresentation("home")', exit_handler)
        self.assertIn("await model.settleForHome()", exit_handler)
        self.assertIn("abandon=true", exit_handler)

    def test_word_card_sheet_defaults_large_preserving_both_detents_and_content_order(self):
        view = contents(ROOM / "P42ListeningView.swift")
        cards = contents(ROOM / "P42FormalPanels.swift")
        self.assertIn('panelDetent = p == .cards ? .large : .medium', view)
        self.assertIn('.presentationDetents([.medium,.large],selection:$panelDetent)', view)
        self.assertIn('"p42f.cards.scroll"', view)
        self.assertIn('.accessibilityAddTraits(opened == card.id ? .isSelected : [])', cards)
        self.assertLess(cards.index('P42CardDetail('), cards.index('model.changeDeck("card"'))
        self.assertIn('model.disclose("card",applies:', cards)
        self.assertIn('model.reportPresented("card",applies:', cards)

    def test_accessibility_summary_preserves_recap_order_and_scoped_scroll(self):
        view = contents(ROOM / "P42ListeningView.swift")
        summary = view.split("private func summary(", 1)[1].split("private func suggestion", 1)[0]
        rows = contents(ROOM / "P42RecapResults.swift")
        self.assertIn("ForEach(state.results,", rows)
        self.assertNotIn("dynamicTypeSize", rows)
        self.assertGreater(summary.index('"p42f.repractice"'), summary.index("P42RecapResults(course: c, state: s"))
        self.assertNotIn("dynamicTypeSize", summary)
        self.assertEqual(summary.count('"p42f.repractice"'), 1)
        self.assertIn('model.startRound(group:"core")', summary)
        self.assertIn('.accessibilityIdentifier("p42f.practice.scroll")', view)

    def test_linked_sheet_interactive_dismissal_cancels_before_binding_is_cleared(self):
        source = contents(ROOM / "P42FreeExploration.swift")
        self.assertIn(".sheet(item:cardSheet,onDismiss:", source)
        setter = source.split("private var cardSheet:", 1)[1].split("private func invalidate()", 1)[0]
        self.assertLess(setter.index("if next==nil && opened != nil {invalidate()}"), setter.index("opened=next"))
        self.assertIn("permit.cancelBeforeClaim()", source)
        workspace = contents(ROOT / "Data/StudioWorkspaceRoomPractice.swift")
        self.assertLess(workspace.index("guard permit?.claim()"), workspace.index("let prior = try listeningLoad()"))
