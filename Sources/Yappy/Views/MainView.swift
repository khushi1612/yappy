import AppKit
import SwiftUI

@MainActor
final class MainWindowController: ObservableObject {
    static let shared = MainWindowController()
    @Published var section: MainView.Section = .meetings
    private init() {}
}

struct MainView: View {
    enum Section: String, CaseIterable, Identifiable {
        case meetings = "Meetings"
        case transcripts = "Transcripts"
        case dictation = "Dictation"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .meetings: return "calendar"
            case .transcripts: return "text.alignleft"
            case .dictation: return "mic.fill"
            }
        }
    }

    @ObservedObject private var controller = MainWindowController.shared

    var body: some View {
        NavigationSplitView {
            List(Section.allCases, selection: $controller.section) { s in
                Label(s.rawValue, systemImage: s.icon)
                    .tag(s)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 160, ideal: 180, max: 220)
        } detail: {
            switch controller.section {
            case .meetings: MeetingsTabView()
            case .transcripts: TranscriptsLibraryView()
            case .dictation: DictationTabView()
            }
        }
        .frame(minWidth: 760, minHeight: 500)
    }
}

@MainActor
final class MainWindowManager {
    static let shared = MainWindowManager()
    private var window: NSWindow?
    private let delegate = MainWindowDelegate()

    private init() {
        delegate.onClose = { [weak self] in self?.window = nil }
    }

    func open(initialSection: MainView.Section? = nil) {
        if let initialSection {
            MainWindowController.shared.section = initialSection
        }
        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        w.title = "Yappy"
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.center()
        w.contentViewController = NSHostingController(rootView: MainView())
        w.delegate = delegate
        window = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

private final class MainWindowDelegate: NSObject, NSWindowDelegate {
    var onClose: (() -> Void)?
    func windowWillClose(_ notification: Notification) { onClose?() }
}
