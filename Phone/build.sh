#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
: "${TRAY_BUILD_DIR:?Use a private staging directory}"
if pgrep -x xcodebuild >/dev/null; then echo 'Another build is running.'; exit 1; fi
out="$TRAY_BUILD_DIR"
mkdir -p "$out/cache"
flags=(-target arm64-apple-macos26.0 -module-cache-path "$out/cache" -swift-version 5 -parse-as-library)
if [[ ${1:-} == test ]]; then
  (cd Phone/Receiver && go test ./... && go build -ldflags "-X main.listenMode=test" -trimpath -o "$out/test-receiver" .)
  swiftc "${flags[@]}" -D TESTS Sources/*.swift Phone/Check.swift -o "$out/check"
  exec "$out/check" "$out/test-receiver"
fi
(cd Phone/Receiver && go mod verify && CGO_ENABLED=0 go build -mod=readonly -buildvcs=false -trimpath -ldflags="-s -w" -o "$out/tray-receive" .)
codesign --verify --strict "$out/tray-receive"
shasum -a 256 "$out/tray-receive"
