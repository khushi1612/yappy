import AppKit
import SwiftUI

/// Modal sheet that records the next key combination the user presses.
struct HotkeyRecorderView: View {
    let onSave: (KeyCombo) -> Void
    let onCancel: () -> Void

    @State private var captured: KeyCombo?
    @State private var monitor: Any?

    var body: some View {
        VStack(spacing: 16) {
            Text("Set dictation hotkey")
                .font(.system(size: 14, weight: .semibold))
            Text(captured?.displayName ?? "Press a key combination…")
                .font(.system(size: 22, weight: .medium, design: .monospaced))
                .frame(minWidth: 220, minHeight: 60)
                .padding(.horizontal, 16)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            Text("Tip: a single modifier (right ⌥, fn, ⌃) works best for push-to-talk.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            HStack {
                Button("Cancel", role: .cancel) {
                    teardown()
                    onCancel()
                }
                Spacer()
                Button("Save") {
                    if let combo = captured {
                        teardown()
                        onSave(combo)
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(captured == nil)
            }
        }
        .padding(20)
        .frame(width: 360)
        .onAppear { startCapture() }
        .onDisappear { teardown() }
    }

    private func startCapture() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            handle(event)
            return nil
        }
    }

    private func teardown() {
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
    }

    private func handle(_ event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .intersection([.command, .option, .control, .shift])

        if event.type == .flagsChanged {
            // Modifier-only hotkey. Capture only on the "down" transition
            // (something is now held that wasn't before).
            let modifierKeyCodes: Set<UInt16> = [54, 55, 56, 60, 58, 61, 59, 62, 63]
            guard modifierKeyCodes.contains(event.keyCode) else { return }
            // Use single-modifier flag based on key:
            captured = KeyCombo(
                keyCode: event.keyCode,
                modifiers: [],
                displayName: KeyCombo.describe(keyCode: event.keyCode, modifiers: [])
            )
            return
        }

        guard event.type == .keyDown else { return }
        captured = KeyCombo(
            keyCode: event.keyCode,
            modifiers: mods,
            displayName: KeyCombo.describe(keyCode: event.keyCode, modifiers: mods)
        )
    }
}
