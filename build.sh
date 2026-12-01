#!/bin/sh
# Builds build/BobWriter.app with only the Xcode Command Line Tools.
# Usage: ./build.sh            build
#        ./build.sh --install  build and copy to /Applications
set -eu
cd "$(dirname "$0")"

APP=build/BobWriter.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

swiftc -swift-version 5 -O \
    -target "$(uname -m)-apple-macos14" \
    BobWriter/*.swift \
    -o "$APP/Contents/MacOS/BobWriter"

cp BobWriter/Info.plist "$APP/Contents/Info.plist"

# Ad-hoc signature: enough to run on this Mac, no developer account needed.
codesign --force --sign - --options runtime \
    --entitlements BobWriter/BobWriter.entitlements "$APP"

echo "Built $APP"

if [ "${1:-}" = "--install" ]; then
    rm -rf /Applications/BobWriter.app
    cp -R "$APP" /Applications/
    echo "Installed to /Applications/BobWriter.app"
fi
