#!/usr/bin/env bash
# Run from the repository root. Xcode/SDK are pinned for this spike only.
set -euo pipefail
umask 077

choose_device() {
  python3 -c '
import json, sys, uuid
devices = json.load(sys.stdin)["devices"].get("com.apple.CoreSimulator.SimRuntime.iOS-18-5", [])
ids = set()
for device in devices:
    if device.get("isAvailable") is not True or device.get("name") != "iPhone 16":
        continue
    udid = device["udid"]
    try:
        valid = type(udid) is str and str(uuid.UUID(udid)) == udid.lower()
    except ValueError:
        valid = False
    if not valid:
        sys.exit("Invalid simulator ID from simctl.")
    # xcodebuild destination IDs are case-sensitive; preserve the exact value.
    ids.add(udid)
if not ids:
    sys.exit("No available iPhone 16 with iOS 18.5 on this runner.")
print(min(ids))
'
}

sanitize() {
  # Only compiler/test output for synthetic fixtures. Never collect signing data,
  # real-device logs, environment dumps, personal recordings or credential files.
  python3 -u -c '
import os, re, sys
paths = sorted({os.getcwd(), os.path.expanduser("~"), os.environ.get("RUNNER_TEMP", "")} - {""},
               key=len, reverse=True)
sensitive = re.compile(r"(?:authorization\s*[:=]|\bbearer\s+|\b(?:gh[pousr]_|github_pat_|sk-)[\w-]{5,}|https?://[^/\s]+@|-----BEGIN [^-]*PRIVATE KEY)", re.I)
for line in sys.stdin:
    if sensitive.search(line):
        print("[sensitive line omitted]")
        continue
    for path in paths:
        line = line.replace(path, "<runner>")
    sys.stdout.write(line)
'
}

check_xcode_summary() {
  python3 -c '
import json, sys
s = json.load(sys.stdin)
if not (type(s.get("totalTestCount")) is int and s["totalTestCount"] >= 6
        and s.get("passedTests") == s["totalTestCount"] and s.get("failedTests") == 0
        and s.get("skippedTests") == 0):
    sys.exit("Expected at least six launched and passing simulator XCTests, with no failures or skips.")
print("Verified simulator tests:", s["passedTests"])
'
}

check_data_tests() {
  python3 - "$1" "$2" <<'PY'
import json, pathlib, re, sys

baseline = {
    "testCRUDRoundTripsTextAndDoesNotReuseDeletedID",
    "testUnknownRecordIsNotReportedAsUpdatedOrDeleted",
    "testReopenOnDiskPreservesUpdatesAndDeletion",
    "testOpensHistoricalV1WithoutLosingTextAndMigratesOnlyOnce",
    "testFailedMigrationRollsBackItsWritesAndSchemaChange",
    "testNewerSchemaIsRejectedWithoutResettingRows",
    "testConcurrentWritersDoNotLoseUpdates",
}
log = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
started, passed, bad = [], [], []
for raw in log.splitlines():
    if not raw.startswith("Test Case "):
        continue
    m = re.fullmatch(r"Test Case '-\[(?:[A-Za-z_]\w*\.)*ProbeRepositoryTests (test[A-Za-z_]\w*)\]' (started|passed|failed|skipped)(?: \([^)]*\))?\.", raw)
    if m is None:
        bad.append(raw)
        continue
    name, outcome = m.groups()
    {"started": started, "passed": passed, "failed": bad, "skipped": bad}[outcome].append(name)
if (bad or not baseline <= set(passed) or len(set(passed)) != len(passed)
    or sorted(started) != sorted(passed)):
    sys.exit("Expected one genuine passing XCTest for every GRDB baseline case, with no skips or failures.")
report = {"requiredCount": len(baseline), "passedCount": len(passed), "passedCases": sorted(passed)}
pathlib.Path(sys.argv[2]).write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
print("Verified SwiftPM XCTest cases:", len(passed))
PY
}

case "${1:-}" in
  preflight|data|simulator|device) ;;
  *) printf >&2 'Usage: bash scripts/ci-p0-ios.sh {preflight|data|simulator|device}\n'; exit 64 ;;
esac

: "${RUNNER_TEMP:?Set RUNNER_TEMP to a fresh scratch directory for the CI evidence.}"
: "${DEVELOPER_DIR:=/Applications/Xcode_16.4.app/Contents/Developer}"
export DEVELOPER_DIR
export GIT_TERMINAL_PROMPT=0
cfg() { python3 scripts/p1_ci_context.py "$1"; }
proj="$(cfg project)"
scheme="$(cfg scheme)"
product="$(cfg product)"
derived="$RUNNER_TEMP/$(cfg derived)"
device_derived="$RUNNER_TEMP/$(cfg deviceDerived)"
out="$RUNNER_TEMP/$(cfg evidence)"
mkdir -p "$out"
case "$1" in
  preflight)
    {
      echo "Source: $(git rev-parse HEAD)"
      echo "Runner image: ${ImageOS:-unknown} / ${ImageVersion:-unknown}"
      sw_vers
      xcodebuild -version
      xcrun swift --version
      xcrun --sdk iphonesimulator --show-sdk-version
    } 2>&1 | sanitize | tee "$out/toolchain.log"
    grep -qx 'Xcode 16.4' "$out/toolchain.log"
    for sdk in iphoneos iphonesimulator; do
      [[ "$(xcrun --sdk "$sdk" --show-sdk-version)" == 18.5 ]] || { echo "$sdk 18.5 required" >&2; exit 1; }
    done
    grep -qx 'Build version 16F6' "$out/toolchain.log"
    xcrun simctl list devices available --json | choose_device > "$out/simulator-id.txt"
    ;;
  data)
    python3 scripts/p1_dependency_pins.py packages/LocalDataSpike/Package.resolved
    xcrun swift test --force-resolved-versions --package-path packages/LocalDataSpike \
      --disable-swift-testing 2>&1 | sanitize | tee "$out/grdb.log"
    check_data_tests "$out/grdb.log" "$out/grdb-tests.json"
    python3 scripts/p1-checkout.py packages/LocalDataSpike/.build/checkouts "$out/grdb-host-checkout.json"
    ;;
  simulator)
    read -r udid < "$out/simulator-id.txt"
    printf 'Selected iPhone 16 / iOS 18.5 (%s)\n' "$udid"
    xcodebuild -resolvePackageDependencies -onlyUsePackageVersionsFromResolvedFile -project "$proj" \
      -scheme "$scheme" -derivedDataPath "$derived" \
      2>&1 | sanitize | tee "$out/xcode-resolve.log"
    xlock="$proj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
    python3 scripts/p1_dependency_pins.py packages/LocalDataSpike/Package.resolved "$xlock"
    cp "$xlock" "$out/xcode-Package.resolved.json"
    python3 scripts/p1-checkout.py "$derived/SourcePackages/checkouts" "$out/grdb-xcode-checkout.json"
    # Limit the runner to one simulator and a non-parallel test lane.
    xcodebuild -project "$proj" -scheme "$scheme" \
      -configuration Debug -destination "platform=iOS Simulator,id=$udid" \
      -destination-timeout 90 -parallel-testing-enabled NO \
      -derivedDataPath "$derived" -resultBundlePath "$out/AppTests.xcresult" \
      -onlyUsePackageVersionsFromResolvedFile CODE_SIGNING_ALLOWED=NO test 2>&1 | sanitize | tee "$out/simulator.log"
    xcrun xcresulttool get test-results summary --path "$out/AppTests.xcresult" \
      > "$out/simulator-summary.json"
    check_xcode_summary < "$out/simulator-summary.json"
    xcrun xcresulttool get test-results tests --path "$out/AppTests.xcresult" > "$out/test-tree.json"
    python3 scripts/p1_xctests.py "$out/test-tree.json" "$out/simulator-summary.json" > "$out/cases.json"
    ;;
  device)
    xcodebuild -project "$proj" -scheme "$scheme" \
      -configuration Release -destination 'generic/platform=iOS' -sdk iphoneos \
      -derivedDataPath "$device_derived" \
      -onlyUsePackageVersionsFromResolvedFile CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build 2>&1 | sanitize | tee "$out/device-build.log"
    python3 scripts/p1-checkout.py "$device_derived/SourcePackages/checkouts" "$out/grdb-device-checkout.json"
    python3 - "$device_derived/Build/Products/Release-iphoneos/$product.app/Info.plist" <<'PY'
import pathlib, plistlib, sys
with pathlib.Path(sys.argv[1]).open("rb") as stream:
    info = plistlib.load(stream)
if info.get("DTPlatformName") != "iphoneos":
    sys.exit("Expected a genuine iPhone device build, not a simulator product.")
for key in ("NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription"):
    if not isinstance(info.get(key), str) or not info[key].strip():
        sys.exit(f"Missing iPhone permission purpose string: {key}")
print("Verified unsigned iPhone build and both permission purposes; not installed or tested on a device.")
PY
    ;;
esac
