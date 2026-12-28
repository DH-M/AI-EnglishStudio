"""Offline structural/content checks, not Swift compiler, playback, or iPhone evidence."""
from pathlib import Path
import hashlib
import json
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]
SPEAKING = ROOT / "ios/SpikeApp/Features/Speaking"
# SHA256 of sorted (review code, approved voice, verbatim English) from 15A v1.1.
APPROVED_SCRIPT = "13f050cc442afbb9697c63244ae4a27121cfeb2517332298b3902935a03b3ff8"


def lesson_lines():
    source = (SPEAKING / "P43ContentLines.swift").read_text(encoding="utf8")
    return re.findall(r'"([WPQED]\d\d)": P43Line\(id: "([^"]+)", english: "([^"]+)", chinese: "([^"]+)", voice: "([^"]+)"\)', source)


class P43OfflineContentTests(unittest.TestCase):
    def test_88_verbatim_lines_match_independently_frozen_review_script_and_voices(self):
        rows = lesson_lines()
        self.assertEqual(len(rows), 88)
        self.assertEqual(len({row[0] for row in rows}), 88)
        expected_codes = {f"{prefix}{i:02}" for prefix, count in [("W",12),("P",18),("Q",18),("E",22),("D",18)] for i in range(1, count + 1)}
        self.assertEqual({r[0] for r in rows}, expected_codes)
        for key, ident, english, chinese, voice in rows:
            self.assertEqual(key,ident)
            self.assertTrue(chinese.strip() and english.strip())
            self.assertEqual(voice, "Kristin" if key.startswith("W") else "Sam")
        payload = "\n".join(k+"\t"+v+"\t"+t for k,_,t,_,v in sorted(rows)) + "\n"
        self.assertEqual(hashlib.sha256(payload.encode()).hexdigest(), APPROVED_SCRIPT)

    def test_24_distinct_meaningful_exercise_keys_and_six_three_start_topics(self):
        text = (SPEAKING / "P43Content.swift").read_text(encoding="utf8")
        exercises = re.findall(r'\bg\("(G\d\d)","([a-z.]+)","([^"]+)","([^"]+)"',text)
        self.assertEqual([r[0] for r in exercises],[f"G{i:02}" for i in range(1,25)])
        self.assertEqual(len({r[1] for r in exercises}),24)
        topics = re.findall(r'\.init\(id:"(F\d\d)",key:"([a-z]+)",title:"([^"]+)",starts:(\[[^\]]+\]),directions:(\[[^\]]+\])\)',text)
        self.assertEqual([r[0] for r in topics],[f"F{i:02}" for i in range(1,7)])
        self.assertEqual(len({r[1] for r in topics}),6)
        for _,_,_,starts,dirs in topics:
            self.assertEqual(len(set(json.loads(starts))),3)
            self.assertEqual(len(set(json.loads(dirs))),3)
        # No silent misspelled course audio code in any declared route.
        used=set(re.findall(r'"([WPQED]\d\d)"',text))
        self.assertLessEqual(used,{r[0] for r in lesson_lines()})
        self.assertNotIn("听懂了你的话",text)

    def test_expression_and_pattern_indexes_have_approved_size_and_read_only_gaps(self):
        text = (SPEAKING / "P43Content.swift").read_text(encoding="utf8")
        expr,patterns=text.split("static let expressions:")[1].split("static let patterns:")
        expressions = re.findall(r'\("([^"]+)","([^"]+)","([^"]+)",(nil|"[^"]+")\)',expr)
        templates=re.findall(r'\("([^"]+)","([^"]+)","([^"]+)"\)',patterns)
        self.assertEqual(len({r[0] for r in expressions}),12)
        self.assertEqual(len({r[0] for r in templates}),16)
        for en,_,kind,ident in expressions:
            self.assertEqual(kind=="只读",ident=="nil",en)
        self.assertIn(("show me","给我看","只读","nil"),expressions)
