import Foundation

struct Recording: Identifiable, Hashable {
    let id: UUID
    let micURL: URL
    let systemURL: URL
    let mixURL: URL
    let startedAt: Date
    var endedAt: Date?
    var meetingTitle: String?
    var attendees: [String]

    var duration: TimeInterval {
        guard let endedAt else { return Date().timeIntervalSince(startedAt) }
        return endedAt.timeIntervalSince(startedAt)
    }

    init(
        id: UUID = UUID(),
        micURL: URL,
        systemURL: URL,
        mixURL: URL,
        startedAt: Date = Date(),
        meetingTitle: String? = nil,
        attendees: [String] = []
    ) {
        self.id = id
        self.micURL = micURL
        self.systemURL = systemURL
        self.mixURL = mixURL
        self.startedAt = startedAt
        self.meetingTitle = meetingTitle
        self.attendees = attendees
    }
}
