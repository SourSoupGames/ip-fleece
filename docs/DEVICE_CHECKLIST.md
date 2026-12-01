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
- [ ] Both appearances (light and dark): all text is easy to read, including on the green panels.
- [ ] Record: the panel's top swells into soft lobes that grow with your voice, merge and drift left. Silence settles to a nearly flat edge. Pause freezes the lobes; stop returns them to rest. Idle never looks like recording.
- [ ] Library: the player panel's lobes follow the music, settle gently on pause, and never cover a row you're trying to tap.
- [ ] The scrubber moves smoothly (no jumps) and dragging seeks exactly where you let go. VoiceOver can adjust it by swiping up/down.
- [ ] Buttons squash and bounce when pressed. The tab capsule slides on a spring. Tilting the phone sways the Record screen's text and gnome slightly, and the Library title.
- [ ] Turn on Reduce Motion: no sway, no lobe scrolling, no bounce, and everything still works.
- [ ] Leaf button → info page: letters wobble back when poked, a shake scatters them, your finger pushes them, gravity follows the phone, and "Put Them Back" reassembles them. Done closes it.
- [ ] After adding `gnome.png` (see `docs/ASSETS.md`): the gnome shows between the timer and the panel, never overlapping either, and on a pale blob in dark mode.
- [ ] With the app idle on the Record screen and the phone lying still, there's no ongoing battery drain.
