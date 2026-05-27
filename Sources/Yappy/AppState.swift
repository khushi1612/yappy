import Foundation
import AppKit
import Combine

enum RecordingPhase: Equatable {
    case idle
    case recording(startedAt: Date)
    case transcribing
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

    private let recorder = AudioRecorder()
    private var currentRecording: Recording?
    private var tickTimer: Timer?
    private var meetingsTimer: Timer?

    private init() {
        transcripts = (try? TranscriptStore.shared.loadAll()) ?? []
        scheduleMeetingRefresh()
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
            let transcript = try await Transcriber.shared.transcribe(recording: finished)
            try TranscriptStore.shared.save(transcript)
            // Wipe the three audio files once the encrypted transcript is on disk.
            for url in [finished.micURL, finished.systemURL, finished.mixURL] {
                try? FileManager.default.removeItem(at: url)
            }
            transcripts.insert(transcript, at: 0)
            newTranscriptID = transcript.id
            phase = .idle
        } catch {
            lastError = error.localizedDescription
            // On failure leave the WAVs in place so the user can retry / inspect.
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
