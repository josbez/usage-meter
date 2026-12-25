import Foundation

/// The log can name plans and sources in use: only this user may read it (0600).
let logPermissions: [FileAttributeKey: Any] = [.posixPermissions: 0o600]

/// Adds a line to the log. Past `maxBytes` the file moves to `.1`; one older
/// generation is enough to look back a while.
public func appendToLog(_ data: Data, at path: URL, maxBytes: Int) {
    let fm = FileManager.default
    if let size = (try? fm.attributesOfItem(atPath: path.path))?[.size] as? Int, size > maxBytes {
        let old = path.appendingPathExtension("1")
        try? fm.removeItem(at: old)
        try? fm.moveItem(at: path, to: old)
    }
    if let h = try? FileHandle(forWritingTo: path) {
        h.seekToEndOfFile(); h.write(data); try? h.close()
    } else {
        fm.createFile(atPath: path.path, contents: data, attributes: logPermissions)
    }
}

/// Logs made by a version before 3.9 were readable for everyone on the Mac. Once per start.
public func restrictLog(at path: URL) {
    for p in [path, path.appendingPathExtension("1")] {
        try? FileManager.default.setAttributes(logPermissions, ofItemAtPath: p.path)
    }
}
