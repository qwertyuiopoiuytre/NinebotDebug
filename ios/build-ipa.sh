#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
build="$PWD/build"
app="$build/Payload/NinebotDebug.app"
mkdir -p "$app"

sdk="$(xcrun --sdk iphoneos --show-sdk-path)"
xcrun --sdk iphoneos swiftc -sdk "$sdk" -target arm64-apple-ios16.0     -swift-version 5 -parse-as-library -O Sources/*.swift -o "$app/NinebotDebug"
cp Info.plist "$app/Info.plist"
mkdir -p "$app/Firmware"
cp ../app/src/main/assets/*.bin "$app/Firmware/"
cp ../LICENSE "$app/LICENSE"
cp ../THIRD_PARTY_NOTICES.md "$app/THIRD_PARTY_NOTICES.md"
plutil -lint "$app/Info.plist"
cd "$build"
rm -f NinebotDebug.ipa
zip -q -r NinebotDebug.ipa Payload/NinebotDebug.app
unzip -tq NinebotDebug.ipa
