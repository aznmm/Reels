#!/bin/zsh
# iPhone click test in the iPhone simulator (never on the real phone). Output: build/phoneclick/
cd "$(dirname "$0")/.."
SIM=${SIM:-BF113473-F32D-4C39-9198-E0B8592C0E6C}
rm -rf build/phoneclick build/phoneclick.xcresult; mkdir -p build/phoneclick
xcrun simctl boot $SIM 2>/dev/null || true
TEST_RUNNER_CLICKTEST_DIR="$PWD/build/phoneclick" xcodebuild test -project Reel.xcodeproj -scheme ReelUITests \
  -destination "id=$SIM" -derivedDataPath build/phone-sim -resultBundlePath build/phoneclick.xcresult \
  ${ONLY:+-only-testing:$ONLY} > build/phoneclick/xcodebuild.log 2>&1 || echo "xcodebuild exit $?"
grep -E "error:|Test Case .*(passed|failed)|TEST (SUCCEEDED|FAILED)" build/phoneclick/xcodebuild.log | tail -8
cat build/phoneclick/steps-*.txt 2>/dev/null
