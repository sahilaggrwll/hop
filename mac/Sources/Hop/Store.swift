import Foundation

/// The paired phone, kept in a file only this user can read.
struct Pairing: Codable {
    var key: Data
    var phone: String

    private static var file: URL {
        URL.applicationSupportDirectory.appending(path: "Hop/pairing.json")
    }

    static func load() -> Pairing? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Pairing.self, from: $0) }
    }

    func save() throws {
        let folder = Self.file.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? FileManager.default.removeItem(at: Self.file)
        let made = FileManager.default.createFile(
            atPath: Self.file.path, contents: try JSONEncoder().encode(self),
            attributes: [.posixPermissions: 0o600])
        if !made { throw CocoaError(.fileWriteUnknown) }
    }

    static func forget() { try? FileManager.default.removeItem(at: file) }
}
