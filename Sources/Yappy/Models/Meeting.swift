import Foundation

enum MeetingPlatform: String, Hashable {
    case zoom
    case meet
    case teams
    case other

    var displayName: String {
        switch self {
        case .zoom: return "Zoom"
        case .meet: return "Google Meet"
        case .teams: return "Teams"
        case .other: return "Meeting"
        }
    }
}

struct Meeting: Identifiable, Hashable {
    let id: String
    let title: String
    let startsAt: Date
    let endsAt: Date
    let joinURL: URL?
    let platform: MeetingPlatform
    let attendees: [String]

    var isHappeningNow: Bool {
        let now = Date()
        return now >= startsAt && now <= endsAt
    }

    var isPast: Bool { endsAt < Date() }

    var startsSoon: Bool {
        let delta = startsAt.timeIntervalSinceNow
        return delta >= -300 && delta <= 600
    }
}
