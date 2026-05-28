import AVFoundation
import Foundation

enum DictationError: LocalizedError {
    case alreadyRecording
    case microphoneDenied
    case engineFailed(String)
    case noAudioCaptured

    var errorDescription: String? {
        switch self {
        case .alreadyRecording:
            return "Dictation is already in progress."
        case .microphoneDenied:
            return "Microphone access is needed for dictation. Open System Settings → Privacy & Security → Microphone, enable Yappy, then try again."
        case .engineFailed(let m):
            return "Audio engine failed: \(m)"
        case .noAudioCaptured:
            return "No audio was captured. Hold the hotkey for at least half a second while speaking."
        }
    }
}

/// Records mic-only short clips for push-to-talk dictation. Reuses the same
/// AEC + 16 kHz mono float32 conversion as AudioRecorder, but no SCStream.
final class DictationService {
    static let shared = DictationService()

    private let audioEngine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private var file: AVAudioFile?
    private var fileURL: URL?
    private var isRecording = false
    private let writeQueue = DispatchQueue(label: "yappy.dictation.write")

    private static let pcmSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: 16_000,
        AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 32,
        AVLinearPCMIsFloatKey: true,
        AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false
    ]

    private static let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 16_000,
        channels: 1,
        interleaved: false
    )!

    private var dictationDir: URL {
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Yappy/Dictation", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        StorageHardening.harden(dir)
        return dir
    }

    private init() {}

    func start() async throws {
        if isRecording { throw DictationError.alreadyRecording }

        let granted = await AVCaptureDevice.requestAccess(for: .audio)
        Self.log("start() — micGranted=\(granted)")
        guard granted else { throw DictationError.microphoneDenied }

        tearDown()

        let stamp = Self.timestampSlug()
        let url = dictationDir.appendingPathComponent("\(stamp).wav")
        do {
            file = try AVAudioFile(forWriting: url, settings: Self.pcmSettings)
            fileURL = url

            let input = audioEngine.inputNode
            // No setVoiceProcessingEnabled here — AEC + AGC over-suppress
            // mic-only push-to-talk audio and Whisper sees silence.

            let inputFormat = input.outputFormat(forBus: 0)
            Self.log("input format sr=\(inputFormat.sampleRate) ch=\(inputFormat.channelCount)")
            guard inputFormat.sampleRate > 0 else {
                throw DictationError.engineFailed("input sample rate is 0")
            }
            converter = AVAudioConverter(from: inputFormat, to: Self.targetFormat)

            input.installTap(onBus: 0, bufferSize: 4_096, format: inputFormat) { [weak self] buffer, _ in
                self?.handleBuffer(buffer)
            }
            try audioEngine.start()
            isRecording = true
            Self.log("engine started, writing to \(url.lastPathComponent)")
        } catch {
            Self.log("start() FAILED: \(error)")
            tearDown()
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    /// Stop the engine, transcribe the captured audio, delete the temp WAV,
    /// and return the trimmed text.
    func stopAndTranscribe() async throws -> String {
        guard isRecording, let url = fileURL else { throw DictationError.noAudioCaptured }
        isRecording = false

        audioEngine.inputNode.removeTap(onBus: 0)
        audioEngine.stop()
        writeQueue.sync { self.file = nil }

        defer {
            try? FileManager.default.removeItem(at: url)
            fileURL = nil
        }

        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        Self.log("stopAndTranscribe — wav size=\(size) bytes (~\(size / 64_000)s of audio)")
        if size < 1024 {
            Self.log("file too small, returning empty")
            return ""
        }

        let text = try await Transcriber.shared.transcribeSingleStream(audioPath: url.path)
        Self.log("whisper output (\(text.count) chars): \(text.prefix(120))")
        return text
    }

    static func log(_ message: String) {
        let logsDir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/Yappy", isDirectory: true)
        try? FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
        let url = logsDir.appendingPathComponent("dictation.log")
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

    private func handleBuffer(_ buffer: AVAudioPCMBuffer) {
        guard let converter else { return }
        let ratio = Self.targetFormat.sampleRate / buffer.format.sampleRate
        let cap = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 1_024)
        guard let out = AVAudioPCMBuffer(pcmFormat: Self.targetFormat, frameCapacity: cap) else { return }
        var fed = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, outStatus in
            if fed { outStatus.pointee = .noDataNow; return nil }
            fed = true
            outStatus.pointee = .haveData
            return buffer
        }
        if status == .error || error != nil { return }
        writeQueue.async { [weak self] in
            try? self?.file?.write(from: out)
        }
    }

    private func tearDown() {
        audioEngine.inputNode.removeTap(onBus: 0)
        if audioEngine.isRunning { audioEngine.stop() }
        writeQueue.sync { self.file = nil }
        converter = nil
    }

    private static func timestampSlug() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd'T'HH-mm-ss-SSS"
        return f.string(from: Date())
    }
}
