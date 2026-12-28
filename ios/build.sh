#!/bin/bash
# Usage: ios/build.sh iphoneos|iphonesimulator   -> Payload/BluetoothFinder.app
set -euo pipefail
cd "$(dirname "$0")/.."
suffix=""; platform=iPhoneOS
if [ "$1" = iphonesimulator ]; then suffix=-simulator; platform=iPhoneSimulator; fi
app=Payload/BluetoothFinder.app
mkdir -p "$app"
cp index.html ios/Info.plist "$app/"
plutil -insert CFBundleSupportedPlatforms -json "[\"$platform\"]" "$app/Info.plist"
xcrun -sdk "$1" swiftc -swift-version 5 -O -module-name BluetoothFinder -target "arm64-apple-ios15.0$suffix" ios/main.swift -o "$app/BluetoothFinder"
