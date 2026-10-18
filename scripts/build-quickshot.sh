#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
output="${QUICKSHOT_BUILD_DIRECTORY:-$PWD/build/quickshot}"
mkdir -p "$output"
xcodebuild -scheme QuickShot -configuration QuickShotRelease -derivedDataPath "$output/DerivedData" -clonedSourcePackagesDirPath "$output/Packages" CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=YES build > "$output/build.log" 2>&1 || { tail -n 60 "$output/build.log"; exit 1; }
app="$output/DerivedData/Build/Products/QuickShotRelease/QuickShot.app"
# Ad-hoc sign the local build, keeping the app sandbox entitlements.
# Sparkle is disabled for QuickShot, but its bundled executable code still needs signing.
while IFS= read -r -d '' component; do codesign --force --sign - "$component"; done < <(find "$app/Contents/Frameworks" -depth \( -name '*.xpc' -o -name '*.app' -o -name '*.framework' \) -print0)
codesign --force --sign - --entitlements Configuration/QuickShot.entitlements "$app"
codesign --verify --deep --strict "$app"
printf 'Local app: %s\n' "$app"
