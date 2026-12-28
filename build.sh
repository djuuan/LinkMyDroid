#!/usr/bin/env bash
# LinkMyDroid unified build & signing script.
# Usage: ./build.sh setup-keys | icons | mac | cast | android | test | all
#
# macOS Signing Identity precedence:
#   1. APPLE_SIGN_IDENTITY env var (e.g. "Developer ID Application: Your Name (TEAMID)")
#      -> enables --options runtime --timestamp; if APPLE_NOTARY_PROFILE is set, notarizes & staples.
#   2. "LinkMyDroid Local Signing" certificate in login keychain (installed by ./build.sh setup-keys)
#   3. Ad-hoc "-" fallback
set -euo pipefail

APP_ROOT="$(cd "$(dirname "$0")" && pwd)"
WORKSPACE_ROOT="$(dirname "$APP_ROOT")"
if [ -n "${TOOLS:-}" ]; then
  :
elif [ -d "$APP_ROOT/tools" ]; then
  TOOLS="$APP_ROOT/tools"
else
  TOOLS="$WORKSPACE_ROOT/tools"
fi
KEYS="${KEYS:-$APP_ROOT/keys}"
OUT="${OUT:-$APP_ROOT/out}"
mkdir -p "$OUT"

resolve_mac_sign_identity() {
  if [ -n "${APPLE_SIGN_IDENTITY:-}" ]; then
    echo "$APPLE_SIGN_IDENTITY"
    return
  fi
  if security find-identity -v -p codesigning 2>/dev/null | grep -Fq '"LinkMyDroid Local Signing"'; then
    echo "LinkMyDroid Local Signing"
    return
  fi
  echo "-"
}

codesign_item() {
  local identity="$1"
  shift
  local flags=(--force --sign "$identity")
  if [[ "$identity" == Developer\ ID* ]]; then
    flags+=(--options runtime --timestamp)
  fi
  codesign "${flags[@]}" "$@"
}

add_scrcpy() {
  local app_bundle="$1"
  local identity="$2"
  local dir="$app_bundle/Contents/Resources/scrcpy"
  rm -rf "$dir"
  ditto "$TOOLS/scrcpy" "$dir"
  mkdir -p "$dir/scrcpy.app/Contents/MacOS"
  mv "$dir/scrcpy" "$dir/scrcpy.app/Contents/MacOS/scrcpy"
  plutil -create xml1 "$dir/scrcpy.app/Contents/Info.plist"
  plutil -insert CFBundleExecutable -string scrcpy "$dir/scrcpy.app/Contents/Info.plist"
  plutil -insert CFBundleIdentifier -string com.kenny.linkmydroid.mac.scrcpy "$dir/scrcpy.app/Contents/Info.plist"
  plutil -insert CFBundleName -string "LinkMyDroid Cast" "$dir/scrcpy.app/Contents/Info.plist"
  plutil -insert CFBundlePackageType -string APPL "$dir/scrcpy.app/Contents/Info.plist"
  plutil -insert LSUIElement -bool true "$dir/scrcpy.app/Contents/Info.plist"
  cp "$APP_ROOT/THIRD_PARTY_NOTICES.md" "$dir/"
  codesign_item "$identity" "$dir/adb"
  codesign_item "$identity" "$dir/scrcpy.app"
}

notarize_if_configured() {
  local target_path="$1"
  local identity="$2"
  if [[ "$identity" == Developer\ ID* ]] && [ -n "${APPLE_NOTARY_PROFILE:-}" ]; then
    echo "Submitting $target_path for Apple notarization (profile: $APPLE_NOTARY_PROFILE)..."
    xcrun notarytool submit "$target_path" --keychain-profile "$APPLE_NOTARY_PROFILE" --wait
    xcrun stapler staple "$target_path"
  fi
}

package_dmg() {
  local app="$1" dmg="$2" identity="$3"
  (
    stage="$(mktemp -d)"
    trap 'rm -rf "$stage"' EXIT
    ditto "$app" "$stage/$(basename "$app")"
    ln -s /Applications "$stage/Applications"
    hdiutil create -quiet -ov -format UDZO -volname "$(basename "$app" .app)" -srcfolder "$stage" "$dmg"
  )
  notarize_if_configured "$dmg" "$identity"
  echo "OK: $dmg"
}

setup_keys() {
  mkdir -p "$KEYS"
  chmod 700 "$KEYS"
  if [ ! -f "$KEYS/linkmydroid-release.jks" ]; then
    openssl rand -base64 32 | tr -d '/+=' | head -c 32 > "$KEYS/password.txt"
    chmod 600 "$KEYS/password.txt"
    "$TOOLS/jdk-17/Contents/Home/bin/keytool" -genkeypair \
      -keystore "$KEYS/linkmydroid-release.jks" \
      -storetype PKCS12 \
      -alias linkmydroid \
      -keyalg RSA -keysize 4096 -validity 10000 \
      -storepass:file "$KEYS/password.txt" \
      -dname "CN=Kenny LinkMyDroid, OU=Personal, O=Kenny, L=Local, S=Local, C=US"
    chmod 600 "$KEYS/linkmydroid-release.jks"
  fi
  echo "Android signing key:"
  "$TOOLS/jdk-17/Contents/Home/bin/keytool" -list -v \
    -keystore "$KEYS/linkmydroid-release.jks" \
    -storepass:file "$KEYS/password.txt" | grep -E "Owner:|SHA256:"
  echo ""
  "$APP_ROOT/scripts/setup-macos-cert.sh"
}

build_mac() {
  local identity
  identity="$(resolve_mac_sign_identity)"
  echo "Building LinkMyDroid.app (macOS signing identity: $identity)"

  cd "$APP_ROOT/mac"
  "$TOOLS/xcodegen/bin/xcodegen" generate
  xcodebuild -project LinkMyDroid.xcodeproj -scheme LinkMyDroid -configuration Release \
    -derivedDataPath build/dd.noindex \
    CLANG_MODULE_CACHE_PATH=/tmp/clang-cache \
    OTHER_SWIFT_FLAGS="-Xfrontend -disable-sandbox" \
    -quiet build

  local app="$OUT/mac.noindex/LinkMyDroid.app"
  rm -rf "$app"
  mkdir -p "$(dirname "$app")"
  mv build/dd.noindex/Build/Products/Release/LinkMyDroid.app "$app"
  add_scrcpy "$app" "$identity"

  # Sign nested extension first, then main app bundle
  codesign_item "$identity" --entitlements ShareExtension/ShareExtension.entitlements "$app/Contents/PlugIns/SendToPhone.appex"
  codesign_item "$identity" --entitlements Resources/LinkMyDroid.entitlements "$app"
  codesign --verify --deep --strict "$app"
  codesign -dvv "$app" 2>&1 | grep -E "Identifier=|Authority=|Signature=" || true
  package_dmg "$app" "$OUT/LinkMyDroid.dmg" "$identity"
}

build_cast() {
  local identity
  identity="$(resolve_mac_sign_identity)"
  echo "Building LinkMyDroid Cast.app (macOS signing identity: $identity)"

  cd "$APP_ROOT/mac"
  "$TOOLS/xcodegen/bin/xcodegen" generate
  xcodebuild -project LinkMyDroid.xcodeproj -scheme LinkMyDroidCast -configuration Release \
    -derivedDataPath build/dd-cast.noindex \
    CLANG_MODULE_CACHE_PATH=/tmp/clang-cache \
    OTHER_SWIFT_FLAGS="-Xfrontend -disable-sandbox" \
    -quiet build

  local stage
  stage="$(mktemp -d)"
  trap 'rm -rf "$stage"' RETURN
  local app="$stage/LinkMyDroid Cast.app"
  mv "build/dd-cast.noindex/Build/Products/Release/LinkMyDroid Cast.app" "$app"
  add_scrcpy "$app" "$identity"
  codesign_item "$identity" "$app"
  codesign --verify --deep --strict "$app"

  local out_app="$OUT/mac.noindex/LinkMyDroid Cast.app"
  rm -rf "$out_app"
  mkdir -p "$(dirname "$out_app")"
  ditto "$app" "$out_app"
  package_dmg "$out_app" "$OUT/LinkMyDroid-Cast.dmg" "$identity"
}

build_android() {
  export JAVA_HOME="$TOOLS/jdk-17/Contents/Home"
  export ANDROID_HOME="$TOOLS/android-sdk"
  export ANDROID_SDK_ROOT="$TOOLS/android-sdk"
  export GRADLE_USER_HOME="$TOOLS/gradle"
  export PATH="$JAVA_HOME/bin:$PATH"

  [ -f "$KEYS/linkmydroid-release.jks" ] || {
    echo "error: $KEYS/linkmydroid-release.jks is missing; run ./build.sh setup-keys first" >&2
    exit 1
  }

  "$APP_ROOT/android/clipboard-agent/build-dex.sh"

  cd "$APP_ROOT/android"
  ./gradlew :app:testDebugUnitTest :app:assembleRelease

  local unsigned_apk="app/build/outputs/apk/release/app-release.apk"
  local aligned_apk="$OUT/LinkMyDroid-aligned.apk"
  local signed_apk="$OUT/LinkMyDroid.apk"

  "$ANDROID_HOME/build-tools/36.0.0/zipalign" -f -p 4 "$unsigned_apk" "$aligned_apk"
  "$ANDROID_HOME/build-tools/36.0.0/apksigner" sign \
    --ks "$KEYS/linkmydroid-release.jks" \
    --ks-key-alias linkmydroid \
    --ks-pass "file:$KEYS/password.txt" \
    --v1-signing-enabled false \
    --v2-signing-enabled true \
    --v3-signing-enabled true \
    --out "$signed_apk" \
    "$aligned_apk"
  rm -f "$aligned_apk"
  "$ANDROID_HOME/build-tools/36.0.0/apksigner" verify --print-certs "$signed_apk"
  echo "OK: $signed_apk"
}

run_tests() {
  echo "=== Relay Server Tests ==="
  (cd "$APP_ROOT/server" && bun test)

  echo "=== macOS Protocol & Feature Tests ==="
  (cd "$APP_ROOT/mac" && "$TOOLS/xcodegen/bin/xcodegen" generate && \
    xcodebuild -project LinkMyDroid.xcodeproj -scheme LinkMyDroid -configuration Debug \
      -derivedDataPath build/dd-test.noindex -destination 'platform=macOS' test)

  echo "=== Android Protocol Tests ==="
  export JAVA_HOME="$TOOLS/jdk-17/Contents/Home"
  export ANDROID_HOME="$TOOLS/android-sdk"
  export ANDROID_SDK_ROOT="$TOOLS/android-sdk"
  export GRADLE_USER_HOME="$TOOLS/gradle"
  export PATH="$JAVA_HOME/bin:$PATH"
  (cd "$APP_ROOT/android" && ./gradlew :app:testDebugUnitTest)
}

case "${1:-}" in
  setup-keys) setup_keys ;;
  icons) swift -module-cache-path /tmp/swift-cache "$APP_ROOT/assets/build-icons.swift" ;;
  mac) build_mac ;;
  cast) build_cast ;;
  android) build_android ;;
  test) run_tests ;;
  all)
    build_mac
    build_cast
    build_android
    ;;
  *)
    echo "Usage: $0 setup-keys | icons | mac | cast | android | test | all" >&2
    exit 1
    ;;
esac
