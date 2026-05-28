import AppKit
import SwiftUI

struct TranscriptsLibraryView: View {
    @ObservedObject var state: AppState = .shared
    @State private var selected: Set<UUID> = []
    @State private var lastExportCount: Int?

    private var allSelected: Bool {
        !state.transcripts.isEmpty && selected.count == state.transcripts.count
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            list
            Divider()
            footer
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("Transcripts")
                .font(.system(size: 15, weight: .semibold))
            Spacer()
            Button(allSelected ? "Deselect all" : "Select all") {
                if allSelected {
                    selected.removeAll()
                } else {
                    selected = Set(state.transcripts.map(\.id))
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(state.transcripts.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var list: some View {
        if state.transcripts.isEmpty {
            VStack {
                Spacer()
                Text("Nothing recorded yet.")
                    .foregroundStyle(.secondary)
                Spacer()
            }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(groupedTranscripts, id: \.date) { group in
                        sectionHeader(group.label)
                        ForEach(group.items) { t in
                            row(for: t)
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

    private var groupedTranscripts: [(date: Date, label: String, items: [Transcript])] {
        let cal = Calendar.current
        let groups = Dictionary(grouping: state.transcripts) { cal.startOfDay(for: $0.createdAt) }
        return groups
            .map { (day, items) in
                (date: day,
                 label: Self.headerLabel(for: day),
                 items: items.sorted { $0.createdAt > $1.createdAt })
            }
            .sorted { $0.date > $1.date }
    }

    private static func headerLabel(for date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "Today" }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        let f = DateFormatter()
        f.dateFormat = "EEEE, MMM d, yyyy"
        return f.string(from: date)
    }

    private func row(for t: Transcript) -> some View {
        let isOn = Binding<Bool>(
            get: { selected.contains(t.id) },
            set: { newValue in
                if newValue { selected.insert(t.id) } else { selected.remove(t.id) }
            }
        )
        return HStack(spacing: 10) {
            Toggle("", isOn: isOn)
                .toggleStyle(.checkbox)
                .labelsHidden()
            VStack(alignment: .leading, spacing: 2) {
                Text(t.title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Text(subtitle(t))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open") {
                state.markTranscriptSeen(t.id)
                TranscriptWindowManager.shared.open(t)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture {
            isOn.wrappedValue.toggle()
        }
    }

    private var footer: some View {
        HStack {
            if let n = lastExportCount {
                Text("Exported \(n) file\(n == 1 ? "" : "s") to ~/Documents/Yappy Exports")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                Text("\(selected.count) selected")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Export selected") {
                let n = state.exportTranscripts(ids: selected)
                lastExportCount = n
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .disabled(selected.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func subtitle(_ t: Transcript) -> String {
        let f = DateFormatter()
        f.dateFormat = "MMM d, h:mm a"
        let date = f.string(from: t.createdAt)
        let dur = Int(t.durationSeconds.rounded()).mmSS
        return "\(date) · \(dur)"
    }
}
