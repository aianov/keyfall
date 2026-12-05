import Foundation

/// File access that also works for iCloud Drive folders: every read and write is coordinated,
/// so files that are only in the cloud get downloaded first and edits sync correctly.
enum Disk {
    static let queue = DispatchQueue(label: "keyfall.disk", qos: .utility)

    static func read(_ url: URL) throws -> Data {
        var result: Result<Data, Error> = .failure(CocoaError(.fileReadUnknown))
        var coordError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordError) { u in
            result = Result { try Data(contentsOf: u) }
        }
        if let coordError { throw coordError }
        return try result.get()
    }

    static func write(_ data: Data, to url: URL) throws {
        var result: Result<Void, Error> = .success(())
        var coordError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordError) { u in
            result = Result { try data.write(to: u, options: .atomic) }
        }
        if let coordError { throw coordError }
        try result.get()
    }

    static func copy(_ src: URL, to dst: URL) throws {
        var result: Result<Void, Error> = .success(())
        var coordError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: src, options: [], writingItemAt: dst, options: .forReplacing, error: &coordError) { a, b in
            result = Result {
                if FileManager.default.fileExists(atPath: b.path) { try FileManager.default.removeItem(at: b) }
                try FileManager.default.copyItem(at: a, to: b)
            }
        }
        if let coordError { throw coordError }
        try result.get()
    }

    static func move(_ src: URL, to dst: URL) throws {
        var result: Result<Void, Error> = .success(())
        var coordError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: src, options: .forMoving, writingItemAt: dst, options: .forReplacing, error: &coordError) { a, b in
            result = Result { try FileManager.default.moveItem(at: a, to: b) }
        }
        if let coordError { throw coordError }
        try result.get()
    }

    static func remove(_ url: URL) throws {
        var result: Result<Void, Error> = .success(())
        var coordError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &coordError) { u in
            result = Result { try FileManager.default.removeItem(at: u) }
        }
        if let coordError { throw coordError }
        try result.get()
    }

    static func mkdir(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    /// Lists a folder; iCloud placeholders like `.name.icloud` come back under their real name.
    static func list(_ url: URL) -> [URL] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: url.path) else { return [] }
        var out: [URL] = []
        for name in names {
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                let real = String(name.dropFirst().dropLast(7))
                let u = url.appendingPathComponent(real)
                try? fm.startDownloadingUbiquitousItem(at: u)
                out.append(u)
            } else if !name.hasPrefix(".") {
                out.append(url.appendingPathComponent(name))
            }
        }
        return out
    }

    static func exists(_ url: URL) -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) { return true }
        let ph = url.deletingLastPathComponent().appendingPathComponent("." + url.lastPathComponent + ".icloud")
        return fm.fileExists(atPath: ph.path)
    }

    static func isDirectory(_ url: URL) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &dir) && dir.boolValue
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static let compactEncoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.withoutEscapingSlashes]
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
