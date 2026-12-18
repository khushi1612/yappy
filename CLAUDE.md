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
| Transcription | [WhisperKit](https://github.com/argmaxinc/WhisperKit), **single shared model `openai_whisper-large-v3`** (~1.5 GB) for both meetings and dictation | Pure-Swift, runs on Neural Engine. Originally `base.en` (fast, small) — but it misheard common words in dictation ("alt text"→"all text", "public"→"published") and garbled accented multi-speaker meetings. Switched everything to `large-v3` (2026-06-01, at user request) for accuracy. Preloaded at launch and kept resident so push-to-talk dictation stays responsive (on-demand loading of 1.5 GB would stall the first dictation 10–30 s). Accepted tradeoff: ~1.5 GB resident RAM while Yappy runs, and a couple seconds to transcribe each clip. First launch after install pays a one-time ~1.5 GB download. **Long-meeting fast tier (2026-06-03):** meetings longer than 30 min (`longRecordingThreshold`) transcribe with `openai_whisper-large-v3_turbo` (~632 MB, ~5–8× faster, accuracy ≈ large-v3 — chosen over a small model precisely because turbo does NOT reintroduce the accented-meeting garbling that sank `base.en`). Turbo is lazy-loaded on the first long meeting and released right after, so only `large-v3` stays resident. Dictation + short meetings are unchanged. |
| Whisper model storage | `~/Library/Application Support/Yappy/models/...` via WhisperKit's `downloadBase:` parameter | **Critical**: do NOT use the HubApi default of `~/Documents/huggingface/...` — macOS 14+ TCC silently revokes ~/Documents access on every cdhash change, manifesting as "couldn't be removed because you don't have permission". App Support is outside that gate. See *Known crashes*. |
| Dictation cleanup | Apple Foundation Models (`LanguageModelSession`) on macOS 26+ | On-device LLM with 5 user-defined rules (grammar, fillers, paragraphs, tone, punctuation). Falls back to raw Whisper text if Apple Intelligence is disabled or call fails. |
| Dictation paste | Save → swap → ⌘V → restore pasteboard | After dictation, `SystemPaste.paste(_:)` puts cleaned text on the pasteboard, posts a synthetic ⌘V via `CGEvent`, then restores the prior clipboard ~250 ms later. Requires Accessibility (already needed for hotkey). |
| System audio capture | ScreenCaptureKit (`SCStream` with `capturesAudio = true`) | Built into macOS 13+, doesn't require BlackHole or any virtual audio device |
| Mic capture | AVAudioEngine input tap | Standard, reliable |
| Calendar | EventKit reading the macOS Calendar store | No in-app Google OAuth — user adds Google account via System Settings → Internet Accounts; we read everything that way |
| Encryption | AES-256-GCM via CryptoKit. **Key in a file, not Keychain** | Keychain ACL is bound to the binary's signature; every rebuild invalidates it and prompts the user. File-based key (mode 600 in a 700-perm dir) avoids that loop. See *Encryption* below. |
| Signing | Ad-hoc (`codesign --sign -`) | Root cause of most rough edges — every rebuild changes the binary's signature (see *Permissions and TCC quirks*) |
| Code signing platform constraint | macOS 14+ (Sonoma); user runs macOS 26.4 | WhisperKit needs macOS 14, EventKit's `requestFullAccessToEvents` is macOS 14+, Foundation Models needs macOS 26+ |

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
    │   ├── Meeting.swift                  # title, time, joinURL?, platform, attendees, isPast/isHappeningNow
    │   └── Dictation.swift                # id, text, createdAt — entries stored in encrypted dictation history
    ├── Services/
    │   ├── AudioRecorder.swift            # ScreenCaptureKit + AVAudioEngine, writes mic.wav + system.wav, mixes to mix.wav
    │   ├── Transcriber.swift              # WhisperKit wrapper; large-v3 for both meetings (single untagged pass over mix.wav) and dictation
    │   ├── CalendarService.swift          # EventKit query + Zoom/Meet/Teams URL detection + attendee extraction
    │   ├── TranscriptStore.swift          # encrypted single-file index (transcripts.enc)
    │   ├── EncryptionService.swift        # AES-256-GCM, key file at .key.bin
    │   ├── StorageHardening.swift         # 700 perms, .metadata_never_index marker, isExcludedFromBackup
    │   └── TranscriptWindowManager.swift  # opens an NSWindow per transcript, deduplicates
    └── Views/
        ├── PopoverView.swift              # the menu bar dropdown — record button, today's meetings, "Go to" shortcuts (Transcripts / Dictation), error banner, Quit
        ├── MeetingRow.swift               # one row per meeting; "Join & record" / "Record" / disabled "Ended"
        ├── TranscriptDetailView.swift     # transcript window: header (title/copy/X), attendee chips, scrollable speaker-tagged segments
        ├── TranscriptsLibraryView.swift   # all transcripts list, multi-select + Select all + Export selected, date headers, embeddable
        ├── MainView.swift                 # unified window — NavigationSplitView with sidebar (Meetings/Transcripts/Dictation); also defines MainWindowManager
        ├── MeetingsTabView.swift          # full meetings list pane in the unified window
        ├── DictationTabView.swift         # dictation text editor + hotkey label + Set shortcut + Copy/Clear
        └── HotkeyRecorderView.swift       # modal sheet that captures the next key combo and returns a KeyCombo
```

Additional services for dictation:
- `Services/Settings.swift` — `KeyCombo` struct + UserDefaults wrapper for the dictation hotkey. Default = right-option (keyCode 61). User can rebind via the HotkeyRecorderView sheet.
- `Services/HotkeyManager.swift` — global+local NSEvent monitors for keyDown/keyUp/flagsChanged filtered against the configured KeyCombo. Probes `AXIsProcessTrustedWithOptions` and surfaces a friendly error if untrusted. Re-registers on hotkey change. Logs every event to `~/Library/Logs/Yappy/hotkey.log` for debugging.
- `Services/DictationService.swift` — mic-only recorder. **Does NOT use voice processing** (over-suppressed user voice, see *Known crashes*). Writes a transient WAV under `Application Support/Yappy/Dictation/`, transcribes via `Transcriber.shared.transcribeSingleStream(audioPath:)`, deletes the file. Logs to `~/Library/Logs/Yappy/dictation.log`.
- `Services/DictationCleaner.swift` — runs the 5 cleanup rules (grammar, fillers, paragraphs, preserve tone, punctuation) through Apple's `FoundationModels.LanguageModelSession`. Falls back to raw text if unavailable.
- `Services/SystemPaste.swift` — saves the current pasteboard, sets the cleaned text, posts a synthetic ⌘V at `cgAnnotatedSessionEventTap` level, restores the original pasteboard 250 ms later.
- `Services/DictationStore.swift` — encrypted single-file store for dictation history. AES-GCM via the same `EncryptionService.shared` key as transcripts; blob lives at `Application Support/Yappy/Dictation/dictations.enc`. API: `loadAll()`, `save(_:)`, `delete(_:)`.

User-facing data lives at `~/Library/Application Support/Yappy/`:
- `Transcripts/transcripts.enc` — AES-GCM ciphertext, single file, all transcripts
- `Transcripts/.key.bin` — 32-byte symmetric key, mode 600, excluded from backup (shared by DictationStore)
- `Recordings/` — temporary WAVs while recording; auto-deleted after transcription
- `Dictation/dictations.enc` — AES-GCM ciphertext, single file, dictation history (id + text + createdAt per entry)
- `Dictation/<stamp>.wav` — transient mic WAVs while dictating; deleted immediately after each transcription
- `models/argmaxinc/whisperkit-coreml/openai_whisper-large-v3/` — WhisperKit's CoreML model cache (shared by meetings + dictation). **Never under ~/Documents** (TCC trap). (`openai_whisper-base.en/` may also linger from earlier versions; unused now.)

Diagnostic logs at `~/Library/Logs/Yappy/`:
- `diagnostic.log` — AudioRecorder per-step output (Screen Recording / mic init failures)
- `hotkey.log` — every NSEvent the HotkeyManager sees, plus press/release decisions
- `dictation.log` — DictationService start/stop, audio file size, Whisper output text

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
tccutil reset Accessibility com.local.yappy
open /Applications/Yappy.app
```

**Update CLAUDE.md with every major decision before committing.** This file is the canonical context for future sessions — if a change introduces a new file, permission, UI convention, dependency, gotcha, or reverses a prior decision, edit the relevant section above (not the bottom) and add a dated one-line entry to *Recent change log*. Skip CLAUDE.md updates only for trivial fixes (typos, single-line bugs). The *Maintenance protocol* section at the bottom enumerates which subsection each change-type belongs in.

**Update README.md alongside CLAUDE.md whenever the change is user-visible.** README is for the user / outside readers; CLAUDE.md is for future sessions. They drift apart fast. Any time you touch CLAUDE.md for a user-visible change — a new permission, a new UI surface, a new daily-use action, a dependency or model change, anything that affects setup or troubleshooting — also revise the corresponding section of README.md in the same commit. Skip README.md only for changes that are purely internal (refactors, debugging hooks, code-only invariants).

**Commit locally after every working iteration.** `~/Yappy` is a git repository (branch `main`). Once a change set is verified working AND CLAUDE.md is up to date, stage the relevant source/doc files (skip `*.swift.bak` and the `Yappy.app/` build output, which is already gitignored) and commit. This is the canonical rollback path — no need for ad-hoc `.bak` copies.

```sh
cd ~/Yappy
git status                                 # review what changed
git add Sources/Yappy/... CLAUDE.md ...    # stage by name; avoid `git add -A` (catches Yappy.app/ etc.)
git commit -m "<short imperative summary>" # match existing commit-message style
```

Existing commit-message style is short capitalized sentences in the imperative mood, no Conventional Commits prefix. Bigger changes get a body explaining sections; small fixes are single-line.

After running this, the user should:
1. Click the menu bar icon → **Start recording** → Allow Microphone prompt
2. Allow Screen Recording prompt → **quit and relaunch Yappy** (required for Screen Recording to activate)
3. Click Start again — should record cleanly
4. To use dictation, hold the configured hotkey → first time, Allow Accessibility prompt → enable Yappy in System Settings → Privacy & Security → Accessibility → quit and relaunch

`build.sh` does, in order:
1. `swift build -c release --arch <auto-detected>`
2. Wipes existing `Yappy.app`, creates `Contents/{MacOS,Resources}` skeleton
3. Copies the executable, `Info.plist`, `AppIcon.icns`, `MenuBarIcon.png`, and any SPM resource bundles
4. Auto-generates `AppIcon.icns` if missing (`Scripts/make-icon.swift`)
5. Runs `codesign --force --deep --sign - --entitlements Resources/Yappy.entitlements Yappy.app`

`install.sh` is a one-liner for users that calls `cp -R Yappy.app /Applications/`, clears extended attributes (`xattr -cr`), and `open`s it.

Every rebuild + `cp -R` produces a binary with a different `cdhash`, which has consequences — see next section.

### Distributable / reviewer build (universal zip)

To hand Yappy to someone else (e.g. a reviewer) as a download, produce a **universal** (`arm64` + `x86_64`) ad-hoc-signed `Yappy.app` zipped alongside a plain-text setup guide. The shareable artifact is **`~/Desktop/Yappy.zip`** (~5 MB — the ~1.5 GB model is NOT bundled; it downloads on the recipient's first transcription). The zip unpacks to a `Yappy/` folder containing `Yappy.app` + `READ ME - How to run Yappy.txt`.

**Key gotcha:** `swift build --arch arm64 --arch x86_64` (multi-arch in one invocation) requires full Xcode's `xcbuild`, which this machine doesn't have (Command Line Tools only). So build each arch separately and stitch with `lipo`. Both arches compile fine (WhisperKit ships x86_64 too).

This is **read-only w.r.t. the live app**: build into a temp dir, never `cp` into `/Applications` or overwrite `~/Yappy/Yappy.app`, never run `tccutil`. It does not disturb the installed app or its permissions.

```sh
cd ~/Yappy
swift build -c release --arch arm64
swift build -c release --arch x86_64
ARM=$(swift build -c release --arch arm64 --show-bin-path)
X86=$(swift build -c release --arch x86_64 --show-bin-path)
STAGE=$(mktemp -d); PKG="$STAGE/Yappy"; APP="$PKG/Yappy.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create "$ARM/Yappy" "$X86/Yappy" -output "$APP/Contents/MacOS/Yappy"   # -> "x86_64 arm64"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cp Resources/MenuBarIcon.png "$APP/Contents/Resources/"
for b in "$ARM"/*.bundle; do cp -R "$b" "$APP/Contents/Resources/"; done   # swift-crypto, swift-transformers bundles
codesign --force --deep --sign - --entitlements Resources/Yappy.entitlements "$APP"
# write "$PKG/READ ME - How to run Yappy.txt" (Gatekeeper unquarantine + permission steps + model-download note)
( cd "$STAGE" && ditto -c -k --keepParent "Yappy" ~/Desktop/Yappy.zip )
```

The zip is **not** committed to git (binaries don't belong in history). For a shareable link, attach it to a **GitHub Release** instead. Recipient must clear the ad-hoc-signing quarantine (`xattr -dr com.apple.quarantine /Applications/Yappy.app`, or System Settings → Privacy & Security → "Open Anyway"); the README in the zip explains this. A downloaded fixed build does NOT hit the rebuild permission-loop (that was a dev-only artifact of changing cdhashes).

## Permissions and TCC quirks (important)

Yappy needs four permissions:

1. **Microphone** (`NSMicrophoneUsageDescription`) — for AVAudioEngine input.
2. **Screen Recording** (`NSScreenCaptureUsageDescription`) — required by ScreenCaptureKit even when you only want audio. **The user must quit and relaunch Yappy after granting this**, or the running process won't see the new permission.
3. **Calendar** (`NSCalendarsFullAccessUsageDescription`) — for EventKit.
4. **Accessibility** — for `NSEvent.addGlobalMonitorForEvents` so the dictation hotkey is detected even when Yappy isn't focused. No Info.plist key (Apple manages the prompt). Must be granted in System Settings → Privacy & Security → Accessibility, with a quit-and-relaunch after granting. Same ad-hoc-signing churn as the others — bake `tccutil reset Accessibility com.local.yappy` into the build sequence.

**The big gotcha**: macOS TCC (the permission database) keys permission grants off the binary's `cdhash`. Ad-hoc signing produces a new `cdhash` on every rebuild. Effect: each time we rebuild and reinstall, **TCC silently invalidates the existing grant** even though the toggle in System Settings still appears ON. The user sees a permission prompt, goes to Settings, sees Yappy is already toggled on, comes back, prompt happens again — infinite loop.

The recovery dance is:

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

## Audio capture and transcription

`AudioRecorder` records two parallel sources:

- **Mic** via `AVAudioEngine.inputNode.installTap(onBus:0, ...)` → `<stamp>-mic.wav`
- **System audio** via `SCStream` with `capturesAudio = true`, `excludesCurrentProcessAudio = true` → `<stamp>-system.wav`

Both are converted to **16 kHz mono float32** (Whisper's expected input) using `AVAudioConverter`.

On stop, the two files are mixed sample-by-sample into `<stamp>-mix.wav` (mic×0.7 + system×0.7, hard-clipped to ±1.0). **The mix is what gets transcribed.**

**Transcription is a single, untagged pass.** `Transcriber.transcribe(recording:onProgress:)` runs WhisperKit **once** on `mix.wav` and produces a flat, chronological transcript with `speaker == nil` on every segment — no You/Others labels. It strips Whisper's special tokens (`<|...|>`) via regex and drops hallucinations / non-speech tags (see `isWhisperHallucination`).

**Progress reporting.** `transcribe(recording:onProgress:)` takes an optional `@Sendable (Int, Int) -> Void` callback reporting `(currentWindow, totalWindows)`, where a window is one 30-second Whisper slice (`totalWindows = ceil(duration / 30)`). It's fed by WhisperKit's per-window `TranscriptionProgress.windowId` (injected by WhisperKit's own `TranscribeTask` callback overload — `totalDecodingWindows - totalDecodingFallbacks` — so it advances reliably in the single-file path). `AppState.stopAndTranscribe` hops each update to the main actor into `@Published transcriptionProgress: TranscriptionProgressInfo?`, which drives the popover's linear `ProgressView` + "window X of N (P%)" label and the live "Transcribing P%" menu-bar title (`AppDelegate.observeTranscriptionProgress` refreshes the title per tick; the 20 s `menuBarTimer` is too coarse). Dictation passes no `onProgress` (it's short), so its pill is unchanged.

**Long-meeting model tiering.** `transcribe` picks the model by `recording.duration`: > `longRecordingThreshold` (1800 s) → `ensureTurboPipeline()` (`large-v3-turbo`, lazy, released via `defer` right after the pass); otherwise the resident `large-v3`. A `transcribe(): model=… windows=…` line goes to `diagnostic.log` so you can confirm which model ran.

**Why single-pass, not speaker-tagged** (decided 2026-06-01, at the user's request): the original design ran WhisperKit twice (mic→"You", system→"Others") and merged. That was the source of persistent, compounding problems — on speakers the mic also captures the far-end audio, so the same words were transcribed twice and then mislabeled and fragmented across speakers; the dedup/leakage heuristics meant to clean that up either missed echoes or destroyed real speech. Transcribing the mix once eliminates all of it: every word is captured once, in order. Yappy was never real diarization anyway (it could only ever distinguish "you" from "everyone else," not Alice from Bob), so dropping tags lost little and fixed a lot. The `Speaker` enum and `TranscriptSegment.speaker` remain (now `Speaker?`) only for backward-compatible display of pre-2026-06-01 transcripts; the UI hides the label when `speaker == nil`.

Do **not** reintroduce two-stream speaker tagging, the energy-envelope leakage gate (`filterMicLeakage`), or AEC (`setVoiceProcessingEnabled`). Each was tried and removed for destroying transcript content; the history is in *Recent change log* and *Known crashes*.

## Dictation pipeline

Separate from meeting recording. Push-to-talk only.

**Flow:**
1. User holds the configured hotkey (default = right-option). `HotkeyManager` detects via global+local NSEvent monitors filtering `.keyDown/.keyUp/.flagsChanged` (modifier-only keys come through as `flagsChanged` and are matched by `keyCode` + presence of the corresponding modifier flag in `event.modifierFlags`).
2. `onPress` → `AppState.startDictation()` → `DictationService.start()` opens AVAudioEngine input tap (no AEC, no SCStream), writes float32 mono 16 kHz WAV.
3. Floating "Listening…" pill (red dot, pulsing) appears below the menu bar icon.
4. User releases. `onRelease` → `AppState.finishDictation()` → pill text changes to "Transcribing…" (orange dot).
5. `DictationService.stopAndTranscribe()` calls `Transcriber.shared.transcribeSingleStream(audioPath:)` (single-stream, no speaker tagging), returns joined text.
6. `DictationCleaner.clean(_:)` runs the 5 rules through Apple Foundation Models. On any error, returns raw text.
7. Cleaned text is wrapped in a `Dictation(text:createdAt:)`, persisted via `DictationStore.shared.save(_:)`, prepended to `AppState.dictations`, AND pasted into whatever text field has focus via `SystemPaste.paste(_:)`.
8. Pill fades out. The `DictationTabView` immediately shows the new entry at the top of its date-grouped list (Today section), each row carrying its `h:mm a` timestamp plus Copy and Trash icons.

**Pre-warming**: `Transcriber.shared.preload()` is fired on a `Task.detached(priority: .utility)` at app launch. The model is loaded into memory + ANE-compiled in the background so the first dictation isn't held up by the 10–30 s cold-load cost.

**Hold semantics**: tap-to-toggle is intentionally NOT supported. Quick taps record briefly, capture no audio (~4 KB WAV header only), produce empty Whisper output, no paste. The pill appears for ~50 ms then disappears — looks like nothing happened, which is the right behavior. To dictate, hold for at least ~500 ms.

**Why both flows skip AEC**: `AVAudioEngine.inputNode.setVoiceProcessingEnabled(true)` enables AEC + AGC + noise suppression. In theory it helps meeting recording (mic picks up speaker leakage), but in practice it kills the captured voice signal — Whisper sees near-silence and outputs "Blank audio". It broke dictation first, and it later turned out to be silently emptying meeting transcripts too. Neither flow enables it now; the hallucination filter catches "Blank audio" as a backstop, and meeting leakage is handled by the energy gate in `Transcriber`.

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
- **App icon (Finder/Dock/Spotlight)**: black Yappy mark on a yellow square, bundled as `AppIcon.icns`. Source PNG was the user's `black_icon_yellow_background_*.png`. To replace, resize the source into all ten `AppIcon.iconset/` slot sizes via `sips -z`, delete `Resources/AppIcon.icns`, then run `iconutil -c icns AppIcon.iconset -o Resources/AppIcon.icns`. After rebuild, refresh Finder/Dock caches with `lsregister -kill -r ...; killall Dock; killall Finder` so the new icon shows up immediately.
- **Quit button** at bottom-right of popover: small **red bordered-prominent button labeled "Quit"** (text only, no icon).
- **Popover sections**: record button at top, *Today's meetings* section (scrollable, max ~220 px tall), *Go to* section with two side-by-side bordered buttons (**Transcripts**, **Dictation**) and Quit. The popover does NOT list recent transcripts inline anymore — that lives in the unified window's Transcripts tab.
- **Error display**: orange triangle banner at the **top** of the popover (not a tiny line at the bottom), with an X to dismiss.
- **Unified window** (`MainView`): `NavigationSplitView` with sidebar (Meetings / Transcripts / Dictation) and detail. Single window, deduped via `MainWindowManager`. Opened from the popover's "Go to" buttons. The Transcripts shortcut deep-links to the Transcripts tab; the Dictation shortcut deep-links to the Dictation tab via `MainWindowController.shared.section`. Also opened via `applicationShouldHandleReopen` — when the user clicks the Dock-pinned alias of Yappy while the app is already running, the unified window opens on the Transcripts tab (the user's "go to my stuff" gesture, distinct from the menu-bar icon which toggles the popover).
- **Transcripts tab — two modes**:
  - **Browse (default)**: tap a row to open that transcript in its own window. A copy icon (`doc.on.doc`, flips to ✓ briefly when clicked) and a trash icon sit at the right of each row. Trash opens a `confirmationDialog` ("Delete \"title\"?" with destructive **Delete** + **Cancel**) before calling `AppState.deleteTranscript`. No checkboxes, no Select all. Header shows just the title and an **Export** button.
  - **Export**: triggered by the Export button. Checkboxes appear on each row (tap row toggles selection), header swaps to **Select all / Deselect all** + **Done**, footer surfaces "N selected" + **Export selected** which writes `<title>.md` files to `~/Documents/Yappy Exports/` and reveals the folder in Finder. Done returns to browse mode.
  - Both modes preserve date-grouped section headers (Today / Yesterday / full date).
- **Transcript view**: opens in its own resizable `NSWindow` (one window per transcript, focuses existing if reopening). Layout: editable title (plain `TextField`, styled as heading — click to rename, saves on Return / Esc-to-revert / focus-loss / tap-outside via `AppState.renameTranscript`; on successful rename a "Renamed" capsule toast fades in at the top of the window for ~1.6 s), **Copy** button + **trash** delete button (confirmationDialog → closes the window after delete) + **X** close button top-right, attendee chips below header, scrollable timestamped segments below that. Speaker labels: **You** in accent color, **Others** in orange.
- **Attendee chips**: show the first 3 by default. If more, append a `+N more` capsule (accent-tinted) that toggles to "Show fewer" when clicked. State held in `TranscriptDetailView.@State showAllAttendees`.
- **Dictation pill** (push-to-talk overlay): borderless `NSPanel` (dark rounded pill, `.statusBar` level, `ignoresMouseEvents = true`) that appears just below the menu bar icon while the hotkey is held. Layout: small color-coded dot (red while listening, orange while transcribing) that **pulses** opacity 0.3↔1.0 every 50 ms, plus a label ("Listening…" → "Transcribing…"). Pre-sized for the longer label so the swap doesn't clip. Driven by `AppDelegate.observeDictation()` watching `state.$dictationPhase`.
- **"New" badge**: small green "New" capsule appears next to a freshly completed transcript in the popover list. Cleared when the user opens that transcript (via `AppState.markTranscriptSeen`). Tracked via `AppState.newTranscriptID: UUID?`.
- **Transcription-complete toast**: borderless `NSPanel` (dark rounded pill, `.statusBar` level, `ignoresMouseEvents = true`) fades in below the menu bar icon for ~3 s then fades out. Triggered in `AppDelegate.observePhase()` when phase transitions `.transcribing → .idle` with no error. No system notifications, no permissions needed.
- **Meeting countdown in menu bar**: `statusItem.button.title` shows first 2 words of the next upcoming meeting + countdown (`in 5m`, `in 2h`, `now`). Always appends `…` when the full title is longer than what's shown. Updates every 20 s via `menuBarTimer`. Hidden during recording/transcribing. Only shown for meetings within 6 hours.
- **Empty states**: helpful text that points to the actual fix (e.g. "If you do have meetings, make sure your Google calendar is enabled in Calendar.app's sidebar and Yappy has Calendar access in System Settings"), not generic copy.

## Open / active issues

As of the most recent session:

1. **System audio ("Others") capture — believed fixed 2026-06-01 (verify).** Two stacked bugs, both now fixed:
   - **(a) No audio buffers delivered.** The SCStream video config was a degenerate `2x2 @ 1 fps`, which let `startCapture()` succeed but never pumped audio. Fixed by `320x180 @ ~6 fps` + `queueDepth = 6`. The diagnostic log then showed `system audio: first .audio callback received` — delivery confirmed.
   - **(b) Buffer extraction failed.** With audio finally arriving, the log showed `system audio: pcmBuffer() returned nil` every time. Root cause: ScreenCaptureKit delivers **2-channel NON-INTERLEAVED Float32**, so the `AudioBufferList` needs one buffer per channel. The old `pcmBuffer(from:)` hand-rolled a single-buffer `AudioBufferList` and passed `bufferListSize = MemoryLayout<AudioBufferList>.size` → `CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer` failed with array-too-small, and even on success only copied channel 0. Fixed by replacing the whole extraction with `CMSampleBufferCopyPCMDataIntoAudioBufferList(_:at:frameCount:into:)`, which fills the correctly-shaped buffer list that `AVAudioPCMBuffer` already allocates for the format's channel count. Don't revert to the manual AudioBufferList approach.

   **Verify**: record with audio playing, then `cat ~/Library/Logs/Yappy/diagnostic.log` — the `stop():` line should now show `system=<non-zero> frames`, and the transcript should carry `Others` segments. If `system` is still 0, check whether `pcmBuffer() returned nil` reappears (extraction) or no `first .audio callback` line (delivery).
2. **Recording-start permission loop — believed resolved (verify).** Earlier the user hit a loop: clicks Start → Screen Recording prompt → Settings shows toggle already ON → still won't record. As of 2026-06-01 the diagnostic log shows clean `startMicCapture() ok` + `startSystemCapture() ok`, so the loop appears cleared once the user grants Screen Recording and relaunches. The per-step diagnostic logging + the -3801 vs other-error classifier remain in place. Re-open if it recurs.
3. **Bundle was renamed Yappy on top of an earlier MeetingScribe codebase** — all references migrated, but if you ever see `meetingscribe` lingering somewhere, it's a leftover.

## Known crashes and their fixes (don't reintroduce)

- **Double-installed mic tap on retry after a failed start.** `AVAudioEngine` asserts when `installTap` is called twice on the same bus. Fix: `AudioRecorder.start()` calls `tearDownAll()` at the top, and any throw inside the setup do/catch is followed by another `tearDownAll()` to restore a clean slate. Don't remove this defensive cleanup.
- **Whisper special tokens leaking into transcript.** Strip via regex `<\|[^|<>]*\|>` in `Transcriber.cleanWhisperText` before saving the segment.
- **`UNUserNotificationCenter` notifications silently suppressed.** macOS drops local notifications from an app that is currently the active process. Since Yappy is always running as a menu bar app, every `UNUserNotificationCenter.current().add(...)` call was silently discarded — even after adding `UNUserNotificationCenterDelegate` and returning `.banner` in `willPresent`. Fix: replaced entirely with a custom `NSPanel` toast (see *UI conventions — Transcription-complete toast*). Do not reintroduce `UserNotifications`.
- **WhisperKit model in `~/Documents/huggingface/...` triggered TCC failures on every rebuild.** macOS 14+ has a "Files & Folders" TCC gate on `~/Documents` that's keyed on the binary's cdhash. Ad-hoc signing produces a new cdhash every build, so `~/Documents` access silently revokes — surfaces as `"controlMeta.bin couldn't be removed because you don't have permission"` (and meeting transcription "Model not found"). Fix: `Transcriber` passes an explicit `downloadBase:` pointing at `~/Library/Application Support/Yappy/`, and a one-time `migrateModelIfNeeded` moves any preexisting model out of `~/Documents`. Do not remove the `downloadBase:` parameter or revert the migration.
- **AEC over-suppressed BOTH dictation and meeting recording.** `setVoiceProcessingEnabled(true)` makes Whisper see near-silent audio and emit "Blank audio" → empty transcripts. First found in dictation (fixed 2026-05-28 by not enabling it in `DictationService.start()`). It was left enabled in `AudioRecorder.startMicCapture()` on the assumption that meeting recording needed it for speaker leakage — but on 2026-06-01 it was caught silently emptying the "You" side of meeting transcripts too (a real 40-min meeting transcribed to 0 segments). Fix: do NOT enable voice processing in either flow. Leakage is handled downstream by the energy-envelope gate in `Transcriber.filterMicLeakage`. Do not re-add `setVoiceProcessingEnabled(true)` anywhere.
- **"Listening…" → "Transcribing…" label clipping.** The pill panel was sized to the initial label's intrinsicContentSize, but updating the text field's stringValue doesn't resize its frame, so the longer "Transcribing…" got truncated to "Transcribir". Fix: in `showDictationPanel`, compute label size off a probe `NSTextField` carrying the longest expected string ("Transcribing…"), use that width regardless of initial text.

## Maintenance protocol

When introducing a non-trivial change:

1. **Edit the relevant section above** — file layout, UI conventions, open issues, etc. Don't tack new info onto the bottom unless it doesn't fit elsewhere.
2. **Add an entry to *Recent change log* below** with the date and a one-line summary.
3. **If the change is user-visible, update README.md in the same commit.** User-visible = anything that affects setup, permissions, daily-use actions, troubleshooting, the model, or the limitations list. Internal-only changes (refactors, debugging hooks) don't need README.md edits.
4. Keep the doc concise: this is reference, not a journal. Trim entries that are no longer accurate.

If a change affects:
- New file or directory → update *Project layout*
- New permission, entitlement, or TCC behavior → update *Permissions and TCC quirks*
- New service, model, or data field → update the relevant *Stack and key decisions* row + the corresponding subsection
- New UI component or visual decision → update *UI conventions*
- A bug we explicitly fixed → add it to *Known crashes and their fixes*
- A bug we haven't fixed yet → add to *Open / active issues* with a clear next step

## Recent change log

- **2026-06-03** — Added a long-meeting fast model tier. Meetings longer than 30 min (`Transcriber.longRecordingThreshold`) now transcribe with `openai_whisper-large-v3_turbo` (~632 MB, ~5–8× faster, accuracy ≈ large-v3) via a lazily-loaded `turboPipeline`, released with `defer` immediately after the pass so only `large-v3` stays resident. Short meetings + dictation still use the resident `large-v3` (turbo, not a small model, was chosen specifically so the accented multi-speaker garbling that sank `base.en` doesn't return). First long meeting pays a one-time ~632 MB download; subsequent ones pay a ~5–15 s reload. Prompted by the 49-min meeting that took ~28 min to transcribe.
- **2026-06-03** — Added live transcription progress. `Transcriber.transcribe(recording:onProgress:)` reports `(currentWindow, totalWindows)` from WhisperKit's per-window `TranscriptionProgress.windowId`; `AppState.transcriptionProgress` (`TranscriptionProgressInfo`) drives a linear `ProgressView` + "window X of N (P%)" label in the popover and a live "Transcribing P%" menu-bar title (`AppDelegate.observeTranscriptionProgress`). Dictation is unaffected (no `onProgress`). Fixes the "is it stuck?" black box on long transcriptions. NOTE: streaming/chunked transcription *during* recording (the bigger Granola-style win) was explicitly left out of scope.
- **2026-06-01** — Documented the distributable/reviewer build: a universal (`arm64`+`x86_64`) ad-hoc-signed `Yappy.app` + `READ ME` text file, zipped to `~/Desktop/Yappy.zip`. Built per-arch + `lipo` (multi-arch `swift build` needs full Xcode's `xcbuild`, unavailable here). Read-only w.r.t. the installed app (temp-dir build, no reinstall/`tccutil`). See *Build / install / relaunch workflow → Distributable / reviewer build*.
- **2026-12-18** — Fixed dictation cleanup *replying* to the user instead of cleaning up their words (dictated questions/requests were being answered by the Foundation Models session). `DictationCleaner` now wraps the transcript in `<transcript>` tags with a "do not reply" prompt, tells the model the text is never addressed to it (with an example), uses greedy sampling, and rejects any output that doesn't look like an edit of the input (output >1.5× longer or <60% of its words reused from the transcript) — falling back to raw Whisper text and logging `cleaner output rejected` to `dictation.log`.
- **2026-06-01** — Switched all transcription from `openai_whisper-base.en` to `openai_whisper-large-v3` (single shared model, both meetings and dictation). `base.en` garbled a 20-min two-person Indian-English meeting AND misheard common words in dictation ("alt text"→"all text", "public"→"published") — diagnosed as model capacity, not capture (capture logs clean, large coherent stretches present). (Briefly tried a two-model split — base.en for dictation, large-v3 for meetings, with the meeting model released after each use — but the user wanted top accuracy for dictation too, so collapsed back to one resident `large-v3` preloaded at launch. Resident keeps push-to-talk responsive; on-demand loading of 1.5 GB would stall the first dictation 10–30 s.) Tradeoff: ~1.5 GB resident RAM while Yappy runs. First launch after install pays a one-time ~1.5 GB download. Secondary observation (not yet fixed): mic peak hit 1.1 (clipping) — input gain a touch hot.
- **2026-06-01** — Switched meeting transcription to a single, untagged pass over the mixed audio (at the user's request). Was: WhisperKit run twice (mic→"You", system→"Others") + merge/dedup — which mislabeled and duplicated speech on speakers (mic also captures the far end). Now: one WhisperKit pass on `mix.wav`, flat chronological transcript, `speaker == nil`. `TranscriptSegment.speaker` made optional (`Speaker?`) for backward-compatible display of old tagged transcripts; UI/plainText/markdown hide the label when nil. Deleted `mergeSegments`/`textsRoughlyMatch`. README "Features" updated.
- **2026-06-01** — Removed the energy-envelope speaker-leakage gate. With system audio finally working, it was dropping the user's real speech whenever the other side was louder (a 65 s test dropped 7 of 8 "You" segments — diagnosed via the new `transcribe():` stage log). Deleted `filterMicLeakage`/`energyEnvelope`/`averageRMS`; echo removal now relies solely on the `mergeSegments` text dedup. Also hardened `isWhisperHallucination` to drop any fully bracketed/parenthesized non-speech tag (`[ Silence ]`, `(wind blowing)`, etc.) structurally instead of by exact-string list.
- **2026-06-01** — Fixed system-audio ("Others") capture, which had NEVER worked (every `system.wav` was a 4 KB empty header). Two stacked bugs: (a) the degenerate `2x2 @ 1 fps` SCStream config never delivered audio buffers → changed to `320x180 @ ~6 fps` + `queueDepth = 6`; (b) `pcmBuffer(from:)` couldn't extract SC's 2-channel non-interleaved Float32 (single-buffer `AudioBufferList` failed array-too-small) → replaced with `CMSampleBufferCopyPCMDataIntoAudioBufferList`. Added one-time diagnostic markers in the `.audio` callback (`first .audio callback received` / `pcmBuffer nil` / `converter nil` / `convert nil`) that pinpointed both. See *Open / active issues #1*.
- **2026-06-01** — Fixed empty meeting transcripts. Removed `setVoiceProcessingEnabled(true)` (AEC) from `AudioRecorder.startMicCapture` — it was over-suppressing the captured mic to near-silence, so a real 40-min meeting transcribed to 0 segments. Same failure that broke dictation 2026-05-28; now neither flow uses AEC. Leakage is handled solely by the `Transcriber` energy gate. Also added mic/system frame-count diagnostics to `stop()` (logged to `diagnostic.log`) to chase the long-standing empty-`system.wav` issue, now logged as the top *Open / active issue*. Evidence: decrypted transcript store showed every transcript `Others=0`, and all 06-01 meetings `0 segments`.
- **2026-05-27** — Initial CLAUDE.md created. Captures everything through the disk-cutout menu bar icon design and the still-open recording-start diagnostic loop.
- **2026-05-27** — Added: transcribing-phase pulse animation, NSPanel toast on completion, meeting countdown in menu bar (first 2 words + `…` + timer), "New" badge on latest transcript, inline editable transcript title. Documented UNUserNotificationCenter suppression gotcha. Added full TCC-reset sequence to the build workflow.
- **2026-05-28** — AEC + speaker-leakage gate: enabled `setVoiceProcessingEnabled(true)` in `AudioRecorder.startMicCapture` and added an energy-envelope filter in `Transcriber` that drops mic segments whose system-stream energy was clearly higher (1.5× threshold). Reduces false "You" labels when the user isn't on headphones.
- **2026-05-28** — Transcript export: new `TranscriptsLibraryView` with multi-select + Select all + Export selected. Writes `<title>.md` to `~/Documents/Yappy Exports/` and reveals in Finder. Date-grouped (Today / Yesterday / full date headers).
- **2026-05-28** — Unified window + dictation: new `MainView` (sidebar with Meetings / Transcripts / Dictation) opened from a popover button. Added `Settings.swift` (KeyCombo + UserDefaults), `HotkeyManager.swift` (global+local NSEvent push-to-talk monitoring, requires Accessibility), `DictationService.swift` (mic-only short-form recorder), and `Transcriber.transcribeSingleStream` for non-speaker-tagged transcription. Default hotkey = right-option. Dictation text is ephemeral — single text box, no persistence.
- **2026-05-28** — Popover restructure: replaced inline "Recent transcripts" list with a *Go to* section (Transcripts + Dictation buttons that open the unified window deep-linked to the right tab via `MainWindowController.shared.section`). Removed the redundant standalone library window (`LibraryWindowManager`) — Transcripts tab in the unified window now hosts the full multi-select + Select all + Export-selected workflow.
- **2026-05-28** — WhisperKit model storage moved out of `~/Documents` into `~/Library/Application Support/Yappy/` to dodge macOS 14+ TCC on Documents. Added one-time `migrateModelIfNeeded` to `Transcriber` so existing downloads aren't lost. See *Known crashes*.
- **2026-05-28** — Whisper pipeline pre-warm at app launch (`Task.detached(priority: .utility) { await Transcriber.shared.preload() }` in `applicationDidFinishLaunching`) so the first dictation doesn't pay the cold-load cost.
- **2026-05-28** — Removed AEC from dictation (it was killing solo voice signal → "Blank audio" output). Added "blank audio" / "[blank_audio]" variants to the Whisper hallucination filter as a defense in depth.
- **2026-05-28** — System-wide paste: dictation result is pasted into the focused text field via save-pasteboard → set text → synthetic ⌘V (`CGEvent` at `cgAnnotatedSessionEventTap`) → restore-pasteboard pattern. New `Services/SystemPaste.swift`. The in-app `dictationText` still updates as a "last result" reference, but the primary destination is the focused field.
- **2026-05-28** — Floating dictation pill: borderless `NSPanel` near the menu bar with a pulsing color dot ("Listening…" red → "Transcribing…" orange) driven by `AppDelegate.observeDictation()`. Pre-sized to the longer label to avoid truncation on swap.
- **2026-05-28** — Dictation cleanup: new `Services/DictationCleaner.swift` runs the user's 5 rules (grammar/typos, fillers, paragraphs, preserve tone, punctuation) through Apple `FoundationModels.LanguageModelSession` on macOS 26+. Falls back to raw text if Apple Intelligence isn't enabled or the call fails.
- **2026-05-28** — Whisper model swapped to `openai_whisper-base.en` (English-only, ~145 MB, ~3× faster than `small.en`). Tried `small` (multilingual) briefly for Slovenian support but quality was poor; reverted to English-only fast model. Old `small`/`small.en` model dirs deleted to reclaim ~953 MB.
- **2026-05-28** — Attendee strip in `TranscriptDetailView` now shows first 3 chips by default with a `+N more` capsule that toggles to "Show fewer" when expanded.
- **2026-05-28** — Dictation history persisted: new `Models/Dictation.swift` + `Services/DictationStore.swift` (encrypted, AES-GCM, single blob at `Application Support/Yappy/Dictation/dictations.enc`, shares the existing transcript key). Replaced the single ephemeral `dictationText` with a `dictations: [Dictation]` array. `DictationTabView` rebuilt as a date-grouped, timestamped list with Copy + Delete per row.
- **2026-05-28** — Transcripts export flow tightened: browse-mode is the default (tap row to open, copy icon per row, no checkboxes). An **Export** button toggles into export-mode where checkboxes, Select all, Done, and the Export selected footer appear. Removes the always-visible checkbox UX that was the prior default.
- **2026-05-28** — Build workflow: `git commit` is now part of the standard rebuild sequence (see *Build / install / relaunch workflow*). Working iterations should land as a commit on `main` so `git checkout` is the canonical rollback path; no more ad-hoc `.swift.bak` snapshots.
- **2026-05-28** — App icon swapped to a black-on-yellow square mark (replaces the colored Bloomreach mark). All ten `AppIcon.iconset/` sizes regenerated via `sips`; `Resources/AppIcon.icns` recompiled with `iconutil`.
- **2026-05-28** — Dictation explicitly disabled during meeting recording. `AppState.startDictation` now sets `lastError` to a clear message ("Dictation is disabled during a meeting recording. Stop the current recording first.") instead of silently returning. `DictationTabView` shows an orange "Dictation paused — meeting recording in progress" banner with a `.help` tooltip whenever `state.phase != .idle`. Prevents the two flows from fighting over the mic and gives the user immediate feedback.
- **2026-05-28** — Permission error messages tightened: every permission-related error (Mic for both meeting + dictation, Screen Recording, Accessibility) now states which permission, where to grant (System Settings → Privacy & Security → ...), and explicitly whether **quit + relaunch** is needed (Screen Recording + Accessibility do; Mic does not). `DictationError.noAudioCaptured` also now hints at "hold for at least half a second" for the quick-tap edge case.
- **2026-05-29** — Dock-pinned-alias click now opens the unified window on Transcripts via `AppDelegate.applicationShouldHandleReopen`. Menu-bar icon still toggles the popover (unchanged).
- **2026-05-29** — Delete affordance for transcripts: trash icon on each row in `TranscriptsLibraryView` (browse mode) and a bordered trash button in the `TranscriptDetailView` header next to **Copy**. Both go through a `confirmationDialog` ("Delete \"<title>\"?" with destructive Delete + Cancel) → `AppState.deleteTranscript`; the detail-window variant also calls `onClose()` to dismiss the window after delete.
- **2026-05-29** — Transcript rename UX hardened: tap anywhere outside the title field commits the rename (outer `VStack` carries `.contentShape(Rectangle()) + .onTapGesture` that resigns `titleFocused`); Esc reverts to the saved title via `.onExitCommand`; on successful rename a SwiftUI "Renamed" capsule toast fades in at the top of the window for ~1.6 s. Local `savedTitle` mirrors the persisted title so the change-detection compares against the latest committed value, not the value captured at view init.
