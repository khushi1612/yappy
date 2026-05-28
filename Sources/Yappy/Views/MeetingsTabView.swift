import SwiftUI

struct MeetingsTabView: View {
    @ObservedObject var state: AppState = .shared

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Today's meetings")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button {
                    state.refreshMeetings()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Refresh meetings")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            if state.meetings.isEmpty {
                VStack(spacing: 6) {
                    Spacer()
                    Text("No meetings on the calendar.")
                        .foregroundStyle(.secondary)
                    Text("Make sure your Google calendar is enabled in Calendar.app and Yappy has Calendar access in System Settings.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                    Spacer()
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(state.meetings) { meeting in
                            MeetingRow(meeting: meeting) {
                                state.joinAndRecord(meeting)
                            }
                            .padding(.horizontal, 16)
                            Divider()
                        }
                    }
                }
            }
        }
    }
}
