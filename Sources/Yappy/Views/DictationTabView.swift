import SwiftUI

struct DictationTabView: View {
    @ObservedObject var state: AppState = .shared
    @State private var showingHotkeySheet = false
    @State private var copied = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            editorArea
            Divider()
            footer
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

    private var editorArea: some View {
        TextEditor(text: $state.dictationText)
            .font(.system(size: 13))
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topLeading) {
                if state.dictationText.isEmpty && state.dictationPhase == .idle {
                    Text("Hold \(state.dictationHotkey.displayName) anywhere on your Mac to dictate. Your speech will appear here.")
                        .font(.system(size: 13))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 18)
                        .allowsHitTesting(false)
                }
            }
    }

    private var footer: some View {
        HStack {
            Text("\(state.dictationText.count) characters")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                state.dictationText = ""
            } label: {
                Text("Clear")
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .disabled(state.dictationText.isEmpty)

            Button {
                state.copyDictation()
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
            } label: {
                Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .disabled(state.dictationText.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}
