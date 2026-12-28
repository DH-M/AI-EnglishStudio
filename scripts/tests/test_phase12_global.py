"""R4 inventory guard and cross-file source checks. These do not simulate speech or touch."""
import hashlib
import json
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
def read(path):
    return (ROOT/path).read_text(encoding="utf-8-sig")

class GlobalAssistant12(unittest.TestCase):
    def test_keep_exact_frozen_r4_native_and_host_membership(self):
        floor=json.loads(read("config/phase12-r4-floor.json"))
        self.assertEqual(floor["sha"], "0d22fed367ab0760f221e319311ba055253ad1ce")
        actual=json.loads(read("config/course-ai-ios-targets.json"))
        self.assertEqual(set(floor["nativeTargets"]),set(actual))
        for target,required in floor["nativeTargets"].items():
            self.assertEqual(len(set(actual[target])),len(actual[target]))
            self.assertTrue(set(required)<=set(actual[target]),target)
        self.assertEqual(sum(map(len,floor["nativeTargets"].values())),239)
        registered_host=json.loads(read("config/p2-required-host-tests.json"))
        additions=[r["name"] for r in json.loads(read("config/phase15-gates.json"))["newHost"]]
        self.assertCountEqual(registered_host,floor["host"]+additions)
        self.assertEqual(len(set(registered_host)),len(registered_host))
        self.assertEqual(len(floor["host"]),59)
        names=[n for group in actual.values() for n in group]
        self.assertEqual(set(names),set(json.loads(read("config/p1-required-xctests.json"))))
        self.assertEqual(len(set(names)),len(names))
        # Exact historical contents are derived from the released R4 Git blobs, not counts alone.
        blob=json.dumps(floor,sort_keys=True,ensure_ascii=True,separators=(",",":")).encode()
        self.assertEqual(hashlib.sha256(blob).hexdigest(),"d6d69c09bcc02cd5cbd4c0bc31f93186911336d9503f8358934870c3ecc5f595")

    def test_12_audio_ownership_precedes_course_and_releases_afterwards(self):
        src=read("ios/SpikeApp/Features/Learning/CourseVoice.swift").split("private func activateSession()",1)[1]
        self.assertLess(src.index("StudioCourseOutput12.begin"),src.index("session.setCategory"))
        src=read("ios/SpikeApp/AudioProbe.swift").split("private func playSource",1)[1]
        self.assertLess(src.index("StudioCourseOutput12.begin"),src.index("session.setCategory"))
        self.assertIn("defer { StudioCourseOutput12.end(outputOwner) }",src)
        surface=read("ios/SpikeApp/AI/StudioDock12.swift")
        for boundary in ("setRecordingBusy(busy)","setCourseAudio(busy)","contextWillChange()","contextDidChange()",
                         "card=ep.card?()","rt.openCard(","pt.mayReference ? selectedLine:nil"):
            self.assertIn(boundary,surface)
        collapse=surface.split("func collapse(){",1)[1].split("func closeGuidance()",1)[0]
        for forbidden in ("voice?.pause","engine.end()","engine.collapse()","voice?.finishTurn()"):
            self.assertNotIn(forbidden,collapse)

    def test_12_app_wires_one_real_voice_to_existing_runtime(self):
        host=read("ios/SpikeApp/AI/StudioDock12.swift")
        self.assertEqual(host.count("CourseVoice12(runtime:rt)"),1)
        self.assertIn("if voice==nil",host)
        surface=read("ios/SpikeApp/AI/StudioAssistantSurface.swift")
        self.assertNotIn("AI08FloatingPortal(",surface)
        self.assertNotIn(".sheet(",surface)
        self.assertNotIn(".frame(height:72)",surface)
        self.assertIn("center.dock.mount(endpoint)",surface)
        self.assertIn("center.dock.leave(host.pageID)",surface)
        self.assertNotIn("openStandalone()",host)
        panel=read("ios/SpikeApp/AI/StudioDockPanel12.swift")
        for key in ("voice.startVoice()", "voice.switchToText()", "engine.previewContext12","engine.previewReference",
                    "dock.removeReference()","engine.setContextConsent12(allow)","voice.sendText(message)","voice.finishTurn()"):
            self.assertIn(key,panel)
        privacy=read("ios/project.yml")
        self.assertIn("前台 AI 连续语音",privacy);self.assertIn("仅将识别文字",privacy)
        self.assertNotIn("UIBackgroundModes",privacy)

    def test_r3_host_panel_owns_identifiers_without_relabeling_controls(self):
        # Static contract only: the actual AX query, nonmodal navigation and real taps run on iOS.
        panel=read("ios/SpikeApp/AI/StudioDockPanel12.swift")
        self.assertEqual(panel.count('accessibilityIdentifier("courseAI.panel")'),1)
        self.assertIn('.accessibilityAddTraits(.isHeader).accessibilityIdentifier("courseAI.panel")',panel)
        self.assertRegex(panel, r'\.accessibilityElement\(children:\.contain\)\s*\.accessibilityIdentifier\("ai11\.chat\.panel"\)')
        journey=read("ios/ShellUITests/CourseAIJourneyUITests.swift")
        for identifier in ("courseAI.collapse", "courseAI.resize", "courseAI.end"):
            self.assertIn(identifier,panel); self.assertIn(identifier,journey)
        before,after=journey.split("outsideExplore.tap()",1)
        self.assertIn('a.buttons["courseAI.resize"]',before)
        self.assertIn('.frame(width:44,height:44).contentShape(Rectangle())',panel)
        for dimension in ('width','height'):
            self.assertIn(f'XCTAssertGreaterThanOrEqual(button.frame.{dimension},44,id)',before)
        self.assertIn("outsideToday.tap()",after)
        self.assertIn('XCTAssertFalse(ball.exists)',after)
        self.assertIn('resize.tap()',after)

    def test_dense_sheet_owns_one_real_reserved_orb_without_preference_feedback(self):
        shell=read("ios/SpikeApp/Features/Room/P42LabView.swift")
        render=read("ios/SpikeApp/AI/StudioDockRenderer12.swift")
        self.assertIn('.environment(\\.studioReservedOrbRail12, item == .settings)',shell)
        lane=render.split("if reservedRail {",1)[1].split("func body(content:",1)[0]
        self.assertIn("HStack(spacing:0)",lane)
        self.assertIn("content.disabled(dock.resumeID==page).frame(maxWidth:.infinity)",lane)
        self.assertIn("if active && dock.form == .ball",lane)
        self.assertIn(".onTapGesture { dock.open(page) }",lane)
        self.assertIn(".accessibilityAction { dock.open(page) }",lane)
        self.assertNotIn('.accessibilityIdentifier("courseAI.open")',lane)
        self.assertNotIn('Button {',lane)
        self.assertIn(".frame(width:60)",lane)
        self.assertNotIn("fallback",lane)
        self.assertIn("if !reservedRail, let origin, !fallback",render)
        self.assertIn("dock.form == .ball && !reservedRail",render)
        ui=read("ios/ShellUITests/P42PrototypeUITests.swift")
        section=ui.split('let orb = app.buttons["courseAI.open"]',1)[1].split("rewards.tap()",1)[0]
        self.assertIn(".count, 1)",section)
        self.assertIn("orb.tap()",section)
        self.assertIn("collapse.tap()",section)
        self.assertIn("orb.waitForExistence(timeout: 8) && orb.isHittable",section)
        self.assertEqual(section.count("orb.frame.intersects(rewards.frame)"),2)

    def test_r3_reward_switch_is_protected_and_requires_actual_state_change(self):
        # Does not simulate UISwitch: enforce the native regression path, including after relaunch.
        panel=read("ios/SpikeApp/Features/Room/P42LabPanels.swift")
        section=panel.split("var prototypeSettings: some View",1)[1].split("private func goalChoice",1)[0]
        self.assertIn('Toggle("显示练习奖励", isOn: $preferences.showsRewards)',section)
        self.assertIn(".labelsHidden().toggleStyle(.switch).fixedSize()",section)
        self.assertRegex(section, r'\.accessibilityIdentifier\("p42\.rewardVisibility"\)\s*\}\s*\.assistantAvoid12\(\)')
        journey=read("ios/ShellUITests/P42PrototypeUITests.swift")
        section=journey.split('let rewards = app.switches["p42.rewardVisibility"]',1)[1].split("private func launchWithSaveFailure",1)[0]
        self.assertEqual(section.count("rewards.tap()"),1)
        points=[section.index(x) for x in ('rewards.value as? String, "1"', "orb.frame.intersects(rewards.frame)",
                "rewards.tap()", 'format: "value == %@", "0"', 'tap(app, "p42.closeSheet")',
                "exists == false", 'XCTAssertFalse(element(app, "p42.growth").exists)',
                "app.terminate()", "app.launch()")]
        self.assertEqual(points,sorted(points))
        self.assertEqual(section.count('XCTAssertFalse(element(app, "p42.growth").exists)'),2)
