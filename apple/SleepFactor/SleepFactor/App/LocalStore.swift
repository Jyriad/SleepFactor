import Foundation
import SleepFactorKit

/// A copy of the person's data on this phone, so the app opens at once and works without a connection.
/// iOS keeps the files encrypted until the phone is first unlocked.
struct LocalStore: Sendable {
    /// A change the server refused, kept so the person can see what was not saved.
    struct Refusal: Codable, Identifiable, Sendable {
        var id = UUID()
        let summary: String
        let reason: String
        let date: Date
    }

    struct Outbox: Codable, Sendable {
        var writes: [PendingWrite] = []
        var refusals: [Refusal] = []
    }

    private let folder: URL

    init(userID: UUID) {
        folder = URL.applicationSupportDirectory.appending(path: "people/\(userID.uuidString.lowercased())")
    }

    func loadSnapshot() -> Snapshot? { load("snapshot.json") }
    func loadOutbox() -> Outbox { load("outbox.json") ?? Outbox() }
    func save(_ snapshot: Snapshot) { save(snapshot, "snapshot.json") }
    func save(_ outbox: Outbox) { save(outbox, "outbox.json") }
    func erase() { try? FileManager.default.removeItem(at: folder) }

    private func load<T: Decodable>(_ name: String) -> T? {
        guard let data = try? Data(contentsOf: folder.appending(path: name)) else { return nil }
        return try? KitCoding.decoder().decode(T.self, from: data)
    }

    private func save<T: Encodable>(_ value: T, _ name: String) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var folder = folder
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
            try KitCoding.encoder().encode(value).write(
                to: folder.appending(path: name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            assertionFailure("Could not save \(name): \(error)")
        }
    }
}
