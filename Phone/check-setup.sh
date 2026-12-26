#!/bin/bash
# Explicit integration test. It signs and syncs a disposable shortcut via iCloud.
set -euo pipefail
cd "$(dirname "$0")/.."
test "$1" = --test-icloud
if pgrep -x xcodebuild >/dev/null || lsof -nP -iTCP:52397 -sTCP:LISTEN >/dev/null; then echo "Build or receiver already running"; exit 1; fi
out="$TRAY_BUILD_DIR"
app="$out/PhoneTest.app"
test -f "$out/tray-receive"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
cp -R Resources/Tray.icns Resources/Tour "$app/Contents/Resources/"
plutil -replace CFBundleIdentifier -string "local.TrayPhoneTest.$(uuidgen)" "$app/Contents/Info.plist"
plutil -replace CFBundleDisplayName -string "Tray Setup Test" "$app/Contents/Info.plist"
swiftc -target arm64-apple-macos26.0 -module-cache-path "$out/cache" -swift-version 5 -parse-as-library -D TESTS Sources/*.swift Phone/SetupChecks.swift -o "$app/Contents/MacOS/Tray"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
folder=$(mktemp -d "$out/run.XXXXXXXX")
echo "$folder"
open -W -n "$app" --args --test-icloud "$folder"
if grep -q "^PASS ready for app relaunch" "$folder/result"; then
  open -W -n "$app" --args --test-icloud "$folder"
fi
cat "$folder/result"
grep -q '^PASS complete' "$folder/result"
