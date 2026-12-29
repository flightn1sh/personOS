#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export MACOSX_DEPLOYMENT_TARGET=13.0
app=.build/personOS.app
mkdir -p "$app/Contents/MacOS"
swiftc -swift-version 5 Policy.swift Interval.swift Tests.swift -o .build/tests
.build/tests
cp Info.plist "$app/Contents/"
for arch in arm64 x86_64; do
  swiftc -swift-version 5 -O -target "$arch-apple-macosx13.0" \
    Policy.swift Interval.swift Chrome.swift Dashboard.swift Voice.swift main.swift -o ".build/personOS-$arch"
done
lipo -create .build/personOS-arm64 .build/personOS-x86_64 -output "$app/Contents/MacOS/personOS"
lipo "$app/Contents/MacOS/personOS" -verify_arch arm64 x86_64
codesign --force --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify "$app"
echo "Built $app"
