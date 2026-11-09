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
- `REEL_TRAKT_CLIENT_ID` / `REEL_TRAKT_CLIENT_SECRET`: trakt.tv/oauth/applications → New Application, redirect URI `http://localhost`.

Real-Debrid needs no key (device sign-in in Settings).

## Engine (stage 1)

`scripts/use-engine.sh aether|ksplayer` switches the player library; then `CONFIG=Release scripts/build-install.sh`.
The Engine Test tab lists ranked files for 6 test titles; leaving a video logs an `ENGINE-TEST` line (`scripts/pull-log.sh | grep ENGINE-TEST`).

## Kodi carry-over

`docs/kodi-carryover.md` lists every Kodi preference/fix Reel must keep. It overrides the spec where they differ.

## What's built (2026-11-09)

- **Home, Movies, TV Shows** (side menu, Kodi rows and banners), **Search**, **Settings**.
- **Continue Watching** TV and Movies, **Recommended**, **My List** from Trakt. Hold select on any poster for Play / My List / Mark as Watched / Information.
- **Player:** subtitles off by default with a one-press toggle (press down), ±10 s, Skip Intro / Skip Recap, **Play Next** at the credits with a 10 s countdown, Back hides the bar before it quits.
- **Choose Source** on the title page and on "nothing ready" / "won't play" screens.
- Not yet: Top Shelf (needs an app extension on the free Apple ID; do it together).
- **Next with you:** `docs/tv-checklist.md` (Trakt sign-in, real playback, Skip Intro, Play Next, engine choice).

## Click test (simulator only)

```bash
scripts/click-test.sh
```

Presses the remote through every tab, title page, menu, the player, Play Next and Choose Source in the Apple TV simulator, and saves a screenshot and the focused item for every step in `build/clicktest/`. One test: `ONLY=ReelUITests/ClickTest/testPlayer scripts/click-test.sh`. Never run the UI tests on the real TV: they install a test-runner app, which would take a sideload slot.

The weekly re-sign in `~/Claude/appletv-sideload` refreshes Reel too (installed, not opened, and skipped while a video is playing).
