"""Check the two native product source trees for the old R3 compile regression.
This focused guard is independent of (and never substitutes for) compiling Swift.
"""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]
DECL = re.compile(r"@(?:State|StateObject|ObservedObject|EnvironmentObject|Environment|AppStorage|SceneStorage|Published|Binding|FocusState|ScaledMetric)\b[^\n]*?\bvar\s+[A-Za-z_]\w*\b")

def multiple_bindings(source):
    hits = []
    for line_no, line in enumerate(source.splitlines(), 1):
        match = DECL.search(line)
        if not match:
            continue
        depth, quoted, escaped = [], False, False
        for i, ch in enumerate(line[match.end():]):
            if quoted:
                if escaped: escaped = False
                elif ch == "\\": escaped = True
                elif ch == '"': quoted = False
                continue
            if ch == '"': quoted = True; continue
            if ch == "/" and line[match.end()+i:].startswith("//"): break
            if ch in "([{<": depth.append(ch)
            elif ch in ")]}>" and depth: depth.pop()
            elif ch == "," and not depth: hits.append(line_no); break
    return hits

class CourseSwiftWrappers(unittest.TestCase):
    def test_prior_native_build_error_is_rejected_without_flagging_tuples(self):
        self.assertEqual(multiple_bindings('@State private var mounted=false, failed=false'), [1])
        self.assertEqual(multiple_bindings('@Published var a: String = "",\n b=""'), [1])
        self.assertEqual(multiple_bindings('@State var tuple:(scope: S, n:Int)?\n@State var dict:[String:Int]=["a":1,"b":2]\n@State var label="hello,world"'), [])
    def test_app_and_assistant_have_only_one_binding_per_property_wrapper(self):
        for base in (ROOT/'ios/SpikeApp', ROOT/'packages/CourseAssistantKit/Sources'):
            for path in sorted(base.rglob('*.swift')):
                self.assertEqual(multiple_bindings(path.read_text(encoding='utf-8-sig')), [], str(path.relative_to(ROOT)))
