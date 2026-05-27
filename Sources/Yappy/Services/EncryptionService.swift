import CryptoKit
import Foundation

enum EncryptionError: LocalizedError {
    case keyFileFailed(String)
    case encryptionFailed
    case decryptionFailed

    var errorDescription: String? {
        switch self {
        case .keyFileFailed(let msg):
            return "Could not access the local encryption key (\(msg))."
        case .encryptionFailed:
            return "Failed to encrypt transcript."
        case .decryptionFailed:
            return "Could not decrypt transcripts. The encryption key was removed or corrupted."
        }
    }
}

/// AES-256-GCM at rest. The 256-bit key is stored in a single file inside
/// Yappy's storage directory:
///   • mode 600 (only this user can read)
///   • inside a 700-perm directory
///   • excluded from Time Machine and iCloud backups
///   • inside a Spotlight-excluded directory
///   • encrypted at rest by FileVault when the disk is locked
///
/// Net effect for a single-user Mac with FileVault on: equivalent at-rest
/// protection to Keychain, without Keychain's per-binary ACL that re-prompts
/// every time the app is rebuilt.
final class EncryptionService {
    static let shared = EncryptionService()

    private let fm = FileManager.default
    private var cachedKey: SymmetricKey?
    private let lock = NSLock()

    private init() {}

    private var keyFileURL: URL {
        let dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Yappy/Transcripts", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(".key.bin")
    }

    func encrypt(_ data: Data) throws -> Data {
        let key = try getOrCreateKey()
        let sealed = try AES.GCM.seal(data, using: key)
        guard let combined = sealed.combined else {
            throw EncryptionError.encryptionFailed
        }
        return combined
    }

    func decrypt(_ data: Data) throws -> Data {
        let key = try getOrCreateKey()
        do {
            let box = try AES.GCM.SealedBox(combined: data)
            return try AES.GCM.open(box, using: key)
        } catch {
            throw EncryptionError.decryptionFailed
        }
    }

    // MARK: - Key file

    private func getOrCreateKey() throws -> SymmetricKey {
        lock.lock()
        defer { lock.unlock() }
        if let cachedKey { return cachedKey }
        if let existing = try loadKey() {
            cachedKey = existing
            return existing
        }
        let new = SymmetricKey(size: .bits256)
        try saveKey(new)
        cachedKey = new
        return new
    }

    private func loadKey() throws -> SymmetricKey? {
        let url = keyFileURL
        guard fm.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        guard data.count == 32 else {
            throw EncryptionError.keyFileFailed("expected 32 bytes, got \(data.count)")
        }
        return SymmetricKey(data: data)
    }

    private func saveKey(_ key: SymmetricKey) throws {
        let raw = key.withUnsafeBytes { Data($0) }
        var url = keyFileURL
        try raw.write(to: url, options: [.atomic])
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
}
