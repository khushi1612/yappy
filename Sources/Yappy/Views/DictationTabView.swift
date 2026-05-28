import SwiftUI

struct DictationTabView: View {
    @ObservedObject var state: AppState = .shared
    @State private var showingHotkeySheet = false
    @State private var copiedID: UUID?

    var body: some View {
        VStack(spacing: 0) {
            if state.phase != .idle {
                disabledBanner
            }
            header
            Divider()
            list
        }
        .sheet(isPresented: $showingHotkeySheet) {
            HotkeyRecorderView(
                onSave: { combo in
                    state.updateDictationHotkey(combo)
                    showingHotkeySheet = false
                },
                onCancel: { showingHotkeySheet = false }
            )
        }
    }

    private var disabledBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "pause.circle.fill")
                .foregroundStyle(.orange)
            Text("Dictation paused — meeting recording in progress")
                .font(.system(size: 12, weight: .medium))
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.12))
        .help("Dictation is disabled while a meeting is recording so the two streams don't fight over the microphone. Stop the current recording from the menu bar to re-enable dictation.")
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("Dictation")
                .font(.system(size: 15, weight: .semibold))
            phaseBadge
            Spacer()
            HStack(spacing: 6) {
                Text("Hold")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(state.dictationHotkey.displayName)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color(nsColor: .controlBackgroundColor), in: Capsule())
                Button("Set shortcut") {
                    showingHotkeySheet = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var phaseBadge: some View {
        switch state.dictationPhase {
        case .idle:
            EmptyView()
        case .recording:
            Label("Recording…", systemImage: "record.circle.fill")
                .labelStyle(.titleAndIcon)
                .foregroundStyle(.red)
                .font(.system(size: 11, weight: .medium))
        case .transcribing:
            Label("Transcribing…", systemImage: "waveform")
                .labelStyle(.titleAndIcon)
                .foregroundStyle(.orange)
                .font(.system(size: 11, weight: .medium))
        }
    }

    @ViewBuilder
    private var list: some View {
        if state.dictations.isEmpty {
            VStack(spacing: 6) {
                Spacer()
                Text("No dictations yet.")
                    .foregroundStyle(.secondary)
                Text("Hold \(state.dictationHotkey.displayName) anywhere on your Mac to dictate. Each clip lands here with a timestamp.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(grouped, id: \.date) { group in
                        sectionHeader(group.label)
                        ForEach(group.items) { d in
                            row(for: d)
                            Divider()
                        }
                    }
                }
            }
        }
    }

    private func sectionHeader(_ label: String) -> some View {
        Text(label)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .windowBackgroundColor))
    }

    private func row(for d: Dictation) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(timeLabel(d.createdAt))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    state.copyDictation(d)
                    copiedID = d.id
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                        if copiedID == d.id { copiedID = nil }
                    }
                } label: {
                    Image(systemName: copiedID == d.id ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 12))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Copy text")

                Button {
                    state.deleteDictation(d)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Delete")
            }
            Text(d.text)
                .font(.system(size: 13))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var grouped: [(date: Date, label: String, items: [Dictation])] {
        let cal = Calendar.current
        let groups = Dictionary(grouping: state.dictations) { cal.startOfDay(for: $0.createdAt) }
        return groups
            .map { (day, items) in
                (date: day,
                 label: Self.dayLabel(for: day),
                 items: items.sorted { $0.createdAt > $1.createdAt })
            }
            .sorted { $0.date > $1.date }
    }

    private static func dayLabel(for date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "Today" }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        let f = DateFormatter()
        f.dateFormat = "EEEE, MMM d, yyyy"
        return f.string(from: date)
    }

    private func timeLabel(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "h:mm a"
        return f.string(from: date)
    }
}
