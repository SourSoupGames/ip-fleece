# Recorder — v1 Spec

Success means three things: recording an idea takes one tap; the finished audio is immediately an ordinary, date-named file in Files; and the collection plays continuously or shuffled with the phone locked.

## Contents
1. Screens and features
2. Recording format and stereo
3. Level meter and waveform
4. Filenames, titles and dates
5. Storage
6. Safe writes, recovery and errors
7. Audio session and lifecycle
8. Playback queue
9. Player and system controls
10. Out of scope
11. Decisions log

---

## 1. Screens and features

Two tabs, **Record** and **Library**. Switching tabs never interrupts recording or playback and never recreates the engines.

### Record
- One large record button. One tap starts recording once permission is granted.
- Shows elapsed time (MM:SS, back to 00:00 after a take is saved), a varying little line of text under it, and the connected waveform, which is the live level display. The separate L/R meter was removed at the user's request (decisions log).
- Pause, resume and stop controls. Stop saves automatically, with no title prompt, confirmation or export.
- A clear state indicator: recording, paused, interrupted, finalising or error.
- Recording continues with the screen locked and in the background.

### Library
- Lists the audio files in the active storage folder, plus any local recordings that are pending transfer or recovery (clearly marked).
- Each row shows the display name, duration and size, with the date as secondary text when "Show dates" is on. Unnamed recordings always show their date as the title. Dates show to the minute on a 24-hour clock in every locale.
- Tapping a row that isn't the active recording plays it from the start and makes it active. On the active row, the play button (or anywhere outside the title) pauses and resumes; tapping its **title** opens an inline rename and doesn't change playback. A title tap within about 0.5 s of starting playback is ignored, so a double-tap doesn't open rename. Play/pause is also in the player bar. Rename, share and delete are also in a context menu or swipe actions.
- Sort options: date (newest/oldest), name, duration, size. The default is newest first.
- Title search: a magnifier at the top right opens a field that filters the list by title (and date line) as you type. Closing it clears the filter.
- Delete moves the file into **Recently Deleted** (no confirmation, because it can be undone). The options menu at the top right of the Library opens it. There the user selects recordings, then restores them or deletes them permanently; permanent deletion needs a confirmation. Recently Deleted is never emptied automatically. Never delete an active recording or a recovery file through an ordinary library action.
- Pull to refresh, plus automatic refresh on returning to the foreground and after record, rename, delete and transfer.
- Files the user copies into the folder with the Files app appear after a refresh. That is the only "import" route in v1.
- The same options menu (sort, Show dates, storage, Recently Deleted) shows the current storage location, lets the user choose a folder, and offers a return to local storage.
- A persistent player bar shows the title, play/pause, previous/next, elapsed/total time, a scrubber, and the shuffle, repeat and continuous toggles.

### Persisted preferences (`@AppStorage`)
Sort order, Show dates, continuous playback, shuffle, repeat mode, and the external folder bookmark. The playback queue and position persist only while the process is alive.

### Info
A leaf button on the Record screen opens a full-screen thank-you note (it can't be swiped away). Its letters are physics bodies: they jiggle on springs with a hand-drawn boil and lean with tilt; a shake scatters them under gravity, shaking again or a double tap puts them back, and a finger pushes them around. VoiceOver reads the note and has named actions for scatter and put back.

### UI
The Fleece visual design (`Fleece-design/DESIGN.md`, local): native controls with the Fleece palette, system fonts (rounded labels, serif titles), SF Symbols for functional icons, Dynamic Type. Each screen has one fixed look, as in the mockups: Record is Daylight (paper, light moss panel) and Library is Nightfall (forest, sage player). There's no appearance setting. Motion is spring-based: buttons squash, the timer bounces when a take starts, and the record button swells with your voice. There's no tilt sway and no fades or crossfades: text and screens change instantly. Reduce Motion turns the decorative motion off.

## 2. Recording format and stereo

| Property | Value |
|---|---|
| Container | `.m4a` (MPEG-4 Audio) |
| Codec | AAC-LC (`kAudioFormatMPEG4AAC`) |
| Sample rate | 48 000 Hz |
| Channels | 2 (stereo) where the input supports it, otherwise 1 |
| Bitrate | 256 kbps total |
| Encoder quality | `.max` |

That works out to about 115 MB per hour.

### Stereo capture (v1 requirement)
A two-channel file does not by itself mean stereo capture. On the built-in mic, stereo has to be configured explicitly:
1. After setting the category, find the built-in mic in `availableInputs` and call `setPreferredInput`.
2. Choose a data source whose `supportedPolarPatterns` contains `.stereo`, call `setPreferredPolarPattern(.stereo)` on it, then `setPreferredDataSource`.
3. Call `setPreferredInputOrientation` to match the interface orientation, and update it when the orientation changes before recording starts.
4. Call `setPreferredInputNumberOfChannels(2)` only if `maximumInputNumberOfChannels >= 2`.
5. After activating the session, **inspect the actual route** (channel count, sample rate, selected polar pattern). If stereo isn't available, record mono and label it mono. Never force unsupported settings or claim stereo the hardware didn't deliver.

### Inputs
- Prefer a wired or USB interface when one is connected, then the built-in mic. Mono interfaces are supported.
- **Never auto-select a Bluetooth headset mic.** Bluetooth headphones are for playback only.
- Use no voice processing and no app-side AGC, noise gate or effects. Use the `.default` mode, not voice chat. Don't promise raw hardware audio, because iOS doesn't expose it.

### Permission
Use `AVAudioApplication.requestRecordPermission()`. If permission is denied, show an explanation and a button that opens Settings.

Check every `prepareToRecord()` / `record()` return value and surface failures.

## 3. Level meter and waveform
- Turn on `isMeteringEnabled`. Call `updateMeters()`, then read `averagePower` / `peakPower` for each channel.
- Map dBFS to 0–1 with a floor of about −60 dB, and clamp non-finite values.
- Waveform: sample the envelope 20–30 times per second into a **fixed-size ring buffer**, and draw it with `Canvas`. It is visual only; never decode audio for it.
- Stop the UI timers when the view is hidden or the app is backgrounded. Recording must never depend on them.
- Show elapsed time from `recorder.currentTime`, which excludes paused time, never from a count of timer ticks.

## 4. Filenames, titles and dates
The filename is the source of truth for both the capture date and the title. There is no sidecar file and no index.

```
2026-12-01 09-26-00.m4a
2026-12-01 09-26-00 - Honeycombs.m4a
2026-12-01 09-26-00 (2).m4a
2026-12-01 09-26-00 (2) - Acoustic guitar idea.m4a
```

- **Date prefix:** `yyyy-MM-dd HH-mm-ss`, local time at the moment recording *started*, using a Gregorian calendar and the `en_US_POSIX` locale. One shared formatter handles both parsing and formatting.
- The start date is captured once. Pause, resume, stop, rename and transfer never change it.
- **Collision suffix:** ` (2)`, ` (3)`… placed directly after the date and before the title. Reserve the name without overwriting, and compare names case-insensitively.
- **Title:** optional, after the literal ` - `. Renaming keeps the date, the suffix and the extension. An empty title reverts to the date-only name. Resolve any new collision.
- **Parsing:** match the fixed-length date prefix, then the optional `(n)`, then the optional ` - title`. Never split on `-`.
- **Sanitising titles:** strip `/ \ : * ? " < > |`, control characters and trailing spaces or dots. Block path traversal and cap the length (for example 120 characters). Unicode is otherwise fine.
- **Sorting and display** use the parsed date, not the modification time. Show dates in the UI with the user's locale.
- **Non-canonical files** (copied in by the user) still show and play. Their title is the base filename, and their date is the file creation date (falling back to modification date). They are never renamed automatically. An explicit rename converts them to the canonical format, using that fallback date.

Display examples, for `2026-12-01 09-26-00 - Honeycombs.m4a`: the title is "Honeycombs", and the secondary line is "1 December 2026 · 09:26" when dates are shown. For an unnamed recording the date is the title, always. Use the collision suffix to tell apart recordings whose displayed dates are otherwise identical.

## 5. Storage

### Local (default; phase 2–3)
- The library is `Documents/`, visible in Files as *On My iPhone → Recorder*. Set these in `project.yml`:
  - `UIFileSharingEnabled: true`
  - `LSSupportsOpeningDocumentsInPlace: true`
- List the regular audio files there (`.m4a`, `.wav`, `.mp3`, `.aif`, `.aiff`, `.caf`). Ignore directories and internal files. A corrupt or unreadable file is a per-row error, never a library-wide failure.
- Load duration and size asynchronously, cached by URL plus modification date and size.
- Entries keep a stable identity for the session. An internal rename updates the player and queue references.

### Recently Deleted
- `Library/Application Support/Recorder/Recently Deleted/`, not visible in Files. Each deleted file sits in its own UUID-named folder under its original filename, so names never collide and the date and title survive.
- Restoring uses the original name if it's free, otherwise the next free ` (n)`. It never overwrites.

### External folder (phase 5)
- The user picks one folder (for example iCloud Drive/Recordings) with `UIDocumentPickerViewController(forOpeningContentTypes: [.folder])`.
- Persist it as bookmark data (`.minimalBookmark`; `.withSecurityScope` is macOS-only). Resolve it on launch and regenerate it if stale.
- Balance every `startAccessingSecurityScopedResource()` with a `stop…`. Keep access open as long as a player or operation still needs the URL.
- Coordinate reads and writes with `NSFileCoordinator`. Keep them short, off the main thread, and never nested.
- iCloud placeholders: check `ubiquitousItemDownloadingStatus` and call `startDownloadingUbiquitousItem(at:)` before playing. Show a "downloading" or "unavailable" state, and never block the UI. Don't assume other file providers behave like iCloud.
- If the folder is unavailable, keep the preference, fall back to local storage and show a non-blocking banner with Retry and Choose again.
- Changing folders never moves or deletes existing recordings.
- After the app is reinstalled, the files survive but the bookmark may not. The user may need to pick the folder again.

## 6. Safe writes, recovery and errors

### Write path
1. Always record to a unique working file in `Library/Application Support/Recorder/Recovery/`, named for example `2026-12-01 09-26-00.recording.m4a`. Never use a temp or cache directory, and never record directly into a file-provider folder.
2. Keep a small JSON record of pending items (working file, start date, intended destination) so recovery works after a restart. This is operational state, not a library database.
3. On stop: move the file to `Documents/` under its canonical name, without overwriting. If the move fails, keep the working file and report the error.
4. If an external folder is active: make a coordinated copy to a staging name in the destination, then rename it to the canonical name without overwriting. Delete the local copy only after that succeeds. If it fails, the file stays local, playable and marked "pending transfer", with a Retry button. A retry must check for an existing destination file first, so it never duplicates or overwrites.
5. Show "Saved" only once the final file exists and can be read.

### Recovery on launch
- Scan the Recovery directory. Move readable files into the library under their original date prefix. Keep unreadable ones, list them as "Needs recovery", and allow sharing them out.
- **M4A crash risk is accepted** (see §11). A recording that was killed mid-capture may have no index and won't play. Keep its bytes anyway, and don't claim it is recoverable.

### Errors
- Handle these explicitly: recorder errors, unsuccessful finish, full storage, lost permission, interruptions, media-services resets and transfer failures. Don't rely on `audioRecorderDidFinishRecording` alone.
- Messages are short, truthful and actionable, and say where the audio is if it was preserved.
- Diagnostics go to the local log only. Nothing is sent off the device.

## 7. Audio session and lifecycle
One `AudioSessionManager` owns the session. Recording and playback are mutually exclusive.

| State | Category | Notes |
|---|---|---|
| Idle | inactive | `setActive(false, options: .notifyOthersOnDeactivation)` |
| Recording / paused | `.playAndRecord`, mode `.default`, `.defaultToSpeaker` | Bluetooth input not allowed. Input selection as in §2. |
| Playback | `.playback`, mode `.default` | Never force the speaker. Wired, Bluetooth and AirPlay all work. |

- Configure and activate the session before starting an engine, check for errors, then verify the route.
- Starting a recording stops playback. Playback can't start until the recording has finalised. A paused recording still owns the session.
- `UIBackgroundModes: [audio]`. `NSMicrophoneUsageDescription: "Recorder uses the microphone to record audio."`
- No silent-audio or timer tricks to stay alive. Background time is for active recording and playback only.
- A view disappearing or the app going to the background never stops a recording.
- **Interruptions:** pause, keep the partial audio and show "Interrupted". Recording resumes only when the user taps resume. If the recorder can't resume, finalise the partial file and offer a new recording. Playback resumes only if `.shouldResume` is set *and* the user hadn't paused it.
- **Route changes:** on `.oldDeviceUnavailable`, pause playback. If the recording input changes incompatibly, pause or finalise rather than lose audio.
- **Media services reset:** rebuild the engines, tell the user if a capture was interrupted, and never reuse an invalidated recorder.
- **Recorder state machine:** idle → preparing → recording ⇄ paused/interrupted → finalising → idle, with error as a recoverable state. Guard against a double stop and against overlapping recorders.

## 8. Playback queue
`PlaybackQueue` is pure logic with no AVFoundation. It is unit-tested, and its randomness is injectable.

- Selecting a recording builds a queue from the current library snapshot, as shown: the current sort order and, while searching, only the matching recordings. With shuffle off it starts at the selected item.
- **Continuous off:** stop at the end of the track (unless repeat-one is on). Next and Previous still work.
- **Continuous on:** auto-advance until the queue is exhausted.
- **Shuffle:** a random permutation, with the current track first. Nothing repeats within a cycle. Turning shuffle on also turns continuous on. Turning continuous off also turns shuffle off.
- **Repeat:** off, all or one. Repeat-all turns continuous on. Turning continuous off clears repeat-all but leaves repeat-one. Repeat-one replays the track on natural completion, while Next and Previous still move.
- **End of queue:** with repeat off, stop. With repeat-all, start a new cycle; in shuffle that means a fresh permutation, and the last track isn't first when there are 2 or more items.
- **Previous:** restart the track if more than 3 s has played, otherwise go back one. At the boundary of a non-repeating queue, don't wrap around.
- Toggling shuffle, repeat or sort never restarts the current track. Only the unplayed portion is rebuilt. View refreshes never regenerate the queue.
- Files added while a queue is running join the next queue. Removed files are dropped or skipped. Renames update references in place.
- An unplayable item is reported and skipped. Never loop forever over failing items, even with repeat on. If nothing playable remains, stop.

## 9. Player and system controls
- Advance with `AVAudioPlayerDelegate.audioPlayerDidFinishPlaying` plus the queue, never a UI timer.
- The engine lives at the app root and keeps advancing with the screen locked and no view visible.
- Before deleting the playing file, stop and release the player first, then reconcile the queue. A failed delete leaves the row in place.
- Gaps between tracks are acceptable (no gapless playback in v1).
- **Now Playing:** set title, duration, elapsed time and rate when the track changes and on play, pause and seek. Don't update it on every tick.
- **Remote commands:** register play, pause, toggle, next, previous and change-position once. Route them through the same engine and queue. Return accurate statuses. Clear Now Playing and disable the commands when playback stops or recording starts.
- Lock-screen controls are for playback only. No recording control from the lock screen in v1.

## 10. Out of scope (v1)
In-app file import, transcription and AI, editing or trimming, multitrack recording, effects, normalisation, tags, in-app folder management, custom cloud sync, accounts, onboarding, analytics, ads, subscriptions, share extensions, gapless playback, lock-screen recording controls, and restoring the queue after a relaunch.

## 11. Decisions log
| Decision | Reason |
|---|---|
| M4A/AAC, not CAF/PCM | Portable to Windows and DAWs. We accept that a recording killed mid-capture may be unplayable. Revisit only if that happens in practice. |
| No in-app import | Copying files into the folder with the Files app is enough. |
| Stereo in v1 | Music use. The actual route is verified, with a mono fallback. |
| Public repo | Free macOS runner minutes. No secrets in the repo. |
| Recently Deleted instead of a confirmed direct delete | Audio is irreplaceable. A two-step delete (select, delete, confirm) in a separate screen, with restore, is safer than one confirmation. Nothing is purged automatically. |
| `AVAudioPlayer` + own queue | Simplest option that meets the requirements. Use `AVQueuePlayer` or `AVAudioEngine` only if this demonstrably fails. |
| No separate level meter on Record | The user preferred the mockup's panel: the waveform shows level, with a short status line instead. Stereo/mono is still in the debug readout. |
| Title search in the Library | Requested by the user with the 4.png mockup (iteration 3). The queue follows the filtered list, since that's what's on screen. |
| Fixed look per screen | Record Daylight, Library Nightfall, as in the mockups, rather than following the system appearance. |
