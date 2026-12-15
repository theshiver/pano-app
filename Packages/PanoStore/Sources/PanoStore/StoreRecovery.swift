import Foundation

/// Non-destructive recovery helpers for a corrupted or unreadable store folder.
public enum StoreRecovery {
    /// Moves existing `pano.sqlite*` files and the `Blobs/` directory into a timestamped backup
    /// folder beside `folder`, leaving no user data permanently deleted.
    public static func backupCorruptedStore(in folder: URL, now: Date = Date()) throws -> URL {
        let fileManager = FileManager.default
        let parent = folder.deletingLastPathComponent()
        let baseName = "\(folder.lastPathComponent)-backup-\(timestampString(from: now))"
        var backupFolder = parent.appendingPathComponent(baseName, isDirectory: true)
        if fileManager.fileExists(atPath: backupFolder.path) {
            let suffix = String(UUID().uuidString.prefix(6)).lowercased()
            backupFolder = parent.appendingPathComponent("\(baseName)-\(suffix)", isDirectory: true)
        }
        try fileManager.createDirectory(at: backupFolder, withIntermediateDirectories: true)

        guard fileManager.fileExists(atPath: folder.path) else {
            return backupFolder
        }
        let entries = try fileManager.contentsOfDirectory(atPath: folder.path)
        for name in entries where name == "Blobs" || name.hasPrefix("pano.sqlite") {
            let source = folder.appendingPathComponent(name)
            let destination = backupFolder.appendingPathComponent(name)
            try fileManager.moveItem(at: source, to: destination)
        }
        return backupFolder
    }

    private static func timestampString(from date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter.string(from: date)
    }
}
