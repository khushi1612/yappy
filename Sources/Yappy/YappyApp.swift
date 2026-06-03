import AppKit
import SwiftUI

@main
struct YappyApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var stateObservation: NSKeyValueObservation?
    private var phaseCancellable: Any?
    private var pulseTimer: Timer?
    private var pulseIncreasing = true
    private var menuBarTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = Self.icon(for: .idle)
            button.action = #selector(togglePopover(_:))
            button.target = self
        }

        popover = NSPopover()
        popover.behavior = .transient
        popover.contentSize = NSSize(width: 360, height: 520)
        popover.contentViewController = NSHostingController(rootView: PopoverView())

        observePhase()
        observeDictation()
        observeTranscriptionProgress()
        startMenuBarTimer()

        // Pre-warm the Whisper pipeline in the background so the first
        // dictation / transcription doesn't pay the 10-30s model-load cost.
        Task.detached(priority: .utility) {
            await Transcriber.shared.preload()
        }
    }

    private func observeTranscriptionProgress() {
        let state = AppState.shared
        Task { @MainActor in
            // The 20 s menuBarTimer is too coarse for a climbing percentage, so
            // refresh the title every time progress ticks (≈once per window).
            for await _ in state.$transcriptionProgress.values {
                self.updateMenuBarText()
            }
        }
    }

    private func observeDictation() {
        let state = AppState.shared
        Task { @MainActor in
            var previous: DictationPhase = .idle
            for await _ in state.$dictationPhase.values {
                let current = state.dictationPhase
                switch (previous, current) {
                case (.idle, .recording):
                    self.showDictationPanel(text: "Listening…", color: .systemRed)
                case (.recording, .transcribing):
                    self.updateDictationPanel(text: "Transcribing…", color: .systemOrange)
                case (_, .idle):
                    self.hideDictationPanel()
                default: break
                }
                previous = current
            }
        }
    }

    // MARK: - Dictation overlay

    private var dictationPanel: NSPanel?
    private var dictationLabel: NSTextField?
    private var dictationDot: NSView?
    private var dictationPulseTimer: Timer?
    private var dictationPulseUp = false

    private func showDictationPanel(text: String, color: NSColor) {
        hideDictationPanel()
        guard let button = statusItem.button,
              let buttonWindow = button.window else { return }

        let labelView = NSTextField(labelWithString: text)
        labelView.font = .systemFont(ofSize: 12.5, weight: .medium)
        labelView.textColor = .white
        labelView.backgroundColor = .clear
        labelView.isBordered = false
        labelView.lineBreakMode = .byClipping
        // Size to the longest label we'll ever swap in so updates don't clip.
        let sizingProbe = NSTextField(labelWithString: "Transcribing…")
        sizingProbe.font = labelView.font
        let labelSize = sizingProbe.intrinsicContentSize

        let dotSize: CGFloat = 8
        let dotSpacing: CGFloat = 8
        let hPad: CGFloat = 14
        let vPad: CGFloat = 9
        let panelW = hPad + dotSize + dotSpacing + labelSize.width + hPad
        let panelH = labelSize.height + vPad * 2

        let btnFrame = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let originX = btnFrame.midX - panelW / 2
        let originY = btnFrame.minY - panelH - 6

        let panel = NSPanel(
            contentRect: NSRect(x: originX, y: originY, width: panelW, height: panelH),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.alphaValue = 0

        let bg = NSView(frame: NSRect(origin: .zero, size: CGSize(width: panelW, height: panelH)))
        bg.wantsLayer = true
        bg.layer?.backgroundColor = NSColor(white: 0.1, alpha: 0.92).cgColor
        bg.layer?.cornerRadius = 9

        let dot = NSView(frame: NSRect(x: hPad, y: (panelH - dotSize) / 2, width: dotSize, height: dotSize))
        dot.wantsLayer = true
        dot.layer?.backgroundColor = color.cgColor
        dot.layer?.cornerRadius = dotSize / 2
        bg.addSubview(dot)

        labelView.frame = NSRect(
            x: hPad + dotSize + dotSpacing,
            y: vPad,
            width: labelSize.width,
            height: labelSize.height
        )
        bg.addSubview(labelView)
        panel.contentView = bg

        panel.orderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            panel.animator().alphaValue = 1
        }

        dictationPanel = panel
        dictationLabel = labelView
        dictationDot = dot
        startDictationPulse()
    }

    private func updateDictationPanel(text: String, color: NSColor) {
        dictationLabel?.stringValue = text
        dictationDot?.layer?.backgroundColor = color.cgColor
    }

    private func hideDictationPanel() {
        stopDictationPulse()
        guard let panel = dictationPanel else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            panel.animator().alphaValue = 0
        }, completionHandler: {
            panel.orderOut(nil)
        })
        dictationPanel = nil
        dictationLabel = nil
        dictationDot = nil
    }

    private func startDictationPulse() {
        stopDictationPulse()
        dictationPulseUp = true
        dictationPulseTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let dot = self.dictationDot, let layer = dot.layer else { return }
                let step: CGFloat = 0.06
                var alpha = CGFloat(layer.opacity)
                if self.dictationPulseUp {
                    alpha = min(1.0, alpha + step)
                    if alpha >= 1.0 { self.dictationPulseUp = false }
                } else {
                    alpha = max(0.3, alpha - step)
                    if alpha <= 0.3 { self.dictationPulseUp = true }
                }
                layer.opacity = Float(alpha)
            }
        }
    }

    private func stopDictationPulse() {
        dictationPulseTimer?.invalidate()
        dictationPulseTimer = nil
        dictationDot?.layer?.opacity = 1
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Fired when the user clicks the Dock-pinned alias of Yappy while it's
        // already running. Open the unified window on the Transcripts tab —
        // this is the user's "go to my stuff" gesture, distinct from the
        // menu-bar icon which toggles the popover.
        MainWindowManager.shared.open(initialSection: .transcripts)
        return false
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func observePhase() {
        let state = AppState.shared
        Task { @MainActor in
            var previous: RecordingPhase = .idle
            for await _ in state.$phase.values {
                let current = state.phase
                if case .transcribing = previous, case .idle = current, state.lastError == nil {
                    self.showCompletionToast()
                }
                self.updateIcon(for: current)
                previous = current
            }
        }
    }

    private func updateIcon(for phase: RecordingPhase) {
        guard let button = statusItem.button else { return }
        button.image = Self.icon(for: phase)
        button.toolTip = {
            switch phase {
            case .idle: return "Yappy — click to start recording"
            case .recording: return "Yappy — recording"
            case .transcribing: return "Yappy — transcribing"
            }
        }()

        if case .transcribing = phase {
            startPulse()
        } else {
            stopPulse()
        }
        updateMenuBarText()
    }

    // MARK: - Meeting countdown

    private func startMenuBarTimer() {
        menuBarTimer?.invalidate()
        updateMenuBarText()
        menuBarTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.updateMenuBarText() }
        }
    }

    private func updateMenuBarText() {
        guard let button = statusItem.button else { return }

        // While transcribing, surface live progress in the title — this is the
        // glanceable "is it stuck / how far along" signal when the popover is
        // closed. Recording shows only the icon.
        switch AppState.shared.phase {
        case .transcribing:
            if let p = AppState.shared.transcriptionProgress {
                button.title = "  Transcribing \(p.percent)%"
            } else {
                button.title = "  Transcribing…"
            }
            return
        case .recording:
            button.title = ""
            return
        case .idle:
            break
        }

        let next = AppState.shared.meetings.first(where: { !$0.isPast })
        guard let meeting = next else {
            button.title = ""
            return
        }

        // Only show within 6 hours — beyond that the bar gets too noisy.
        let delta = meeting.startsAt.timeIntervalSinceNow
        guard meeting.isHappeningNow || delta <= 6 * 3600 else {
            button.title = ""
            return
        }

        let name = shortMeetingTitle(meeting.title)
        let suffix = meeting.isHappeningNow ? "now" : "in \(formatCountdown(delta))"
        button.title = "  \(name) \(suffix)"
    }

    private func shortMeetingTitle(_ title: String) -> String {
        let words = title.split(separator: " ").map(String.init).filter { !$0.isEmpty }
        guard !words.isEmpty else { return title }
        var two = words.prefix(2).joined(separator: " ")
        if two.count > 15 { two = String(two.prefix(13)) }
        let truncated = two.count < title.trimmingCharacters(in: .whitespaces).count
        return truncated ? two + "…" : two
    }

    private func formatCountdown(_ seconds: TimeInterval) -> String {
        let mins = max(0, Int(seconds / 60))
        if mins == 0 { return "<1m" }
        if mins < 60 { return "\(mins)m" }
        let h = mins / 60
        let m = mins % 60
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    // MARK: - Toast

    private func showCompletionToast() {
        guard let button = statusItem.button,
              let buttonWindow = button.window else { return }

        let label = NSTextField(labelWithString: "Transcription complete ✓")
        label.font = .systemFont(ofSize: 12.5, weight: .medium)
        label.textColor = .white
        label.backgroundColor = .clear
        label.isBordered = false

        let hPad: CGFloat = 14
        let vPad: CGFloat = 9
        let labelSize = label.intrinsicContentSize
        let panelW = labelSize.width + hPad * 2
        let panelH = labelSize.height + vPad * 2

        let btnScreenFrame = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let originX = btnScreenFrame.midX - panelW / 2
        let originY = btnScreenFrame.minY - panelH - 6

        let panel = NSPanel(
            contentRect: NSRect(x: originX, y: originY, width: panelW, height: panelH),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.alphaValue = 0

        let bg = NSView(frame: NSRect(origin: .zero, size: CGSize(width: panelW, height: panelH)))
        bg.wantsLayer = true
        bg.layer?.backgroundColor = NSColor(white: 0.1, alpha: 0.88).cgColor
        bg.layer?.cornerRadius = 9
        label.frame = NSRect(x: hPad, y: vPad, width: labelSize.width, height: labelSize.height)
        bg.addSubview(label)
        panel.contentView = bg

        panel.orderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            panel.animator().alphaValue = 1
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.35
                panel.animator().alphaValue = 0
            }, completionHandler: {
                panel.orderOut(nil)
            })
        }
    }

    private func startPulse() {
        guard pulseTimer == nil else { return }
        pulseIncreasing = false
        statusItem.button?.alphaValue = 1.0
        pulseTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let button = self.statusItem.button else { return }
                let step: CGFloat = 0.04
                var alpha = button.alphaValue
                if self.pulseIncreasing {
                    alpha = min(1.0, alpha + step)
                    if alpha >= 1.0 { self.pulseIncreasing = false }
                } else {
                    alpha = max(0.25, alpha - step)
                    if alpha <= 0.25 { self.pulseIncreasing = true }
                }
                button.alphaValue = alpha
            }
        }
    }

    private func stopPulse() {
        pulseTimer?.invalidate()
        pulseTimer = nil
        statusItem.button?.alphaValue = 1.0
    }

    private static func icon(for phase: RecordingPhase) -> NSImage? {
        switch phase {
        case .idle:
            return loadCustomTemplateIcon() ?? Self.fallbackSymbol("mic.circle", template: true)
        case .recording:
            return Self.fallbackSymbol("record.circle.fill", template: false)
        case .transcribing:
            return Self.fallbackSymbol("waveform.circle", template: true)
        }
    }

    private static func loadCustomTemplateIcon() -> NSImage? {
        guard let url = Bundle.main.url(forResource: "MenuBarIcon", withExtension: "png"),
              let img = NSImage(contentsOf: url) else { return nil }
        img.size = NSSize(width: 19, height: 19)
        img.isTemplate = true
        return img
    }

    private static func fallbackSymbol(_ name: String, template: Bool) -> NSImage? {
        let img = NSImage(systemSymbolName: name, accessibilityDescription: "Yappy")
        img?.isTemplate = template
        return img
    }
}
