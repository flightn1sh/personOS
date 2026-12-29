#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export MACOSX_DEPLOYMENT_TARGET=13.0
app=.build/personOS.app
mkdir -p "$app/Contents/MacOS"
swiftc -swift-version 5 Policy.swift Interval.swift Tests.swift -o .build/tests
.build/tests
cp Info.plist "$app/Contents/"
swiftc -swift-version 5 -O Policy.swift Interval.swift Chrome.swift Voice.swift main.swift -o "$app/Contents/MacOS/personOS"
codesign --force --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify "$app"
echo "Built $app"
