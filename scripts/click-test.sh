#!/bin/zsh
# Full click test in the Apple TV simulator (never on the real TV). Output: build/clicktest/
set -e
cd "$(dirname "$0")/.."
SIM=${SIM:-FFFDC463-A581-4C58-AB13-094BA4125C7C}
rm -rf build/clicktest build/clicktest.xcresult; mkdir -p build/clicktest
xcrun simctl boot $SIM 2>/dev/null || true
TEST_RUNNER_CLICKTEST_DIR="$PWD/build/clicktest" xcodebuild test -project Reel.xcodeproj -scheme ReelUITests \
  -destination "platform=tvOS Simulator,id=$SIM" -derivedDataPath build/SimData -resultBundlePath build/clicktest.xcresult \
  ${ONLY:+-only-testing:$ONLY} > build/clicktest/xcodebuild.log 2>&1 || echo "xcodebuild exit $?"
grep -E "error:|Test Case .*(passed|failed)|TEST (SUCCEEDED|FAILED)" build/clicktest/xcodebuild.log | tail -5
cat build/clicktest/steps-*.txt
# What the app itself logged (Play pressed, Play Next…): focus alone can't show that a video really started.
LOG="$(xcrun simctl get_app_container $SIM com.azanmahmood.reel data 2>/dev/null)/Library/Caches/reel.log"
[ -f "$LOG" ] && grep -E "Play pressed|Play Next|playing |skip pressed|Skip (Intro|Recap) →" "$LOG" | tail -${APPLOG_LINES:-15}
