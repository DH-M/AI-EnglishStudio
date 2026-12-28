#!/usr/bin/env bash
# Run from the repository root. Xcode/SDK are pinned for this spike only.
set -euo pipefail
umask 077

choose_device() {
  python3 -c '
import json, os, sys, uuid
devices = json.load(sys.stdin)["devices"].get("com.apple.CoreSimulator.SimRuntime.iOS-18-5", [])
preferred = os.environ.get("PREFERRED_IOS_SIM", "iPhone 16")
ids = set()
for device in devices:
    if device.get("isAvailable") is not True or device.get("name") != preferred:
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
    sys.exit(f"No available {preferred} with iOS 18.5 on this runner.")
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
        and s.get("skippedTests") == 0 and s.get("expectedFailures",0) == 0 and s.get("expectedFailureCount",0) == 0):
    sys.exit("Expected at least six launched and passing simulator XCTests, with no failures or skips.")
print("Verified simulator tests:", s["passedTests"])
'
}

check_data_tests() {
  python3 scripts/p2-host-tests.py "$1" "$2"
}

case "${1:-}" in
  preflight|data|resolve|quick|simulator|focused|device) ;;
  *) printf >&2 'Usage: bash scripts/ci-p0-ios.sh {preflight|data|resolve|quick|simulator|focused|device}\n'; exit 64 ;;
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
# New integration modes share the pinned on-run Xcode source checkout. Historical
# workflows use their unchanged branch scripts and default behavior.
package_args=()
package_checkouts="$derived/SourcePackages/checkouts"
device_checkouts="$device_derived/SourcePackages/checkouts"
if [[ -n "${P42_BUILD_MODE:-}" ]]; then
  case "$P42_BUILD_MODE" in quick|full|candidate|focused|experience) ;; *) exit 64;; esac
  package_args=(-clonedSourcePackagesDirPath "$RUNNER_TEMP/p42-source-packages")
  package_checkouts="$RUNNER_TEMP/p42-source-packages/checkouts"
  device_checkouts="$package_checkouts"
fi
# Use only the exact local checkout for the customer-visible Release/Debug build stamp.
source_revision="$(git rev-parse --verify HEAD)"
[[ "$source_revision" =~ ^[0-9a-f]{40}$ ]]
[[ -z "${GITHUB_SHA:-}" || "$source_revision" == "$GITHUB_SHA" ]] || { echo 'Wrong source checkout' >&2; exit 1; }
resolve_packages() {
  xcodebuild -resolvePackageDependencies -onlyUsePackageVersionsFromResolvedFile -project "$proj" \
    -scheme "$scheme" STUDIO_SOURCE_REVISION="$source_revision" -derivedDataPath "$derived" ${package_args[@]+"${package_args[@]}"} \
    2>&1 | sanitize | tee "$out/xcode-resolve.log"
  xlock="$proj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
  python3 scripts/p1_dependency_pins.py packages/LocalDataSpike/Package.resolved "$xlock"
  cp "$xlock" "$out/xcode-Package.resolved.json"
  python3 scripts/p1-checkout.py "$package_checkouts" "$out/grdb-xcode-checkout.json"
}
check_resolved() {
  xlock="$proj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
  python3 scripts/p1_dependency_pins.py packages/LocalDataSpike/Package.resolved "$xlock"
  python3 scripts/p1-checkout.py "$package_checkouts" "$out/grdb-xcode-checkout.json"
}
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
    if [[ "${P42_BUILD_MODE:-}" == "experience" || "${P42_BUILD_MODE:-}" == "candidate" || "${P42_BUILD_MODE:-}" == "quick" ]]; then exit 0; fi
    selected="iPhone 16"
    if [[ "${P41_PREFER_IPHONE12:-0}" == "1" ]]; then
      if xcrun simctl list devices available --json | PREFERRED_IOS_SIM="iPhone 12" choose_device > "$out/simulator-id.txt" 2>/dev/null; then
        selected="iPhone 12"
      elif created="$(xcrun simctl create "P41 iPhone 12" com.apple.CoreSimulator.SimDeviceType.iPhone-12 com.apple.CoreSimulator.SimRuntime.iOS-18-5 2>/dev/null)"; then
        if [[ "$created" =~ ^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$ ]]; then
          selected="iPhone 12"
          printf '%s\n' "$created" > "$out/simulator-id.txt"
        fi
      fi
    fi
    if [[ "$selected" == "iPhone 16" ]]; then
      xcrun simctl list devices available --json | choose_device > "$out/simulator-id.txt"
    fi
    printf '%s\n' "$selected" > "$out/simulator-model.txt"
    ;;
  data)
    python3 scripts/p1_dependency_pins.py packages/LocalDataSpike/Package.resolved
    xcrun swift test --force-resolved-versions --package-path packages/LocalDataSpike \
      --disable-swift-testing 2>&1 | sanitize | tee "$out/grdb.log"
    check_data_tests "$out/grdb.log" "$out/grdb-tests.json"
    python3 scripts/p1-checkout.py packages/LocalDataSpike/.build/checkouts "$out/grdb-host-checkout.json"
    ;;
  resolve)
    resolve_packages
    ;;
  quick)
    check_resolved
    xcodebuild -project "$proj" -scheme "$scheme" STUDIO_SOURCE_REVISION="$source_revision" \
      -configuration Debug -destination 'generic/platform=iOS Simulator' \
      -derivedDataPath "$derived" ${package_args[@]+"${package_args[@]}"} \
      -onlyUsePackageVersionsFromResolvedFile CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
      build-for-testing 2>&1 | sanitize | tee "$out/quick-build.log"
    python3 scripts/p1-checkout.py "$package_checkouts" "$out/grdb-xcode-checkout.json"
    ;;
  focused)
    # Host+UI on the real production target with a fresh simulator, never a second full suite.
    check_resolved
    defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool NO
    scoped=scripts/phase12_focused.py
    if [[ "${GITHUB_REF:-}" == refs/heads/codex/p43-offline-speaking ]]; then scoped=scripts/phase15_ci.py; fi
    python3 "$scoped" prepare
    read -r udid < "$out/simulator-id.txt"
    selection="$(python3 "$scoped" selectors)"
    only=()
    while IFS= read -r test; do only+=("-only-testing:$test"); done <<< "$selection"
    if [[ "$scoped" == scripts/phase15_ci.py ]]; then
      [[ ${#only[@]} == "$(python3 "$scoped" count)" ]]
    else
      [[ ${#only[@]} == 26 ]]
    fi
    python3 scripts/p42_host_launch_guard.py "$out" xcodebuild -project "$proj" -scheme "$scheme" STUDIO_SOURCE_REVISION="$source_revision" \
      -configuration Debug -destination "platform=iOS Simulator,id=$udid" -destination-timeout 90 -parallel-testing-enabled NO \
      -derivedDataPath "$derived" ${package_args[@]+"${package_args[@]}"} -resultBundlePath "$out/AppTests.xcresult" \
      -onlyUsePackageVersionsFromResolvedFile CODE_SIGNING_ALLOWED=NO "${only[@]}" test 2>&1 | sanitize | tee "$out/simulator.log"
    xcrun xcresulttool get test-results summary --path "$out/AppTests.xcresult" > "$out/focused-summary.json"
    xcrun xcresulttool get test-results tests --path "$out/AppTests.xcresult" > "$out/focused-tree.json"
    python3 "$scoped" inspect
    ;;
  simulator)
    read -r udid < "$out/simulator-id.txt"
    read -r model < "$out/simulator-model.txt"
    printf 'Selected %s / iOS 18.5 (%s)\n' "$model" "$udid"
    if [[ -n "${P42_BUILD_MODE:-}" ]]; then check_resolved; else resolve_packages; fi
    # Limit the runner to one simulator and a non-parallel test lane.
    run_native_suite() {
      local -a launch=(xcodebuild)
      if [[ "${P42_BUILD_MODE:-}" == "full" ]]; then
        launch=(python3 scripts/p42_host_launch_guard.py "$out" xcodebuild)
      fi
      "${launch[@]}" -project "$proj" -scheme "$scheme" STUDIO_SOURCE_REVISION="$source_revision" \
        -configuration Debug -destination "platform=iOS Simulator,id=$udid" \
        -destination-timeout 90 -parallel-testing-enabled NO \
        -derivedDataPath "$derived" ${package_args[@]+"${package_args[@]}"} -resultBundlePath "$out/AppTests.xcresult" \
        -onlyUsePackageVersionsFromResolvedFile CODE_SIGNING_ALLOWED=NO test 2>&1 | sanitize | tee "$out/simulator.log"
    }
    if [[ "${P42_BUILD_MODE:-}" == "full" ]]; then
      python3 scripts/p42_simulator_recovery.py prepare "$udid" 2>&1 | sanitize | tee "$out/simulator-boot.log"
      if run_native_suite; then
        :
      else
        status=$?
        # Exactly one fresh whole-suite retry, only if no UI case/assertion
        # failed and the exact infrastructure initialization error occurred.
        if [[ "$status" != 65 ]] || ! python3 scripts/p42_simulator_recovery.py eligible "$out/simulator.log"; then
          exit "$status"
        fi
        mkdir "$out/ax-initialization-attempt"
        mv "$out/simulator.log" "$out/AppTests.xcresult" "$out/ax-initialization-attempt/"
        printf '%s\n' 'Exact AX initialization failure; one fresh complete native suite retry.' | tee "$out/simulator-recovery.txt"
        python3 scripts/p42_simulator_recovery.py reset "$udid" 2>&1 | sanitize | tee "$out/simulator-retry-boot.log"
        run_native_suite
      fi
    else
      run_native_suite
    fi
    xcrun xcresulttool get test-results summary --path "$out/AppTests.xcresult" \
      > "$out/simulator-summary.json"
    check_xcode_summary < "$out/simulator-summary.json"
    xcrun xcresulttool get test-results tests --path "$out/AppTests.xcresult" > "$out/test-tree.json"
    python3 scripts/p1_xctests.py "$out/test-tree.json" "$out/simulator-summary.json" > "$out/cases.json"
    ;;
  device)
    xcodebuild -project "$proj" -scheme "$scheme" STUDIO_SOURCE_REVISION="$source_revision" \
      -configuration Release -destination 'generic/platform=iOS' -sdk iphoneos \
      -derivedDataPath "$device_derived" ${package_args[@]+"${package_args[@]}"} \
      -onlyUsePackageVersionsFromResolvedFile CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build 2>&1 | sanitize | tee "$out/device-build.log"
    python3 scripts/p1-checkout.py "$device_checkouts" "$out/grdb-device-checkout.json"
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
