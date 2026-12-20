"""Require named original and new test cases, never just an aggregate count."""
import json
import pathlib
import sys


def verify(tree, summary, expected):
    cases = {}
    def visit(node):
        if isinstance(node, list):
            for item in node:
                visit(item)
        if isinstance(node, dict):
            if node.get("nodeType") == "Test Case":
                ident = node.get("nodeIdentifier", "").removesuffix("()")
                if not ident or ident in cases or node.get("result") != "Passed":
                    raise ValueError("missing, duplicate or unpassed case: " + ident)
                cases[ident] = "passed"
            visit(node.get("children", []))
    visit(tree.get("testNodes", []))
    found = {"/".join(x.split("/")[-2:]) for x in cases}
    absent = set(expected) - found
    if absent or len(cases) != summary["passedTests"] or not cases:
        raise ValueError(f"unverified named cases: {sorted(absent)}, actual={sorted(cases)}")
    return sorted(cases)


if __name__ == "__main__":
    paths = map(pathlib.Path, sys.argv[1:])
    tree, summary = (json.loads(p.read_bytes()) for p in paths)
    manifest = pathlib.Path(__file__).resolve().parents[1] / "config/p1-required-xctests.json"
    print(json.dumps({"passed": verify(tree, summary, json.loads(manifest.read_bytes()))}, indent=2))
