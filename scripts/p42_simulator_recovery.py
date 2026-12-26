"""CI-only, fail-closed recovery of an exact XCTest UI runner initialization error."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import uuid

from p1_ci_context import p42_mode

AX = "Timed out waiting for AX loaded notification"
CASE = re.compile(r"\s*Test Case '-\[([^ ]+) ([^]]+)\]' (started|passed|failed|skipped)(?: \(\d+(?:\.\d+)? seconds\))?\.")
STAMP = r"\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d+\+\d{4} "
DIAGNOSTIC = re.compile(STAMP + r'EnglishStudioShellUITests-Runner\[(\d+):\d+\] \[Default\] Failed to initialize for UI testing: Error Domain=XCTDaemonErrorDomain Code=18 "Timed out waiting for AX loaded notification" UserInfo=\{NSLocalizedDescription=Timed out waiting for AX loaded notification\}')
SUMMARY = re.compile(r'\s*EnglishStudioShellUITests-Runner \((\d+)\) encountered an error \(The test runner failed to initialize for UI testing\. \(Underlying Error: Timed out waiting for AX loaded notification\)\)')
KNOWN_ASSET_NOISE = re.compile(STAMP + r"EnglishStudioSpike\[\d+:\d+\] \[asset\] #FactoryInstall Unable to query results, error: 5")
ERROR = re.compile(r"\berror\s*:|Error Domain=|encountered an error|XCTAssert[^\n]*failed|Executed \d+ tests?, with [1-9]\d* failures?\b|[1-9]\d* (?:tests? )?skipped\b|\[error\]", re.I)
_registered=json.loads((Path(__file__).resolve().parents[1]/"config/course-ai-ios-targets.json").read_bytes())
HOSTED_NAMES=frozenset(_registered["EnglishStudioSpikeTests"])
EXPECTED_HOSTED = len(HOSTED_NAMES)


def eligible(text, hosted=None):
    """Require the sole documented AX failure, with every app-host case passed."""
    from collections import Counter
    lines = text.splitlines()
    diagnostics = [line for line in lines if DIAGNOSTIC.fullmatch(line)]
    summaries = [line for line in lines if SUMMARY.fullmatch(line)]
    if (len(diagnostics) != 1 or len(summaries) != 1
            or DIAGNOSTIC.fullmatch(diagnostics[0]).group(1) != SUMMARY.fullmatch(summaries[0]).group(1)
            or "[sensitive line omitted]" in text):
        return False
    cases = []
    for line in lines:
        if "Test Case " in line:
            match = CASE.fullmatch(line)
            if not match:
                return False
            cases.append(match.groups())
        if (ERROR.search(line) and line not in diagnostics and line not in summaries
                and not KNOWN_ASSET_NOISE.fullmatch(line)):
            return False
    if any(not target.startswith("EnglishStudioSpikeTests.") or state not in ("started", "passed")
           for target, _, state in cases):
        return False
    started = Counter((name, method) for name, method, state in cases if state == "started")
    passed = Counter((name, method) for name, method, state in cases if state == "passed")
    # Preserve the original narrow recovery: if a different target has started
    # (including AI package tests), never erase/retry. Also require every exact
    # hosted case, not merely a coincidentally matching count.
    if hosted is None:
        hosted=EXPECTED_HOSTED
        if {name.removeprefix("EnglishStudioSpikeTests.")+"/"+method for name,method in started} != HOSTED_NAMES:
            return False
    return (len(started) == hosted and started == passed and all(n == 1 for n in passed.values())
            and any("Test Suite 'EnglishStudioSpikeTests.xctest' passed" in line for line in lines)
            and sum("** TEST FAILED **" in line for line in lines) == 1)


def verified_host():
    event = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_bytes())
    if p42_mode(os.environ, event) != "full" or os.environ.get("GITHUB_JOB") != "full":
        raise SystemExit("Simulator recovery is restricted to an authorized hosted Full job")


def run(*args, **kwargs):
    return subprocess.run(["xcrun", "simctl", *args], check=True, timeout=240, **kwargs)


def prepare(udid, reset=False):
    verified_host()
    if str(uuid.UUID(udid)) != udid.lower():
        raise SystemExit("Invalid selected simulator UUID")
    inventory = json.loads(run("list", "devices", "available", "--json", capture_output=True).stdout)
    devices = inventory["devices"].get("com.apple.CoreSimulator.SimRuntime.iOS-18-5", [])
    selected = [d for d in devices if d.get("udid") == udid and d.get("isAvailable") is True
                and d.get("name") in ("iPhone 12", "P41 iPhone 12", "iPhone 16")]
    if len(selected) != 1:
        raise SystemExit("Selected authorized synthetic iOS 18.5 simulator unavailable")
    if reset:
        # Only the exact selected device on the ephemeral GitHub-hosted Mac.
        if selected[0]["state"] != "Shutdown":
            run("shutdown", udid)
        run("erase", udid)
    run("bootstatus", udid, "-b")
    print("Selected synthetic simulator boot completed.")


if __name__ == "__main__":
    action, arg = sys.argv[1:]
    if action == "eligible":
        verified_host()
        raise SystemExit(0 if eligible(Path(arg).read_text(encoding="utf-8", errors="replace")) else 1)
    if action not in ("prepare", "reset"):
        raise SystemExit("Unknown simulator recovery operation")
    prepare(arg, reset=action == "reset")
