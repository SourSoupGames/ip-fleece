# Device checklist

Run these on the iPhone after each phase. Use **disposable test recordings**; don't put real ideas in the app until phase 5 passes. Report each check as pass or fail, with notes.

## Phase 1 — Sideload
- [ ] The IPA from CI signs and installs with Sideloadly, and the app opens.
- [ ] A second build installs over the top without losing anything (the bundle ID stays the same).
- [ ] After 7 days (or a forced refresh), re-signing keeps the app and its data.

## Phase 2 — Recorder
- [ ] The first launch asks for mic permission. If you deny it, the app explains and links to Settings.
- [ ] One tap records. Pause and resume work. Stop produces a playable file named with the **start** time.
- [ ] The file is in Files under *On My iPhone → Recorder* straight away.
- [ ] Built-in mic: the file is genuinely stereo (pan a sound left/right in a DAW and check it). Landscape and portrait both work.
- [ ] A USB/wired interface is picked up when connected, and a mono interface records mono without errors.
- [ ] With Bluetooth headphones connected, recording still uses the built-in or wired mic.
- [ ] A 10+ minute recording with the screen locked: duration is correct, and the audio has no gaps.
- [ ] A phone call or alarm during recording: the app shows "Interrupted", the partial audio is kept, and resume works.
- [ ] The level meter moves and the peak indicator responds. The sound suits music: no ducking or pumping.

## Phase 3 — Library and playback
- [ ] Rows show the title or date, the duration and the size. The "Show dates" toggle works for named and unnamed recordings.
- [ ] Tapping another row plays it from the start. Tapping the active row (playing or paused) opens inline rename without affecting playback. A quick double-tap doesn't open rename. Long-press Rename also works.
- [ ] Rename keeps the date and extension. Clearing the title reverts to the date-only name. A duplicate name gets ` (2)`.
- [ ] Every sort option works. Files copied in or out with the Files app appear after a refresh.
- [ ] Play, pause and scrub work. Share works. Delete moves the file to Recently Deleted; restoring brings it back under its name; permanent delete (select, Delete, confirm) actually removes the file.
- [ ] You can't play while recording. Switching tabs never stops either.

## Phase 4 — Continuous listening
- [ ] With the screen locked, playback auto-advances through 5 or more recordings.
- [ ] Shuffle never repeats a track within a cycle. Repeat off, all and one behave as specified. Previous restarts after 3 s, otherwise goes back.
- [ ] Lock-screen and Control Centre controls work: play/pause, next/previous, seek.
- [ ] Unplugging headphones pauses playback. Playback over Bluetooth headphones sounds normal.
- [ ] The preferences (sort, shuffle, repeat, continuous, dates) survive a relaunch.
- [ ] Next on the last track (repeat off) stops playback. Continuous off stops at the end of each track, but Next and Previous still work.
- [ ] After a phone call or Siri, playback stays paused until you press play.
- [ ] Tapping the playing row still opens inline rename, and the scrubber still drags smoothly.

## Phase 5 — Storage resilience
- [ ] Choosing an iCloud Drive folder works and survives a relaunch.
- [ ] New recordings land in that folder, and the local copy is removed only once the transfer succeeds.
- [ ] In airplane mode, or with the folder unavailable, the app falls back to local storage and shows a warning. The recording is kept and marked pending. Retry works and doesn't duplicate.
- [ ] Recordings that are only in iCloud show "downloading", then play.
- [ ] Force-quit mid-recording: on relaunch the working file is preserved and listed (it may not play, which is expected).
- [ ] Updating the app keeps the recordings, the preferences and the folder choice.
- [ ] The folder menu (Library, top left) names the current location. "Use On My iPhone" returns to local storage and nothing is moved or deleted; recordings waiting to transfer become ordinary local ones.
- [ ] Rename, delete to Recently Deleted and restore all work on files in the iCloud folder.
- [ ] A recording that can't be finalised is listed under "Needs recovery" in the Library and can be shared out.
- [ ] Picking On My iPhone → Recorder itself as the folder just stays on local storage.

## Phase 6 — Final
- [ ] The waveform scrolls smoothly, and the battery drain while recording is reasonable. *(The waveform arrives with the Fleece redesign.)*
- [ ] VoiceOver reads every control on Record, Library, the player bar and Recently Deleted, including each row's duration and size and the input level.
- [ ] At the largest accessibility text size, rows stack the duration under the title and nothing is cut off or unreachable.
- [ ] Recently Deleted shows its count and total size. Empty asks first, then removes everything that was listed.
- [ ] Sorting by duration fills in every duration; other sorts load durations as rows scroll into view.
- [ ] A library of 200+ files scrolls smoothly.
- [ ] With the app idle (not recording or playing), there is no background activity or battery use.
- [ ] A full re-run of phases 2–5.

## Fleece redesign
- [ ] The home screen and Files show the name **Fleece**. Updating over the old app keeps every recording, preference and folder choice.
- [ ] Record always looks like mockup 01: paper background, dark text, light moss panel, light tab bar, dark status-bar text, whatever the phone's dark/light setting.
- [ ] Library always looks like mockup 02: forest background, sage player, dark tab bar, light status-bar text.
- [ ] Record: the timer reads MM:SS (no decimal) at mockup size, counts while recording, and goes back to 00:00 after you stop. Digits never fade or blur as they change.
- [ ] A little line of text sits under the timer and changes for each take and when you come back to an idle screen.
- [ ] The panel says "Waiting to listen…" when idle and "Listening to the room" while recording (plus Paused / Interrupted / Tucking it away… when those apply). No meter or Stereo tag.
- [ ] Record waveform: separate rounded peaks with necks between them, biggest in the middle, rising and falling on their own with your voice. Silence is a nearly flat edge. Pause freezes; stop lets them sink back.
- [ ] The record button swells a little with your voice; the timer gives a small bounce when recording starts. Nothing sways when you tilt the phone.
- [ ] Library rows: play buttons in mockup 02's colours (sage, purple, buttercup), each recording always the same colour, orange when active. The play blob plays; on the active row it pauses and resumes. Tapping the active row's title renames. Long-press → Rename still works.
- [ ] Library player: sage panel with lobes that follow the music, fully above the tab bar; play/pause, previous and next all tappable; the header never scrolls under the clock.
- [ ] Switching tabs is instant: no fade or slide.
- [ ] The fleece texture is visible and sharp on both panels.
- [ ] The scrubber moves smoothly and dragging seeks exactly where you let go.
- [ ] Turn on Reduce Motion: no bounce, swell or lobe overshoot, and everything still works.
- [ ] Leaf button → info page: full screen (can't be swiped away). Letters jiggle; shaking scatters them under gravity; shaking again or a double tap puts them back; your finger pushes them. Done closes it.
- [ ] With the app idle on the Record screen, there's no ongoing battery drain.

## Fleece refinement (DESIGN.md revision, v0.14–0.17)
- [ ] **Titles:** the handwritten "fleece" and "your sounds" look like the drawings (no clipped strokes, crisp edges). Dark ink on Record, cream in the Library. VoiceOver reads "Fleece" and "Your sounds".
- [ ] **Gnome:** a different gnome on each new recording and each time you switch to Record, with a quick pop and no fade. All gnomes look about the same size and stand on the same line.
- [ ] **Fleece texture:** soft and brushed, not felt or carpet, with no visible tiling seams on either panel.
- [ ] **Recorder captions:** "Waiting to listen…" and "Listening to the room" are gone, and the controls don't jump when Paused/Finalising captions appear. The phrases under the timer are still there.
- [ ] **Tabs:** switching slides the screens sideways quickly, with no fade. Reduce Motion makes it instant.
- [ ] **Animations:** row play blobs squash smoothly; the player's play/pause swaps without a crossfade; the mode toggles' bounce is short. Motion looks 120 Hz on a ProMotion iPhone.
- [ ] **Player:** shorter than before. The title is full width; shuffle/continuous sit left of the transport and repeat right. Every list row can scroll above the player.
- [ ] **Waveform:** loud sound rises as round heads on narrower necks that merge into the panel. Silence settles to low bumps. No holes, detached circles or flat-topped lobes. One gradient and texture across the whole shape. The scrubber stays accurate. Scrolling and recording stay smooth (watch the frame rate and warmth).
- [ ] **Idle Bloom:** play something in the Library and don't touch it. Around 10 s it brightens and pollen drifts; vines grow from the edges; around 45 s the controls float off; around 60 s a gnome pops up beside the title.
- [ ] Tapping anywhere springs the controls home, and the tap still works (on a floated button, it hits the button where it is now).
- [ ] An automatic track change doesn't reset the bloom. Pause, Next, scrolling, rename, menus, switching tabs or locking the phone settle it.
- [ ] Reduce Motion: no floating or pollen. Low Power Mode: no floating or pollen.
- [ ] **Recording growth:** record for 2+ minutes. Ground line and warmth after ~10 s, grass by ~30 s, stems and mushrooms by ~90 s, gentle sway at the end. Pause freezes it and resume continues. Saving shrinks it away. Stop is instant throughout. A background or locked recording still saves normally.

## Fleece iteration 3, steps 1–3 (v0.19)
- [ ] **Library proportions:** more rows fit than before. Rows fade out just above the player and never show between its lobes. The last row can still scroll fully into view. "your sounds" isn't clipped.
- [ ] **Player:** more compact. The title gets the full width (long titles shrink a little before truncating). The scrubber is still easy to grab and drag. Prev/play/next and the three toggles are easy to tap.
- [ ] **Recorder:** the panel is a little tighter, and Pause/Finish still sit comfortably. It doesn't feel cramped.
- [ ] **Waveform (Record and player):** four broad, unequal blobs, not evenly spaced fingers. The big one sits right of centre. Shoulders merge into a rolling edge, and heads are bulbous on curving necks that sway a little sideways. Silence is a calm, gently undulating edge. Loud sound rises quickly and sinks back slowly and smoothly. No twitching, holes or detached blobs. Warm light on the top right, and the texture covers the whole shape.
- [ ] **Idle Bloom floating:** after ~45 s of untouched playback, things drift only a short way (at most about a thumb's width), slowly, as if underwater. They nudge rather than bounce, barely rotate, and never leave the screen or go under the status bar or home indicator.
- [ ] Tilting the phone makes things lean late and gently, never jump. A quick jolt does almost nothing.
- [ ] A tap brings everything back smoothly and quickly with no big bounce, and the tap still works.

## Fleece iteration 3, library fixes and steps 4–6 (v0.20)
- [ ] **Library layout (vs 4.png):** smaller row text, rows about 50 pt apart, content inset from both edges, hand-drawn slightly askew lines under each row, spaced "DECEMBER 2026" over its line, "N little ideas" tucked under the title. Magnifier and sliders icons at the top right.
- [ ] **Options (sliders):** sort, Show dates, storage folder, Use On My iPhone and Recently Deleted all still work from the one menu.
- [ ] **Search:** the magnifier opens a field, typing filters by title, × closes and clears it. Playing from a filtered list queues only the matches. No matches shows a short note.
- [ ] **Player (vs 4.png):** "NOW PLAYING" with the title, toggles beside it, scrubber and times, then previous/play/next centred. The resting lobes sit just under the last row with no big empty band.
- [ ] **Fleece material (vs 2.png):** curly, even pile you can see up close, a plump look (lighter rim on top edges, soft shade low down), no cloudy stone look. Labels stay readable.
- [ ] **Golden bloom:** over ~2 minutes of untouched playback the page warms from forest to butter yellow, top right first. Sun glow and slow rays from the top right corner. Pollen glints, now and then one flares, and it shifts gently when you tilt the phone.
- [ ] **Distortion:** later in the bloom, row text, the title and month headers waver gently like heat haze. Taps still land on the right row.
- [ ] **Vines:** vines with the sheet's leaves and flowers grow up both margins, along under the header, from the top and from behind the player. Row lines sprout little sprigs and flowers. Big soft leaves creep over the bottom corners at the end. A tap or an automatic track change behaves as before (touch settles, track change doesn't).
- [ ] **Recorder garden:** during a long take the gnome's patch fills with the sheet's grass, moss, flowers, berries and mushrooms. Grass sways late in the take.
- [ ] **Recorder vignette:** a soft green edge, vines with leaves and flowers creeping up both sides, along the top right and down the top left corner, along the bottom under the tab bar, little mushrooms in the bottom corners, and a warm glow behind the gnome. Nothing covers the timer, buttons or title. Saving shrinks it all away.
- [ ] Reduce Motion / Low Power Mode: no waver, rays stay still, no pollen or floating. Scrolling and recording stay smooth.

## Idle Bloom to match 4.png (v0.21)
- [ ] Rows stay in place: each row bobs a few points and tilts 1–3° as a whole (mostly anticlockwise). Nothing overlaps another row; header pieces never pile up.
- [ ] The player's contents and the tab bar never move.
- [ ] The page stays deep forest green with darker edges; cream text stays readable. Gold is a soft glow in the top right with a hazy beam or two, and a warm glow just above the player's top right. No hard-edged rays.
- [ ] No band or seam under the clock; light and vines run up behind it, and rows fade out before reaching it.
- [ ] Vines: light sage stems in S-curves up both margins from behind the player, one dropping from the top by the icons and running along under the header past the gnome, sprigs into the row gaps; none below the player. Most row lines sprout sprigs.
- [ ] Pollen: many small gold dots with soft glows, an occasional bigger flare.
- [ ] The playing row's highlight fades out as the bloom grows; its orange blob still marks it.
- [ ] Player panel a little paler; bottom-corner leaves larger and lighter.
