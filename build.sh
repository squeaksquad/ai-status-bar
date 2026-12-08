#!/bin/zsh
set -euo pipefail

SCRIPT_DIR=${0:A:h}
OUT_APP=${HOME}/Applications/AIStatusBar.app
LAUNCH=0
RUN_TESTS=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --out)
      OUT_APP="$2"
      shift 2
      ;;
    --launch)
      LAUNCH=1
      shift
      ;;
    --test)
      RUN_TESTS=1
      shift
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 2
      ;;
  esac
done

if [[ "$RUN_TESTS" -eq 1 ]]; then
  echo "== Running AIStatusBarCoreTests"
  DEV_DIR=$(xcode-select -p)
  TESTING_PLUGINS="$DEV_DIR/usr/lib/swift/host/plugins/testing"
  if [[ -d "$TESTING_PLUGINS" ]]; then
    (cd "$SCRIPT_DIR" && swift test -Xswiftc -plugin-path -Xswiftc "$TESTING_PLUGINS")
  else
    (cd "$SCRIPT_DIR" && swift test)
  fi
  exit 0
fi

echo "== Building AIStatusBar (release)"
(cd "$SCRIPT_DIR" && swift build -c release)
BIN_DIR=$(cd "$SCRIPT_DIR" && swift build -c release --show-bin-path)
BIN_PATH="$BIN_DIR/AIStatusBar"

if [[ ! -x "$BIN_PATH" ]]; then
  echo "Expected built binary at $BIN_PATH" >&2
  exit 1
fi

echo "== Packaging $OUT_APP"
mkdir -p "$OUT_APP/Contents/MacOS" "$OUT_APP/Contents/Resources"
cp "$BIN_PATH" "$OUT_APP/Contents/MacOS/AIStatusBar"
chmod +x "$OUT_APP/Contents/MacOS/AIStatusBar"

cp "$SCRIPT_DIR/Resources/AppIcon.icns" "$OUT_APP/Contents/Resources/AppIcon.icns"

cat > "$OUT_APP/Contents/Info.plist" <<'PLIST'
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
    <string>0.1.5</string>
    <key>CFBundleVersion</key>
    <string>6</string>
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

echo "== Signing $OUT_APP"
codesign --force --sign - "$OUT_APP"

if [[ "$LAUNCH" -eq 1 ]]; then
  echo "== Launching $OUT_APP"
  pkill -x AIStatusBar || true
  sleep 0.3
  open "$OUT_APP"
fi

echo "Done: $OUT_APP"
