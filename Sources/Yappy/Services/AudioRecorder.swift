import AVFoundation
import CoreMedia
import Foundation
import ScreenCaptureKit

enum RecorderError: LocalizedError {
    case alreadyRecording
    case microphoneDenied
    case screenRecordingDenied
    case systemAudioFailed(String)
    case noDisplay
    case missingFile

    var errorDescription: String? {
        switch self {
        case .alreadyRecording:
            return "A recording is already in progress."
        case .microphoneDenied:
            return "Microphone access is needed to record meetings. Open System Settings → Privacy & Security → Microphone, enable Yappy, then try again."
        case .screenRecordingDenied:
            return "Screen Recording permission is needed (audio only — no video). Open System Settings → Privacy & Security → Screen Recording, enable Yappy, then QUIT AND RELAUNCH the app for the change to take effect."
        case .systemAudioFailed(let detail):
            return "System audio capture failed: \(detail)"
        case .noDisplay:
            return "No display available for system audio capture."
        case .missingFile:
            return "Audio output file could not be created."
        }
    }
}

/// Records mic + system audio to two parallel 16 kHz mono WAV files,
/// then mixes them into a single file when stopped.
final class AudioRecorder: NSObject, SCStreamOutput, SCStreamDelegate {
    static let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 16_000,
        channels: 1,
        interleaved: false
    )!

    private(set) var isRecording = false
    private(set) var startedAt: Date?

    private let audioEngine = AVAudioEngine()
    private var stream: SCStream?

    private var micFile: AVAudioFile?
    private var systemFile: AVAudioFile?
    private var micConverter: AVAudioConverter?
    private var systemConverter: AVAudioConverter?

    private var pendingMicURL: URL?
    private var pendingSystemURL: URL?
    private var pendingMixURL: URL?
    private var pendingRecording: Recording?

    private let writeQueue = DispatchQueue(label: "yappy.audio.write")

    // Frame counters (mutated only on writeQueue) so the diagnostic log can
    // show how much audio each stream actually captured. A system count of 0
    // means ScreenCaptureKit started but delivered no audio buffers — the
    // long-standing "Others side is always empty" bug.
    private var micFramesWritten: Int64 = 0
    private var systemFramesWritten: Int64 = 0
    // Peak absolute sample amplitude (0.0–1.0) seen on each stream, so the
    // diagnostic log can distinguish "captured real sound" from "captured
    // continuous silence" (frame counts alone can't — SCStream emits buffers
    // even when nothing is playing). Mutated only on writeQueue.
    private var micPeak: Float = 0
    private var systemPeak: Float = 0

    // One-time diagnostic markers for the system-audio path, so we can tell
    // (from diagnostic.log) whether the SCStream audio callback ever fires and,
    // if it does, where the buffer gets dropped. Touched only on the serial
    // audio sample-handler queue. Reset at the top of each start().
    private var sysAudioCallbackSeen = false
    private var sysLoggedPcmNil = false
    private var sysLoggedConverterNil = false
    private var sysLoggedConvertNil = false

    private var recordingsDir: URL {
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Yappy/Recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        StorageHardening.harden(dir)
        return dir
    }

    private static let pcmSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: 16_000,
        AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 32,
        AVLinearPCMIsFloatKey: true,
        AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false
    ]

    func start(meetingTitle: String? = nil, attendees: [String] = []) async throws -> Recording {
        Self.debugLog("=== start() called ===")
        if isRecording {
            Self.debugLog("start() bailed: already recording")
            throw RecorderError.alreadyRecording
        }

        await tearDownAll()
        writeQueue.sync {
            self.micFramesWritten = 0
            self.systemFramesWritten = 0
            self.micPeak = 0
            self.systemPeak = 0
        }
        sysAudioCallbackSeen = false
        sysLoggedPcmNil = false
        sysLoggedConverterNil = false
        sysLoggedConvertNil = false
        Self.debugLog("tearDownAll() ok")

        let micGranted = await AVCaptureDevice.requestAccess(for: .audio)
        Self.debugLog("microphone permission granted: \(micGranted)")
        guard micGranted else { throw RecorderError.microphoneDenied }

        let stamp = Self.timestampSlug()
        let micURL = recordingsDir.appendingPathComponent("\(stamp)-mic.wav")
        let systemURL = recordingsDir.appendingPathComponent("\(stamp)-system.wav")
        let mixURL = recordingsDir.appendingPathComponent("\(stamp)-mix.wav")
        Self.debugLog("paths ok: mic=\(micURL.lastPathComponent)")

        do {
            self.micFile = try AVAudioFile(forWriting: micURL, settings: Self.pcmSettings)
            self.systemFile = try AVAudioFile(forWriting: systemURL, settings: Self.pcmSettings)
            Self.debugLog("audio files opened")

            try startMicCapture()
            Self.debugLog("startMicCapture() ok")

            try await startSystemCapture()
            Self.debugLog("startSystemCapture() ok")
        } catch {
            Self.debugLog("start() THREW: \(error) | type=\(type(of: error))")
            await tearDownAll()
            try? FileManager.default.removeItem(at: micURL)
            try? FileManager.default.removeItem(at: systemURL)
            throw error
        }

        let recording = Recording(
            micURL: micURL,
            systemURL: systemURL,
            mixURL: mixURL,
            meetingTitle: meetingTitle,
            attendees: attendees
        )
        pendingMicURL = micURL
        pendingSystemURL = systemURL
        pendingMixURL = mixURL
        pendingRecording = recording
        startedAt = recording.startedAt
        isRecording = true
        return recording
    }

    /// Safe to call at any time. Removes any installed mic tap, stops the
    /// audio engine, stops and clears the SCStream, closes audio files, and
    /// resets pending state. Idempotent.
    private func tearDownAll() async {
        audioEngine.inputNode.removeTap(onBus: 0)
        if audioEngine.isRunning { audioEngine.stop() }

        if let s = stream {
            try? await s.stopCapture()
        }
        stream = nil

        writeQueue.sync {
            self.micFile = nil
            self.systemFile = nil
        }

        pendingMicURL = nil
        pendingSystemURL = nil
        pendingMixURL = nil
        pendingRecording = nil
        startedAt = nil
        isRecording = false
    }

    func stop() async throws -> Recording {
        guard isRecording, let recording = pendingRecording else { throw RecorderError.alreadyRecording }
        isRecording = false

        audioEngine.inputNode.removeTap(onBus: 0)
        audioEngine.stop()

        if let stream {
            try? await stream.stopCapture()
        }
        stream = nil

        // Flush AVAudioFile by releasing references on the write queue. The
        // sync barrier guarantees every pending write (and its counter bump)
        // has run, so the frame totals below are accurate.
        var micFrames: Int64 = 0
        var sysFrames: Int64 = 0
        var micPk: Float = 0
        var sysPk: Float = 0
        writeQueue.sync {
            self.micFile = nil
            self.systemFile = nil
            micFrames = self.micFramesWritten
            sysFrames = self.systemFramesWritten
            micPk = self.micPeak
            sysPk = self.systemPeak
        }
        Self.debugLog("stop(): captured mic=\(micFrames) frames (\(String(format: "%.1f", Double(micFrames) / 16_000))s, peak=\(String(format: "%.4f", micPk))), system=\(sysFrames) frames (\(String(format: "%.1f", Double(sysFrames) / 16_000))s, peak=\(String(format: "%.4f", sysPk)))")

        guard let micURL = pendingMicURL,
              let sysURL = pendingSystemURL,
              let mixURL = pendingMixURL else {
            throw RecorderError.missingFile
        }

        try Self.mixWavFiles(micURL: micURL, systemURL: sysURL, outputURL: mixURL)

        // Keep mic + system files for speaker-separated transcription. AppState
        // wipes all three after the transcript has been encrypted to disk.
        for u in [micURL, sysURL, mixURL] {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o600], ofItemAtPath: u.path
            )
        }

        var finished = recording
        finished.endedAt = Date()
        pendingRecording = nil
        pendingMicURL = nil
        pendingSystemURL = nil
        pendingMixURL = nil
        return finished
    }

    // MARK: - Microphone

    private func startMicCapture() throws {
        let input = audioEngine.inputNode
        // NOTE: We deliberately do NOT call setVoiceProcessingEnabled(true)
        // here. AUVoiceProcessing's AEC/AGC/noise-suppression over-suppresses
        // the captured mic stream to near-silence, so Whisper sees blank audio
        // and the entire "You" side of the transcript comes back empty. This is
        // the same failure that broke dictation (see DictationService + the
        // "AEC over-suppressed dictation" note in CLAUDE.md). Speaker leakage
        // (mic re-capturing meeting audio when the user isn't on headphones) is
        // instead handled downstream by the energy-envelope gate in Transcriber
        // (filterMicLeakage). Do not re-enable voice processing here.
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0 else {
            throw RecorderError.missingFile
        }
        micConverter = AVAudioConverter(from: inputFormat, to: Self.targetFormat)

        input.installTap(onBus: 0, bufferSize: 4_096, format: inputFormat) { [weak self] buffer, _ in
            self?.handleMicBuffer(buffer)
        }
        try audioEngine.start()
    }

    private func handleMicBuffer(_ buffer: AVAudioPCMBuffer) {
        guard let converter = micConverter,
              let converted = Self.convert(buffer: buffer, with: converter) else { return }
        writeQueue.async { [weak self] in
            try? self?.micFile?.write(from: converted)
            self?.micFramesWritten += Int64(converted.frameLength)
            self?.micPeak = max(self?.micPeak ?? 0, Self.peak(of: converted))
        }
    }

    /// Largest absolute sample value in a mono float32 buffer (0.0–1.0).
    private static func peak(of buffer: AVAudioPCMBuffer) -> Float {
        guard let ch = buffer.floatChannelData?[0] else { return 0 }
        var m: Float = 0
        for i in 0..<Int(buffer.frameLength) {
            let a = abs(ch[i])
            if a > m { m = a }
        }
        return m
    }

    // MARK: - System audio (ScreenCaptureKit)

    private func startSystemCapture() async throws {
        // SCShareableContent throws if Screen Recording isn't granted, but it
        // can ALSO throw for other reasons. Only label as "permission denied"
        // when we recognize that specific error code.
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        } catch {
            throw Self.classifySCError(error)
        }
        guard let display = content.displays.first else { throw RecorderError.noDisplay }
        Self.debugLog("SC content: \(content.displays.count) display(s), \(content.applications.count) app(s); using display \(display.width)x\(display.height)")

        let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2
        // We only want audio, but SCStream still needs a sane video config to
        // keep its capture pipeline running — a degenerate 2x2 @ 1 fps stream
        // can start without error yet never deliver audio sample buffers. Use a
        // small but non-degenerate frame and a modest depth so audio flows.
        config.width = 320
        config.height = 180
        config.minimumFrameInterval = CMTime(value: 1, timescale: 6) // ~6 fps; video frames are discarded
        config.queueDepth = 6
        config.pixelFormat = kCVPixelFormatType_32BGRA

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: DispatchQueue(label: "yappy.scstream"))
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: DispatchQueue(label: "yappy.scstream.video"))
        do {
            try await stream.startCapture()
        } catch {
            throw Self.classifySCError(error)
        }
        self.stream = stream
    }

    /// Map a ScreenCaptureKit error to a useful RecorderError.
    /// `userDeclined` (-3801) is the only code that genuinely means
    /// "user has not granted Screen Recording permission". Everything else
    /// gets surfaced verbatim so we can actually see what's wrong.
    private static func classifySCError(_ error: Error) -> RecorderError {
        let nsError = error as NSError
        Self.debugLog("SC error → domain=\(nsError.domain), code=\(nsError.code), description=\(nsError.localizedDescription), userInfo=\(nsError.userInfo)")
        // SCStreamErrorDomain.userDeclined
        if nsError.code == -3801 { return .screenRecordingDenied }
        if nsError.localizedDescription.lowercased().contains("permission") ||
           nsError.localizedDescription.lowercased().contains("declined") {
            return .screenRecordingDenied
        }
        let detail = "\(nsError.localizedDescription) [domain=\(nsError.domain), code=\(nsError.code)]"
        return .systemAudioFailed(detail)
    }

    /// Append a line to ~/Library/Logs/Yappy/diagnostic.log so we can see
    /// exactly what fails during a recording attempt. The log is only used for
    /// troubleshooting and contains no transcript content.
    static func debugLog(_ message: String) {
        let logsDir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/Yappy", isDirectory: true)
        try? FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
        let logURL = logsDir.appendingPathComponent("diagnostic.log")
        let stamp = ISO8601DateFormatter().string(from: Date())
        let line = "[\(stamp)] \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        if FileManager.default.fileExists(atPath: logURL.path) {
            if let handle = try? FileHandle(forWritingTo: logURL) {
                defer { try? handle.close() }
                handle.seekToEndOfFile()
                handle.write(data)
            }
        } else {
            try? data.write(to: logURL)
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of outputType: SCStreamOutputType) {
        // Video frames arrive on a separate queue; we only need audio.
        guard outputType == .audio else { return }

        // The .audio callbacks are serialized on a single sample-handler queue,
        // so touching these one-time flags here is race-free.
        if !sysAudioCallbackSeen {
            sysAudioCallbackSeen = true
            Self.debugLog("system audio: first .audio callback received")
        }
        guard CMSampleBufferIsValid(sampleBuffer) else { return }
        guard let buffer = Self.pcmBuffer(from: sampleBuffer) else {
            if !sysLoggedPcmNil { sysLoggedPcmNil = true; Self.debugLog("system audio: pcmBuffer() returned nil") }
            return
        }
        guard let converter = systemConverterForFormat(buffer.format) else {
            if !sysLoggedConverterNil { sysLoggedConverterNil = true; Self.debugLog("system audio: converter init failed for format \(buffer.format)") }
            return
        }
        guard let converted = Self.convert(buffer: buffer, with: converter) else {
            if !sysLoggedConvertNil { sysLoggedConvertNil = true; Self.debugLog("system audio: convert() returned nil") }
            return
        }
        writeQueue.async { [weak self] in
            try? self?.systemFile?.write(from: converted)
            self?.systemFramesWritten += Int64(converted.frameLength)
            self?.systemPeak = max(self?.systemPeak ?? 0, Self.peak(of: converted))
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        // SCStream errored out; recording will end on next stop() call.
    }

    private func systemConverterForFormat(_ format: AVAudioFormat) -> AVAudioConverter? {
        if let existing = systemConverter, existing.inputFormat == format {
            return existing
        }
        let converter = AVAudioConverter(from: format, to: Self.targetFormat)
        systemConverter = converter
        return converter
    }

    // MARK: - Helpers

    private static func pcmBuffer(from sampleBuffer: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription)?.pointee else {
            return nil
        }
        var asbdCopy = asbd
        guard let format = AVAudioFormat(streamDescription: &asbdCopy) else { return nil }

        let frameCount = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
        guard frameCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else { return nil }
        buffer.frameLength = frameCount

        // Copy directly into the AVAudioPCMBuffer's audio buffer list. Unlike the
        // hand-rolled AudioBufferList approach, this correctly handles ScreenCaptureKit's
        // 2-channel NON-INTERLEAVED Float32 layout (which needs an ABL with one buffer
        // per channel — a single-buffer ABL fails with kCMSampleBufferError_ArrayTooSmall
        // and was why system audio always came back empty).
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer,
            at: 0,
            frameCount: Int32(frameCount),
            into: buffer.mutableAudioBufferList
        )
        guard status == noErr else { return nil }
        return buffer
    }

    private static func convert(buffer: AVAudioPCMBuffer, with converter: AVAudioConverter) -> AVAudioPCMBuffer? {
        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let outCapacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 1_024)
        guard let out = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else { return nil }

        var fed = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, outStatus in
            if fed {
                outStatus.pointee = .noDataNow
                return nil
            }
            fed = true
            outStatus.pointee = .haveData
            return buffer
        }
        if status == .error || error != nil { return nil }
        return out
    }

    private static func mixWavFiles(micURL: URL, systemURL: URL, outputURL: URL) throws {
        let micFile = try AVAudioFile(forReading: micURL)
        let sysFile = try AVAudioFile(forReading: systemURL)
        let format = targetFormat
        let outFile = try AVAudioFile(forWriting: outputURL, settings: pcmSettings)

        let chunkSize: AVAudioFrameCount = 16_000 // 1 second per chunk
        let micEnd = micFile.length
        let sysEnd = sysFile.length
        var pos: AVAudioFramePosition = 0
        let total = max(micEnd, sysEnd)

        while pos < total {
            let want = AVAudioFrameCount(min(Int64(chunkSize), total - pos))
            guard let mixBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: want) else { break }
            mixBuf.frameLength = want
            let mixPtr = mixBuf.floatChannelData![0]
            for i in 0..<Int(want) { mixPtr[i] = 0 }

            if pos < micEnd {
                let toRead = AVAudioFrameCount(min(Int64(want), micEnd - pos))
                if let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: toRead) {
                    micFile.framePosition = pos
                    try micFile.read(into: buf, frameCount: toRead)
                    let p = buf.floatChannelData![0]
                    for i in 0..<Int(buf.frameLength) {
                        mixPtr[i] += p[i] * 0.7
                    }
                }
            }
            if pos < sysEnd {
                let toRead = AVAudioFrameCount(min(Int64(want), sysEnd - pos))
                if let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: toRead) {
                    sysFile.framePosition = pos
                    try sysFile.read(into: buf, frameCount: toRead)
                    let p = buf.floatChannelData![0]
                    for i in 0..<Int(buf.frameLength) {
                        mixPtr[i] += p[i] * 0.7
                    }
                }
            }
            // Soft clip
            for i in 0..<Int(want) {
                if mixPtr[i] > 1.0 { mixPtr[i] = 1.0 }
                else if mixPtr[i] < -1.0 { mixPtr[i] = -1.0 }
            }
            try outFile.write(from: mixBuf)
            pos += Int64(want)
        }
    }

    private static func timestampSlug() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd'T'HH-mm-ss"
        return f.string(from: Date())
    }
}
