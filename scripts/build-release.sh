#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${VERSION:-0.1.12}"
BUILD_NUMBER="${BUILD_NUMBER:-13}"

: "${CODESIGN_IDENTITY:?Set CODESIGN_IDENTITY (e.g. 'Developer ID Application: Your Name (TEAMID)')}"
: "${NOTARY_PROFILE:?Set NOTARY_PROFILE (xcrun notarytool keychain profile name)}"

DIST_DIR="$ROOT/dist"
DIST_APP="$DIST_DIR/AIStatusBar.app"
DMG_PATH="$DIST_DIR/AIStatusBar-${VERSION}.dmg"
VOL_NAME="AI Status Bar"

echo "=== 1. Clean & build Universal binary (arm64 + x86_64) ==="
rm -rf "$DIST_DIR"
mkdir -p "$DIST_APP/Contents/MacOS" "$DIST_APP/Contents/Resources"

UNIVERSAL_BIN=""
if (cd "$ROOT" && swift build -c release --arch arm64 --arch x86_64); then
  CANDIDATE_DIR="$(cd "$ROOT" && swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
  CANDIDATE_BIN="$CANDIDATE_DIR/AIStatusBar"
  if [[ -x "$CANDIDATE_BIN" ]]; then
    ARCHS="$(lipo -archs "$CANDIDATE_BIN" 2>/dev/null || true)"
    if [[ "$ARCHS" == *arm64* && "$ARCHS" == *x86_64* ]]; then
      cp "$CANDIDATE_BIN" "$DIST_APP/Contents/MacOS/AIStatusBar"
      UNIVERSAL_BIN="$DIST_APP/Contents/MacOS/AIStatusBar"
    fi
  fi
fi

if [[ -z "$UNIVERSAL_BIN" ]]; then
  echo "Combined universal build unavailable; building arm64 and x86_64 separately..."
  ARM_SCRATCH="/tmp/ai-status-bar-build-arm64"
  X64_SCRATCH="/tmp/ai-status-bar-build-x86_64"
  (cd "$ROOT" && swift build -c release --arch arm64 --scratch-path "$ARM_SCRATCH")
  (cd "$ROOT" && swift build -c release --arch x86_64 --scratch-path "$X64_SCRATCH")
  ARM_BIN="$(cd "$ROOT" && swift build -c release --arch arm64 --scratch-path "$ARM_SCRATCH" --show-bin-path)/AIStatusBar"
  X64_BIN="$(cd "$ROOT" && swift build -c release --arch x86_64 --scratch-path "$X64_SCRATCH" --show-bin-path)/AIStatusBar"
  lipo -create "$ARM_BIN" "$X64_BIN" -output "$DIST_APP/Contents/MacOS/AIStatusBar"
fi

chmod +x "$DIST_APP/Contents/MacOS/AIStatusBar"
FINAL_ARCHS="$(lipo -archs "$DIST_APP/Contents/MacOS/AIStatusBar")"
echo "Built architectures: $FINAL_ARCHS"
[[ "$FINAL_ARCHS" == *arm64* && "$FINAL_ARCHS" == *x86_64* ]] || {
  echo "Expected universal binary (arm64 + x86_64), got: $FINAL_ARCHS" >&2
  exit 1
}

cp "$ROOT/Resources/AppIcon.icns" "$DIST_APP/Contents/Resources/AppIcon.icns"

cat > "$DIST_APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleExecutable</key>
    <string>AIStatusBar</string>
    <key>CFBundleIdentifier</key>
    <string>io.github.squeaksquad.ai-status-bar</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>AIStatusBar</string>
    <key>CFBundleDisplayName</key>
    <string>AI Status Bar</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key>
        <true/>
    </dict>
</dict>
</plist>
PLIST

echo "=== 2. Sign inside-out (hardened runtime + timestamp) ==="
while IFS= read -r -d '' f; do
  codesign --force --sign "$CODESIGN_IDENTITY" --options runtime --timestamp "$f"
done < <(find "$DIST_APP" \( -name "*.so" -o -name "*.dylib" \) -print0)

codesign --force --sign "$CODESIGN_IDENTITY" --options runtime --timestamp \
  "$DIST_APP/Contents/MacOS/AIStatusBar"
codesign --force --verbose --sign "$CODESIGN_IDENTITY" --options runtime --timestamp "$DIST_APP"

echo "=== 3. Verify code signature ==="
codesign --verify --deep --strict --verbose=2 "$DIST_APP"
SIGN_INFO="$(codesign -dvv "$DIST_APP" 2>&1)"
if ! grep -q "Authority=Developer ID Application" <<< "$SIGN_INFO"; then
  echo "Expected Developer ID Application authority in signature" >&2
  echo "$SIGN_INFO" >&2
  exit 1
fi

echo "=== 4. Create & sign DMG ==="
STAGING="/tmp/AIStatusBar_dmg_staging"
rm -rf "$STAGING"
mkdir -p "$STAGING"
ditto "$DIST_APP" "$STAGING/AIStatusBar.app"
ln -s /Applications "$STAGING/Applications"
rm -f "$DMG_PATH"
hdiutil create -volname "$VOL_NAME" -srcfolder "$STAGING" -ov -format UDZO "$DMG_PATH"
rm -rf "$STAGING"
codesign --force --sign "$CODESIGN_IDENTITY" --timestamp "$DMG_PATH"

echo "=== 5. Submit for Apple notarization ==="
NOTARY_JSON="/tmp/ai-status-bar-notary.json"
xcrun notarytool submit "$DMG_PATH" \
  --keychain-profile "$NOTARY_PROFILE" \
  --wait \
  --output-format json | tee "$NOTARY_JSON"

STATUS="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["status"])' "$NOTARY_JSON")"
if [[ "$STATUS" != "Accepted" ]]; then
  echo "Notarization failed ($STATUS) — fetching log..." >&2
  SUB_ID="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["id"])' "$NOTARY_JSON")"
  xcrun notarytool log "$SUB_ID" --keychain-profile "$NOTARY_PROFILE" >&2 || true
  exit 1
fi

echo "=== 6. Staple & validate both .app and .dmg ==="
xcrun stapler staple "$DIST_APP"
xcrun stapler validate "$DIST_APP"
xcrun stapler staple "$DMG_PATH"
xcrun stapler validate "$DMG_PATH"

echo "=== 7. Gatekeeper assessment & SHA-256 ==="
spctl --assess --type execute --verbose=2 "$DIST_APP"
shasum -a 256 "$DMG_PATH"
echo "Done: $DMG_PATH"
