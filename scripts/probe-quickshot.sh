#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
probe_output="${QS_PROBE_OUTPUT:-$PWD/build/quickshot-probe}"
app="${QUICKSHOT_APP:-$PWD/build/quickshot/DerivedData/Build/Products/QuickShotRelease/QuickShot.app}"
mkdir -p "$probe_output"
# Use a separate probe bundle identity; sandbox resources stay isolated from real app data.
probe_app="$probe_output/QuickShot Probe.app"
ditto "$app" "$probe_app"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier com.cameroncohen.QuickShot.probe' "$probe_app/Contents/Info.plist"
codesign --force --sign - --entitlements Configuration/QuickShot.entitlements "$probe_app"
QS_PROBE_RUN_ID="$(uuidgen)" "$probe_app/Contents/MacOS/QuickShot" --quickshot-probe > "$probe_output/probe.log" 2>&1
result_path=$(sed -n 's/^QS_PROBE_RESULT=//p' "$probe_output/probe.log" | tail -n 1)
[[ -n "$result_path" && -f "$result_path" ]] || { cat "$probe_output/probe.log"; exit 1; }
ditto "$(dirname "$result_path")" "$probe_output/snapshots"
cat "$result_path"
[[ "$(head -c 4 "$result_path")" == PASS ]]
