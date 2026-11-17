#!/bin/zsh
# Build Reel, install it on the Living Room Apple TV, and launch it. CONFIG=Debug|Release (default Debug). NO_LAUNCH=1 installs only.
# PHONE=1: the iPhone 15 Pro instead (same bundle id; its own 3-app limit).
set -euo pipefail
cd "${0:A:h}/.."
CONFIG="${CONFIG:-Debug}"
if [ -n "${PHONE:-}" ]; then
  DEVICE=00008130-000964183E60001C; DEST='generic/platform=iOS'; SDKDIR=iphoneos; DD=build/DerivedData-phone
else
  DEVICE=00008110-001629CE3409801E; DEST='generic/platform=tvOS'; SDKDIR=appletvos; DD=build/DerivedData
fi
mkdir -p build
# Kodi carry-over R4: never kill a movie by surprise. Reel writes Library/Caches/now-playing while playing.
if [ -z "${FORCE:-}" ] && perl -e 'alarm 60; exec @ARGV' xcrun devicectl device info files --device $DEVICE \
     --domain-type appDataContainer --domain-identifier com.azanmahmood.reel --subdirectory Library/Caches 2>/dev/null | grep -q "now-playing"; then
  echo "Reel is playing a video on that device. Reinstalling would stop it (up to 15 s of progress lost). Re-run with FORCE=1 to go ahead."; exit 2
fi
xcodebuild -project Reel.xcodeproj -scheme Reel -configuration "$CONFIG" \
  -destination "$DEST" -derivedDataPath "$DD" \
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration build > build/xcodebuild.log 2>&1 \
  || { grep -E "error:|BUILD FAILED" build/xcodebuild.log | head -30; exit 1; }
grep -E "\*\* BUILD SUCCEEDED \*\*" build/xcodebuild.log
perl -e 'alarm 150; exec @ARGV' xcrun devicectl device install app --device $DEVICE \
  "$DD/Build/Products/$CONFIG-$SDKDIR/Reel.app" > build/install.log 2>&1 \
  || { tail -20 build/install.log; exit 1; }
# NO_LAUNCH=1: install only (launching wakes the TV over HDMI-CEC, e.g. at night).
[ -n "${NO_LAUNCH:-}" ] && { echo "installed at $(date +%H:%M:%S) (not launched)"; exit 0; }
perl -e 'alarm 150; exec @ARGV' xcrun devicectl device process launch --device $DEVICE \
  --terminate-existing com.azanmahmood.reel > build/launch.log 2>&1 \
  || { tail -20 build/launch.log; exit 1; }
sleep 4
# A launch that dies at once (missing framework, crash in init) still "succeeds" above; check it's alive.
for i in 1 2 3; do
  if out=$(perl -e 'alarm 60; exec @ARGV' xcrun devicectl device info processes --device $DEVICE 2>/dev/null); then
    echo "$out" | grep -q "Reel.app/Reel" && { echo "launched at $(date +%H:%M:%S)"; exit 0; }
    echo "Reel is not running after launch (crashed?). Check: scripts/pull-log.sh"; exit 1
  fi
done
echo "launched at $(date +%H:%M:%S) (could not confirm it is running)"
