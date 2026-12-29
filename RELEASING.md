# Releasing

1. Set the version in `mac/project.yml` (`MARKETING_VERSION`, and raise `CURRENT_PROJECT_VERSION`), `android/app/build.gradle.kts` (`versionName`) and the About sheet in `mac/Sources/UI/MediaPhotosScreenTabs.swift`.
2. Date the version in `CHANGELOG.md`. If you updated scrcpy, also update `THIRD_PARTY_NOTICES.md`.
3. Run `./build.sh test`, then `./build.sh all`. For a second Android build on the same day, set `BUILD_NUMBER=2`, so the two builds have different version codes.
4. Install the three files from `out/` on a Mac and a phone that never had a development build, and pair them.
5. Commit, then tag and publish:

```sh
VERSION=1.1.0
(cd out && shasum -a 256 LinkMyDroid.dmg LinkMyDroid-Cast.dmg LinkMyDroid.apk > SHA256SUMS)
git tag "v$VERSION" && git push origin main "v$VERSION"
awk '/^## /{n++} n==1' CHANGELOG.md | tail -n +2 > out/notes.md
gh release create "v$VERSION" --draft --verify-tag --title "LinkMyDroid $VERSION" --notes-file out/notes.md \
  out/LinkMyDroid.dmg out/LinkMyDroid-Cast.dmg out/LinkMyDroid.apk out/SHA256SUMS THIRD_PARTY_NOTICES.md
```

Check the draft on GitHub, then publish it.

## When the repository becomes public

Turn on private vulnerability reporting, or the link in `SECURITY.md` does not work:

```sh
gh api -X PUT repos/djuuan/LinkMyDroid/private-vulnerability-reporting
```

## Signing keys

`keys/` is not in the repository. Keep a backup of `linkmydroid-release.jks` and `password.txt` somewhere safe. Android only accepts an update signed with the same key, so without them existing users would have to uninstall the app first.

## Notarization

With an Apple Developer ID, the build signs with it and notarizes both disk images. This path has not been tested yet.

```sh
APPLE_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
APPLE_NOTARY_PROFILE="your-notary-profile" \
./build.sh all
```

After the first notarized release, remove the **Open Anyway** steps from the README.
