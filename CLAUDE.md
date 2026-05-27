# Yappy — project memory

This file is the canonical context for the Yappy macOS app. Read it first whenever working on this project. Update it whenever we make non-trivial changes (see *Maintenance protocol* at the bottom).

## What Yappy is

A small macOS menu-bar app that transcribes meetings locally. Inspired by Granola, deliberately scoped down: one button to record, audio captured in the background, English transcript stored encrypted, copyable to clipboard. No notes, no AI summaries.

It also reads upcoming meetings from the macOS Calendar app (which syncs Google Calendar via Internet Accounts) and offers a "Join & record" shortcut.

The user is **Khushi Sharma**, a Bloomreach technical writer. This is a personal tool, not a commercial product. Distribution is single-Mac, ad-hoc signed.

## Stack and key decisions

| Area | Choice | Why |
| --- | --- | --- |
| Language / UI | Swift + SwiftUI + AppKit (NSStatusItem, NSWindow, NSPopover) | Native menu-bar app, best macOS integration |
| Build | Swift Package + `build.sh` | User does not have Xcode (only Command Line Tools); SPM + a shell script that assembles the `.app` bundle works without it |
| Transcription | [WhisperKit](https://github.com/argmaxinc/WhisperKit) (`openai_whisper-small.en`) | Pure-Swift, runs on Neural Engine, auto-downloads model. Originally planned `whisper.cpp` but WhisperKit integrates cleaner |
| System audio capture | ScreenCaptureKit (`SCStream` with `capturesAudio = true`) | Built into macOS 13+, doesn't require BlackHole or any virtual audio device |
| Mic capture | AVAudioEngine input tap | Standard, reliable |
| Calendar | EventKit reading the macOS Calendar store | No in-app Google OAuth — user adds Google account via System Settings → Internet Accounts; we read everything that way |
| Encryption | AES-256-GCM via CryptoKit. **Key in a file, not Keychain** | Keychain ACL is bound to the binary's signature; every rebuild invalidates it and prompts the user. File-based key (mode 600 in a 700-perm dir) avoids that loop. See *Encryption* below. |
| Signing | Ad-hoc (`codesign --sign -`) | No Apple Developer ID. This is the root cause of most rough edges (see *Permissions and TCC quirks*) |
| Code signing platform constraint | macOS 14+ (Sonoma); user runs macOS 26.4 | WhisperKit needs macOS 14, EventKit's `requestFullAccessToEvents` is macOS 14+ |

## Project layout

```
~/Yappy/
├── Package.swift                          # SPM manifest, WhisperKit dep
├── build.sh                               # swift build → .app assembly + ad-hoc codesign
├── install.sh                             # cp to /Applications + xattr cleanup + open
├── CLAUDE.md                              # this file
├── README.md                              # user-facing docs
├── Resources/
│   ├── Info.plist                         # CFBundle*, LSUIElement=true, permission usage strings
│   ├── Yappy.entitlements                 # mic, calendars, network, files
│   ├── AppIcon.icns                       # built from AppIcon.iconset/, used in Finder/Dock/Spotlight
│   └── MenuBarIcon.png                    # 64x64 black-on-alpha template image used in NSStatusItem
├── Scripts/
│   ├── make-icon.swift                    # placeholder app-icon generator (not used now we have a real PNG)
│   ├── make-menubar-icon.swift            # converts source PNG → disk-cutout template menu-bar icon
│   ├── download-model.sh                  # optional: pre-download WhisperKit model
│   └── diagnose-calendar.swift            # standalone tool to dump EventKit calendar/event state
├── AppIcon.iconset/                       # 10 PNG sizes built from the user's Bloomreach icon
└── Sources/Yappy/
    ├── YappyApp.swift                     # @main, NSApplication setup, NSStatusItem, popover lifecycle
    ├── AppState.swift                     # @MainActor ObservableObject — recording phase, transcripts, meetings, errors
    ├── Models/
    │   ├── Recording.swift                # micURL, systemURL, mixURL, attendees, startedAt, endedAt
    │   ├── Transcript.swift               # id, title, segments[], attendees[], plainText computed
    │   └── Meeting.swift                  # title, time, joinURL?, platform, attendees, isPast/isHappeningNow
    ├── Services/
    │   ├── AudioRecorder.swift            # ScreenCaptureKit + AVAudioEngine, writes mic.wav + system.wav, mixes to mix.wav
    │   ├── Transcriber.swift              # WhisperKit wrapper; transcribes mic + system separately, merges by timestamp, tags speakers
    │   ├── CalendarService.swift          # EventKit query + Zoom/Meet/Teams URL detection + attendee extraction
    │   ├── TranscriptStore.swift          # encrypted single-file index (transcripts.enc)
    │   ├── EncryptionService.swift        # AES-256-GCM, key file at .key.bin
    │   ├── StorageHardening.swift         # 700 perms, .metadata_never_index marker, isExcludedFromBackup
    │   └── TranscriptWindowManager.swift  # opens an NSWindow per transcript, deduplicates
    └── Views/
        ├── PopoverView.swift              # the menu bar dropdown — record button, today's meetings, recent transcripts, error banner, Quit
        ├── MeetingRow.swift               # one row per meeting; "Join & record" / "Record" / disabled "Ended"
        └── TranscriptDetailView.swift     # transcript window: header (title/copy/X), attendee chips, scrollable speaker-tagged segments
```

User-facing data lives at `~/Library/Application Support/Yappy/`:
- `Transcripts/transcripts.enc` — AES-GCM ciphertext, single file, all transcripts
- `Transcripts/.key.bin` — 32-byte symmetric key, mode 600, excluded from backup
- `Recordings/` — temporary WAVs while recording; auto-deleted after transcription
- `Models/` — WhisperKit's CoreML model cache

Diagnostic log: `~/Library/Logs/Yappy/diagnostic.log` (only present when troubleshooting; written by AudioRecorder).

## Build / install / relaunch workflow

**Always run the full sequence below after every rebuild** — it resets TCC so the user only has to click through fresh permission prompts in the UI and never needs to touch the terminal themselves.

```sh
cd ~/Yappy
./build.sh                                 # swift build + assembles Yappy.app + ad-hoc codesign
killall Yappy 2>/dev/null
rm -rf /Applications/Yappy.app
cp -R Yappy.app /Applications/
touch /Applications/Yappy.app              # bumps Finder's icon cache
tccutil reset ScreenCapture com.local.yappy
tccutil reset Microphone com.local.yappy
open /Applications/Yappy.app
```

After running this, the user should:
1. Click the menu bar icon → **Start recording** → Allow Microphone prompt
2. Allow Screen Recording prompt → **quit and relaunch Yappy** (required for Screen Recording to activate)
3. Click Start again — should record cleanly

`build.sh` does, in order:
1. `swift build -c release --arch <auto-detected>`
2. Wipes existing `Yappy.app`, creates `Contents/{MacOS,Resources}` skeleton
3. Copies the executable, `Info.plist`, `AppIcon.icns`, `MenuBarIcon.png`, and any SPM resource bundles
4. Auto-generates `AppIcon.icns` if missing (`Scripts/make-icon.swift`)
5. Runs `codesign --force --deep --sign - --entitlements Resources/Yappy.entitlements Yappy.app`

`install.sh` is a one-liner for users that calls `cp -R Yappy.app /Applications/`, clears extended attributes (`xattr -cr`), and `open`s it.

Every rebuild + `cp -R` produces a binary with a different `cdhash`, which has consequences — see next section.

## Permissions and TCC quirks (important)

Yappy needs three permissions:

1. **Microphone** (`NSMicrophoneUsageDescription`) — for AVAudioEngine input.
2. **Screen Recording** (`NSScreenCaptureUsageDescription`) — required by ScreenCaptureKit even when you only want audio. **The user must quit and relaunch Yappy after granting this**, or the running process won't see the new permission.
3. **Calendar** (`NSCalendarsFullAccessUsageDescription`) — for EventKit.

**The big gotcha**: macOS TCC (the permission database) keys permission grants off the binary's `cdhash`. Ad-hoc signing produces a new `cdhash` on every rebuild. Effect: each time we rebuild and reinstall, **TCC silently invalidates the existing grant** even though the toggle in System Settings still appears ON. The user sees a permission prompt, goes to Settings, sees Yappy is already toggled on, comes back, prompt happens again — infinite loop.

The "real" fix is an Apple Developer ID ($99/yr), which gives a stable team identifier so rebuilds preserve permissions. The user has not opted into that. Without it, the recovery dance is:

```sh
killall Yappy 2>/dev/null
tccutil reset ScreenCapture com.local.yappy
tccutil reset Microphone com.local.yappy
open /Applications/Yappy.app
```

Then click Start, accept the fresh prompts, **kill+relaunch** for Screen Recording to take effect, click Start again. As of the most recent debugging session, even this dance has been failing in a loop — see *Open / active issues* below.

The bundle identifier is **`com.local.yappy`** (was `com.local.meetingscribe` before the rename — that name is fully gone now).

## Encryption and storage hardening

- **Algorithm**: AES-256-GCM via CryptoKit (`AES.GCM.seal` / `AES.GCM.open`).
- **Key**: 32 bytes from `SymmetricKey(size: .bits256)`, generated lazily on first save.
- **Key location**: file at `~/Library/Application Support/Yappy/Transcripts/.key.bin`, mode 600, owned by user, excluded from Time Machine + iCloud (`isExcludedFromBackup`).
- **Encrypted store**: single file at `~/Library/Application Support/Yappy/Transcripts/transcripts.enc` containing the JSON-encoded transcript array sealed with AES.GCM.
- **Storage dirs**: 700 permissions, with `.metadata_never_index` marker (Spotlight skips them).
- **Audio**: mic + system + mix WAVs are deleted as soon as transcription succeeds. They only exist during the few seconds of active capture and immediately after stop.

Originally we used Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`), which is theoretically stronger (Secure Enclave on Apple Silicon). Switched to file-based key because Keychain ACL is bound to the binary signature, so every rebuild prompted the user — same root cause as the TCC issue, different symptom. For a single-user Mac with FileVault enabled, file-based key is equivalent in practice (FileVault encrypts the disk at rest; mode 600 + 700 dir blocks other users; the only attacker who can read the file is malware running as the user, which has bigger problems anyway).

## Audio capture and speaker tagging

`AudioRecorder` records two parallel sources:

- **Mic** via `AVAudioEngine.inputNode.installTap(onBus:0, ...)` → `<stamp>-mic.wav`
- **System audio** via `SCStream` with `capturesAudio = true`, `excludesCurrentProcessAudio = true` → `<stamp>-system.wav`

Both are converted to **16 kHz mono float32** (Whisper's expected input) using `AVAudioConverter`.

On stop, the two files are mixed sample-by-sample into `<stamp>-mix.wav` (50/50 with simple soft-clipping). The mix is kept for archival; mic and system are kept too because the transcriber needs them separately for speaker tagging.

`Transcriber` runs WhisperKit twice:

1. On `mic.wav`, tagging every segment as `Speaker.you`
2. On `system.wav`, tagging every segment as `Speaker.others`

It then merges the two segment streams chronologically and de-duplicates obvious echoes (same text appearing in both within 1 s and matching as prefixes — happens when the user's mic picks up the meeting audio leaking from speakers).

It also strips Whisper's special tokens (`<|startoftranscript|>`, `<|0.00|>`, `<|endoftext|>`, etc.) via regex `<\|[^|<>]*\|>`, and filters known hallucinations (lone "you", "Thanks for watching!", music tags).

**Honest about limits**: This is *not* real diarization. Yappy can distinguish "you" from "everyone else on the call", not Alice from Bob. Two remote speakers will both appear as **Others**. Quality depends on headphone use — without headphones the mic also picks up speakers, leading to dedup work.

## Calendar integration

- `CalendarService.upcomingMeetings(windowHours:)` queries `EKEventStore` for events from start-of-today through `now + windowHours` (default 12).
- All-day events are skipped.
- All other events are returned regardless of whether they have a join URL — the user explicitly asked for this. Past meetings stay in the list with the row dimmed and the button disabled / labeled "Ended".
- Sort order: upcoming first (chronological), then past (most-recently-ended at top of past block).
- Join URL detection regex (in order: Meet, Zoom, Teams):
    - `https://meet\.google\.com/[a-zA-Z0-9-]+`
    - `https://[\w.-]*zoom\.us/(?:j|my|w)/[^\s>"']+`
    - `https://teams\.microsoft\.com/l/meetup-join/[^\s>"']+`
  Searched against `event.url`, `event.location`, `event.notes`.
- Attendees come from `event.attendees` (`name` if present, else the email after stripping `mailto:`). Stored on `Meeting`, passed through `Recording`, persisted on `Transcript`.

## UI conventions the user has explicitly chosen

Honor these unless the user explicitly changes their mind.

- **Menu bar icon (idle state)**: Bloomreach mark as a **black-on-alpha template image with the logo punched out of a filled disk** (so it renders as a white disk with the Y + waves cut through). Generated by `Scripts/make-menubar-icon.swift` from `~/Desktop/bloomreach_minimal_icon_*.png`. Source-spacing preserved (no dilation that closes the wave gaps).
- **Menu bar icon (recording state)**: red `record.circle.fill` SF Symbol — intentionally NOT the brand mark, so the user can tell at a glance the app is currently capturing audio.
- **Menu bar icon (transcribing state)**: `waveform.circle` SF Symbol, template — **pulses** (alpha oscillates 0.25↔1.0 at 50 ms intervals via `Timer` in `AppDelegate`) to signal work in progress.
- **App icon (Finder/Dock/Spotlight)**: the colored Bloomreach mark, bundled as `AppIcon.icns`.
- **Quit button** at bottom-right of popover: small **red bordered-prominent button labeled "Quit"** (text only, no icon).
- **Popover sections**: record button at top, *Today's meetings* section (scrollable, max ~220 px tall), *Recent transcripts* section (scrollable, max ~180 px tall), Quit button.
- **Error display**: orange triangle banner at the **top** of the popover (not a tiny line at the bottom), with an X to dismiss.
- **Transcript view**: opens in its own resizable `NSWindow` (one window per transcript, focuses existing if reopening). Layout: editable title (plain `TextField`, styled as heading — click to rename, saves on Return or focus-loss via `AppState.renameTranscript`), **Copy** button + **X** close button top-right, attendee chips below header, scrollable timestamped segments below that. Speaker labels: **You** in accent color, **Others** in orange.
- **"New" badge**: small green "New" capsule appears next to a freshly completed transcript in the popover list. Cleared when the user opens that transcript (via `AppState.markTranscriptSeen`). Tracked via `AppState.newTranscriptID: UUID?`.
- **Transcription-complete toast**: borderless `NSPanel` (dark rounded pill, `.statusBar` level, `ignoresMouseEvents = true`) fades in below the menu bar icon for ~3 s then fades out. Triggered in `AppDelegate.observePhase()` when phase transitions `.transcribing → .idle` with no error. No system notifications, no permissions needed.
- **Meeting countdown in menu bar**: `statusItem.button.title` shows first 2 words of the next upcoming meeting + countdown (`in 5m`, `in 2h`, `now`). Always appends `…` when the full title is longer than what's shown. Updates every 20 s via `menuBarTimer`. Hidden during recording/transcribing. Only shown for meetings within 6 hours.
- **Empty states**: helpful text that points to the actual fix (e.g. "If you do have meetings, make sure your Google calendar is enabled in Calendar.app's sidebar and Yappy has Calendar access in System Settings"), not generic copy.

## Open / active issues

As of the most recent session:

1. **Recording does not start cleanly.** User reports a permission-prompt loop: clicks Start → macOS prompts for Screen Recording → goes to System Settings → toggle is already ON → returns → still won't record → loops. We've added per-step diagnostic logging to `AudioRecorder.start()`/`startSystemCapture()` that writes to `~/Library/Logs/Yappy/diagnostic.log`. The user has not yet returned the log contents. **Next step** when this resumes: have the user click Start once, then read `cat ~/Library/Logs/Yappy/diagnostic.log` to see exactly which call fails and why. The error classifier now distinguishes genuine permission-denied (SCStreamError code -3801) from other errors (`RecorderError.systemAudioFailed(String)`), so the orange banner will say either "Screen Recording permission is needed..." or the actual underlying error.
2. **Bundle was renamed Yappy on top of an earlier MeetingScribe codebase** — all references migrated, but if you ever see `meetingscribe` lingering somewhere, it's a leftover.
3. **The user does not want an Apple Developer ID** so far. This means rebuild → re-prompt is the steady state. Document the recovery dance, don't pretend it's fixable without paid signing.

## Known crashes and their fixes (don't reintroduce)

- **Double-installed mic tap on retry after a failed start.** `AVAudioEngine` asserts when `installTap` is called twice on the same bus. Fix: `AudioRecorder.start()` calls `tearDownAll()` at the top, and any throw inside the setup do/catch is followed by another `tearDownAll()` to restore a clean slate. Don't remove this defensive cleanup.
- **Whisper special tokens leaking into transcript.** Strip via regex `<\|[^|<>]*\|>` in `Transcriber.cleanWhisperText` before saving the segment.
- **`UNUserNotificationCenter` notifications silently suppressed.** macOS drops local notifications from an app that is currently the active process. Since Yappy is always running as a menu bar app, every `UNUserNotificationCenter.current().add(...)` call was silently discarded — even after adding `UNUserNotificationCenterDelegate` and returning `.banner` in `willPresent`. Fix: replaced entirely with a custom `NSPanel` toast (see *UI conventions — Transcription-complete toast*). Do not reintroduce `UserNotifications`.

## Maintenance protocol

When introducing a non-trivial change:

1. **Edit the relevant section above** — file layout, UI conventions, open issues, etc. Don't tack new info onto the bottom unless it doesn't fit elsewhere.
2. **Add an entry to *Recent change log* below** with the date and a one-line summary.
3. Keep the doc concise: this is reference, not a journal. Trim entries that are no longer accurate.

If a change affects:
- New file or directory → update *Project layout*
- New permission, entitlement, or TCC behavior → update *Permissions and TCC quirks*
- New service, model, or data field → update the relevant *Stack and key decisions* row + the corresponding subsection
- New UI component or visual decision → update *UI conventions*
- A bug we explicitly fixed → add it to *Known crashes and their fixes*
- A bug we haven't fixed yet → add to *Open / active issues* with a clear next step

## Recent change log

- **2026-05-27** — Initial CLAUDE.md created. Captures everything through the disk-cutout menu bar icon design and the still-open recording-start diagnostic loop.
- **2026-05-27** — Added: transcribing-phase pulse animation, NSPanel toast on completion, meeting countdown in menu bar (first 2 words + `…` + timer), "New" badge on latest transcript, inline editable transcript title. Documented UNUserNotificationCenter suppression gotcha. Added full TCC-reset sequence to the build workflow.
