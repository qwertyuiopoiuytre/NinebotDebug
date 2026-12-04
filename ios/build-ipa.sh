#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
output="$PWD/build"
mkdir -p "$output"
build="$(mktemp -d "$output/ipa.XXXXXX")"
trap 'rm -r -- "$build"' EXIT
app="$build/Payload/NinebotDebug.app"
mkdir -p "$app"

sdk="$(xcrun --sdk iphoneos --show-sdk-path)"
xcrun --sdk iphoneos swiftc -sdk "$sdk" -target arm64-apple-ios16.0     -swift-version 5 -parse-as-library -O Sources/*.swift -o "$app/NinebotDebug"
cp Info.plist "$app/Info.plist"
mkdir -p "$app/Firmware"
assets=../app/src/main/assets
cp "$assets"/DIS_*.bin "$assets"/TFT_Z019CYX25E8C8297_v341_blueEncrypt.bin BundledAssets/*.bin "$app/Firmware/"
cp ../LICENSE "$app/LICENSE"
cp ../THIRD_PARTY_NOTICES.md "$app/THIRD_PARTY_NOTICES.md"
plutil -lint "$app/Info.plist"
cd "$build"
zip -q -r NinebotDebug.ipa Payload/NinebotDebug.app
unzip -tq NinebotDebug.ipa
mv -f NinebotDebug.ipa "$output/NinebotDebug.ipa"
