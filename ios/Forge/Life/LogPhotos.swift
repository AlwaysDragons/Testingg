import Foundation

/// Photos attached to logs. They stay on this device (complete file protection), like progress photos by default;
/// the log row only stores the file name in `data.photo_local`, so nothing new is uploaded and no column is needed.
enum LogPhotos {
    static let key = "photo_local"

    static func name(_ log: LogEntry) -> String? { log.data[key]?.string }

    static func url(_ name: String) -> URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("log-photos", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(name)
    }

    /// The photo for a log, if its file is on this device.
    static func url(for log: LogEntry) -> URL? {
        guard let n = name(log) else { return nil }
        let u = url(n)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    /// Saves JPEG data and returns its file name, or nil if it couldn't be written.
    static func save(_ data: Data) -> String? {
        let name = UUID().uuidString.lowercased() + ".jpg"
        #if os(iOS)
        let ok = (try? data.write(to: url(name), options: [.atomic, .completeFileProtection])) != nil
        #else
        let ok = (try? data.write(to: url(name), options: [.atomic])) != nil
        #endif
        return ok ? name : nil
    }

    static func remove(_ name: String?) {
        guard let name, !name.contains("/") else { return }
        try? FileManager.default.removeItem(at: url(name))
    }
}
