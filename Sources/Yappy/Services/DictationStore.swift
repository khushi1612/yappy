import Foundation

/// Encrypted single-file store for dictation history. Mirrors the
/// TranscriptStore pattern but in its own blob so transcripts and
/// dictations are independent.
final class DictationStore {
    static let shared = DictationStore()

    private let fm = FileManager.default
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private init() {
        StorageHardening.harden(rootDir)
    }

    private var rootDir: URL {
        let dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Yappy/Dictation", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var indexURL: URL { rootDir.appendingPathComponent("dictations.enc") }

    func save(_ dictation: Dictation) throws {
        var all = (try? loadAll()) ?? []
        all.removeAll { $0.id == dictation.id }
        all.append(dictation)
        all.sort { $0.createdAt > $1.createdAt }
        try writeAll(all)
    }

    func loadAll() throws -> [Dictation] {
        guard fm.fileExists(atPath: indexURL.path) else { return [] }
        let blob = try Data(contentsOf: indexURL)
        let plain = try EncryptionService.shared.decrypt(blob)
        return try decoder.decode([Dictation].self, from: plain)
    }

    func delete(_ dictation: Dictation) throws {
        var all = (try? loadAll()) ?? []
        all.removeAll { $0.id == dictation.id }
        try writeAll(all)
    }

    private func writeAll(_ dictations: [Dictation]) throws {
        let plain = try encoder.encode(dictations)
        let blob = try EncryptionService.shared.encrypt(plain)
        try blob.write(to: indexURL, options: [.atomic])
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: indexURL.path)
    }
}
