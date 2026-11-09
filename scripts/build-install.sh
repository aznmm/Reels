#!/bin/zsh
# Build Reel, install it on the Living Room Apple TV, and launch it. CONFIG=Debug|Release (default Debug).
set -euo pipefail
cd "${0:A:h}/.."
CONFIG="${CONFIG:-Debug}"
DEVICE=00008110-001629CE3409801E
mkdir -p build
xcodebuild -project Reel.xcodeproj -scheme Reel -configuration "$CONFIG" \
  -destination 'generic/platform=tvOS' -derivedDataPath build/DerivedData \
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration build > build/xcodebuild.log 2>&1 \
  || { grep -E "error:|BUILD FAILED" build/xcodebuild.log | head -30; exit 1; }
grep -E "\*\* BUILD SUCCEEDED \*\*" build/xcodebuild.log
perl -e 'alarm 150; exec @ARGV' xcrun devicectl device install app --device $DEVICE \
  "build/DerivedData/Build/Products/$CONFIG-appletvos/Reel.app" > build/install.log 2>&1 \
  || { tail -20 build/install.log; exit 1; }
perl -e 'alarm 150; exec @ARGV' xcrun devicectl device process launch --device $DEVICE \
  --terminate-existing com.azanmahmood.reel > build/launch.log 2>&1 \
  || { tail -20 build/launch.log; exit 1; }
echo "launched at $(date +%H:%M:%S)"
