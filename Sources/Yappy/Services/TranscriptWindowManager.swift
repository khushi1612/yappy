import AppKit
import SwiftUI

@MainActor
final class TranscriptWindowManager {
    static let shared = TranscriptWindowManager()

    private var windows: [UUID: NSWindow] = [:]
    private let delegate = WindowDelegate()

    private init() {
        delegate.onClose = { [weak self] window in
            guard let self else { return }
            if let entry = self.windows.first(where: { $0.value === window }) {
                self.windows.removeValue(forKey: entry.key)
            }
        }
    }

    func open(_ transcript: Transcript) {
        if let existing = windows[transcript.id] {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 560),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = transcript.title
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.center()

        let host = NSHostingController(rootView: TranscriptDetailView(
            transcript: transcript,
            onClose: { [weak window] in window?.close() }
        ))
        window.contentViewController = host
        window.delegate = delegate

        windows[transcript.id] = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

private final class WindowDelegate: NSObject, NSWindowDelegate {
    var onClose: ((NSWindow) -> Void)?

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        onClose?(window)
    }
}
