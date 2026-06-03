# Yappy

A native macOS menu-bar app that transcribes your meetings locally and gives you a global push-to-talk dictation hotkey. No cloud, no AI summaries — capture audio, transcribe on-device, store encrypted.

Inspired by Granola, deliberately scoped down.

---

## What it does

- Lives in the menu bar. Click the icon to open the popover.
- Shows the next upcoming meeting with a live countdown right in the menu bar (e.g. *Design sync… in 12m*).
- One button to start / stop recording. Close the popover and it keeps recording in the background.
- Captures **system audio** (everyone on the call) and **your microphone** simultaneously, then mixes them into one track.
- Transcribes entirely on-device using [WhisperKit](https://github.com/argmaxinc/WhisperKit) on the Apple Neural Engine, with the high-accuracy `large-v3` model (~1.5 GB, downloaded once on first launch) for both meetings and dictation — so accented, multi-speaker, and jargon-heavy speech comes out clean.
- Produces one **flat, timestamped transcript** of the whole conversation — everyone's words, in order, with no speaker labels. (One transcription of the mixed audio proved far more reliable than guessing who said what, which mislabeled and duplicated speech.)
- Reads upcoming meetings from macOS Calendar (which syncs your Google / Outlook account). Shows a **Join & record** button that opens the meeting URL and starts recording in one click.
- **Push-to-talk dictation.** Hold a configurable hotkey anywhere on your Mac (default = right-Option) → speak → release. The cleaned-up text is pasted into whatever text field has focus and saved to your dictation history. Cleanup runs through Apple's on-device Foundation Models on macOS 26+ (grammar, fillers, paragraphs, tone, punctuation).
- **Unified window** with three tabs: Meetings, Transcripts, Dictation. Open it from the popover's *Go to* buttons, or — if you've pinned a Yappy alias to your Dock — by clicking the Dock icon (lands on the Transcripts tab).
- **Export.** Multi-select transcripts and export them as Markdown files to `~/Documents/Yappy Exports/`.
- **Edit and delete.** Rename a transcript inline (tap outside or press Return to save — a *Renamed* toast confirms). Delete a transcript or a dictation entry from a row trash icon or the transcript-window header.
- All transcripts and dictation history are AES-256-GCM encrypted on disk.

---

## Requirements

- **macOS 14 (Sonoma) or newer.** Tested on macOS 26.4. Foundation-Models-based dictation cleanup needs macOS 26+; older versions fall back to the raw Whisper text.
- **Apple Silicon recommended.** Intel works but transcription is significantly slower.
- **Xcode Command Line Tools** — full Xcode is not required.
  ```sh
  xcode-select --install
  ```
- About **150 MB of free disk** for the WhisperKit model (auto-downloaded on first transcription, stored under `~/Library/Application Support/Yappy/`).

---

## Getting started (first time from git)

### 1. Clone the repo

```sh
git clone https://github.com/<username>/Yappy.git ~/Yappy
cd ~/Yappy
```

### 2. Build the app

```sh
./build.sh
```

The first build fetches WhisperKit and its dependencies — allow **2–4 minutes**. Subsequent builds are incremental and take under 30 seconds.

`build.sh` produces `Yappy.app` in the project root.

### 3. Install and launch

```sh
cp -R Yappy.app /Applications/
open /Applications/Yappy.app
```

A menu bar icon appears. You're ready.

> **Optional — launch at login:** System Settings → General → Login Items → click **+** → select `Yappy.app`.
>
> **Optional — pin to Dock:** Yappy doesn't show in the Dock by default (it's a menu-bar app), but you can drag `/Applications/Yappy.app` into the Dock manually. Clicking the Dock icon while Yappy is already running opens the unified window on the Transcripts tab.

---

## Permissions setup (important — read before clicking Start)

Yappy needs four permissions to work fully.

| Permission | What it's for | When asked | Relaunch needed? |
|---|---|---|---|
| **Microphone** | Recording your voice (meetings + dictation) | First time you click Start recording or hold the dictation hotkey | No |
| **Screen Recording** | Capturing system audio from the call | First time you click Start recording | **Yes** |
| **Calendar** | Reading upcoming meetings from macOS Calendar | First time you open the popover | No |
| **Accessibility** | Detecting the dictation hotkey when Yappy isn't focused | First time you hold the hotkey | **Yes** |
| **File storage** | Saving encrypted transcripts and temporary audio to `~/Library/Application Support/Yappy/` | Never — handled automatically | No |

---

### Microphone

Granted the first time you click **Start recording** or hold the dictation hotkey. Click Allow in the system prompt. No relaunch needed.

### Screen Recording (system audio)

Also prompted on first record. **Yappy does not record your screen or save any video.** It only captures audio.

The reason this permission appears is that the only macOS API for capturing system audio — what other people say on a call — is ScreenCaptureKit. Apple gates that entire API behind the Screen Recording permission, even when you only use the audio part of it.

**After granting Screen Recording you must quit and relaunch Yappy.** The permission only takes effect in a new process. Steps:

1. Click **Start recording** — macOS prompts for Screen Recording.
2. Go to **System Settings → Privacy & Security → Screen Recording** and toggle Yappy on.
3. **Quit Yappy** (popover → Quit, or `killall Yappy` in a terminal).
4. **Reopen** `Yappy.app`.
5. Click **Start recording** again — it should work now.

### Calendar (Full Access)

Prompted the first time you open the popover. If you skip it, the *Today's meetings* section stays empty but everything else works. Grant it at any time from **System Settings → Privacy & Security → Calendars**.

### Accessibility (dictation hotkey)

Prompted the first time you hold the dictation hotkey. Yappy uses a global `NSEvent` monitor so the hotkey works even when Yappy isn't the focused app. Like Screen Recording, **you must quit and relaunch after granting** for the new process to see the permission. Grant from **System Settings → Privacy & Security → Accessibility** and toggle Yappy on.

### File storage (no prompt required)

Yappy automatically creates and manages its own storage folder at `~/Library/Application Support/Yappy/`. macOS allows apps to write to their own Application Support directory without asking. Your transcripts, the encryption key, dictation history, and any temporary audio files all live here.

---

## If you get stuck in a permission loop

Every time Yappy is rebuilt and reinstalled, macOS invalidates the previous permission grants (because ad-hoc signing produces a new binary hash each time). The symptom: you go to System Settings, Yappy already appears toggled on, but it keeps prompting. The fix is to wipe the permissions and re-grant from scratch:

```sh
killall Yappy 2>/dev/null
tccutil reset ScreenCapture com.local.yappy
tccutil reset Microphone com.local.yappy
tccutil reset Accessibility com.local.yappy
open /Applications/Yappy.app
```

Then follow the permissions steps above again.

---

## Connecting your Google Calendar

Yappy reads through macOS Calendar — there is no in-app Google sign-in and Yappy never sees your Google password.

1. **System Settings → Internet Accounts → Add Account → Google.**
2. Sign in and make sure **Calendars** is toggled on.
3. Open the macOS **Calendar** app once to confirm your events sync.
4. Back in Yappy, click the refresh icon (↺) next to *Today's meetings*.

Events with a Zoom, Google Meet, or Microsoft Teams link in the title, location, URL, or notes field will show a **Join & record** button. All other events show a plain **Record** button. Past meetings stay in the list with the row dimmed and the button disabled.

---

## Daily use

### Meeting recording

| What you want | How |
| --- | --- |
| Start recording | Menu bar icon → **Start recording** |
| Stop and transcribe | Menu bar icon → **Stop recording** |
| Browse transcripts | Menu bar icon → **Go to → Transcripts** (or click the Dock-pinned icon) |
| Open a transcript | Click any row in the Transcripts tab |
| Copy a transcript | Copy icon on any row, or in the detail window |
| Rename a transcript | Open the detail window → click the title → type → press Return *or* click outside (a "Renamed" toast confirms) |
| Delete a transcript | Trash icon on any row, or trash button in the detail window — confirmation dialog before delete |
| Export transcripts | Transcripts tab → **Export** → tick rows → **Export selected**. Markdown files land in `~/Documents/Yappy Exports/` |
| Join a meeting and record | **Join & record** next to an upcoming meeting |

While transcribing, the menu bar icon pulses. When done, a small toast appears below the icon confirming completion.

### Dictation

| What you want | How |
| --- | --- |
| Dictate into any text field | Hold the configured hotkey (default = right-Option) → speak → release |
| Change the hotkey | Unified window → **Dictation** tab → **Set shortcut** |
| See dictation history | Unified window → **Dictation** tab |
| Copy or delete a past dictation | Copy / trash icons on each row |

A floating pill near the menu bar icon shows the live state — *Listening…* (red dot) while you hold the hotkey, *Transcribing…* (orange dot) while it processes. Hold for at least half a second; quick taps capture no audio.

> Dictation is paused while a meeting recording is in progress (the two flows would fight over the microphone). The Dictation tab shows an orange banner whenever this is the case.

---

## Privacy and encryption

Everything stays on your Mac.

- **No cloud transcription.** Audio is processed entirely on-device by WhisperKit.
- **Encrypted at rest.** Transcripts and dictation history are encrypted with AES-256-GCM (CryptoKit). The 256-bit key is stored in a file at `~/Library/Application Support/Yappy/Transcripts/.key.bin` (mode 600, excluded from backups). Dictation reuses the same key.
- **Audio wiped automatically.** The raw mic, system, and mix WAV files are deleted as soon as transcription succeeds. Dictation WAVs are deleted immediately after each clip is transcribed. Only the encrypted text remains.
- **Storage hardened.** `Transcripts/`, `Recordings/`, and `Dictation/` directories are `chmod 700`, excluded from Spotlight, Time Machine, and iCloud.
- **On-device cleanup.** Dictation post-processing runs through Apple's `FoundationModels.LanguageModelSession` on macOS 26+. No network call.
- **One network call ever.** The only outbound request is the one-time WhisperKit model download from Hugging Face on first transcription. Nothing about your meetings leaves the device.

### Reset everything

To wipe all transcripts, dictation history, and the encryption key:

```sh
rm -rf "$HOME/Library/Application Support/Yappy/Transcripts"
rm -rf "$HOME/Library/Application Support/Yappy/Dictation"
```

The next launch generates a new encryption key and empty stores. Deleted data cannot be recovered.

---

## Troubleshooting

| Symptom | Fix |
|---|---|
| Build hangs at "Computing version…" | First build only — WhisperKit's deps are large. Give it 5 minutes. |
| Recording starts but transcript is empty | Screen Recording was granted after this session started. Quit and relaunch Yappy. |
| Permission prompt loops even though toggle is ON | Run the `tccutil reset` commands in the *Permission loop* section above. |
| Calendar list is empty | Make sure your Google account is connected in System Settings → Internet Accounts and that Calendar access is granted. Click the ↺ refresh icon. |
| Dictation hotkey does nothing | Grant Accessibility (System Settings → Privacy & Security → Accessibility), then **quit and relaunch Yappy**. Tail `~/Library/Logs/Yappy/hotkey.log` to see what events the monitor is receiving. |
| Dictation produces no text | Hold the hotkey for at least half a second while speaking. Quick taps capture no usable audio and the result is silently discarded. |
| Transcription is very slow | `large-v3` is large and accurate but heavier; it runs on the Apple Neural Engine. While it works, Yappy shows live progress ("Transcribing 42%" in the menu bar, "window X of N" in the popover) so you can see it's moving. Meetings longer than 30 minutes automatically use a faster model (`large-v3-turbo`) to cut the wait; short meetings and dictation keep `large-v3` for maximum accuracy. The first long meeting downloads the turbo model (~632 MB) once. |
| Menu bar icon is very faint | The icon is a template image; it renders white on dark menu bars and black on light ones — this is correct behavior. |

Diagnostic logs live at `~/Library/Logs/Yappy/`:

- `diagnostic.log` — meeting-recording start/stop
- `hotkey.log` — every NSEvent the dictation hotkey monitor sees
- `dictation.log` — dictation start/stop, audio file size, Whisper output

---

## Project layout

```
Yappy/
├── Package.swift                  # SPM manifest — WhisperKit dependency
├── Package.resolved               # Locked dependency versions
├── build.sh                       # Build + assemble + ad-hoc codesign
├── install.sh                     # Copy to /Applications + launch
├── Resources/
│   ├── Info.plist                 # Bundle metadata + permission strings
│   ├── Yappy.entitlements         # Mic, calendar, network, file access
│   ├── AppIcon.icns               # Finder / Dock / Spotlight icon
│   └── MenuBarIcon.png            # Menu bar template icon (disk-cutout style)
├── AppIcon.iconset/               # 10-size PNG source for AppIcon.icns
├── Scripts/
│   ├── make-menubar-icon.swift    # Generates MenuBarIcon.png from source PNG
│   ├── make-icon.swift            # Generates placeholder app icon
│   ├── download-model.sh          # Optional: pre-download WhisperKit model
│   └── diagnose-calendar.swift    # Standalone EventKit dump tool
└── Sources/Yappy/
    ├── YappyApp.swift             # @main, NSStatusItem, popover, dictation pill,
    │                              # meeting countdown, Dock-reopen handler
    ├── AppState.swift             # Observable state — phases, transcripts,
    │                              # dictations, meetings, hotkey
    ├── Models/                    # Recording, Transcript, Meeting, Dictation
    ├── Services/
    │   ├── AudioRecorder.swift    # Mic + ScreenCaptureKit system audio
    │   ├── Transcriber.swift      # WhisperKit wrapper, speaker tagging
    │   ├── CalendarService.swift  # EventKit + Zoom/Meet/Teams URL detection
    │   ├── TranscriptStore.swift  # Encrypted single-file transcript store
    │   ├── DictationService.swift # Mic-only push-to-talk recorder
    │   ├── DictationCleaner.swift # Foundation-Models cleanup pass
    │   ├── DictationStore.swift   # Encrypted dictation history
    │   ├── HotkeyManager.swift    # Global+local NSEvent push-to-talk monitor
    │   ├── Settings.swift         # KeyCombo + UserDefaults
    │   ├── SystemPaste.swift      # Save → set → ⌘V → restore pasteboard
    │   ├── EncryptionService.swift # AES-256-GCM, file-based key
    │   ├── StorageHardening.swift # chmod 700, no-Spotlight, no-backup markers
    │   ├── TranscriptWindowManager.swift # One NSWindow per transcript
    │   └── ...
    └── Views/
        ├── PopoverView.swift              # Menu bar dropdown
        ├── MeetingRow.swift               # One row per upcoming meeting
        ├── MainView.swift                 # Unified window (Meetings/Transcripts/Dictation)
        ├── MeetingsTabView.swift          # Meetings list pane
        ├── TranscriptsLibraryView.swift   # Transcripts pane (browse + export modes)
        ├── TranscriptDetailView.swift     # Per-transcript detail window
        ├── DictationTabView.swift         # Dictation history pane
        └── HotkeyRecorderView.swift       # Modal sheet to bind a new hotkey
```

---

## Limitations

- **No real-time transcript** — meeting text appears after you stop recording. Whisper runs as a single batch pass, with a live progress percentage shown in the menu bar and popover while it works.
- **No speaker labels** — the transcript is one flat, timestamped stream of everything said. Yappy mixes your mic and the call audio and transcribes once, so it captures everyone's words but doesn't attribute them to individual speakers.
- **Transcription takes a couple of seconds** — `large-v3` is large and accurate but not instant; expect a short pause after you stop recording or release the dictation key.
- **Dictation cleanup needs macOS 26+** — Foundation Models is required. On older systems, dictation still works but you get the raw Whisper output.
- **Ad-hoc signed** — runs on the machine it was built on. Distributing to other Macs without code changes requires an Apple Developer ID ($99/year). See the permission loop section for the rebuild-and-reset dance this causes.
