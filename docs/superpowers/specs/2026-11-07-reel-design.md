# Reel: design

Date: 2026-11-07
Status: draft, waiting for the user's review

Reel is a native Apple TV app that replaces Kodi for everyday movies and TV. It uses the services the user already has in Kodi:
- Real-Debrid premium,
- Torrentio (the torrent source CocoScrapers and Umbrella use),
- TMDb for artwork and info,
- Trakt (account `azan_mahmood_35d566`) for history and progress.

It is for this one user and their living-room Apple TV. It is sideloaded like Kodi and never goes to the App Store.

## 1. What the user wants

In the user's words, the request was "something better than Kodi but with the same resources I have on Kodi". During brainstorming they chose what "better" means:

1. **The remote just works.** Back goes back, the TV button goes home, swipe down for subtitles and audio. No hidden menus or button tricks. (In Kodi, the TV button can't be caught, Back exits from Home, and the full player bar needed a long press.)
2. **One-click play.** Press Play once. It picks the best ready 1080p/4K file, starts within seconds, and resumes where they left off. (In Kodi this took a TMDb Helper player picker, Umbrella/Seren autoplay settings and several workarounds.)
3. **It looks like the Apple TV app.** A clean, fast home screen led by Continue Watching.

"Nothing breaks" was offered and not picked. Reel should still be solid, but robustness features beyond the basics are not a goal.

### Success criteria

- From the Apple TV home screen, open Reel. **Continue Watching** is the first row.
- Pressing **Play** or **Resume** once starts the video, typically within 10–15 s, at 1080p or 4K.
- Back and the TV button behave exactly as in other Apple TV apps. Swiping down in the player shows subtitles and audio.
- Watching in Reel updates Trakt: the resume point, watched marks at 80% or more, and history.
- Playback handles what Kodi handles on this TV: 4K HEVC in MKV, HDR if the TV supports it, ASS/SRT/PGS subtitles, 5.1 audio.

### Assumptions (presented to the user, not corrected)

- One user, one profile. No App Store.
- Quality rules match today's Kodi setup:
  - 4K first, then 1080p.
  - Never CAM/TS/TC/screener, 3D or SD.
  - 720p only as a last resort.
  - AV1 excluded, because the Apple TV 4K (3rd gen, A15) has no hardware AV1 decode.
- Trakt is the single source of truth for Continue Watching, Next Up, history and watchlist.
- The project lives in `~/Claude/reel-tv`. The existing `~/Claude/appletv-sideload` job installs it and re-signs it every 7 days.

## 2. Scope

**Version 1:** movies and TV shows. That covers browse, search, title pages, one-click play with resume, Trakt sync, settings and Top Shelf.

**Version 2 (separate design later):** Live TV, with Pluto TV and the user's IPTV M3U playlist.

**Out of scope:**
- profiles,
- downloads/offline,
- a local library,
- other debrid services,
- Chromecast/AirPlay sending,
- App Store distribution.

Kodi stays installed for anything Reel does not cover.

## 3. Constraints

| Item | Value |
|---|---|
| Device | Apple TV 4K (3rd gen, AppleTV14,1), "Living Room", tvOS 26.6, UDID `00008110-001629CE3409801E` |
| Display / audio | 4K up to 60 Hz. HDMI audio reports up to 6 channels (AC3, EAC3, DTS formats), per Kodi's log. HDR support not yet confirmed. |
| Build machine | This Mac, Xcode 27.1, tvOS deployment target 26.0 |
| Signing | Free Apple ID, Personal Team `C52NX6L99H`, 7-day profiles |
| App limit | A free account runs 3 sideloaded apps: Kodi, tvOS Browser and Reel. The stage-1 test app reuses Reel's bundle ID, so it never takes a fourth slot. |
| Bundle ID | `com.azanmahmood.reel` (Top Shelf extension: `com.azanmahmood.reel.topshelf`) |
| Language / UI | Swift (Xcode 27.1 toolchain), SwiftUI for tvOS, async/await |

## 4. Architecture

Reel is one self-contained tvOS app with no server. The Mac only builds it and re-signs it weekly. The code is split into small units, each with one job and a Swift protocol in front of it, so each can be tested alone and swapped without touching the others.

```
UI (SwiftUI screens)
 ├─ Home / Movies / TV / Search / Settings / Title page / Player screen
 │
 ├─ CatalogService ──────── TMDb API (artwork, details, lists, search, IMDb ids)
 ├─ TraktService ────────── Trakt API (sign-in, progress, next up, watchlist, history, scrobble)
 ├─ PlayResolver
 │    ├─ SourceProvider ─── Torrentio (Stremio stream format)
 │    ├─ ReleaseParser      (file name → quality, codec, HDR, source, size, seeders)
 │    ├─ SourceRanker       (filter + rank by QualityRules)
 │    └─ DebridService ──── Real-Debrid API (sign-in, add → select → check → unrestrict, cleanup)
 ├─ PlayerEngine            (built-in video engine, behind a protocol)
 ├─ ProgressReporter        (player events → Trakt scrobble, with a retry queue)
 └─ Storage: KeychainStore, SettingsStore, ImageCache, AppLog
```

### Units

- **CatalogService (TMDb):**
  - trending / popular / top-rated / by-genre lists for movies and shows,
  - search,
  - movie details, show details, season episodes,
  - external IDs (TMDb → IMDb).

  Responses are cached on disk for a few hours.
- **TraktService:**
  - Device-code sign-in (`/oauth/device/code` → poll `/oauth/device/token`) and token refresh.
  - Playback progress (Continue Watching).
  - Next Up, built from watched-show progress.
  - Watchlist and history.
  - Mark watched, add to or remove from watchlist.
  - `scrobble/start|pause|stop`.

  On HTTP 429 it honours `Retry-After`; this was seen during the Kodi setup.
- **SourceProvider (protocol) + TorrentioProvider:**
  - Requests `https://torrentio.strem.fun/stream/movie/{imdb}.json` or `/stream/series/{imdb}:{season}:{episode}.json`.
  - Returns candidates: info hash, file index, release name, size, seeders.
  - Speaks the Stremio stream format, so another compatible source can be added later as just a URL.
  - Torrentio is called **without** a debrid key: the Real-Debrid token never leaves the Apple TV except to go to Real-Debrid.
- **ReleaseParser:** a pure function. It turns a release name into:
  - resolution (2160/1080/720/SD),
  - HDR / Dolby Vision flags,
  - codec (HEVC/AVC/AV1),
  - source (REMUX/BluRay/WEB-DL/WEBRip/HDTV/CAM/TS/TC/SCR),
  - 3D,
  - size,
  - seeders.
- **SourceRanker:** a pure function. It applies QualityRules (section 7) and returns an ordered list.
- **DebridService (Real-Debrid):**
  - **Sign-in.** Uses the open-source device flow: `/device/code?client_id=X245A4XAIBGVM&new_credentials=yes`, then `/device/credentials`, then `/token`, with refresh. No key from the user.
  - **Resolving a candidate.** `torrents/addMagnet`, then `torrents/info`, then `torrents/selectFiles` (the main video file for a movie, or the file matching SxxEyy for an episode), then `torrents/info`. A status of `downloaded` means it's ready, and `unrestrict/link` returns the direct HTTPS stream URL.
  - **Cleanup.** A candidate that isn't ready is deleted (`torrents/delete`).
  - **Rate limits.** Real-Debrid's endpoint for checking whether a file is ready (`instantAvailability`) has been switched off since Nov 2024. That's why readiness is checked by adding the torrent, as the working Seren fork does. Calls stay under Real-Debrid's 250 requests per minute.
- **PlayResolver:** orchestrates Play (section 6) and returns a `PlayPlan`: the stream URL, the start position, and backup ready links.
- **PlayerEngine (protocol):**
  - load(url, startAt), play, pause, seek,
  - audio and subtitle track lists and selection,
  - events: time, buffering, ended, error.

  There will be two candidate implementations, both open-source and FFmpeg-based, added through Swift Package Manager: **KSPlayer** (kingslay/KSPlayer, GPL-3.0) and **AetherEngine** (superuser404notfound/AetherEngine, LGPL-3.0). Stage 1 tests both on the TV, and only the winner ships.
  - AetherEngine replaced MPVKit while planning. MPVKit's README says it is "only suitable for learning `libmpv`" and points to AetherEngine for production use. AetherEngine targets tvOS 18+, has a SwiftUI surface, and states support for HDR10/Dolby Vision with Match Content on tvOS.
  - KSPlayer's free build lacks Dolby Vision dynamic metadata.
- **ProgressReporter:** turns player events into Trakt scrobbles. Start on play, pause on pause, and stop on exit or end with the percentage watched. Trakt marks a title watched at 80% or more. Failed calls queue on disk and retry later.
- **Storage:**
  - Keychain for the Real-Debrid and Trakt tokens.
  - `UserDefaults` for settings.
  - A disk image cache.
  - `AppLog`, a small rotating text log in the app's `Library/Caches/reel.log`. Claude can read it from the Mac with `xcrun devicectl device copy from`, like Kodi's log.

## 5. Screens and remote

- **Top tab bar, like the Apple TV app:** Home, Movies, TV Shows, Search, Settings.
- **Home:** a featured banner (trending), then these rows:
  1. **Continue Watching**, with progress bars.
  2. **Next Up**.
  3. **Watchlist**.
  4. **Trending Movies**.
  5. **Trending Shows**.
  6. **Popular**.

  Empty rows are hidden.
- **Movies / TV Shows:** trending, popular, top rated, plus four genre rows. Movies get Action, Comedy, Horror and Science Fiction; shows get Drama, Comedy, Crime and Sci-Fi & Fantasy. That matches the Kodi hubs.
- **Search:** the standard tvOS search keyboard, with movie and show results.
- **Title page:**
  - Backdrop, title, year, rating, runtime and overview.
  - One primary button: **Play**, or **Resume 42:10** when Trakt has a saved spot between 2% and 80%. Above 80%, Trakt counts the title as watched and drops the saved spot. One press, no pop-up. If they want to start over, it's a secondary **Play from start** button.
  - Secondary buttons: **Choose Source**, **Watchlist**, **Mark Watched**.
  - Shows also get a season picker and an episode list with watched checkmarks and progress bars.
- **Player screen:**
  - Video starts immediately.
  - Click or swipe down opens an info panel with **Subtitles** and **Audio** tabs.
  - Left/right on the clickpad skips ±10 s, the touch surface scrubs, and Play/Pause toggles.
  - About 3 minutes before an episode ends, the next episode's link is found in the background.
  - When the episode ends, a 10-second **Next Episode** countdown plays it automatically. The user can press to play now or Back to cancel.
- **Remote:** standard tvOS behaviour only.
  - Back goes back one screen. From the player it goes to the title page; from a top tab it goes to the Apple TV home screen.
  - The TV button always goes to the Apple TV home screen.
  - No custom button mapping.
- **Settings:**
  - Real-Debrid status: account, premium days left, sign in/out.
  - Trakt status: sign in/out.
  - Quality: 4K first or 1080p first, allow 720p as last resort, remux size limit.
  - Subtitles: on/off by default, and language.
  - Clear cache.
  - App version and log location.
- **Top Shelf (stage 4):** when Reel sits in the Apple TV's top row, the home screen shows Continue Watching from Reel.

## 6. What happens when Play is pressed

1. Show the loading screen: the title's backdrop and "Finding the best file…".
2. Get the IMDb ID from TMDb (cached).
3. Ask Torrentio for the movie or for the specific episode.
4. Parse every result (ReleaseParser) and filter and rank it (SourceRanker, section 7).
5. Take the top 5 and resolve them with Real-Debrid **concurrently**. Then pick the highest-ranked one that's ready, not just the first to answer. Delete the ones that aren't ready from the Real-Debrid account.
6. If none are ready, repeat with the next 5, up to about 20 candidates in total. If still nothing, show "Nothing is ready on Real-Debrid right now", with a **Choose Source** button.
7. Start the player at the resume point. Trakt progress is a percentage, so it becomes seconds once the player knows the duration. ProgressReporter sends `scrobble/start`.
8. If the stream fails mid-play, switch automatically to the next ready link at the same position, **once**. If that also fails, show the error with Choose Source.
9. On exit or end, ProgressReporter sends `scrobble/stop` with the percentage watched.

**Choose Source** shows the ranked list: quality, size, source, and a "ready" mark for links already checked. Picking one runs steps 5–9 for that file only.

## 7. Quality rules

These are the defaults, and each can be changed in Settings.

- **Always excluded:**
  - CAM, TS, TC, SCR (screeners),
  - 3D,
  - SD (below 720p),
  - AV1.
- **720p** is kept only when no 1080p or 4K candidate passes the filters.
- **Order:**
  1. Resolution: 4K, then 1080p, then 720p. Or 1080p first, if the user picks that in Settings.
  2. Within a resolution: REMUX ≤ 40 GB, then BluRay encode, then WEB-DL, then WEBRip, then HDTV.
  3. Then more seeders.
  4. Then a size sweet spot of 2–25 GB for 1080p and 8–40 GB for 4K.
- **REMUX over 40 GB** drops below all other candidates of the same resolution, because it can stutter over Wi-Fi. The limit is adjustable.
- Dolby Vision and HDR files are allowed. If stage 1 finds the TV or engine can't show Dolby Vision correctly, a setting will prefer HDR10/SDR versions.

## 8. Errors

Every error screen says what happened and what to do, with a button to Settings or Choose Source where it helps.

| Situation | What the user sees |
|---|---|
| No internet | "No internet connection." Retry button. |
| Real-Debrid signed out or premium expired | "Real-Debrid needs attention: premium expired / signed out." Opens Settings. |
| Trakt signed out | Continue Watching / Next Up / Watchlist rows are replaced by "Sign in to Trakt to see your progress." Play still works. |
| Torrentio unreachable | "Couldn't reach the source list." Retry. |
| Nothing ready on Real-Debrid | "Nothing is ready on Real-Debrid right now." Choose Source. |
| Stream fails twice | "This file won't play." Choose Source. |
| Trakt or Real-Debrid rate limit (429) | Silent wait using `Retry-After`. A spinner, and a message only if the wait is over 10 s. |

Every error is also written to `AppLog`, with the request (tokens redacted) and the response code.

## 9. Testing

- **Unit tests on the Mac (XCTest, no network):**
  - ReleaseParser against a fixture list of real release names (2160p/1080p/720p, HDR/DV, HEVC/AV1, REMUX/WEB/CAM, 3D, season packs).
  - SourceRanker ordering and filtering against QualityRules.
  - Episode-file matching inside season packs (SxxEyy, 1x02, "Episode 2" forms).
  - DebridService and PlayResolver against recorded Real-Debrid JSON replies: ready, not ready, error, 429.
  - ProgressReporter's retry queue.
- **On the TV at each stage:** Claude builds, installs with `devicectl`, launches, and reads `reel.log`. The user checks the remote, the look, and how playback feels.
- **Stage-1 playback checklist:**
  - 4K HEVC MKV,
  - 1080p AVC MP4,
  - HDR10 (and Dolby Vision if the TV supports it),
  - EAC3/DTS 5.1,
  - ASS, SRT and PGS subtitles,
  - seeking in a 40 GB file,
  - a 2-hour movie without stalls.

## 10. Build, install and keys

- **Project location:** Xcode project in `~/Claude/reel-tv`. Swift Package Manager for the player engine. The project layout is decided in the implementation plan.
- **Building and installing:** `xcodebuild` with `DEVELOPMENT_TEAM=C52NX6L99H` and `-allowProvisioningUpdates`, then `xcrun devicectl device install app`. Stage 4 adds Reel to `~/Claude/appletv-sideload/reinstall-apps.command` and `auto-refresh.sh`, next to tvOS Browser, so it's re-signed every 7 days with the others. The runbook appendices are kept in sync.
- **Keys the user creates once**, both free. They're pasted by the user into `Config/Secrets.xcconfig`, which git ignores:
  - **TMDb:** an API read access token from themoviedb.org → Settings → API.
  - **Trakt:** an app at trakt.tv/oauth/applications → New Application, with redirect URI `urn:ietf:wg:oauth:2.0:oob`. That gives a Client ID and Client Secret.
  - Real-Debrid needs no key; it uses its open-source device sign-in.

## 11. Stages

Each stage ends with something the user can try on the TV.

1. **Player test.**
   - Build: a bare Reel with a hidden test screen that finds Real-Debrid links for a fixed list of test titles and plays them through KSPlayer and AetherEngine.
   - Exit: the stage-1 checklist (section 9) is run with both engines, one engine is picked, and the reasons are written down.
2. **Sign-ins and Play.**
   - Build: Real-Debrid and Trakt device sign-in, TMDb catalog, title page, PlayResolver, player screen with subtitles and audio, resume, scrobbling.
   - Exit: the user can open a movie or episode by search and press Play once, and Trakt shows the progress.
3. **Home and browsing.**
   - Build: Home rows (Continue Watching, Next Up, Watchlist, trending, popular), the Movies and TV Shows tabs, seasons and episodes.
   - Exit: daily use is possible without Kodi for movies and shows.
4. **Polish.**
   - Build: next-episode autoplay with pre-resolve, Choose Source, Settings, Top Shelf, adding Reel to the weekly auto re-sign.
   - Exit: Reel survives a 7-day re-sign cycle with sign-ins intact.

The implementation plan covers stages 1 and 2 in detail. Stages 3 and 4 get their own plans once the engine choice from stage 1 is known.

## 12. Risks and open questions

- **HDR and Dolby Vision quality in the engine.** This is the biggest unknown, and stage 1 exists to answer it. If neither engine handles Dolby Vision well, the fallback is to prefer HDR10/SDR files.
- **Atmos.** Third-party tvOS apps can't pass Atmos or TrueHD through over HDMI; the engine decodes to multichannel PCM. Kodi on tvOS has the same limit, so this is no regression.
- **Torrentio availability.** It's a free community service that can be slow or rate-limited. Because SourceProvider is a protocol and the Stremio format is shared, a second source can be added later without redesign.
- **Readiness checks cost requests.** The add-then-check approach uses about 3–4 Real-Debrid calls per candidate. Checking 5 at once keeps Play fast while staying well under 250 requests per minute.
- **Top Shelf on a free account.** The extension needs its own App ID and profile. To verify in stage 4: it must not count toward the 3-app limit, and the 10-new-App-IDs-per-week limit must not block re-signing.
- **Next Up cost.** Building Next Up needs one Trakt call per in-progress show. It's cached and refreshed in the background, and calls are capped to respect Trakt's rate limit.

## 13. Kodi carry-over (added 2026-11-08)

The user asked for everything learned from their Kodi setup and fixes to be built into Reel. That list is `docs/kodi-carryover.md`, and it **overrides sections 5 and 6 where they differ**. The main changes:
- A side menu instead of the top tab bar.
- Home rows: Continue Watching TV, Continue Watching Movies, Recommended, Trending/Popular Movies and Shows, In Cinemas, Airing Today, My List last. No Next Up or Recently Watched rows; the next episode lives in Continue Watching TV.
- Movies and TV hubs with the user's 13–14 rows each.
- "Watchlist" is called My List, with Add/Remove on a long press.
- Player: subtitles off by default, a CC toggle in the transport bar, Skip Intro/Recap cards, and Play Next at the credits.
- Resume: seek before `scrobble/start`, and local checkpoints so a killed app never loses the spot.
