// CI check (macui.yml): shows why the database must be opened with `cloudKitDatabase: .none`.
// With the iCloud entitlement SwiftData's default is to mirror the store to CloudKit, which refuses
// models with unique attributes – Nameh's models have them, so opening the store failed on launch (12.0/12.1).
import Foundation
import SwiftData

@Model final class Item {
    @Attribute(.unique) var id: UUID = UUID()
    init() {}
}

@main enum Check {
    static func main() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let schema = Schema([Item.self])
        do {
            _ = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: dir.appendingPathComponent("a.store"),
                                                                                 cloudKitDatabase: .private("iCloud.app.nameh.ios")))
            print("CloudKit mirroring: opened (no error)")
        } catch {
            print("CloudKit mirroring: FAILED – \(error)")
        }
        do {
            _ = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: dir.appendingPathComponent("b.store"),
                                                                                 cloudKitDatabase: .none))
            print("cloudKitDatabase .none: opened")
        } catch {
            print("cloudKitDatabase .none: FAILED – \(error)")
            exit(1)
        }
    }
}
