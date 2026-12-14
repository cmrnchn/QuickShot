#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
output="${QUICKSHOT_BUILD_DIRECTORY:-$PWD/build/quickshot}"
mkdir -p "$output"
xcodebuild -jobs "${MACSHOT_BUILD_JOBS:-2}" -scheme QuickShot -configuration QuickShotRelease -derivedDataPath "$output/DerivedData" -clonedSourcePackagesDirPath "$output/Packages" CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=YES build > "$output/build.log" 2>&1 || { tail -n 60 "$output/build.log"; exit 1; }
app="$output/DerivedData/Build/Products/QuickShotRelease/QuickShot.app"
# Stable certificate signing preserves the designated requirement across builds.
# Do not fall back to ad-hoc signing, which invalidates existing TCC grants.
identity="${QUICKSHOT_SIGNING_IDENTITY:-8B220E65C5E8EBB611C21F41CFBC9E1BCB6BE90E}"
if [[ "$identity" == "-" ]] || ! security find-identity -v -p codesigning | /usr/bin/grep -Fq "$identity"; then
    echo "A stable QuickShot signing identity is required. Set QUICKSHOT_SIGNING_IDENTITY to an available certificate SHA-1." >&2
    exit 1
fi
# Sparkle checks QuickShot's GitHub Releases feed (docs/quickshot-releases.md). Its bundled executable code still needs signing.
while IFS= read -r -d '' component; do codesign --force --sign "$identity" "$component"; done < <(find "$app/Contents/Frameworks" -depth \( -name '*.xpc' -o -name '*.app' -o -name '*.framework' \) -print0)
codesign --force --sign "$identity" --entitlements Configuration/QuickShot.entitlements "$app"
codesign --verify --deep --strict "$app"
printf 'Local app: %s\n' "$app"
