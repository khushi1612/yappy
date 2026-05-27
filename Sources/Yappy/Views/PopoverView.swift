import SwiftUI

struct PopoverView: View {
    @ObservedObject var state: AppState = .shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let err = state.lastError {
                errorBanner(err)
            }
            recordSection
            Divider()
            meetingsSection
            Divider()
            transcriptsSection
        }
        .padding(14)
        .frame(width: 360)
        .onAppear { state.refreshMeetings() }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.system(size: 13))
                .padding(.top, 2)
            Text(message)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                state.dismissError()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .padding(10)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.orange.opacity(0.35), lineWidth: 1)
        )
    }

    private var recordSection: some View {
        VStack(spacing: 6) {
            Button(action: { state.toggleRecording() }) {
                HStack(spacing: 8) {
                    Image(systemName: buttonIcon)
                    Text(buttonLabel)
                        .font(.system(size: 14, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .tint(buttonTint)
            .disabled(state.phase == .transcribing)

            Text(statusLabel)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    private var buttonLabel: String {
        switch state.phase {
        case .idle: return "Start recording"
        case .recording: return "Stop recording"
        case .transcribing: return "Transcribing…"
        }
    }

    private var buttonIcon: String {
        switch state.phase {
        case .idle: return "mic.circle.fill"
        case .recording: return "stop.circle.fill"
        case .transcribing: return "waveform"
        }
    }

    private var buttonTint: Color {
        switch state.phase {
        case .idle: return .accentColor
        case .recording: return .red
        case .transcribing: return .gray
        }
    }

    private var statusLabel: String {
        switch state.phase {
        case .idle: return "Click to capture meeting audio."
        case .recording: return "Recording — \(state.elapsedSeconds.mmSS)"
        case .transcribing: return "Transcribing locally with Whisper…"
        }
    }

    private var meetingsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Today's meetings")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    state.refreshMeetings()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            if state.meetings.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("No meetings in the next 12 hours.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Text("If you do have meetings, make sure your Google calendar is enabled in Calendar.app's sidebar and Yappy has Calendar access in System Settings → Privacy & Security.")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(state.meetings) { meeting in
                            MeetingRow(meeting: meeting) {
                                state.joinAndRecord(meeting)
                            }
                        }
                    }
                }
                .frame(maxHeight: 220)
            }
        }
    }

    private var transcriptsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Recent transcripts")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    openTranscriptsFolder()
                } label: {
                    Label("Open folder", systemImage: "folder")
                        .font(.system(size: 10))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Open transcripts folder in Finder")
            }
            if state.transcripts.isEmpty {
                Text("Nothing recorded yet.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(state.transcripts) { t in
                            Button {
                                state.markTranscriptSeen(t.id)
                                TranscriptWindowManager.shared.open(t)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 1) {
                                        HStack(spacing: 5) {
                                            Text(t.title)
                                                .font(.system(size: 12, weight: .medium))
                                                .lineLimit(1)
                                            if t.id == state.newTranscriptID {
                                                Text("New")
                                                    .font(.system(size: 9, weight: .semibold))
                                                    .foregroundStyle(.white)
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 2)
                                                    .background(Color.green, in: Capsule())
                                            }
                                        }
                                        Text(transcriptSubtitle(t))
                                            .font(.system(size: 10))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button {
                                        state.copyTranscript(t)
                                    } label: {
                                        Image(systemName: "doc.on.doc")
                                            .font(.system(size: 11))
                                    }
                                    .buttonStyle(.plain)
                                    .help("Copy transcript")
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .padding(.vertical, 3)
                        }
                    }
                }
                .frame(maxHeight: 180)
            }
            HStack {
                Spacer()
                Button {
                    NSApp.terminate(nil)
                } label: {
                    Text("Quit")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .tint(.red)
                .help("Quit Yappy")
                .padding(.top, 6)
            }
        }
    }

    private func openTranscriptsFolder() {
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Yappy/Transcripts")
        NSWorkspace.shared.open(dir)
    }

    private func transcriptSubtitle(_ t: Transcript) -> String {
        let f = DateFormatter()
        f.dateFormat = "MMM d, h:mm a"
        let dur = Int(t.durationSeconds)
        return "\(f.string(from: t.createdAt)) • \(dur.mmSS)"
    }
}
