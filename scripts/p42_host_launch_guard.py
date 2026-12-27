"""Fail closed on the R1 hosted-XCTest launch stall, never on a running test.

Only wraps the real xcodebuild in an authorized hosted Full job. Apple does not
promise the layout of staging diagnostics: if this exact signature is absent,
defer to xcodebuild and the existing outer deadline. No retry or pass path here.
"""
import json
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import time

STARTED = object()
WINDOW = 360  # after observed host launch, NOT after process start or build
HOST = "EnglishStudioSpikeTests"
APP = "com.dhm.aienglishstudio.spike"
GROUP = f"{HOST}-*/{HOST}-*/Session-{HOST}-*.log"
EVENT = re.compile(r"^\d\d:\d\d:\d\d\.\d+ xcodebuild\[", re.M)


def tail(path, limit):
    with path.open("rb") as stream:
        stream.seek(max(0, os.fstat(stream.fileno()).st_size - limit))
        return stream.read(limit)


def pending(out):
    """A stable signature, or None. A missing file is not proof of a stall."""
    diag = out / "AppTests.xcresult/Staging/1_Test/Diagnostics"
    try:
        paths = list(diag.glob(GROUP))
        if len(paths) != 1:
            return None
        session = paths[0]
        if (session.parent / "StandardOutputAndStandardError.txt").stat().st_size:
            return STARTED
        if any(p.stat().st_size for p in diag.glob("*/scheduling.log") if p.parent != session.parent.parent):
            return STARTED
        output = tail(out / "simulator.log", 128 * 1024)
        if b"Test Suite '" in output or b"Test Case '-[" in output:
            return STARTED
        size = session.stat().st_size
        if not 0 < size <= 256 * 1024:
            return None
        log = session.read_text(encoding="utf-8", errors="replace")
        events = EVENT.split(log)
        if ("Installed app at path:" not in log or f"Launching app with identifier: {APP} and options:" not in events[-1]
                or '"wait_for_debugger" = 1;' not in events[-1] or not events[-1].rstrip().endswith("}")):
            return None
        return (session.name, size, session.stat().st_mtime_ns)
    except OSError:
        return None


def monitor(proc, out, clock=time.monotonic, sleep=time.sleep, probe=pending):
    last, since = None, None
    while proc.poll() is None:
        snapshot = probe(out)
        if snapshot is STARTED:
            return proc.wait()  # Never apply this pre-launch timer to later UI cases.
        now = clock()
        if snapshot != last:
            if last is not None:
                # Handshake changed; never arm another deadline later in the suite.
                return proc.wait()
            last, since = snapshot, now
        elif snapshot is not None and now - since >= WINDOW:
            if proc.poll() is not None:
                break
            # Distinct non-65 error: cannot enter the existing narrowly scoped AX retry.
            (out / "host-launch-stall.json").write_text(json.dumps({
                "status": "incomplete", "target": HOST, "bundle": APP,
                "observation": "unchanged initial host launch request; no test stdout or next-target scheduling",
                "observedSeconds": int(now - since), "verifiedIOSTestCount": None,
            }), encoding="utf-8")
            print("Full failed: no hosted XCTest launch progress after six minutes; staging diagnostics retained.", flush=True)
            return 124
        sleep(3)
    return proc.returncode


def main():
    if os.environ.get("GITHUB_JOB") == "focused":
        from phase12_focused import focused_context
        focused_context()
    else:
        from p42_simulator_recovery import verified_host
        verified_host()
    out = Path(sys.argv[1])
    args = sys.argv[2:]
    if not (args and args[0] == "xcodebuild" and args[-1] == "test"
            and args[args.index("-resultBundlePath") + 1] == str(out / "AppTests.xcresult")):
        raise SystemExit("Invalid native test invocation")
    # Preserve the original stdout -> sanitizer -> tee pipeline, original exit
    # status and real suite. Own just this child group, not other runner processes.
    proc = subprocess.Popen(args, start_new_session=True)
    try:
        signal.signal(signal.SIGTERM, lambda signum, _: sys.exit(128 + signum))
        return monitor(proc, out)
    finally:
        if proc.poll() is None:
            try:
                os.killpg(proc.pid, signal.SIGTERM)
                proc.wait(timeout=10)
            except subprocess.TimeoutExpired:
                os.killpg(proc.pid, signal.SIGKILL)
                proc.wait()
            except ProcessLookupError:
                proc.wait()


if __name__ == "__main__":
    sys.exit(main())
