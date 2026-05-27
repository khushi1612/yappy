# Yappy

A tiny menu bar app for macOS that transcribes your meetings locally with Whisper. No cloud, no notes, no AI summaries — just one-click recording and a copyable English transcript.

Inspired by Granola, scoped down to the bits you actually wanted: a button, background recording, a transcript you can copy, and an upcoming-meetings list pulled from your Mac Calendar.

## What it does

- Lives in the menu bar (no Dock icon).
- One button to start / stop recording.
- Captures **system audio** (everyone on the Zoom / Meet / Teams call) **plus your microphone**, mixed into a single 16 kHz mono WAV.
- Transcribes locally on-device using [WhisperKit](https://github.com/argmaxinc/WhisperKit) with the `openai_whisper-small.en` model. The model auto-downloads on first use and runs on the Apple Neural Engine.
- Shows your next 12 hours of meetings (any event with a Zoom / Meet / Teams link in the title, location, URL, or notes) and lets you click **Join & record** to open the meeting and start capturing in one go.
- Saves transcripts to `~/Library/Application Support/Yappy/Transcripts/` and a one-click **Copy** in the detail window puts the English text on your clipboard.

> Note: the plan said `whisper.cpp`. WhisperKit is the modern Swift-native equivalent — same Whisper models running locally, same outcome, much cleaner integration.

## Requirements

- macOS 14 (Sonoma) or newer. Tested on macOS 26.4.
- Apple Silicon recommended. Intel works but transcription is slower.
- Xcode Command Line Tools. **Full Xcode is not required.**
- Homebrew is optional (only needed if you want the model pre-download script).
- About 600 MB of disk for the Whisper model on first run.

## Install and build

```sh
cd ~/Yappy
./build.sh
```

That:

1. runs `swift build -c release` (the first build pulls WhisperKit and takes 2–4 minutes);
2. assembles `Yappy.app/` next to `build.sh`;
3. ad-hoc codesigns the bundle so macOS will let it ask for permissions.

Then either:

```sh
open Yappy.app
```

…or move it to `/Applications` so you can launch it from Spotlight, Launchpad, or Finder like any other Mac app — no terminal needed:

```sh
cp -R ~/Yappy/Yappy.app /Applications/
open /Applications/Yappy.app
```

After that, ⌘+Space → type "Meeting" → hit return launches it. Drag the Finder icon to the Dock if you want one-click access. (Note: while running, Yappy lives in the menu bar, not the Dock — that's by design for a glanceable transcription tool.)

A microphone icon appears in your menu bar.

### Auto-launch at login (optional)

System Settings → General → Login Items & Extensions → click **+** → pick `Yappy.app`. It'll start in the menu bar every time you log in.

## First-run permissions

macOS will ask for three permissions, in this order. **Grant all three.**

1. **Microphone** — prompted the first time you click *Start recording*.
2. **Screen Recording** — also prompted on first record. macOS requires this even when you only want system audio. **You will need to relaunch Yappy after granting it** (System Settings → Privacy & Security → Screen Recording → toggle Yappy on, quit and reopen).
3. **Calendar (Full Access)** — prompted the first time you open the popover. If denied, the upcoming-meetings section will be empty but everything else still works.

If you ever miss a prompt or change your mind: System Settings → Privacy & Security has a panel for each.

## Daily use

- Click the menu bar icon → **Start recording**. Close the popover; recording continues in the background.
- The icon turns into a red record dot while recording.
- Click the icon again → **Stop recording**. The icon switches to a waveform while transcription runs (roughly 5× realtime on Apple Silicon, so a 10-minute call takes ~2 minutes).
- When done, the new transcript appears at the top of *Recent transcripts*. Click it to open a window with **Copy**.

### Connecting your Google Calendar

There is no in-app Google sign-in by design — Yappy never gets your Google credentials. Instead, it reads through macOS Calendar, which already knows how to talk to Google securely. If the *Upcoming meetings* section is empty, you almost certainly haven't connected your Google account to the Mac yet. One-time setup:

1. Open **System Settings** → **Internet Accounts** (on older macOS: System Preferences → Internet Accounts).
2. Click **Add Account…** → **Google**.
3. Sign in with your work / personal Google account in the browser sheet that appears.
4. When asked which apps to enable, **make sure "Calendars" is on** (Mail / Contacts / Notes are optional).
5. Open the macOS **Calendar** app once and confirm your Google events appear.
6. Back in Yappy, click the refresh icon next to *Upcoming meetings*. Events with a Zoom / Meet / Teams link in the title, location, URL, or notes will show up with a **Join & record** button.

If Calendar permission was denied: System Settings → Privacy & Security → Calendars → toggle Yappy on, then refresh again.

## File layout

```
~/Library/Application Support/Yappy/
├── Recordings/              # raw mix WAV — auto-deleted after transcription
├── Transcripts/
│   └── transcripts.enc      # AES-256-GCM ciphertext, key in your Keychain
└── Models/                  # WhisperKit caches CoreML models here
```

The `Recordings/` directory will normally be empty. A mix WAV only exists for the few seconds between "Stop recording" and the end of transcription, then it is deleted. If transcription fails, the WAV stays so you can retry — feel free to delete it manually.

## Privacy and encryption

Yappy is designed so that **only your logged-in user account on this Mac can read your transcripts.** Specifically:

- **No cloud transcription.** Audio is transcribed locally with WhisperKit. Nothing about the meeting content is sent over the network.
- **Encrypted at rest.** Transcripts are encrypted with AES-256-GCM. The 256-bit key is generated on first launch and stored in the **macOS Keychain** with `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`. On Apple Silicon, that key sits in the Secure Enclave; it never leaves this Mac, never syncs to iCloud, and other apps cannot read it without your login password.
- **Audio is wiped automatically.** The raw mic/system/mix WAV files are deleted as soon as transcription succeeds. Only the encrypted text remains.
- **Storage is hardened.** The `Transcripts/` and `Recordings/` directories are `chmod 700` (owner-only), excluded from Spotlight indexing (so transcripts never appear in search results), and excluded from Time Machine and iCloud backups (so they don't leave your machine in a backup).
- **The only network call** the app makes is the one-time WhisperKit model download from Hugging Face on first transcription. That request fetches a public model file; nothing about your meetings is sent.

### What this protects against

- Another local app trying to read transcripts off disk: ciphertext only, key is gatekept by Keychain ACL.
- A backup of this Mac being restored elsewhere: `transcripts.enc` is excluded from Time Machine and iCloud.
- Spotlight surfacing transcript text in search results: indexing is disabled for the directory.
- The Mac being stolen and powered off: FileVault (which you should have enabled) encrypts the whole disk including the Keychain.

### What this does **not** protect against

- An app you grant **Full Disk Access** to (e.g. backup software, some antivirus). Such an app could still read the ciphertext, but it cannot decrypt it without the Keychain key.
- A logged-in attacker on this Mac who knows your account password — they can unlock the Keychain like you can.
- Whatever sync the host of the Zoom/Meet/Teams meeting itself is doing on their side. We only control your local copy.

### Resetting the encryption key

If you ever want a clean start (or believe the key is compromised), delete the Keychain entry **and** the encrypted store:

```sh
security delete-generic-password -s com.local.yappy -a transcript-key-v1
rm -rf "$HOME/Library/Application Support/Yappy/Transcripts"
```

The next launch will create a fresh key and a fresh empty store. **Existing transcripts cannot be recovered after the key is deleted** — that's the whole point.

## Swapping the app icon

The current icon is a placeholder (red rounded square + mic glyph) generated by `Scripts/make-icon.swift`. To use your own:

- Easiest: replace the 10 PNGs inside `AppIcon.iconset/` with your own at the same filenames and pixel dimensions, then run `iconutil -c icns AppIcon.iconset -o Resources/AppIcon.icns && ./build.sh`.
- Or edit `Scripts/make-icon.swift` and re-run it.

If you bought a stock icon (123rf or similar), use the licensed source PNG and resize it to all 10 sizes — `sips` is built into macOS:

```sh
for s in 16 32 64 128 256 512 1024; do
    sips -z $s $s your-icon-1024.png --out AppIcon.iconset/icon_${s}x${s}.png
done
# then duplicate the @2x variants and run iconutil
```

A note on stock images: most stock-photo sites (123rf included) require a paid license before you can use the image. The watermarked preview is **not** licensed for redistribution, even bundled inside an app you only run yourself. Make sure you've purchased before substituting.

## Pre-downloading the Whisper model (optional)

WhisperKit downloads the model lazily on first transcription. If you'd rather warm it up before your first meeting:

```sh
./Scripts/download-model.sh
```

That git-clones the small.en CoreML bundle (~466 MB) into the cache directory.

## Limitations

- No real-time / streaming transcript — the text shows up after you stop. Whisper is run as a single batch pass for simplicity and accuracy.
- No speaker labels (who-said-what). Whisper alone doesn't do diarization.
- English only by design (the `small.en` model). Swap the model name in `Sources/Yappy/Services/Transcriber.swift` if you want multilingual.
- Ad-hoc signing means the app only runs on this Mac. Distributing to other machines would require a Developer ID.
- ScreenCaptureKit on macOS 26 occasionally needs a relaunch after the first Screen Recording grant. If recording fails silently, quit and reopen the app.

## Project layout

```
Yappy/
├── Package.swift
├── build.sh
├── Resources/
│   ├── Info.plist
│   └── Yappy.entitlements
├── Scripts/
│   └── download-model.sh
└── Sources/Yappy/
    ├── YappyApp.swift     # @main + NSStatusItem + popover lifecycle
    ├── AppState.swift             # observable state machine
    ├── Models/                    # Recording, Transcript, Meeting
    ├── Services/                  # AudioRecorder, Transcriber, CalendarService, TranscriptStore
    └── Views/                     # PopoverView, TranscriptDetailView, MeetingRow
```

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| Build hangs at "Computing version..." | First build only; WhisperKit's deps are large. Give it 5 min before worrying. |
| Recording starts but transcript is empty | Screen Recording was granted *after* this session — quit the app and relaunch. |
| Calendar list stays empty | Ensure your Google account is in the macOS Calendar app, then click the refresh arrow in the popover. |
| Transcription is very slow | The `small.en` model needs the Neural Engine. On Intel Macs, swap to `tiny.en` in `Transcriber.swift`. |
