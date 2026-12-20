"""Verify the complete set of expected SwiftPM XCTest executions (Darwin XCTest)."""
import json
from pathlib import Path
import re
import sys

CASE = re.compile(r"Test Case '-\[(?:[A-Za-z_]\w*\.)*([A-Za-z_]\w*) (test[A-Za-z_]\w*)\]' (started|passed|failed|skipped)(?: \([^)]*\))?\.")
def verify(log, expected):
    if not expected or len(expected) != len(set(expected)):
        raise ValueError("empty or duplicate manifest")
    start, passed = [], []
    for line in log.splitlines():
        if not line.startswith("Test Case "):
            continue
        match = CASE.fullmatch(line)
        if not match or match[3] not in ("started", "passed"):
            raise ValueError("unverified, failed or skipped XCTest")
        (start if match[3] == "started" else passed).append(match[1] + "/" + match[2])
    if sorted(start) != sorted(expected) or sorted(passed) != sorted(expected):
        raise ValueError(f"expected {len(expected)} cases; missing={sorted(set(expected)-set(passed))}, unexpected={sorted(set(passed)-set(expected))}, starts={len(start)}, passes={len(passed)}")
    return {"requiredCount": len(expected), "passedCount": len(passed), "passedCases": sorted(passed)}
if __name__ == "__main__":
    root = Path(__file__).resolve().parents[1]
    result = verify(Path(sys.argv[1]).read_text(encoding="utf-8"), json.loads((root/"config/p2-required-host-tests.json").read_bytes()))
    Path(sys.argv[2]).write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
    print("Verified exact SwiftPM XCTest cases:", result["passedCount"])
