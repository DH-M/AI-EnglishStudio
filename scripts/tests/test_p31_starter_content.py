"""Static checks for the exact authored starter lessons shipped in P3.1."""
import json
from pathlib import Path
import re
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import p1_assets as assets


def normalized(text):
    return " ".join(re.findall(r"\w+", text.casefold()))


class StarterContentTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        # Use the same approval gate as Release app and IPA verification.
        files = assets.read_courses(
            assets.ROOT / "ios/Resources/Courses", assets.rules(assets.ROOT)
        )
        cls.manifest = json.loads(files[assets.STARTER_MANIFEST])
        cls.items = {
            i["id"]: i for lesson in cls.manifest["lessons"] for i in lesson["items"]
        }

    def test_starter_v2_links_real_knowledge_across_existing_scenes(self):
        self.assertEqual((self.manifest["schemaVersion"], self.manifest["version"]), (2, 2))
        self.assertEqual(
            {lesson["sceneTitle"] for lesson in self.manifest["lessons"]},
            {"My Room", "Daily Life", "Actions", "Food & Drink", "Feelings"},
        )
        rows = self.manifest["knowledge"]
        index = {row["id"]: row for row in rows}
        self.assertEqual(len(rows), len(index))
        self.assertEqual(
            {i["mode"] for i in self.items.values()},
            {"discover", "understand", "imitate", "recognize", "recall", "apply", "transfer", "review"},
        )
        for item in self.items.values():
            with self.subTest(item=item["id"]):
                self.assertTrue(item["dimensions"])
                self.assertEqual(len(item["dimensions"]), len(set(item["dimensions"])))
                self.assertTrue(set(item["knowledgeIds"]) <= set(index))
                self.assertTrue(item["knowledgeIds"])
        self.assertEqual(self.items["room-cup-listening"]["knowledgeIds"], ["word-cup", "phrase-on-the-desk"])
        self.assertIn("word-cup", self.items["daily-wash-listening"]["knowledgeIds"])
        self.assertIn("word-cup", self.items["action-lift-listening"]["knowledgeIds"])

    def test_auditory_exercises_use_real_bundled_audio_and_hide_verbatim_answer(self):
        approved_audio = {
            row["id"] for row in self.manifest["assets"] if row["kind"] == "audio"
        }
        for item in self.items.values():
            if item["mode"] not in {"understand", "recognize"}:
                continue
            with self.subTest(item=item["id"]):
                self.assertIs(item["requiresPlayback"], True)
                self.assertIn(item["audioID"], approved_audio)
                options = [normalized(option) for option in item["options"]]
                self.assertGreaterEqual(len(options), 2)
                self.assertEqual(len(options), len(set(options)))
                self.assertIn(normalized(item["answer"]), options)
                self.assertNotIn(normalized(item["english"]), options)
                self.assertNotIn(
                    f" {normalized(item['answer'])} ",
                    f" {normalized(item['prompt'])} ",
                )

    def test_saved_production_prompts_do_not_include_their_reference_answers(self):
        for lesson in self.manifest["lessons"]:
            for item in lesson["items"]:
                if item["mode"] not in {"recall", "apply", "transfer", "review"}:
                    continue
                with self.subTest(item=item["id"]):
                    self.assertNotIn("options", item)
                    self.assertNotIn("answer", item)
                    public_text = f"{lesson['title']} {lesson['goal']} {item['prompt']}"
                    self.assertNotIn(
                        f" {normalized(item['english'])} ",
                        f" {normalized(public_text)} ",
                    )
        self.assertNotIn("can i have some", normalized(self.items["food-milk-pattern"]["prompt"]))
        self.assertNotIn("after breakfast", normalized(self.items["daily-wash-pattern"]["prompt"]))
