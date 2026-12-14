# Releasing QuickShot updates (GitHub Releases)

QuickShot checks one Sparkle feed:

```
https://github.com/CMRNCHN/QuickShot/releases/latest/download/appcast.xml
```

This is the standard Sparkle-on-GitHub pattern. Each release carries two assets: the
notarized archive and `appcast.xml`. GitHub redirects `releases/latest/download/appcast.xml`
to the newest non-prerelease, so the URL in `Configuration/QuickShot-Info.plist` never changes.
The repo must be public, or the feed returns 404 to everyone but you.

## Release steps

1. Bump `MARKETING_VERSION` for the QuickShot configurations in `macshot.xcodeproj`.
2. Build and sign with the stable QuickShot certificate (`scripts/build-quickshot.sh`), notarize,
   and zip or dmg the app.
3. `scripts/release-quickshot.sh vX.Y.Z path/to/QuickShot.zip` writes
   `build/release/vX.Y.Z/appcast.xml` using Sparkle's `generate_appcast`, which signs the
   archive with QuickShot's EdDSA key from the login Keychain. It prints the `gh release create`
   command. Add `--publish` to run it.
4. Check the feed: `curl -sL https://github.com/CMRNCHN/QuickShot/releases/latest/download/appcast.xml | head`.

## Keys

- `SUPublicEDKey` in `Configuration/QuickShot-Info.plist` is QuickShot's own key. Never use
  macshot's key or feed; `UpdateFeedPolicy` refuses both.
- The private key stays in the Keychain. Export a backup with `generate_keys -x <file>` and
  store it in the vault, not in this repo.

## Upstream workflow

`.github/workflows/build-release.yml` is macshot's release pipeline (its secrets, Homebrew tap and
appcast branch). It only runs in `sw33tLie/macshot`, so a QuickShot tag push does not start it.
