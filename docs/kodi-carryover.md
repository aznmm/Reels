# Kodi carry-over: what Reel must do

On 2026-11-08 the user asked that everything learned from setting up and fixing Kodi be remembered and built into Reel. This file is that list. It **overrides the spec** where they differ (spec section 13 points here). Each item says where it came from in Kodi and which Reel stage builds it.

## Layout and rows

| # | Requirement | From Kodi | Stage |
|---|---|---|---|
| L1 | **Side menu**, not a top tab bar: Home, Movies, TV Shows, Search, Settings (Live TV slots in after TV Shows in v2). SwiftUI `TabView` with `.tabViewStyle(.sidebarAdaptable)`. | User turned on Arctic Fuse's vertical side menu and asked for Movies, TV Shows, Live TV after Home. | 2 (shell), 3 (tabs) |
| L2 | **Home rows, in this order:** Continue Watching TV, Continue Watching Movies, Recommended, Trending Movies, Trending Shows, Popular Movies, Popular Shows, In Cinemas, Airing Today, **My List last**. Empty rows hidden. | Home rows as the user arranged them 2026-11-07. | 3 |
| L3 | **No "Next Up" row and no "Recently Watched" row.** The user removed both ("I didn't want them"). Never re-add. | 2026-11-07 11:18. | 3 |
| L4 | **Continue Watching TV** = one card per show: the episode partway through, or else the next unwatched episode after the last one finished. Partway-through first. (This is where "next up" lives.) | context.mylist `continuetv`. | 3 |
| L5 | **Recommended** mixes movies and shows (alternating). Sources: Trakt recommendations, plus TMDb "recommendations" for 2 seeds each from Trakt history, in-progress titles and My List. Drop anything on My List, watched or started. Cap 40. | context.mylist `recommended`. | 3 |
| L6 | **Movies hub rows:** Trending This Week, Popular, Recommended Movies, In Cinemas, Top Rated, Action, Comedy, Horror, Sci-Fi, Drama, Thriller, Romance, Animation. No "Coming Soon". | Hub 1101, 2026-11-07. | 3 |
| L7 | **TV hub rows:** Trending This Week, Popular, Recommended Shows, Airing Today, On This Week, Top Rated, Action & Adventure, Comedy, Crime, Animation, Drama, Sci-Fi & Fantasy, Mystery, Reality. | Hub 1102, 2026-11-07. | 3 |
| L8 | **Featured banners:** Home = Trending Today, Movies = Popular Movies, TV = Trending Shows. | AF3 spotlight settings. | 3 |
| L9 | TMDb genre rows use discover with genre **ids** (`with_genres=28`), not names. | TMDb Helper returned 0 items with names. | 3 |

## My List and the long-press menu

| # | Requirement | From Kodi | Stage |
|---|---|---|---|
| M1 | "Watchlist" is called **My List** everywhere. It is the Trakt watchlist, so Kodi/Seren/Umbrella see the same list. | context.mylist. | 2 (title page), 3 (row) |
| M2 | **Long-press (hold select) on any poster** opens a short menu: Play, **Add to My List / Remove from My List** (label by membership), Mark as Watched, Information. Nothing else. | User found the Trakt-button route too many clicks; Kodi's long-press menu was trimmed to this. | 2 (search grid), 3 (rows) |
| M3 | Adding/removing shows a small toast, not an OK pop-up, and the label flips at once. | context.mylist toast. | 2 |

## Player

| # | Requirement | From Kodi | Stage |
|---|---|---|---|
| P1 | **Subtitles off by default.** When turned on, pick English. Forced-only tracks may show. | `locale.subtitlelanguage = forced_only`, 2026-11-08. | 2 |
| P2 | **A subtitle ON/OFF button that's easy to find**: in the transport bar (CC icon), one press toggles. Swipe down / press down also opens the Subtitles + Audio panel. | User couldn't find Kodi's toggle; we added the CC button and mapped down to the player bar. | 2 |
| P3 | Left/right skip **±10 s** only. | `videoplayer.seeksteps = [-10, 10]`. | 2 |
| P4 | **Skip Intro** and **Skip Recap** buttons (shown, never automatic), as a card sliding in **bottom-right**, appearing as soon as the segment starts. Segment times from `https://api.introdb.app/segments` and `https://api.theintrodb.org/v4/media` (params `imdb_id`, `tmdb_id`, `season`, `episode`), queried in parallel; first non-empty answer wins per field. IntroDB uses `start_sec`/`end_sec` (`intro`, `recap`, `outro`); TheIntroDB uses `start_ms`/`end_ms` lists (`intro`, `recap`, `credits`). Reject segments over 30 min. Start the lookup when playback starts, so the button isn't late. | Umbrella `skip.intro.enable`/`skip.recap.enable`, theme 3, faster keepAlive patch. | 2 (lookup + buttons) |
| P5 | **Play Next** card bottom-right when the **credits start** (from the segment lookup), or 90 s before the end if no credits time. Default action is Play: it counts down and plays the next episode unless Back is pressed. | Umbrella `playnext.method = 3`, `playnext.theme = 3`. Replaces the spec's "10 s countdown at the very end". | 4 |
| P6 | **English audio by default.** When a file has an English track, play it, whatever the file marks as default. Releases named as non-English dubs (Cyrillic titles, HDrezka, Latino, Castellano, dubbed, ITA without ENG…) rank below English ones, even at a higher resolution. | 2026-11-09: R.J. Decker resumed in a dub. | 4 |

## Resume and Trakt

| # | Requirement | From Kodi | Stage |
|---|---|---|---|
| R1 | **Resume must never lose the spot.** Seek to the resume point **before** sending `scrobble/start`: Trakt's start wipes the saved progress, so a failed resume used to lose it. | Umbrella bookmark bug, fixed 2026-11-08. | 2 |
| R2 | Resume works from every entry point (search, rows, episode list), with no "Resume from…" pop-up: one Resume button. Runtime comes from TMDb, and if TMDb has none, the player's duration. | Umbrella returned 0 when the duration was missing. | 2 |
| R3 | **Survive being killed.** Save a local checkpoint every 15 s while playing. Any checkpoint that never got its pause/stop to Trakt (app killed by a reinstall, tvOS, power) is sent to Trakt as a pause at the next launch. Also send a pause when the app goes to the background. | FORCE restarts of Kodi lost the user's place in S2E7. | 2 |
| R4 | Before reinstalling Reel on the TV, check whether it's playing; if so, warn the user they'll lose up to 15 s, or wait. | Kodi deploy rule. | 2 (build script) |
| R5 | A Trakt sign-in is checked by calling `GET /users/settings` with the token (and showing the username), not by "a token is saved". | TMDb Helper's dead token looked signed in. | 2 |
| R6 | Trakt 429s are waited out silently using Retry-After (often ~150 s right after syncing). | Seen during the Kodi setup. | 2 (already planned) |

## Remote (already in the spec, confirmed by the Kodi pain)

- Back goes back one screen; the TV button goes to the Apple TV home screen. No custom mappings. (Kodi couldn't get the TV button, exited on Back from Home, and needed double/long-press Play/Pause tricks.)
- Down/swipe down in the player opens the subtitle/audio panel (Kodi needed a long press for its full player bar).

## Quality (already in the spec)

4K first, then 1080p; never CAM/TS/TC/SCR, 3D, SD or AV1; 720p only as a last resort; REMUX over 40 GB sorts last.

## Version 2 (Live TV)

Pluto TV (Kodi had 242 channels with guide via pvr.plutotv) and the user's own IPTV M3U playlist (still waiting for the link).

## Reel additions (asked for in Reel, 2026-11-17/18)

- Remote Down into a row lands on its first card; Up keeps the spot tvOS picks.
- Title page (TV): episodes in one sideways row; Down goes on to More Like This, Cast & Crew, Information. Entering the row shows the show's title at the top and the episode descriptions in full.
- Hold on an episode: Play / Mark as Watched (or Mark as Unwatched). Mark as Watched asks whether to mark the unwatched earlier episodes too (earlier seasons whole).
- Movies and TV Shows: a row each for Apple TV, Netflix, Paramount+, HBO Max and Prime Video (US subscription titles, popular mixed with new), after the main rows and before Top Rated.
- Player: hold left / right / the centre to rewind or fast forward (4×, then each press of the same side goes faster up to 64×); Play/Pause or a click plays from there; Back also stops it there.
