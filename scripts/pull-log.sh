#!/bin/zsh
# Copy reel.log from the Apple TV to build/reel.log and print the tail.
set -euo pipefail
cd "${0:A:h}/.."
mkdir -p build
perl -e 'alarm 150; exec @ARGV' xcrun devicectl device copy from --device 00008110-001629CE3409801E \
  --domain-type appDataContainer --domain-identifier com.azanmahmood.reel \
  --source Library/Caches/reel.log --destination build/reel.log > build/pull.log 2>&1 \
  || { tail -5 build/pull.log; exit 1; }
tail -"${LINES_TO_SHOW:-40}" build/reel.log
