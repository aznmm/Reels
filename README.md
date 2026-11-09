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

## Keys (once)

Copy `Config/Secrets.example.xcconfig` to `Config/Secrets.xcconfig` (git-ignored) and paste:
- `REEL_TMDB_TOKEN`: themoviedb.org → Settings → API → "API Read Access Token".
- `REEL_TRAKT_CLIENT_ID` / `REEL_TRAKT_CLIENT_SECRET`: trakt.tv/oauth/applications → New Application, redirect URI `urn:ietf:wg:oauth:2.0:oob`.

Real-Debrid needs no key (device sign-in in Settings).

## Engine (stage 1)

`scripts/use-engine.sh aether|ksplayer` switches the player library; then `CONFIG=Release scripts/build-install.sh`.
The Engine Test tab lists ranked files for 6 test titles; leaving a video logs an `ENGINE-TEST` line (`scripts/pull-log.sh | grep ENGINE-TEST`).

## Kodi carry-over

`docs/kodi-carryover.md` lists every Kodi preference/fix Reel must keep. It overrides the spec where they differ.
