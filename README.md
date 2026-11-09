# Reel

Native Apple TV app that replaces Kodi for movies and TV: Real-Debrid + Torrentio + TMDb + Trakt.
Spec: `docs/superpowers/specs/2026-11-07-reel-design.md`. Plan: `docs/superpowers/plans/2026-11-07-reel-stages-1-2.md`.

## Build and install

```bash
scripts/build-install.sh                 # Debug
CONFIG=Release scripts/build-install.sh  # Release
scripts/pull-log.sh                      # copy Library/Caches/reel.log from the TV, print the tail
swift test --package-path Packages/ReelCore
```

The TV is "Living Room" (UDID 00008110-001629CE3409801E), signed with the free Personal Team C52NX6L99H.
