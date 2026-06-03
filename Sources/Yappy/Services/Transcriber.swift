import AVFoundation
import Foundation
import WhisperKit

enum TranscriberError: LocalizedError {
    case modelLoadFailed(String)
    case transcriptionFailed(String)

    var errorDescription: String? {
        switch self {
        case .modelLoadFailed(let m): return "Could not load the Whisper model: \(m)"
        case .transcriptionFailed(let m): return "Transcription failed: \(m)"
        }
    }
}

actor Transcriber {
    static let shared = Transcriber()

    /// One shared model — `large-v3` (~1.5 GB) — for BOTH meetings and
    /// dictation. The small `base.en` model misheard common words (e.g.
    /// "alt text" → "all text", "public" → "published") in dictation and
    /// produced garbled output on accented multi-speaker meetings. `large-v3`
    /// is far more accurate. It's preloaded at launch and kept resident so
    /// push-to-talk dictation stays responsive (loading 1.5 GB on demand would
    /// add a 10–30 s stall to the first dictation). The RAM cost (~1.5 GB
    /// resident while Yappy runs) is an accepted tradeoff for accuracy.
    private var pipeline: WhisperKit?
    private let modelName = "openai_whisper-large-v3"

    /// A second, faster model — `large-v3-turbo` (~632 MB) — used only for
    /// meetings longer than `longRecordingThreshold`. Turbo is ~5–8× faster
    /// than `large-v3` with accuracy very close to it (and, unlike `base.en`,
    /// it does NOT garble accented multi-speaker meetings — that's why the fast
    /// tier is turbo, not a small model). It is loaded lazily on the first long
    /// meeting and released immediately after that transcription, so only
    /// `large-v3` stays resident: long meetings are infrequent, and paying a
    /// ~5–15 s reload each time is negligible against the minutes saved.
    private var turboPipeline: WhisperKit?
    private let turboModelName = "openai_whisper-large-v3_turbo"

    /// Meetings longer than this transcribe with the faster turbo model.
    private let longRecordingThreshold: TimeInterval = 1800  // 30 minutes

    /// We deliberately keep the WhisperKit model under Application Support
    /// rather than the HubApi default of ~/Documents/huggingface, because
    /// macOS 14+ TCC silently revokes ~/Documents access whenever the
    /// binary's cdhash changes. With ad-hoc signing, every rebuild
    /// triggers that, which manifests as model-load failures with phrasing
    /// like "couldn't be removed because you don't have permission".
    private let downloadBase: URL = {
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Yappy", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private init() {}

    /// Loads the shared model. First call downloads ~1.5 GB into `downloadBase`,
    /// so it can take a while on a fresh install — that's a one-time cost;
    /// afterwards it loads from the local cache and is kept resident.
    private func ensurePipeline() async throws -> WhisperKit {
        if let pipeline { return pipeline }
        Self.migrateModelIfNeeded(downloadBase: downloadBase)
        do {
            let kit = try await WhisperKit(model: modelName, downloadBase: downloadBase)
            pipeline = kit
            return kit
        } catch {
            throw TranscriberError.modelLoadFailed(error.localizedDescription)
        }
    }

    /// Loads the faster turbo model for long meetings. Same `downloadBase` as
    /// the main model (TCC-safe path); the first long meeting pays a one-time
    /// ~632 MB download. Deliberately NOT preloaded — it's loaded on demand and
    /// released right after use (see `transcribe(recording:onProgress:)`).
    private func ensureTurboPipeline() async throws -> WhisperKit {
        if let turboPipeline { return turboPipeline }
        do {
            let kit = try await WhisperKit(model: turboModelName, downloadBase: downloadBase)
            turboPipeline = kit
            return kit
        } catch {
            throw TranscriberError.modelLoadFailed(error.localizedDescription)
        }
    }

    /// One-time migration: move the existing WhisperKit model out of
    /// ~/Documents/huggingface into our App Support folder so subsequent
    /// rebuilds keep working without TCC re-prompts. Best-effort — if the
    /// move fails (no TCC grant for ~/Documents on this cdhash, source
    /// missing, etc.), WhisperKit will just redownload to the new path.
    private static func migrateModelIfNeeded(downloadBase: URL) {
        let fm = FileManager.default
        let oldRoot = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("huggingface", isDirectory: true)
        let modelSubpath = "models/argmaxinc/whisperkit-coreml/openai_whisper-small.en"
        let cacheSubpath = "models/argmaxinc/whisperkit-coreml/.cache/huggingface/download/openai_whisper-small.en"

        let oldModelDir = oldRoot.appendingPathComponent(modelSubpath, isDirectory: true)
        let newModelDir = downloadBase.appendingPathComponent(modelSubpath, isDirectory: true)
        let oldCacheDir = oldRoot.appendingPathComponent(cacheSubpath, isDirectory: true)
        let newCacheDir = downloadBase.appendingPathComponent(cacheSubpath, isDirectory: true)

        // Already migrated.
        if fm.fileExists(atPath: newModelDir.appendingPathComponent("config.json").path) { return }
        // Nothing to migrate.
        if !fm.fileExists(atPath: oldModelDir.appendingPathComponent("config.json").path) { return }

        try? fm.createDirectory(at: newModelDir.deletingLastPathComponent(), withIntermediateDirectories: true)
        do { try fm.moveItem(at: oldModelDir, to: newModelDir) }
        catch { return /* migration failed; WhisperKit will redownload */ }

        if fm.fileExists(atPath: oldCacheDir.path) {
            try? fm.createDirectory(at: newCacheDir.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.moveItem(at: oldCacheDir, to: newCacheDir)
        }
    }

    /// Transcribes a meeting recording. `onProgress` is called as WhisperKit
    /// advances through the audio, reporting `(currentWindow, totalWindows)`
    /// where a window is one 30-second slice — drives the popover + menu-bar
    /// progress display. Long meetings (> `longRecordingThreshold`) use the
    /// faster turbo model; everything else uses the resident `large-v3`.
    func transcribe(recording: Recording, onProgress: (@Sendable (Int, Int) -> Void)? = nil) async throws -> Transcript {
        let useTurbo = recording.duration > longRecordingThreshold
        let kit = useTurbo ? try await ensureTurboPipeline() : try await ensurePipeline()
        // Free the ~632 MB turbo model once this long-meeting pass finishes, so
        // only large-v3 stays resident between transcriptions.
        defer { if useTurbo { turboPipeline = nil } }

        // Whisper works in fixed 30-second windows; total windows lets the
        // callback report "window X of N" and a percentage.
        let totalWindows = max(1, Int((recording.duration / 30.0).rounded(.up)))
        AudioRecorder.debugLog("transcribe(): model=\(useTurbo ? turboModelName : modelName) duration=\(Int(recording.duration))s windows=\(totalWindows)")

        // Single, untagged pass over the MIXED mic+system track. Transcribing
        // the mix once — rather than mic and system separately and merging by
        // speaker — is both simpler and far more reliable. Two-stream tagging
        // mislabeled speech and duplicated it (on speakers the mic also picks
        // up the far-end audio, so the same words were transcribed twice, then
        // fragmented across "You"/"Others"). One pass over the mix captures
        // everyone's words once, in order, with no speaker guessing.
        let segments: [TranscriptSegment]
        do {
            segments = try await Self.runSegments(
                kit: kit,
                audioPath: recording.mixURL.path,
                speaker: nil,
                totalWindows: totalWindows,
                onProgress: onProgress
            )
        } catch {
            throw TranscriberError.transcriptionFailed(error.localizedDescription)
        }

        let ordered = segments.sorted { $0.startSeconds < $1.startSeconds }
        AudioRecorder.debugLog("transcribe(): mix segments=\(ordered.count)")
        let title = recording.meetingTitle ?? Self.defaultTitle(at: recording.startedAt)
        return Transcript(
            title: title,
            createdAt: recording.startedAt,
            durationSeconds: recording.duration,
            segments: ordered,
            attendees: recording.attendees,
            audioFilename: recording.mixURL.lastPathComponent
        )
    }

    /// Eagerly load the shared model at launch so the first dictation/meeting
    /// isn't slowed by model load + ANE compile. On a fresh install this also
    /// kicks off the one-time ~1.5 GB download. Runs on a background task from
    /// AppState, so it doesn't block launch. Safe to call repeatedly.
    func preload() async {
        _ = try? await ensurePipeline()
    }

    /// Single-stream transcription used by Dictation. No speaker tagging.
    func transcribeSingleStream(audioPath: String) async throws -> String {
        let kit = try await ensurePipeline()
        do {
            let segments = try await Self.runSegments(kit: kit, audioPath: audioPath, speaker: .you)
            return segments.map(\.text).joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            throw TranscriberError.transcriptionFailed(error.localizedDescription)
        }
    }

    private static let specialTokenRegex: NSRegularExpression = {
        // Matches Whisper's <|...|> special tokens: <|startoftranscript|>,
        // <|en|>, <|notimestamps|>, <|0.00|>, <|endoftext|>, etc.
        try! NSRegularExpression(pattern: #"<\|[^|<>]*\|>"#, options: [])
    }()

    private static func cleanWhisperText(_ raw: String) -> String {
        let range = NSRange(raw.startIndex..., in: raw)
        let stripped = specialTokenRegex.stringByReplacingMatches(
            in: raw, options: [], range: range, withTemplate: ""
        )
        // Collapse the runs of whitespace that token removal can leave behind.
        return stripped
            .replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func runSegments(
        kit: WhisperKit,
        audioPath: String,
        speaker: Speaker?,
        totalWindows: Int = 1,
        onProgress: (@Sendable (Int, Int) -> Void)? = nil
    ) async throws -> [TranscriptSegment] {
        let results: [TranscriptionResult] = try await kit.transcribe(audioPath: audioPath, callback: { progress in
            // windowId is 0-based and advances one 30-second window at a time.
            onProgress?(min(totalWindows, progress.windowId + 1), totalWindows)
            return nil  // nil/true = keep going
        })
        var out: [TranscriptSegment] = []
        for r in results {
            for seg in r.segments {
                let text = cleanWhisperText(seg.text)
                if text.isEmpty { continue }
                if Self.isWhisperHallucination(text) { continue }
                out.append(TranscriptSegment(
                    startSeconds: Double(seg.start),
                    endSeconds: Double(seg.end),
                    speaker: speaker,
                    text: text
                ))
            }
        }
        return out
    }

    /// Whisper sometimes emits canned filler text on near-silent input
    /// ("Thanks for watching!", a lone "you", music tags). Drop those so they
    /// don't clutter the transcript.
    private static func isWhisperHallucination(_ text: String) -> Bool {
        let lower = text.lowercased()
        let known: Set<String> = [
            "you", "thanks", "thank you", "thanks for watching",
            "thanks for watching!", "[music]", "[silence]", "[applause]",
            "(music)", "(silence)", "♪", ".",
            "blank audio", "[blank_audio]", "[blank audio]", "blank_audio"
        ]
        if known.contains(lower) { return true }
        // Any segment that is entirely a bracketed/parenthesized non-speech
        // annotation — "[ Silence ]", "[BLANK_AUDIO]", "(wind blowing)", etc.
        // Whisper emits these on non-speech audio; spacing/casing varies, so
        // match structurally rather than listing every variant.
        let trimmed = lower.trimmingCharacters(in: .whitespaces)
        if (trimmed.hasPrefix("[") && trimmed.hasSuffix("]")) ||
           (trimmed.hasPrefix("(") && trimmed.hasSuffix(")")) {
            return true
        }
        if text.count < 2 { return true }
        return false
    }

    private static func defaultTitle(at date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "MMM d 'at' h:mm a"
        return "Meeting on \(f.string(from: date))"
    }
}
