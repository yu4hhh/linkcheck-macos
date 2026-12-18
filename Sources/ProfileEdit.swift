import Darwin
import Foundation

/// Only undo a write if the on-disk bytes still match what we installed.
struct ProfileEdit {
    let original: Data
    let replacement: Data

    func apply(to url: URL, backup: URL) throws {
        guard try Data(contentsOf: url) == original else { throw EditError.changed }
        let mode = try Self.permissions(at: url)
        try Self.install(original, at: backup, mode: 0o600)
        guard try Data(contentsOf: url) == original else { throw EditError.changed }
        try Self.install(replacement, at: url, mode: mode)
    }

    func undo(at url: URL) throws {
        guard try Data(contentsOf: url) == replacement else { throw EditError.changed }
        try Self.install(original, at: url, mode: Self.permissions(at: url))
    }

    enum EditError: Error { case changed, unsupportedFile }

    private static func permissions(at url: URL) throws -> NSNumber {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard (attributes[.type] as? FileAttributeType) == .typeRegular,
              let mode = attributes[.posixPermissions] as? NSNumber else { throw EditError.unsupportedFile }
        return mode
    }

    private static func install(_ bytes: Data, at url: URL, mode: NSNumber) throws {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent().appendingPathComponent(".linkcheck-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        let staged = dir.appendingPathComponent("profile")
        try bytes.write(to: staged)
        try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: staged.path)
        guard Darwin.rename(staged.path, url.path) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }
}
