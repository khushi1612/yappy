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

    private var pipeline: WhisperKit?
    /// English-only, ~145 MB, ~3× faster than small on Apple Silicon.
    /// Optimized for dictation: short single-speaker clips where speed
    /// matters more than nuance. Drops Slovenian + every other non-English
    /// language by design.
    private let modelName = "openai_whisper-base.en"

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

    func transcribe(recording: Recording) async throws -> Transcript {
        let kit = try await ensurePipeline()

        // Run mic and system transcriptions sequentially. WhisperKit serializes
        // internally on its own queue anyway, so parallelism doesn't help and
        // makes resource usage spikier.
        let rawMicSegments: [TranscriptSegment]
        let sysSegments: [TranscriptSegment]
        do {
            rawMicSegments = try await Self.runSegments(kit: kit, audioPath: recording.micURL.path, speaker: .you)
            sysSegments = try await Self.runSegments(kit: kit, audioPath: recording.systemURL.path, speaker: .others)
        } catch {
            throw TranscriberError.transcriptionFailed(error.localizedDescription)
        }

        // Drop mic segments where the system stream was clearly louder over the
        // same interval — that's speaker leakage the mic picked up, not the
        // user speaking. Voice-processing AEC handles most of this; this is
        // the safety net for what AEC misses.
        let micEnv = Self.energyEnvelope(audioPath: recording.micURL.path)
        let sysEnv = Self.energyEnvelope(audioPath: recording.systemURL.path)
        let micSegments = Self.filterMicLeakage(
            micSegments: rawMicSegments,
            micEnvelope: micEnv,
            sysEnvelope: sysEnv
        )

        let merged = Self.mergeSegments(micSegments + sysSegments)
        let title = recording.meetingTitle ?? Self.defaultTitle(at: recording.startedAt)
        return Transcript(
            title: title,
            createdAt: recording.startedAt,
            durationSeconds: recording.duration,
            segments: merged,
            attendees: recording.attendees,
            audioFilename: recording.mixURL.lastPathComponent
        )
    }

    /// Eagerly load the model so the first transcription/dictation isn't
    /// slowed by initial model load + ANE compile. Safe to call repeatedly —
    /// subsequent calls are no-ops once the pipeline is cached.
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

    private static func runSegments(kit: WhisperKit, audioPath: String, speaker: Speaker) async throws -> [TranscriptSegment] {
        let results = try await kit.transcribe(audioPath: audioPath)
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
        if text.count < 2 { return true }
        return false
    }

    /// Drop near-duplicate echoes between mic and system streams (the mic often
    /// picks up speaker-side audio when the user isn't on headphones).
    private static func mergeSegments(_ all: [TranscriptSegment]) -> [TranscriptSegment] {
        let sorted = all.sorted { $0.startSeconds < $1.startSeconds }
        var result: [TranscriptSegment] = []
        for seg in sorted {
            if let prev = result.last,
               prev.speaker != seg.speaker,
               abs(prev.startSeconds - seg.startSeconds) < 1.0,
               textsRoughlyMatch(prev.text, seg.text) {
                continue
            }
            result.append(seg)
        }
        return result
    }

    private static func textsRoughlyMatch(_ a: String, _ b: String) -> Bool {
        let ax = a.lowercased().filter { $0.isLetter || $0.isNumber }
        let bx = b.lowercased().filter { $0.isLetter || $0.isNumber }
        if ax.isEmpty || bx.isEmpty { return false }
        if ax.hasPrefix(bx) || bx.hasPrefix(ax) { return true }
        return false
    }

    /// One RMS sample per 100 ms of audio, streamed in 10 s chunks so a
    /// long meeting doesn't load the entire file into memory.
    private static func energyEnvelope(audioPath: String) -> [Float] {
        let url = URL(fileURLWithPath: audioPath)
        guard let file = try? AVAudioFile(forReading: url) else { return [] }
        let format = file.processingFormat
        let windowFrames = AVAudioFrameCount(format.sampleRate / 10)
        let chunkFrames = windowFrames * 100
        guard windowFrames > 0,
              let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkFrames) else {
            return []
        }
        var out: [Float] = []
        out.reserveCapacity(Int(file.length / Int64(windowFrames)) + 1)
        while file.framePosition < file.length {
            let want = AVAudioFrameCount(min(Int64(chunkFrames), file.length - file.framePosition))
            do { try file.read(into: buf, frameCount: want) }
            catch { break }
            guard let ptr = buf.floatChannelData?[0] else { break }
            let n = Int(buf.frameLength)
            var i = 0
            while i < n {
                let end = min(i + Int(windowFrames), n)
                var sumSq: Float = 0
                for j in i..<end { sumSq += ptr[j] * ptr[j] }
                let len = Float(end - i)
                out.append(len > 0 ? (sumSq / len).squareRoot() : 0)
                i += Int(windowFrames)
            }
        }
        return out
    }

    private static func averageRMS(envelope: [Float], startSeconds: Double, endSeconds: Double) -> Float {
        guard !envelope.isEmpty, endSeconds > startSeconds else { return 0 }
        let lo = max(0, Int(startSeconds * 10))
        let hi = min(envelope.count, Int((endSeconds * 10).rounded(.up)))
        guard lo < hi else { return 0 }
        var sum: Float = 0
        for i in lo..<hi { sum += envelope[i] }
        return sum / Float(hi - lo)
    }

    /// Threshold is generous (1.5×) — false-positives drop real user speech,
    /// which is worse than letting some leakage through. With AEC enabled in
    /// AudioRecorder the mic should rarely have higher energy than system
    /// during pure leakage anyway.
    private static func filterMicLeakage(
        micSegments: [TranscriptSegment],
        micEnvelope: [Float],
        sysEnvelope: [Float]
    ) -> [TranscriptSegment] {
        guard !sysEnvelope.isEmpty, !micEnvelope.isEmpty else { return micSegments }
        return micSegments.filter { seg in
            let micRMS = averageRMS(envelope: micEnvelope, startSeconds: seg.startSeconds, endSeconds: seg.endSeconds)
            let sysRMS = averageRMS(envelope: sysEnvelope, startSeconds: seg.startSeconds, endSeconds: seg.endSeconds)
            return sysRMS <= micRMS * 1.5
        }
    }

    private static func defaultTitle(at date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "MMM d 'at' h:mm a"
        return "Meeting on \(f.string(from: date))"
    }
}
