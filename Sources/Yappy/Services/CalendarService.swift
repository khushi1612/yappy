import EventKit
import Foundation

enum CalendarError: LocalizedError {
    case accessDenied

    var errorDescription: String? {
        switch self {
        case .accessDenied: return "Calendar access denied. Enable it in System Settings → Privacy & Security → Calendars."
        }
    }
}

final class CalendarService {
    static let shared = CalendarService()

    private let store = EKEventStore()

    private static let zoomRegex = try! NSRegularExpression(
        pattern: #"https://[\w.-]*zoom\.us/(?:j|my|w)/[^\s>"']+"#,
        options: [.caseInsensitive]
    )
    private static let meetRegex = try! NSRegularExpression(
        pattern: #"https://meet\.google\.com/[a-zA-Z0-9-]+"#,
        options: [.caseInsensitive]
    )
    private static let teamsRegex = try! NSRegularExpression(
        pattern: #"https://teams\.microsoft\.com/l/meetup-join/[^\s>"']+"#,
        options: [.caseInsensitive]
    )

    func requestAccess() async throws {
        let status = EKEventStore.authorizationStatus(for: .event)
        switch status {
        case .fullAccess:
            return
        case .denied, .restricted:
            throw CalendarError.accessDenied
        case .notDetermined, .writeOnly, .authorized:
            let granted: Bool
            if #available(macOS 14.0, *) {
                granted = (try? await store.requestFullAccessToEvents()) ?? false
            } else {
                granted = await withCheckedContinuation { cont in
                    store.requestAccess(to: .event) { ok, _ in cont.resume(returning: ok) }
                }
            }
            if !granted { throw CalendarError.accessDenied }
        @unknown default:
            throw CalendarError.accessDenied
        }
    }

    /// Returns events within `windowHours` from now that have a detectable join URL.
    func upcomingMeetings(windowHours: Double = 12) async throws -> [Meeting] {
        try await requestAccess()
        let now = Date()
        let start = Calendar.current.startOfDay(for: now)
        let end = now.addingTimeInterval(windowHours * 3_600)
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        let events = store.events(matching: predicate)

        var result: [Meeting] = []
        result.reserveCapacity(events.count)
        for event in events {
            // Skip all-day events — usually holidays, birthdays, OOO blocks.
            if event.isAllDay { continue }
            let detected = Self.detectJoinURL(in: event)
            let id = event.eventIdentifier ?? UUID().uuidString
            let attendees = (event.attendees ?? [])
                .compactMap { participant -> String? in
                    if let n = participant.name, !n.isEmpty { return n }
                    let raw = participant.url.absoluteString
                    return raw.hasPrefix("mailto:") ? String(raw.dropFirst("mailto:".count)) : raw
                }
            let meeting = Meeting(
                id: id,
                title: event.title ?? "Untitled",
                startsAt: event.startDate,
                endsAt: event.endDate ?? event.startDate.addingTimeInterval(1_800),
                joinURL: detected?.url,
                platform: detected?.platform ?? .other,
                attendees: attendees
            )
            result.append(meeting)
        }
        // Upcoming (now & later) first in chronological order, past meetings
        // appended after — most-recently-ended at the top of the past block.
        let upcoming = result.filter { !$0.isPast }.sorted { $0.startsAt < $1.startsAt }
        let past = result.filter { $0.isPast }.sorted { $0.endsAt > $1.endsAt }
        return upcoming + past
    }

    private static func detectJoinURL(in event: EKEvent) -> (url: URL, platform: MeetingPlatform)? {
        let candidates: [String] = [
            event.url?.absoluteString,
            event.location,
            event.notes
        ].compactMap { $0 }

        for source in candidates {
            if let url = firstMatch(in: source, regex: meetRegex) { return (url, .meet) }
            if let url = firstMatch(in: source, regex: zoomRegex) { return (url, .zoom) }
            if let url = firstMatch(in: source, regex: teamsRegex) { return (url, .teams) }
        }
        if let url = event.url, ["zoom.us", "meet.google.com", "teams.microsoft.com"].contains(where: { url.absoluteString.contains($0) }) {
            let platform: MeetingPlatform =
                url.absoluteString.contains("zoom") ? .zoom :
                url.absoluteString.contains("meet.google.com") ? .meet :
                url.absoluteString.contains("teams") ? .teams : .other
            return (url, platform)
        }
        return nil
    }

    private static func firstMatch(in text: String, regex: NSRegularExpression) -> URL? {
        let range = NSRange(text.startIndex..., in: text)
        guard let m = regex.firstMatch(in: text, options: [], range: range),
              let r = Range(m.range, in: text) else { return nil }
        return URL(string: String(text[r]))
    }
}
