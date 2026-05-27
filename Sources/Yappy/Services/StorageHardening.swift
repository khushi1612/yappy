import Foundation

/// Locks down a storage directory: 700 perms, no Spotlight indexing,
/// and excluded from Time Machine / iCloud backups.
enum StorageHardening {
    static func harden(_ url: URL) {
        let fm = FileManager.default
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)

        // Drop a marker file that tells Spotlight not to index this directory.
        let marker = url.appendingPathComponent(".metadata_never_index")
        if !fm.fileExists(atPath: marker.path) {
            fm.createFile(atPath: marker.path, contents: nil)
        }

        // Exclude from Time Machine + iCloud backups.
        var mutable = url
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try? mutable.setResourceValues(resourceValues)
    }
}
