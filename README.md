# Yappy

A native macOS menu-bar app that transcribes your meetings locally using Whisper. No cloud, no AI summaries — one button to record, a speaker-tagged transcript you can copy, and an upcoming-meetings list pulled straight from your Mac Calendar.

Inspired by Granola, deliberately scoped down: capture audio, transcribe on-device, store encrypted, done.

---

## What it does

- Lives in the menu bar — no Dock icon.
- Shows the next upcoming meeting and a live countdown right in the menu bar (e.g. *Design sync… in 12m*).
- One button to start / stop recording. Close the popover and it keeps recording in the background.
- Captures **system audio** (everyone on the call) and **your microphone** simultaneously.
- Transcribes entirely on-device using [WhisperKit](https://github.com/argmaxinc/WhisperKit) with the `openai_whisper-small.en` model — runs on the Apple Neural Engine, no GPU needed.
- Tags each segment as **You** (your mic) or **Others** (system audio) for basic speaker separation.
- Reads upcoming meetings from macOS Calendar (which syncs your Google / Outlook account). Shows a **Join & record** button that opens the meeting URL and starts recording in one click.
- Stores all transcripts AES-256-GCM encrypted on disk.
- Transcripts are editable — you can rename any transcript title directly in the detail window.

---

## Requirements

- **macOS 14 (Sonoma) or newer.** Tested on macOS 26.4 (Tahoe).
- **Apple Silicon recommended.** Intel works but transcription is significantly slower.
- **Xcode Command Line Tools** — full Xcode is not required.
  ```sh
  xcode-select --install
  ```
- About **600 MB of free disk** for the WhisperKit model (auto-downloaded on first transcription).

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

---

## Permissions setup (important — read before clicking Start)

Yappy needs four permissions to work fully. Here's a quick summary, followed by step-by-step instructions for each.

| Permission | What it's for | When asked | Relaunch needed? |
|---|---|---|---|
| **Microphone** | Recording your voice | First time you click Start recording | No |
| **Screen Recording** | Capturing system audio from the call | First time you click Start recording | **Yes** |
| **Calendar** | Reading upcoming meetings from macOS Calendar | First time you open the popover | No |
| **File storage** | Saving encrypted transcripts and temporary audio to `~/Library/Application Support/Yappy/` | Never — no prompt, handled automatically | No |

---

### Microphone

Granted the first time you click **Start recording**. Click Allow in the system prompt. No relaunch needed.

### Screen Recording (system audio)

Also prompted on first record. **Yappy does not record your screen or save any video.** It only captures audio.

The reason this permission appears is that the only macOS API for capturing system audio — what other people say on a call — is ScreenCaptureKit. Apple gates that entire API behind the Screen Recording permission, even when you only use the audio part of it. Yappy requests a 1×1 pixel video stream (the minimum required to start the session) and immediately discards it. Only the audio is kept.

**After granting Screen Recording you must quit and relaunch Yappy.** The permission only takes effect in a new process. Steps:

1. Click **Start recording** — macOS prompts for Screen Recording.
2. Go to **System Settings → Privacy & Security → Screen Recording** and toggle Yappy on.
3. **Quit Yappy** (click the menu bar icon → Quit, or ⌘Q).
4. **Reopen** `Yappy.app`.
5. Click **Start recording** again — it should work now.

### Calendar (Full Access)

Prompted the first time you open the popover. If you skip it, the *Today's meetings* section stays empty but everything else works. Grant it at any time from **System Settings → Privacy & Security → Calendars**.

### File storage (no prompt required)

Yappy automatically creates and manages its own storage folder at `~/Library/Application Support/Yappy/`. No permission prompt is shown — macOS allows apps to write to their own Application Support directory without asking. Your transcripts, the encryption key, and any temporary audio files all live here.

---

## If you get stuck in a permission loop

Every time Yappy is rebuilt and reinstalled, macOS invalidates the previous permission grants (because ad-hoc signing produces a new binary hash each time). The symptom: you go to System Settings, Yappy already appears toggled on, but it keeps prompting. The fix is to wipe the permissions and re-grant from scratch:

```sh
killall Yappy 2>/dev/null
tccutil reset ScreenCapture com.local.yappy
tccutil reset Microphone com.local.yappy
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

Events with a Zoom, Google Meet, or Microsoft Teams link in the title, location, URL, or notes field will show a **Join & record** button. All other events show a plain **Record** button.

---

## Daily use

| What you want | How |
| --- | --- |
| Start recording | Click the menu bar icon → **Start recording** |
| Stop and transcribe | Click the icon → **Stop recording** |
| See a transcript | Click the icon → click any row under *Recent transcripts* |
| Copy a transcript to clipboard | Click the copy icon on any row, or open the detail view → **Copy** |
| Rename a transcript | Open the detail view → click the title and type a new name → press Return |
| Join a meeting and record | Click **Join & record** next to an upcoming meeting |
| Delete a transcript | Open the detail view → right-click in the title area (not yet implemented) |

While transcribing, the menu bar icon pulses. When done, a small toast appears below the icon confirming completion.

---

## Privacy and encryption

Everything stays on your Mac.

- **No cloud transcription.** Audio is processed entirely on-device by WhisperKit.
- **Encrypted at rest.** Transcripts are encrypted with AES-256-GCM (CryptoKit). The 256-bit key is stored in a file at `~/Library/Application Support/Yappy/Transcripts/.key.bin` (mode 600, excluded from backups).
- **Audio wiped automatically.** The raw mic, system, and mix WAV files are deleted as soon as transcription succeeds. Only the encrypted text remains.
- **Storage hardened.** `Transcripts/` and `Recordings/` directories are `chmod 700`, excluded from Spotlight, Time Machine, and iCloud.
- **One network call.** The only outbound request is the one-time WhisperKit model download from Hugging Face on first transcription. Nothing about your meetings leaves the device.

### Reset everything

To wipe all transcripts and start fresh:

```sh
rm -rf "$HOME/Library/Application Support/Yappy/Transcripts"
```

The next launch generates a new encryption key and an empty store. Deleted transcripts cannot be recovered.

---

## Troubleshooting

| Symptom | Fix |
|---|---|
| Build hangs at "Computing version…" | First build only — WhisperKit's deps are large. Give it 5 minutes. |
| Recording starts but transcript is empty | Screen Recording was granted after this session started. Quit and relaunch Yappy. |
| Permission prompt loops even though toggle is ON | Run the `tccutil reset` commands in the *Permission loop* section above. |
| Calendar list is empty | Make sure your Google account is connected in System Settings → Internet Accounts and that Calendar access is granted. Click the ↺ refresh icon. |
| Transcription is very slow | `small.en` needs the Apple Neural Engine. On Intel, change the model name to `openai_whisper-tiny.en` in `Sources/Yappy/Services/Transcriber.swift`. |
| Menu bar icon is very faint | The icon is a template image; it renders white on dark menu bars and black on light ones — this is correct behavior. |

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
│   └── download-model.sh         # Optional: pre-download WhisperKit model
└── Sources/Yappy/
    ├── YappyApp.swift             # @main, NSStatusItem, popover, meeting countdown
    ├── AppState.swift             # Observable state — phase, transcripts, meetings
    ├── Models/                    # Recording, Transcript, Meeting structs
    ├── Services/                  # AudioRecorder, Transcriber, CalendarService,
    │                              # TranscriptStore, EncryptionService, StorageHardening
    └── Views/                     # PopoverView, TranscriptDetailView, MeetingRow
```

---

## Limitations

- **No real-time transcript** — text appears after you stop recording. Whisper runs as a single batch pass.
- **Basic speaker separation only** — segments are tagged as *You* (your mic) or *Others* (system audio). Two remote speakers are both labeled *Others*. True per-speaker diarization is not supported.
- **English only** — uses the `small.en` model. Swap to a multilingual model in `Transcriber.swift` for other languages.
- **Ad-hoc signed** — runs on the machine it was built on. Distributing to other Macs without code changes requires an Apple Developer ID ($99/year). See the permission loop section for the rebuild-and-reset dance this causes.
