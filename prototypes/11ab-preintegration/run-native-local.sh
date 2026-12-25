#!/bin/bash
# Offline, synthetic-only, unsigned. Run only in an approved native environment.
# No Actions dispatch, network downloads, host selection, signing, installation or IPA.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
test "$(uname -sm)" = "Darwin x86_64"
test "$(xcodebuild -version | tr '\n' ' ')" = "Xcode 16.4 Build version 16F6 "
v="$(xcodegen --version)"; [[ "$v" =~ (^|[[:space:]])2\.44\.1$ ]]
python3 -B "$here/checks/named_gate.py" --list >/dev/null
out="$(mktemp -d "${TMPDIR:-/tmp}/aies-combination-evidence.XXXXXXXX")"
# Generate a project in this private clone's relative source layout. Refuse an existing project.
proj="$here/StudioCombinationLab.xcodeproj"
test ! -e "$proj"
xcodegen generate --spec "$here/project.yml" --project "$here"
sim="$(xcrun simctl create "Combination-$(basename "$out")" com.apple.CoreSimulator.SimDeviceType.iPhone-12 com.apple.CoreSimulator.SimRuntime.iOS-18-5)"
trap 'xcrun simctl shutdown "$sim" >/dev/null 2>&1 || true; xcrun simctl delete "$sim" >/dev/null 2>&1 || true' EXIT
xcrun simctl boot "$sim"
xcrun simctl bootstatus "$sim" -b
base=(-project "$proj" -scheme StudioCombinationLab -configuration Debug -destination "platform=iOS Simulator,id=$sim" -derivedDataPath "$out/derived" -disableAutomaticPackageResolution -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO ARCHS=x86_64 ONLY_ACTIVE_ARCH=YES)
xcodebuild "${base[@]}" build-for-testing >"$out/build.log" 2>&1
xcodebuild "${base[@]}" -resultBundlePath "$out/combination.xcresult" test-without-building >"$out/test.log" 2>&1
xcrun xcresulttool get test-results summary --path "$out/combination.xcresult" >"$out/summary.json"
xcrun xcresulttool get test-results tests --path "$out/combination.xcresult" >"$out/tree.json"
python3 -B "$here/checks/named_gate.py" "$out/summary.json" "$out/tree.json"
echo "Local evidence: $out"
