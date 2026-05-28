import AppKit
import ApplicationServices

/// Push-to-talk hotkey monitoring. Listens globally (all apps) and locally
/// (when Yappy is focused). Requires Accessibility permission for global
/// keyDown/keyUp events.
@MainActor
final class HotkeyManager {
    static let shared = HotkeyManager()

    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    /// Called when the user holds the hotkey for the first time but hasn't
    /// granted Accessibility yet. Pass a user-facing message.
    var onAccessibilityDenied: ((String) -> Void)?

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var combo: KeyCombo = Settings.dictationHotkey
    private var isHeld = false

    private init() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(hotkeyChanged),
            name: .dictationHotkeyChanged, object: nil
        )
    }

    func start() {
        stop()
        combo = Settings.dictationHotkey

        let trusted = AXIsProcessTrustedWithOptions([
            kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true
        ] as CFDictionary)
        Self.log("start() — combo keyCode=\(combo.keyCode) mods=\(combo.modifiers) trusted=\(trusted)")

        let mask: NSEvent.EventTypeMask = [.keyDown, .keyUp, .flagsChanged]

        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            Task { @MainActor in self?.handle(event, source: "global") }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            Task { @MainActor in self?.handle(event, source: "local") }
            return event
        }
        Self.log("monitors installed — globalMonitor=\(globalMonitor != nil ? "ok" : "nil") localMonitor=\(localMonitor != nil ? "ok" : "nil")")

        if !trusted {
            onAccessibilityDenied?(
                "Accessibility permission is needed for the dictation hotkey to work globally. Open System Settings → Privacy & Security → Accessibility, enable Yappy, then QUIT AND RELAUNCH the app for the change to take effect."
            )
        }
    }

    static func log(_ message: String) {
        let logsDir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/Yappy", isDirectory: true)
        try? FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
        let url = logsDir.appendingPathComponent("hotkey.log")
        let stamp = ISO8601DateFormatter().string(from: Date())
        let line = "[\(stamp)] \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        if FileManager.default.fileExists(atPath: url.path) {
            if let h = try? FileHandle(forWritingTo: url) {
                defer { try? h.close() }
                h.seekToEndOfFile()
                h.write(data)
            }
        } else {
            try? data.write(to: url)
        }
    }

    func stop() {
        if let m = globalMonitor { NSEvent.removeMonitor(m); globalMonitor = nil }
        if let m = localMonitor { NSEvent.removeMonitor(m); localMonitor = nil }
        isHeld = false
    }

    @objc private func hotkeyChanged() {
        start()
    }

    private func handle(_ event: NSEvent, source: String) {
        Self.log("event \(source) type=\(event.type.rawValue) keyCode=\(event.keyCode) modFlags=\(event.modifierFlags.rawValue)")

        if event.type == .flagsChanged {
            if event.keyCode == combo.keyCode {
                let down = matchingModifierIsDown(event: event, keyCode: combo.keyCode)
                Self.log("flagsChanged matched combo — down=\(down) isHeld=\(isHeld)")
                if down && !isHeld {
                    isHeld = true
                    onPress?()
                } else if !down && isHeld {
                    isHeld = false
                    onRelease?()
                }
            }
            return
        }

        guard event.keyCode == combo.keyCode else { return }
        let requiredMods = combo.modifierFlags
        let actualMods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .intersection([.command, .option, .control, .shift])
        guard actualMods == requiredMods else { return }

        if event.type == .keyDown {
            if event.isARepeat { return }
            if !isHeld {
                isHeld = true
                Self.log("keyDown matched — onPress")
                onPress?()
            }
        } else if event.type == .keyUp {
            if isHeld {
                isHeld = false
                Self.log("keyUp matched — onRelease")
                onRelease?()
            }
        }
    }

    private func matchingModifierIsDown(event: NSEvent, keyCode: UInt16) -> Bool {
        let flags = event.modifierFlags
        switch keyCode {
        case 55: return flags.contains(.command)         // Left ⌘
        case 54: return flags.contains(.command)         // Right ⌘
        case 56: return flags.contains(.shift)           // Left ⇧
        case 60: return flags.contains(.shift)           // Right ⇧
        case 58: return flags.contains(.option)          // Left ⌥
        case 61: return flags.contains(.option)          // Right ⌥
        case 59: return flags.contains(.control)         // Left ⌃
        case 62: return flags.contains(.control)         // Right ⌃
        case 63: return flags.contains(.function)        // fn
        default: return false
        }
    }
}
