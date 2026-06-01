import SwiftUI

struct TranscriptDetailView: View {
    let transcript: Transcript
    let onClose: () -> Void
    @State private var copied = false
    @State private var editedTitle: String
    @State private var savedTitle: String
    @State private var showAllAttendees = false
    @State private var showRenamedToast = false
    @State private var confirmingDelete = false
    @FocusState private var titleFocused: Bool

    private static let attendeePreviewCount = 3

    init(transcript: Transcript, onClose: @escaping () -> Void) {
        self.transcript = transcript
        self.onClose = onClose
        self._editedTitle = State(initialValue: transcript.title)
        self._savedTitle = State(initialValue: transcript.title)
    }

    var body: some View {
        ZStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 0) {
                header
                Divider()
                if !transcript.attendees.isEmpty {
                    attendeeStrip
                    Divider()
                }
                segmentList
            }
            .contentShape(Rectangle())
            // Tapping anywhere outside the title field commits the rename.
            .onTapGesture { if titleFocused { titleFocused = false } }

            if showRenamedToast {
                renamedToast
                    .padding(.top, 12)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .frame(minWidth: 540, minHeight: 380)
        .onAppear { AppState.shared.markTranscriptSeen(transcript.id) }
        .confirmationDialog(
            "Delete \"\(savedTitle)\"?",
            isPresented: $confirmingDelete,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                AppState.shared.deleteTranscript(transcript)
                onClose()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently removes the transcript from Yappy. Exported Markdown files are not affected.")
        }
    }

    private var renamedToast: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
            Text("Renamed")
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.78), in: Capsule())
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                TextField("Untitled meeting", text: $editedTitle)
                    .font(.system(size: 17, weight: .semibold))
                    .textFieldStyle(.plain)
                    .focused($titleFocused)
                    .onSubmit { titleFocused = false }
                    .onExitCommand { editedTitle = savedTitle; titleFocused = false }
                    .onChange(of: titleFocused) { _, focused in
                        if !focused { saveTitle() }
                    }
                    .help("Click to rename. Press Return or click outside to save.")
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                copy()
            } label: {
                Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            Button {
                confirmingDelete = true
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 28, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .help("Delete transcript")
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help("Close")
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 14)
    }

    private var subtitle: String {
        let f = DateFormatter()
        f.dateFormat = "MMM d, yyyy 'at' h:mm a"
        let dur = Int(transcript.durationSeconds)
        let m = dur / 60, s = dur % 60
        return "\(f.string(from: transcript.createdAt)) • \(String(format: "%02d:%02d", m, s))"
    }

    // MARK: - Attendees

    private var attendeeStrip: some View {
        let total = transcript.attendees.count
        let limit = Self.attendeePreviewCount
        let visible: [String] = (showAllAttendees || total <= limit)
            ? transcript.attendees
            : Array(transcript.attendees.prefix(limit))
        let hiddenCount = total - visible.count

        return VStack(alignment: .leading, spacing: 6) {
            Text("Attendees")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .tracking(0.5)
            FlowLayout(spacing: 6) {
                ForEach(visible, id: \.self) { name in
                    Text(name)
                        .font(.system(size: 11))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.secondary.opacity(0.12), in: Capsule())
                }
                if total > limit {
                    Button {
                        showAllAttendees.toggle()
                    } label: {
                        Text(showAllAttendees ? "Show fewer" : "+\(hiddenCount) more")
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.18), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(showAllAttendees ? "Hide extra attendees" : "Show all \(total) attendees")
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    // MARK: - Segments

    private var segmentList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if transcript.segments.isEmpty {
                    Text("(empty transcript)")
                        .foregroundStyle(.secondary)
                        .padding(.top, 30)
                } else {
                    ForEach(transcript.segments) { seg in
                        SegmentRow(segment: seg)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func saveTitle() {
        let trimmed = editedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { editedTitle = savedTitle; return }
        guard trimmed != savedTitle else { return }
        AppState.shared.renameTranscript(id: transcript.id, title: trimmed)
        savedTitle = trimmed
        editedTitle = trimmed
        withAnimation(.easeInOut(duration: 0.2)) { showRenamedToast = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            withAnimation(.easeInOut(duration: 0.25)) { showRenamedToast = false }
        }
    }

    private func copy() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(transcript.plainText, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
    }
}

// MARK: - Segment row

private struct SegmentRow: View {
    let segment: TranscriptSegment

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(segment.formattedStart)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.tertiary)
                .frame(width: 56, alignment: .leading)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2) {
                if let speaker = segment.speaker {
                    Text(speaker.displayName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(speaker == .you ? Color.accentColor : Color.orange)
                }
                Text(segment.text)
                    .font(.system(size: 13))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Simple flow layout for attendee chips

private struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var rowWidth: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalHeight: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if rowWidth + size.width > maxWidth, rowWidth > 0 {
                totalHeight += rowHeight + spacing
                rowWidth = 0
                rowHeight = 0
            }
            rowWidth += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        totalHeight += rowHeight
        return CGSize(width: maxWidth.isFinite ? maxWidth : rowWidth, height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x: CGFloat = bounds.minX
        var y: CGFloat = bounds.minY
        var rowHeight: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            sub.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
