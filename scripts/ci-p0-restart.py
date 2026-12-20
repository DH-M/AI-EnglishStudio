#!/usr/bin/env python3
"""CI-only cold-start persistence check; never reads or uploads user data."""
from __future__ import annotations

import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import time
import uuid

BUNDLE_ID = "com.dhm.aienglishstudio.spike"
APP = "EnglishStudioSpike.app"
RESULT_DIR = Path("Library", "Application Support", "P0PersistenceProbe")
RESULT_KEYS = {"nonce", "phase", "ok", "id", "label", "count", "pid"}
LABEL = "synthetic-cup"

class ProbeError(RuntimeError):
    pass


def canonical_device(value: str) -> str:
    try:
        if str(uuid.UUID(value)) == value.lower():
            return value
    except ValueError:
        pass
    raise ProbeError("invalid selected simulator ID")


def simctl(*argv: str, timeout: float = 20, allow_failure: bool = False) -> str:
    operation = argv[0]
    try:
        result = subprocess.run(
            ("xcrun", "simctl", *argv), timeout=timeout, stdin=subprocess.DEVNULL,
            capture_output=True, text=True, check=False,
        )
    except (subprocess.TimeoutExpired, OSError) as exc:
        raise ProbeError(f"simctl {operation} unavailable or timed out") from exc
    if result.returncode != 0 and not allow_failure:
        raise ProbeError(f"simctl {operation} failed (exit {result.returncode})")
    # Keep raw simctl stdout/stderr out of the public step output and test artifact.
    return result.stdout.strip()


def launch_pid(result: str) -> int:
    match = re.fullmatch(re.escape(BUNDLE_ID) + r":\s+([1-9][0-9]{0,9})", result)
    if match is None:
        raise ProbeError("simctl launch did not report one app PID")
    pid = int(match.group(1))
    if pid >= 2**31:
        raise ProbeError("simctl launch reported an invalid PID")
    return pid


def unique_dict(pairs):
    data = {}
    for key, value in pairs:
        if key in data:
            raise ProbeError("duplicate result field")
        data[key] = value
    return data


def check_result(raw: bytes, nonce: str, phase: str, pid: int) -> int:
    try:
        result = json.loads(raw, object_pairs_hook=unique_dict)
    except (UnicodeError, ValueError) as exc:
        raise ProbeError(f"{phase} result did not contain valid JSON") from exc
    if type(result) is not dict or result.get("ok") is not True:
        raise ProbeError(f"{phase} app-side database probe did not succeed")
    if set(result) != RESULT_KEYS or (
        result["nonce"] != nonce or result["phase"] != phase
        or type(result["pid"]) is not int or result["pid"] != pid
        or type(result["id"]) is not int or not (0 < result["id"] < 2**63)
        or result["label"] != LABEL
        or type(result["count"]) is not int or result["count"] != 1
    ):
        raise ProbeError(f"{phase} app-side result did not match the contract")
    return result["id"]


def wait_result(container: Path, nonce: str, phase: str, pid: int, timeout: float = 25) -> int:
    deadline = time.monotonic() + timeout
    result = container / RESULT_DIR / nonce / f"{phase}-result.json"
    while time.monotonic() < deadline:
        if result.is_symlink():
            raise ProbeError(f"{phase} result is a symbolic link")
        if result.is_file():
            if not result.resolve().is_relative_to(container):
                raise ProbeError(f"{phase} result escaped its test app container")
            with result.open("rb") as stream:
                data = stream.read(4097)
            if len(data) > 4096:
                raise ProbeError(f"{phase} result exceeds the probe limit")
            return check_result(data, nonce, phase, pid)
        time.sleep(0.2)
    raise ProbeError(f"timed out waiting for {phase} app-side database result")


def run_probe(device: str, app: Path, report: Path, command=simctl) -> None:
    canonical_device(device)
    try:
        with (app / "Info.plist").open("rb") as stream:
            info = plistlib.load(stream)
    except (OSError, plistlib.InvalidFileException) as exc:
        raise ProbeError("could not open this run's Debug simulator app product") from exc
    if info.get("CFBundleIdentifier") != BUNDLE_ID or info.get("DTPlatformName") != "iphonesimulator":
        raise ProbeError("build product does not match the Debug simulator app")
    nonce = str(uuid.uuid4())
    command("bootstatus", device, "-b", timeout=45)
    command("install", device, str(app))
    raw_container = command("get_app_container", device, BUNDLE_ID, "data")
    container = Path(raw_container)
    if not raw_container or not container.is_absolute() or not container.is_dir():
        raise ProbeError("simulator did not report a valid data container")
    container = container.resolve()
    if (container / RESULT_DIR / nonce).exists():
        raise ProbeError("probe data must be isolated for this run")

    # XCTest may have left this same app running. Only that app may be affected.
    try:
        write_pid = launch_pid(command(
            "launch", "--terminate-running-process", device, BUNDLE_ID,
            "--p0-persistence-probe", nonce, "write",
        ))
        written = wait_result(container, nonce, "write", write_pid)
        command("terminate", device, BUNDLE_ID)
        # No second install, no container modifications, no launcher-level forced
        # stop: the next simctl launch must start a new process using the same DB.
        read_pid = launch_pid(command(
            "launch", device, BUNDLE_ID, "--p0-persistence-probe", nonce, "read",
        ))
        if read_pid == write_pid:
            raise ProbeError("read probe did not start a different app process")
        read = wait_result(container, nonce, "read", read_pid)
        if read != written:
            raise ProbeError("new app process did not read the exact row written before termination")
    finally:
        # Best effort: only the precise bundle on the listed disposable CI simulator.
        try:
            command("terminate", device, BUNDLE_ID, allow_failure=True)
        except ProbeError:
            pass

    evidence = {
        "result": "passed",
        "label": LABEL,
        "rowCount": 1,
        "rowID": read,
        "writePID": write_pid,
        "readPID": read_pid,
        "terminateBetweenLaunches": True,
    }
    with report.open("x", encoding="utf-8") as stream:
        json.dump(evidence, stream, indent=2)
        stream.write("\n")
    print("Verified synthetic GRDB record survived simulator app termination and relaunch.")


def main() -> None:
    expected_environment = {
        "GITHUB_ACTIONS": "true", "GITHUB_REPOSITORY": "DH-M/AI-EnglishStudio",
        "GITHUB_REF": "refs/heads/feat/p1-foundation", "GITHUB_JOB": "simulator",
        "RUNNER_OS": "macOS", "RUNNER_ENVIRONMENT": "github-hosted",
    }
    if sys.platform != "darwin" or any(os.environ.get(k) != v for k, v in expected_environment.items()):
        raise ProbeError("restart verification may run only on this project's GitHub-hosted macOS job")
    temp = Path(os.environ["RUNNER_TEMP"])
    if not temp.is_absolute() or not temp.is_dir():
        raise ProbeError("expected a job-owned scratch directory")
    out = temp / "p0-evidence"
    device = (out / "simulator-id.txt").read_text(encoding="utf-8").strip()
    app = temp / "p0-derived" / "Build" / "Products" / "Debug-iphonesimulator" / APP
    run_probe(device, app, out / "simulator-restart.json")


if __name__ == "__main__":
    try:
        main()
    except (ProbeError, OSError, KeyError) as exc:
        message = str(exc) if isinstance(exc, ProbeError) else "required runner evidence unavailable"
        print(f"P0 persistence probe failed: {message}", file=sys.stderr)
        raise SystemExit(1)
