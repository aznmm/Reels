#!/bin/zsh
# Stage 1 only: switch the video engine package (aether|ksplayer) and resolve dependencies.
set -euo pipefail
cd "${0:A:h}/.."
engine="${1:?usage: use-engine.sh aether|ksplayer}"
cp "Packages/ReelPlayer/Package.$engine.swift.txt" Packages/ReelPlayer/Package.swift
rm -f Reel.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
rm -rf build/DerivedData/SourcePackages build/DerivedData/Build   # stale engine modules break the other engine
mkdir -p build
xcodebuild -resolvePackageDependencies -project Reel.xcodeproj -scheme Reel -derivedDataPath build/DerivedData > build/resolve.log 2>&1 \
  || { tail -20 build/resolve.log; exit 1; }
echo "engine: $engine"
