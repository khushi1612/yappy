import AppKit
import SwiftUI

struct TranscriptsLibraryView: View {
    @ObservedObject var state: AppState = .shared
    @State private var exportMode = false
    @State private var selected: Set<UUID> = []
    @State private var lastExportCount: Int?
    @State private var copiedID: UUID?
    @State private var pendingDelete: Transcript?

    private var allSelected: Bool {
        !state.transcripts.isEmpty && selected.count == state.transcripts.count
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            list
            if exportMode {
                Divider()
                exportFooter
            }
        }
        .confirmationDialog(
            pendingDelete.map { "Delete \"\($0.title)\"?" } ?? "Delete transcript?",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let t = pendingDelete { state.deleteTranscript(t) }
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("This permanently removes the transcript from Yappy. Exported Markdown files are not affected.")
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            Text("Transcripts")
                .font(.system(size: 15, weight: .semibold))
            Spacer()
            if exportMode {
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

                Button("Done") {
                    exitExportMode()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else {
                Button {
                    exportMode = true
                    selected = []
                    lastExportCount = nil
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(state.transcripts.isEmpty)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - List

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

    // MARK: - Row

    private func row(for t: Transcript) -> some View {
        let isOn = Binding<Bool>(
            get: { selected.contains(t.id) },
            set: { newValue in
                if newValue { selected.insert(t.id) } else { selected.remove(t.id) }
            }
        )
        return HStack(spacing: 10) {
            if exportMode {
                Toggle("", isOn: isOn)
                    .toggleStyle(.checkbox)
                    .labelsHidden()
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(t.title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Text(subtitle(t))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !exportMode {
                Button {
                    state.copyTranscript(t)
                    copiedID = t.id
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                        if copiedID == t.id { copiedID = nil }
                    }
                } label: {
                    Image(systemName: copiedID == t.id ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 12))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Copy transcript text")

                Button {
                    pendingDelete = t
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Delete transcript")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture {
            if exportMode {
                isOn.wrappedValue.toggle()
            } else {
                state.markTranscriptSeen(t.id)
                TranscriptWindowManager.shared.open(t)
            }
        }
    }

    // MARK: - Footer

    private var exportFooter: some View {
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

    private func exitExportMode() {
        exportMode = false
        selected = []
        lastExportCount = nil
    }

    private func subtitle(_ t: Transcript) -> String {
        let f = DateFormatter()
        f.dateFormat = "MMM d, h:mm a"
        let date = f.string(from: t.createdAt)
        let dur = Int(t.durationSeconds.rounded()).mmSS
        return "\(date) · \(dur)"
    }
}
