# On-TV checklist (do together)

Everything here needs the real TV and remote. Claude watches the log with `scripts/pull-log.sh` and fixes anything that fails.

**Checked by Claude on the TV, 2026-11-09** (screenshots via `xcrun devicectl device capture screenshot`, auto-play via Debug launch args `-ReelAutoPlay office [-ReelAutoPlayAt N] -ReelNoScrobble YES`):
both sign-ins, Home rows, real Real-Debrid playback (11 s to find a file, ~16 s to picture), Skip Intro card at 0–31 s,
resume at 30/90/94% landing on the exact spot, Play Next card at the credits (1228 s) with a 10 s countdown into S2 E2,
Real-Debrid torrents deleted after each play. Fixed on the way: Trakt removed `scrobble/pause` (now sent as stop),
a stuck player load now times out and retries, Play right after launch no longer says "signed out".
Still needs the remote: the button presses below, and one real watch to confirm Trakt saves the spot (log line `trakt scrobble pause … → HTTP 201`).

## 1. Sign in (5 min)
- [x] Settings → Trakt → Sign In; enter the code at trakt.tv/activate. Settings shows your Trakt username. If Trakt refuses (the "Screeen" app has no client secret), check the app's Settings tab on trakt.tv for a secret option.
- [x] Real-Debrid row shows `azanm6` and the premium date.
- [x] Home now has Continue Watching, Recommended and My List rows.

## 2. A movie (10 min)
- [ ] Search "dark knight" → Play. Video starts in under 15 s.
- [ ] Left/right skip 10 s. Click shows the bar and pauses. Click again resumes.
- [ ] Press down: Subtitles & Audio panel. Turn English subtitles on, then off. Back closes the panel.
- [ ] Back hides the bar first, then exits to the title page. The TV button goes to the Apple TV home screen.
- [ ] After ~5 min, Back. trakt.tv shows it in progress, the title page says "Resume m:ss", and Resume lands within ~10 s.
- [ ] Play, then Back during "Finding the best file…": nothing plays (log: `resolve cancelled`, `deleted`).

## 3. An episode (10 min)
- [x] (card shows; pressing it still to check) The Office (US) → S2 E1 → Play. **Skip Intro** card bottom-right in the first 30 s; pressing it jumps past the intro.
- [x] (auto-advance checked; Back on the card still to check) Jump near the end (~20:30). **Play Next** card appears with a countdown; it plays S2 E2. Back on the card keeps watching instead.
- [ ] Continue Watching TV on Home shows the show with "S2 E2 · … left".

## 4. Menus and lists (5 min)
- [ ] Hold select on a poster: Play / Add to My List / Mark as Watched / Information. Add shows a small toast; the My List row updates.
- [ ] Title page → Choose Source: the list shows ranked files; picking one plays it.

## 5. Engine decision (20 min, optional now)
- [ ] Run sections 2–3 with a 4K HDR/Dolby Vision file on Aether (current), then `scripts/use-engine.sh ksplayer && CONFIG=Release scripts/build-install.sh` and repeat. Check: HDR/DV switches the TV mode, Atmos passthrough, subtitle look, scrubbing speed.
- [ ] Pick one; Claude deletes the other and records it in `docs/engine-decision.md`.

## 6. Top Shelf (with you present)
- [ ] Add the Top Shelf extension. It needs a second provisioning profile and an App Group on the free Apple ID, which might fail or take a sideload slot, so it's done while you can approve.

- 2026-11-09 12:06: Shrinking S3 E1 (all 20 WEB-DL files refused, 451) now plays in 12 s: names Real-Debrid filters (WEB-DL, WEBRip, WEB.H264…) are tried last; WEB.h264-ETHEL picked.
