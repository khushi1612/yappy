import AppKit

/// Paste arbitrary text into whatever text field currently has focus.
/// Strategy: save the current clipboard, set ours, post a synthetic ⌘V,
/// restore the original clipboard a beat later. Requires Accessibility
/// permission (already granted for the dictation hotkey).
enum SystemPaste {
    static func paste(_ text: String) {
        guard !text.isEmpty else { return }
        let pb = NSPasteboard.general
        let saved = saveContents(of: pb)
        pb.clearContents()
        pb.setString(text, forType: .string)

        // Small delay so the receiving app has time to read the new pasteboard
        // contents, then post ⌘V at the system level.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            postCmdV()
            // Restore the user's prior clipboard once the paste has landed.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                restoreContents(saved, to: pb)
            }
        }
    }

    private static func postCmdV() {
        let src = CGEventSource(stateID: .combinedSessionState)
        let vKey: CGKeyCode = 9
        let loc: CGEventTapLocation = .cgAnnotatedSessionEventTap
        if let down = CGEvent(keyboardEventSource: src, virtualKey: vKey, keyDown: true) {
            down.flags = .maskCommand
            down.post(tap: loc)
        }
        if let up = CGEvent(keyboardEventSource: src, virtualKey: vKey, keyDown: false) {
            up.flags = .maskCommand
            up.post(tap: loc)
        }
    }

    private static func saveContents(of pb: NSPasteboard) -> [NSPasteboardItem] {
        guard let items = pb.pasteboardItems else { return [] }
        return items.map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) {
                    copy.setData(data, forType: type)
                }
            }
            return copy
        }
    }

    private static func restoreContents(_ items: [NSPasteboardItem], to pb: NSPasteboard) {
        pb.clearContents()
        if !items.isEmpty {
            pb.writeObjects(items)
        }
    }
}
