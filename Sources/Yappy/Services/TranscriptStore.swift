import Foundation

final class TranscriptStore {
    static let shared = TranscriptStore()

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
            .appendingPathComponent("Yappy/Transcripts", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Single encrypted blob containing the JSON-encoded array of all transcripts.
    private var indexURL: URL { rootDir.appendingPathComponent("transcripts.enc") }

    func save(_ transcript: Transcript) throws {
        var all = (try? loadAll()) ?? []
        all.removeAll { $0.id == transcript.id }
        all.append(transcript)
        all.sort { $0.createdAt > $1.createdAt }
        try writeAll(all)
    }

    func loadAll() throws -> [Transcript] {
        guard fm.fileExists(atPath: indexURL.path) else { return [] }
        let blob = try Data(contentsOf: indexURL)
        let plain = try EncryptionService.shared.decrypt(blob)
        return try decoder.decode([Transcript].self, from: plain)
    }

    func rename(id: UUID, title: String) throws {
        var all = (try? loadAll()) ?? []
        guard let idx = all.firstIndex(where: { $0.id == id }) else { return }
        all[idx].title = title
        try writeAll(all)
    }

    func delete(_ transcript: Transcript) throws {
        var all = (try? loadAll()) ?? []
        all.removeAll { $0.id == transcript.id }
        try writeAll(all)
    }

    private func writeAll(_ transcripts: [Transcript]) throws {
        let plain = try encoder.encode(transcripts)
        let blob = try EncryptionService.shared.encrypt(plain)
        try blob.write(to: indexURL, options: [.atomic])
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: indexURL.path)
    }
}
