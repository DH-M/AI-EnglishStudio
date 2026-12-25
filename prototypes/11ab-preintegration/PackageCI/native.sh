#!/usr/bin/env bash
# Only invoked after the isolated owner/visibility/source preflight; no model requests or signing.
set -euo pipefail
umask 077
: "${RUNNER_TEMP:?}" "${GITHUB_WORKSPACE:?}" "${GITHUB_RUN_ID:?}" "${GITHUB_SHA:?}"
[[ "$RUNNER_ENVIRONMENT" == github-hosted && "$RUNNER_OS" == macOS && "$RUNNER_ARCH" == X64 && "$(uname -m)" == x86_64 ]]
[[ "$(sw_vers -productVersion)" == 15.* && "$DEVELOPER_DIR" == /Applications/Xcode_16.4.app/Contents/Developer ]]
ci="$GITHUB_WORKSPACE/prototypes/11ab-preintegration/PackageCI"
work="$RUNNER_TEMP/ab11-package-r3"; mkdir "$work"; ev="$work/evidence"; mkdir "$ev"
source_sha=7ddb20f407831505d54e2ff8f304a3dabe0d6601
printf 'verify=%s\nsource=%s\nrun=%s\n' "$GITHUB_SHA" "$source_sha" "$GITHUB_RUN_ID" > "$ev/source.txt"
xcodebuild -version | tee "$ev/toolchain.txt"
grep -Fx 'Xcode 16.4' "$ev/toolchain.txt"; grep -Fx 'Build version 16F6' "$ev/toolchain.txt"
[[ "$(xcrun --sdk iphoneos --show-sdk-version)" == 18.5 && "$(xcrun --sdk iphonesimulator --show-sdk-version)" == 18.5 ]]
printf 'host=%s/%s\nSDK=18.5\n' "$(sw_vers -productVersion)" "$(uname -m)" >> "$ev/toolchain.txt"
curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' --max-time 120 \
  https://github.com/yonaskolb/XcodeGen/releases/download/2.44.1/xcodegen.zip -o "$work/xcodegen.zip"
( cd "$work"; echo 'a2e905fb68446e9bb4008cdfe2e13e3f176d0cbcca828b71770f8e53fca91b73  xcodegen.zip' | shasum -a 256 -c -; unzip -q xcodegen.zip )
gen="$work/xcodegen/bin/xcodegen"; chmod u+x "$gen"; v="$("$gen" --version)"; [[ "$v" =~ (^|[[:space:]])2\.44\.1$ ]]
echo "$v" >> "$ev/toolchain.txt"
git -C "$GITHUB_WORKSPACE" worktree add --detach "$work/frozen-source" "$source_sha"
python3 -I -B "$ci/gate.py" receipt "$work/frozen-source" "$ev/source-receipt.json"
cd "$work/frozen-source/prototypes/11ab-preintegration"; "$gen" generate --spec project.yml | tee "$ev/generate.log"
# Ask Xcode separately for each target: a scheme-level listing can omit test targets.
# Full settings may include environment details, so only the validated summary is archived.
mkdir "$work/settings"
# Scope both settings to this Intel simulator build only; never pass them to device Release.
simarch=(ARCHS=x86_64 ONLY_ACTIVE_ARCH=YES)
for target in StudioCombinationLab StudioCombinationTests StudioCombinationUITests; do
  xcodebuild -project StudioCombinationLab.xcodeproj -target "$target" -configuration Debug -sdk iphonesimulator \
    -disableAutomaticPackageResolution CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
    "${simarch[@]}" -showBuildSettings -json > "$work/settings/$target.json"
done
python3 -I -B "$ci/gate.py" settings "$work/settings" "$ev/target-settings.json"
# Brand-new disposable simulator; never install to, reset or inspect an owner's device.
sim="$(xcrun simctl create "ab11-package-r3-$GITHUB_RUN_ID" com.apple.CoreSimulator.SimDeviceType.iPhone-12 com.apple.CoreSimulator.SimRuntime.iOS-18-5)"
[[ "$sim" =~ ^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$ ]]
printf 'iPhone 12 Simulator; iOS 18.5; udid=%s\n' "$sim" > "$ev/simulator.txt"
xcrun simctl boot "$sim"; xcrun simctl bootstatus "$sim" -b
common=(-project StudioCombinationLab.xcodeproj -scheme StudioCombinationLab -disableAutomaticPackageResolution CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO)
simopts=("${simarch[@]}" -configuration Debug -destination "platform=iOS Simulator,id=$sim" -derivedDataPath "$work/DerivedSim" -parallel-testing-enabled NO)
xcodebuild "${common[@]}" "${simopts[@]}" build-for-testing 2>&1 | tee "$ev/build-tests.log"
python3 -I -B "$ci/gate.py" sim-products "$work/DerivedSim/Build/Products/Debug-iphonesimulator" "$ev/simulator-products.json"
result="$work/ProbeTests.xcresult"
set +e
xcodebuild "${common[@]}" "${simopts[@]}" -resultBundlePath "$result" test-without-building 2>&1 | tee "$ev/test.log"
test_rc=${PIPESTATUS[0]}
set -e
if [[ -d "$result" ]]; then
  xcrun xcresulttool get test-results summary --path "$result" > "$ev/summary.json"
  xcrun xcresulttool get test-results tests --path "$result" > "$ev/tree.json"
fi
capture_failed_gate() {
  # Diagnostic only: only a PNG attached by the failing synthetic test is eligible.
  # No raw result bundle, export directory, video, autoscreenshot or arbitrary AX dump is uploaded.
  if [[ -f "$ev/tree.json" ]] && python3 -I -B "$ci/gate.py" visual-failure "$ev" >/dev/null 2>&1; then
    if mkdir "$work/attachment-export" &&
       xcrun xcresulttool export attachments --path "$result" --output-path "$work/attachment-export" > "$work/export.log" 2>&1 &&
       python3 -I -B "$ci/gate.py" export-gate-png "$ev" "$work/attachment-export"; then
      printf '%s\n' 'Recorded the single validated in-app synthetic failure PNG.' > "$ev/failure-attachment-status.txt"
    else
      printf '%s\n' 'Named synthetic screenshot was unavailable or rejected; the original native failure and AX diagnostics remain in test.log/tree.json.' > "$ev/failure-attachment-status.txt"
    fi
  fi
}
if [[ "$test_rc" != 0 ]]; then capture_failed_gate; exit "$test_rc"; fi
if ! python3 -I -B "$ci/gate.py" cases "$ev"; then capture_failed_gate; exit 1; fi
python3 -I -B "$ci/gate.py" receipt "$work/frozen-source" "$work/source-after.json"
cmp "$ev/source-receipt.json" "$work/source-after.json"


xcodebuild -project StudioCombinationLab.xcodeproj -target StudioCombinationLab -configuration Release -sdk iphoneos \
  -disableAutomaticPackageResolution CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  -showBuildSettings -json > "$work/settings/device-release.json"
python3 -I -B "$ci/gate.py" release-settings "$work/settings/device-release.json" "$ev/release-settings.json"
xcodebuild "${common[@]}" -configuration Release -destination 'generic/platform=iOS' -sdk iphoneos \
  -derivedDataPath "$work/DerivedDevice" build 2>&1 | tee "$ev/device.log"
# Release must consume the same frozen input bytes.
python3 -I -B "$ci/gate.py" receipt "$work/frozen-source" "$work/source-device-after.json"
cmp "$ev/source-receipt.json" "$work/source-device-after.json"
python3 -I -B "$ci/gate.py" package "$work/DerivedDevice/Build/Products/Release-iphoneos/StudioCombinationLab.app" "$ev" "$work/package"
cp "$work/package/manifest.json" "$ev/manifest.json"
