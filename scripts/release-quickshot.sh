#!/bin/bash
# Build a signed Sparkle appcast for a QuickShot release and (optionally) upload it.
#
# Pattern: the notarized archive and appcast.xml are assets of one GitHub Release.
# QuickShot's SUFeedURL is .../releases/latest/download/appcast.xml, which GitHub
# redirects to the newest non-prerelease release, so the feed URL never changes.
#
# Needs: Sparkle's generate_appcast (from the Sparkle release tarball or
# build/quickshot/Packages/artifacts/sparkle/Sparkle/bin), QuickShot's EdDSA private
# key in the login Keychain (generate_keys put it there; its public half is the
# SUPublicEDKey in Configuration/QuickShot-Info.plist), and gh signed in as CMRNCHN.
#
# Usage: scripts/release-quickshot.sh <tag> <path-to-QuickShot.zip-or-dmg> [--publish]
# Without --publish it only writes build/release/<tag>/appcast.xml and prints the command.
set -euo pipefail
cd "$(dirname "$0")/.."

tag="${1:?usage: release-quickshot.sh <tag> <archive> [--publish]}"
archive="${2:?usage: release-quickshot.sh <tag> <archive> [--publish]}"
publish="${3:-}"
repo="CMRNCHN/QuickShot"
generate="${SPARKLE_GENERATE_APPCAST:-$(command -v generate_appcast || true)}"

[[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9.]+)?$ ]] || { echo "Tag must look like v3.6.0 or v3.6.0-beta.1" >&2; exit 1; }
[[ -f "$archive" ]] || { echo "No such archive: $archive" >&2; exit 1; }
[[ -x "$generate" ]] || { echo "generate_appcast not found. Set SPARKLE_GENERATE_APPCAST to its path." >&2; exit 1; }

version="${tag#v}"
grep -q "MARKETING_VERSION = ${version%%-*};" macshot.xcodeproj/project.pbxproj \
    || { echo "MARKETING_VERSION in the project is not ${version%%-*}. Bump it before releasing." >&2; exit 1; }

out="build/release/$tag"
rm -rf "$out"; mkdir -p "$out"
cp "$archive" "$out/"

# generate_appcast signs each archive with the Keychain EdDSA key and writes
# appcast.xml. The prefix makes each enclosure point at this release's assets.
"$generate" "$out" --download-url-prefix "https://github.com/$repo/releases/download/$tag/"

[[ -f "$out/appcast.xml" ]] || { echo "generate_appcast did not write appcast.xml" >&2; exit 1; }
grep -q 'sparkle:edSignature' "$out/appcast.xml" || { echo "appcast.xml has no EdDSA signature" >&2; exit 1; }
echo "Appcast: $out/appcast.xml"

flags=()
[[ "$tag" == *-* ]] && flags=(--prerelease)
if [[ "$publish" == "--publish" ]]; then
    gh release create "$tag" "$out/$(basename "$archive")" "$out/appcast.xml" --repo "$repo" --title "QuickShot $version" --generate-notes "${flags[@]:-}"
else
    echo "Dry run. To publish, rerun with --publish, or:"
    echo "  gh release create $tag '$out/$(basename "$archive")' '$out/appcast.xml' --repo $repo --title 'QuickShot $version' --generate-notes ${flags[*]:-}"
fi
echo "Note: /releases/latest/ skips prereleases, so a beta is not offered to stable users."
