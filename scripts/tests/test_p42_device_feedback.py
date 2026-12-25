"""Local course and source checks for the two production card entry paths.

The UI, measured layout and actual AV callbacks are exercised by native tests.
"""
import json
import re
import sqlite3
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[2]
APP = ROOT / "ios/SpikeApp"
ROOM = APP / "Features/Room"


class DeviceFeedbackTests(unittest.TestCase):
    def test_each_card_and_word_result_resolve_the_same_formal_word(self):
        course = json.loads((ROOT / "ios/Resources/Courses/p42-formal/course.json").read_bytes())
        clips = {clip["id"]: clip for clip in course["audio"]}
        chunks = {chunk["id"]: chunk for chunk in course["chunks"]}
        prompts = {node["target"]: node for node in course["wordTasks"]}
        translations = course["translations"]
        words = {card["word"] for card in course["cards"]}
        self.assertEqual(words, {"cup", "desk", "book", "chair", "window", "picture"})
        for card in course["cards"]:
            with self.subTest(word=card["word"]):
                audio_id = card["wordAudioID"]
                word = clips[audio_id]
                prompt = prompts[card["objectID"]]
                self.assertEqual((prompt["audioID"], prompt["instruction"]), (audio_id, word["text"]))
                self.assertEqual((word["text"].rstrip(".").lower(), word["voice"]), (card["word"], "Kristin"))
                self.assertEqual(translations[audio_id], card["chinese"])
                lines = [chunks[key] for key in card["chunkIDs"]]
                pairs = [(line["audioID"], line["text"]) for line in lines]
                pairs.append((card["exampleAudioID"], card["example"]))
                for clip_id, english in pairs:
                    self.assertEqual((clips[clip_id]["text"], clips[clip_id]["voice"]), (english, "Sam"))
                    self.assertTrue(translations[clip_id].strip())

    def test_room_object_selection_in_both_modes_reaches_the_same_material(self):
        navigation = (APP / "App/StudioNavigation.swift").read_text(encoding="utf-8")
        standalone = (ROOM / "P42FreeExploration.swift").read_text(encoding="utf-8")
        practice = (ROOM / "P42ListeningView.swift").read_text(encoding="utf-8")
        detail = (ROOM / "P42GuidedChoice.swift").read_text(encoding="utf-8")
        self.assertRegex(navigation, r"case \.roomExploreSix:\s*P42FreeExploration\(")
        self.assertIn("P42WordMaterial(course:c,card:card", standalone)
        self.assertRegex(practice, r"model\.exploredObject,[^\n]+P42CardDetail\(course:c,card:card")
        self.assertIn("P42WordMaterial(course:course,card:card", detail)
        self.assertIn('entry:"card",slow:slow', detail)
        self.assertIn("P42EnglishPlaybackRow(", detail)

    def test_queue_does_not_claim_hint_for_slow_only_or_erase_confirmed_help(self):
        # Use the shipped projection, not hand-written classifications. Neither
        # branch's queue reason alone establishes that the learner saw a hint.
        source = (ROOT / "packages/LocalDataSpike/Sources/StudioData/ListeningPracticeQueue.swift").read_text(encoding="utf-8")
        sql = re.search(r'static let listeningReviewSQL = """(.*?)"""', source, re.S).group(1)
        with sqlite3.connect(":memory:") as db:
            db.execute("CREATE TABLE listeningFacts(seq INTEGER PRIMARY KEY, taskID TEXT, sessionID TEXT, attemptID TEXT, kind TEXT, detail TEXT, profileID TEXT, courseVersion INTEGER)")
            db.executemany("INSERT INTO listeningFacts VALUES(NULL, ?, 's', ?, ?, ?, 'synthetic', 3)", [
                ("W-desk", "a1", "practiceCompleted", "slow"),
                ("W-chair", "a2", "helpPresented", "chinese"),
                ("W-chair", "a2", "practiceCompleted", "assisted"),
            ])
            self.assertEqual(dict(db.execute(sql, ("synthetic",))), {"W-desk": 4, "W-chair": 4})
        screens = [(ROOM / f).read_text(encoding="utf-8") for f in ("P42LessonModes.swift", "P42ListeningMenu.swift")]
        self.assertIn('case "assisted": return "建议再独立试一次"', screens[0])
        for screen, row in zip(screens, ("item", "row")):
            self.assertIn(f"Text(P42ReviewReason.label({row}.reason))", screen)
            self.assertNotIn("用过提示", screen)

    def test_embedded_and_independent_card_owners_keep_audio_invalidation(self):
        practice = (ROOM / "P42ListeningView.swift").read_text(encoding="utf-8")
        model = (ROOM / "P42ListeningModel.swift").read_text(encoding="utf-8")
        standalone = (ROOM / "P42FreeExploration.swift").read_text(encoding="utf-8")
        self.assertIn('.onP42OutputChange { model.systemStop("outputChanged") }', practice)
        self.assertIn('model.stop("sheetClosed")', practice)
        self.assertIn('model.leavePresentation("home")', practice)
        self.assertIn("self.epoch == live, self.outputToken == token", model)
        self.assertIn("if hasPausedLine", model)
        self.assertIn("playReference(clip,in:c", model)
        self.assertIn(".onP42OutputChange { invalidate() }", standalone)
        self.assertIn("if ticket==presentation", standalone)
        self.assertIn("transitionReady=false;audioStatus=nil;voice.stop()", standalone)


if __name__ == "__main__":
    unittest.main()
