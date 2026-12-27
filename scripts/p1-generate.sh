#!/usr/bin/env bash
# macOS only; no brew/global installation, no executable fetched without verification.
set -euo pipefail
umask 077
: "${RUNNER_TEMP:?provide a fresh temporary directory}"
toolroot="$RUNNER_TEMP/p1-xcodegen"
test ! -e "$toolroot"
mkdir -p "$toolroot" "$RUNNER_TEMP/p1-bin" "$RUNNER_TEMP/p0-evidence"
curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
  --retry 2 'https://github.com/yonaskolb/XcodeGen/releases/download/2.44.1/xcodegen.zip' -o "$toolroot/tool.zip"
( cd "$toolroot"; printf '%s  tool.zip\n' a2e905fb68446e9bb4008cdfe2e13e3f176d0cbcca828b71770f8e53fca91b73 | shasum -a 256 -c -; unzip -q tool.zip )
gen="$toolroot/xcodegen/bin/xcodegen"
chmod u+x "$gen"
version="$("$gen" --version)"
printf '%s\n' "$version"
[[ "$version" =~ (^|[[:space:]])2\.44\.1$ ]]
ln -s "$gen" "$RUNNER_TEMP/p1-bin/xcodegen"
# A new checkout must not supply a checked-in/stale Xcode project.
test ! -e ios/EnglishStudioSpike.xcodeproj
generations=(1 2)
case "${P42_BUILD_MODE:-}" in
  quick|candidate|focused|experience) generations=(1) ;;
  full|"") ;;
  *) exit 64 ;;
esac
for n in "${generations[@]}"; do
  if [[ "$n" == 2 ]]; then
    # Move the first generated bundle into job-owned scratch; generation 2 starts clean.
    test -d ios/EnglishStudioSpike.xcodeproj
    mv ios/EnglishStudioSpike.xcodeproj "$toolroot/first-generation.xcodeproj"
  fi
  "$gen" generate --spec ios/project.yml
  python3 scripts/p1_project_contract.py > "$toolroot/generation-$n.json"
done
if [[ "${#generations[@]}" == 2 ]]; then
  cmp "$toolroot/generation-1.json" "$toolroot/generation-2.json"
fi
cp "$toolroot/generation-1.json" "$RUNNER_TEMP/p0-evidence/project-contract.json"

# XcodeGen emits the PBX file/scheme, but not always the project's implicit workspace.
# Materialize the same self-reference as P0. Xcode (not this script) owns its lock.
work=ios/EnglishStudioSpike.xcodeproj/project.xcworkspace
mkdir -p "$work/xcshareddata/swiftpm"
if [[ ! -f "$work/contents.xcworkspacedata" ]]; then
  cat > "$work/contents.xcworkspacedata" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<Workspace version="1.0"><FileRef location="self:"/></Workspace>
XML
fi
# Tracked native Xcode lock from P0, never synthesize its originHash.
cp ios/Package.resolved.xcode "$work/xcshareddata/swiftpm/Package.resolved"
