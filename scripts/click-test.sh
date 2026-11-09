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
