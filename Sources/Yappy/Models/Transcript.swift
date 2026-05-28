import Foundation

enum Speaker: String, Codable, Hashable {
    case you = "You"
    case others = "Others"

    var displayName: String { rawValue }
}

struct TranscriptSegment: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    var startSeconds: Double
    var endSeconds: Double
    var speaker: Speaker
    var text: String

    var formattedStart: String {
        let total = Int(startSeconds.rounded())
        let h = total / 3_600
        let m = (total % 3_600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}

struct Transcript: Identifiable, Codable, Hashable {
    let id: UUID
    var title: String
    var createdAt: Date
    var durationSeconds: Double
    var segments: [TranscriptSegment]
    var attendees: [String]
    var audioFilename: String?

    init(
        id: UUID = UUID(),
        title: String,
        createdAt: Date = Date(),
        durationSeconds: Double,
        segments: [TranscriptSegment] = [],
        attendees: [String] = [],
        audioFilename: String? = nil
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.durationSeconds = durationSeconds
        self.segments = segments
        self.attendees = attendees
        self.audioFilename = audioFilename
    }

    /// Plain-text rendering used by the Copy button.
    var plainText: String {
        if segments.isEmpty { return "" }
        return segments
            .map { "[\($0.formattedStart)] \($0.speaker.displayName): \($0.text)" }
            .joined(separator: "\n")
    }

    /// Markdown rendering used by Export.
    var markdown: String {
        let dateFmt = DateFormatter()
        dateFmt.dateFormat = "MMM d, yyyy 'at' h:mm a"
        var out = "# \(title)\n\n"
        out += "**Date:** \(dateFmt.string(from: createdAt))  \n"
        out += "**Duration:** \(Int(durationSeconds.rounded()).mmSS)  \n"
        if !attendees.isEmpty {
            out += "**Attendees:** \(attendees.joined(separator: ", "))  \n"
        }
        out += "\n---\n\n"
        if segments.isEmpty {
            out += "_No transcript content._\n"
        } else {
            for seg in segments {
                out += "**\(seg.speaker.displayName)** _[\(seg.formattedStart)]_: \(seg.text)\n\n"
            }
        }
        return out
    }
}
