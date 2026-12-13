#!/bin/sh
# Builds PlaySample.ipa (unsigned: Helix signs apps when you add them). Needs Xcode.
set -e
cd "$(dirname "$0")"
rm -rf build && mkdir -p build/Payload/PlaySample.app
xcrun -sdk iphoneos clang -arch arm64 -mios-version-min=26.0 -fobjc-arc -O2 -Wall \
    -framework UIKit -framework Metal -framework QuartzCore -framework GameController -framework AudioToolbox \
    main.m -o build/Payload/PlaySample.app/PlaySample
cp Info.plist build/Payload/PlaySample.app/
(cd build && zip -qr PlaySample.ipa Payload)
echo "Built $(pwd)/build/PlaySample.ipa"
