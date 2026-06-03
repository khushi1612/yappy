import Foundation
import AppKit
import Combine

enum RecordingPhase: Equatable {
    case idle
    case recording(startedAt: Date)
    case transcribing
}

enum DictationPhase: Equatable {
    case idle
    case recording
    case transcribing
}

/// Live transcription progress for a meeting, reported per 30-second Whisper
/// window. Drives the popover bar + the menu-bar percentage.
struct TranscriptionProgressInfo: Equatable {
    var currentWindow: Int
    var totalWindows: Int
    var fraction: Double { totalWindows > 0 ? min(1, Double(currentWindow) / Double(totalWindows)) : 0 }
    var percent: Int { Int((fraction * 100).rounded()) }
}

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var phase: RecordingPhase = .idle
    @Published var transcripts: [Transcript] = []
    @Published var meetings: [Meeting] = []
    @Published var lastError: String?
    @Published var elapsedSeconds: Int = 0
    @Published var newTranscriptID: UUID?
    @Published var transcriptionProgress: TranscriptionProgressInfo?

    @Published var dictationPhase: DictationPhase = .idle
    @Published var dictations: [Dictation] = []
    @Published var dictationHotkey: KeyCombo = Settings.dictationHotkey

    private let recorder = AudioRecorder()
    private var currentRecording: Recording?
    private var tickTimer: Timer?
    private var meetingsTimer: Timer?

    private init() {
        transcripts = (try? TranscriptStore.shared.loadAll()) ?? []
        dictations = (try? DictationStore.shared.loadAll()) ?? []
        scheduleMeetingRefresh()
        setupDictationHotkey()
    }

    private func setupDictationHotkey() {
        let mgr = HotkeyManager.shared
        mgr.onPress = { [weak self] in
            Task { @MainActor in await self?.startDictation() }
        }
        mgr.onRelease = { [weak self] in
            Task { @MainActor in await self?.finishDictation() }
        }
        mgr.onAccessibilityDenied = { [weak self] msg in
            self?.lastError = msg
        }
        mgr.start()

        NotificationCenter.default.addObserver(
            forName: .dictationHotkeyChanged, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.dictationHotkey = Settings.dictationHotkey
            }
        }
    }

    func updateDictationHotkey(_ combo: KeyCombo) {
        Settings.dictationHotkey = combo
        dictationHotkey = combo
    }

    func startDictation() async {
        if phase != .idle {
            lastError = "Dictation is disabled during a meeting recording. Stop the current recording first."
            return
        }
        guard dictationPhase == .idle else { return }
        do {
            try await DictationService.shared.start()
            dictationPhase = .recording
        } catch {
            lastError = error.localizedDescription
            dictationPhase = .idle
        }
    }

    func finishDictation() async {
        guard dictationPhase == .recording else { return }
        dictationPhase = .transcribing
        do {
            let raw = try await DictationService.shared.stopAndTranscribe()
            if !raw.isEmpty {
                let cleaned = await DictationCleaner.clean(raw)
                let entry = Dictation(text: cleaned)
                try? DictationStore.shared.save(entry)
                dictations.insert(entry, at: 0)
                SystemPaste.paste(cleaned)
            }
        } catch {
            lastError = error.localizedDescription
        }
        dictationPhase = .idle
    }

    func deleteDictation(_ dictation: Dictation) {
        try? DictationStore.shared.delete(dictation)
        dictations.removeAll { $0.id == dictation.id }
    }

    func copyDictation(_ dictation: Dictation) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(dictation.text, forType: .string)
    }

    var isRecording: Bool {
        if case .recording = phase { return true }
        return false
    }

    var isBusy: Bool { phase != .idle }

    func toggleRecording(meetingTitle: String? = nil) {
        switch phase {
        case .idle:
            Task { await startRecording(meetingTitle: meetingTitle, attendees: []) }
        case .recording:
            Task { await stopAndTranscribe() }
        case .transcribing:
            break
        }
    }

    func joinAndRecord(_ meeting: Meeting) {
        if let url = meeting.joinURL {
            NSWorkspace.shared.open(url)
        }
        Task { await startRecording(meetingTitle: meeting.title, attendees: meeting.attendees) }
    }

    func refreshMeetings() {
        Task {
            do {
                let upcoming = try await CalendarService.shared.upcomingMeetings()
                self.meetings = upcoming
            } catch {
                self.lastError = error.localizedDescription
            }
        }
    }

    func copyTranscript(_ transcript: Transcript) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(transcript.plainText, forType: .string)
    }

    func dismissError() {
        lastError = nil
    }

    func deleteTranscript(_ transcript: Transcript) {
        try? TranscriptStore.shared.delete(transcript)
        transcripts.removeAll { $0.id == transcript.id }
    }

    func markTranscriptSeen(_ id: UUID) {
        if newTranscriptID == id { newTranscriptID = nil }
    }

    func renameTranscript(id: UUID, title: String) {
        guard let idx = transcripts.firstIndex(where: { $0.id == id }) else { return }
        transcripts[idx].title = title
        try? TranscriptStore.shared.rename(id: id, title: title)
    }

    /// Export the given transcripts as .md files in ~/Documents/Yappy Exports/
    /// and reveal the folder in Finder. Returns the number of files written.
    @discardableResult
    func exportTranscripts(ids: Set<UUID>) -> Int {
        let selected = transcripts.filter { ids.contains($0.id) }
        guard !selected.isEmpty else { return 0 }

        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Yappy Exports", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            lastError = "Could not create export folder: \(error.localizedDescription)"
            return 0
        }

        var written = 0
        for transcript in selected {
            let url = Self.uniqueExportURL(in: dir, title: transcript.title)
            do {
                try transcript.markdown.write(to: url, atomically: true, encoding: .utf8)
                written += 1
            } catch {
                lastError = "Failed to export \(transcript.title): \(error.localizedDescription)"
            }
        }

        if written > 0 {
            NSWorkspace.shared.activateFileViewerSelecting([dir])
        }
        return written
    }

    private static func uniqueExportURL(in dir: URL, title: String) -> URL {
        let base = sanitizeFilename(title)
        var candidate = dir.appendingPathComponent("\(base).md")
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(base)-\(n).md")
            n += 1
        }
        return candidate
    }

    private static func sanitizeFilename(_ raw: String) -> String {
        let banned: Set<Character> = ["/", "\\", ":", "*", "?", "\"", "<", ">", "|"]
        let cleaned = String(raw.map { banned.contains($0) ? "-" : $0 })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Untitled" : cleaned
    }

    // MARK: - Private

    private func startRecording(meetingTitle: String?, attendees: [String]) async {
        do {
            let recording = try await recorder.start(meetingTitle: meetingTitle, attendees: attendees)
            currentRecording = recording
            phase = .recording(startedAt: recording.startedAt)
            startTick()
        } catch {
            lastError = error.localizedDescription
            phase = .idle
        }
    }

    private func stopAndTranscribe() async {
        stopTick()
        do {
            let finished = try await recorder.stop()
            currentRecording = finished
            phase = .transcribing
            transcriptionProgress = nil  // indeterminate until the first window lands
            let transcript = try await Transcriber.shared.transcribe(recording: finished) { current, total in
                Task { @MainActor in
                    AppState.shared.transcriptionProgress = .init(currentWindow: current, totalWindows: total)
                }
            }
            try TranscriptStore.shared.save(transcript)
            // Wipe the three audio files once the encrypted transcript is on disk.
            for url in [finished.micURL, finished.systemURL, finished.mixURL] {
                try? FileManager.default.removeItem(at: url)
            }
            transcripts.insert(transcript, at: 0)
            newTranscriptID = transcript.id
            transcriptionProgress = nil
            phase = .idle
        } catch {
            lastError = error.localizedDescription
            // On failure leave the WAVs in place so the user can retry / inspect.
            transcriptionProgress = nil
            phase = .idle
        }
    }

    private func startTick() {
        elapsedSeconds = 0
        tickTimer?.invalidate()
        tickTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, case .recording(let started) = self.phase else { return }
                self.elapsedSeconds = Int(Date().timeIntervalSince(started))
            }
        }
    }

    private func stopTick() {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    private func scheduleMeetingRefresh() {
        meetingsTimer?.invalidate()
        meetingsTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshMeetings() }
        }
        refreshMeetings()
    }
}

extension Int {
    var mmSS: String {
        let m = self / 60
        let s = self % 60
        return String(format: "%02d:%02d", m, s)
    }
}
