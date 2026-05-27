import SwiftUI

struct MeetingRow: View {
    let meeting: Meeting
    let onJoin: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Image(systemName: platformIcon)
                        .foregroundStyle(.secondary)
                    Text(meeting.title)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                }
                Text(timeLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: onJoin) {
                Text(buttonLabel)
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .tint(buttonTint)
            .disabled(meeting.isPast)
        }
        .padding(.vertical, 4)
        .opacity(meeting.isPast ? 0.55 : 1.0)
    }

    private var buttonLabel: String {
        if meeting.isPast { return "Ended" }
        // No join URL → just start a recording (the user is on the call some other way).
        if meeting.joinURL == nil { return "Record" }
        return "Join & record"
    }

    private var buttonTint: Color {
        if meeting.isPast { return .gray }
        if meeting.isHappeningNow { return .red }
        return .accentColor
    }

    private var platformIcon: String {
        switch meeting.platform {
        case .zoom: return "video.fill"
        case .meet: return "video.fill"
        case .teams: return "video.fill"
        case .other: return "calendar"
        }
    }

    private var timeLabel: String {
        let f = DateFormatter()
        f.dateFormat = "h:mm a"
        let start = f.string(from: meeting.startsAt)
        let end = f.string(from: meeting.endsAt)
        if meeting.isHappeningNow {
            return "Now • ends \(end)"
        }
        if meeting.isPast {
            return "Ended \(end)"
        }
        if Calendar.current.isDateInToday(meeting.startsAt) {
            return "Today \(start) – \(end)"
        }
        let day = DateFormatter()
        day.dateFormat = "EEE"
        return "\(day.string(from: meeting.startsAt)) \(start)"
    }
}
