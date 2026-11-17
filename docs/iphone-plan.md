# Reel for iPhone — plan (started 2026-11-16)

The user asked for Reel on their iPhone 15 Pro (UDID `00008130-000964183E60001C`) instead of Kodi.

## Approach
- **One multiplatform target.** The `Reel` target builds for tvOS and iOS 26 (`SUPPORTED_PLATFORMS` includes iphoneos/iphonesimulator, `TARGETED_DEVICE_FAMILY = 1,3`). The bundle id stays `com.azanmahmood.reel`, so it needs no new App ID on the free account. The phone has its own 3-app limit.
- **Shared code is reused as is:**
  - `Packages/ReelCore`: TMDb, Trakt, Real-Debrid, Torrentio, ranking, Continue Watching, rows.
  - `Packages/ReelPlayer`: AetherEngine 7.59.0, which supports iOS 18+. Add `.iOS(.v26)` to the platforms.
  - App-level logic: `AppEnvironment`, `RowLoader`, `PlayFlowController`/`PlayRequest`, `Common/`.
- **tvOS screens** (focus engine, `onMoveCommand`, `onExitCommand`, `.card`, `ScrubGesture`) are wrapped in `#if os(tvOS)`.
- **iPhone screens** go in `Reel/Phone/`, wrapped in `#if os(iOS)`. `ReelApp` picks the root per platform.
- **Assets:** iOS needs an `AppIcon` set. Use per-SDK `ASSETCATALOG_COMPILER_APPICON_NAME` and Info.plist keys.

## Phone UI (Apple TV app on iPhone style)
1. **Tabs:** Home, Movies, TV, Search, Settings. Home rows are in `Rows.home` order; Continue Watching cards are 16:9 with the episode line and a progress bar.
2. **Title page:** backdrop, logo art, rating badge, Play/Resume plus From Start, Episodes (season picker) for shows, Cast & Crew → person page, More Like This, Information.
3. **Player:** landscape.
   - Tap shows or hides the controls: −10 / play-pause / +10, a scrubber, and a small Subtitles & Audio sheet.
   - Netflix-style Skip Intro/Recap and Up Next (Watch Credits | Next Episode countdown).
   - Swipe down or the X exits. Resume and Trakt scrobbling work as on tvOS.
4. **Settings:** Trakt and Real-Debrid device-code sign-in (Keychain), as on tvOS.

## Rules
- Every item in `docs/kodi-carryover.md` applies: English audio first, subtitles off except English forced, Real-Debrid blocked-name ranking, resume rules.
- Secrets live only in the Keychain or `Config/Secrets.xcconfig`. Never print them.
- Wrap devicectl as `perl -e 'alarm 150; exec @ARGV' xcrun devicectl …`. The user must connect and unlock the phone and turn on Developer Mode.
- Done = iOS builds, ReelCore tests and the tvOS build still pass, every screen click-tested in an iPhone simulator with glitches fixed, installed on the phone, committed, and the re-sign every 7 days covered (`~/Claude/appletv-sideload` auto-refresh).

## Progress
- [x] Target builds for iOS 26 (2026-11-16): Base.xcconfig multiplatform (SDKROOT auto), packages +.iOS(.v26), `Common/PlatformShims.swift` (tvFocusSection/tvExitCommand/tvCardStyle/tvPlayPauseCommand; tvMoveCommand tvOS-only), RowsScreen/PlayerScreen/EngineTestScreen wrapped in `#if os(tvOS)`, AppIcon.appiconset from the TV icon layers. Build iOS with `-destination 'generic/platform=iOS Simulator'`; build tvOS with the click-test sim id (generic tvOS Simulator fails to link x86_64 AetherEngine — not a code issue).
- [~] Home / tabs: `Phone/PhoneRowsScreen.swift` (PhoneRoot tab bar, banner carousel, rows, Continue cards) written, builds; not yet run in a simulator. Search/Settings/TitleScreen still the tvOS-sized shared views → need phone layouts.
- [~] Player: `Phone/PhonePlayerScreen.swift` first version (tap controls, slider, tracks sheet, Netflix Skip/Up Next, landscape) builds; untested.
- [ ] Title pages
- [ ] Simulator click test + fixes
- [ ] Installed on iPhone, re-sign job updated
