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
    private let modelName = "openai_whisper-small.en"

    private init() {}

    private func ensurePipeline() async throws -> WhisperKit {
        if let pipeline { return pipeline }
        do {
            let kit = try await WhisperKit(model: modelName)
            pipeline = kit
            return kit
        } catch {
            throw TranscriberError.modelLoadFailed(error.localizedDescription)
        }
    }

    func transcribe(recording: Recording) async throws -> Transcript {
        let kit = try await ensurePipeline()

        // Run mic and system transcriptions sequentially. WhisperKit serializes
        // internally on its own queue anyway, so parallelism doesn't help and
        // makes resource usage spikier.
        let micSegments: [TranscriptSegment]
        let sysSegments: [TranscriptSegment]
        do {
            micSegments = try await Self.runSegments(kit: kit, audioPath: recording.micURL.path, speaker: .you)
            sysSegments = try await Self.runSegments(kit: kit, audioPath: recording.systemURL.path, speaker: .others)
        } catch {
            throw TranscriberError.transcriptionFailed(error.localizedDescription)
        }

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
            "(music)", "(silence)", "♪", "."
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

    private static func defaultTitle(at date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "MMM d 'at' h:mm a"
        return "Meeting on \(f.string(from: date))"
    }
}
