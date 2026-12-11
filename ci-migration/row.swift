import Foundation
import SwiftData
@Model final class MailMessage {
    @Attribute(.unique) var uid: String
    var fromAddress: String
    var fromName: String
    var subject: String
    var preview: String
    @Attribute(.externalStorage) var rawSource: Data? = nil
    var plainBody: String?
    var isRead: Bool
    var tags: [String] = []
    var toAddresses: [String] = ["x@y.z"]
    var htmlBody: String? = nil
    init(uid: String, subject: String) {
        self.uid = uid; fromAddress = "a@b.c"; fromName = "A"; self.subject = subject; preview = "p"; isRead = false
    }
}
func step(_ s: String, _ f: () -> Any) { print("  read \(s): ", terminator: ""); fflush(stdout); print(f()); fflush(stdout) }
func row(_ m: MailMessage) {
    step("isDeleted") { m.isDeleted }
    step("context") { m.modelContext == nil ? "nil" : "set" }
    step("fromName") { m.fromName }
    step("isRead") { m.isRead }
    step("subject") { m.subject }
    step("tags") { m.tags }
    step("preview") { m.preview }
    step("toAddresses") { m.toAddresses }
    step("plainBody") { m.plainBody ?? "nil" }
    step("htmlBody") { m.htmlBody ?? "nil" }
}
func touch(_ m: MailMessage) { _ = (m.tags, m.toAddresses, m.plainBody, m.htmlBody, m.rawSource, m.fromName, m.subject, m.preview, m.isRead) }
@main struct Main {
    @MainActor static func main() throws {
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        let scenario = CommandLine.arguments[2]
        let c = try ModelContainer(for: MailMessage.self, configurations: ModelConfiguration(url: url))
        let ctx = c.mainContext
        for i in 0..<3 { ctx.insert(MailMessage(uid: "m\(i)", subject: "s\(i)")) }
        try ctx.save()
        // A fresh context, like the app after launch, with the list's partial fetch.
        let list = ModelContext(c)
        var d = FetchDescriptor<MailMessage>(sortBy: [SortDescriptor(\.uid)])
        d.propertiesToFetch = [\.uid, \.fromAddress, \.fromName, \.subject, \.preview, \.isRead, \.tags]
        let rows = try list.fetch(d)
        let m = rows[0]
        print("scenario \(scenario)")
        switch scenario {
        case "baseline": break
        case "delete-save": list.delete(m); try list.save()
        case "delete": list.delete(m)
        case "body":
            let full = try list.fetch(FetchDescriptor<MailMessage>(predicate: #Predicate { $0.uid == "m0" }))[0]
            print("  same instance: \(full === m)")
            full.plainBody = String(repeating: "b", count: 5000); full.rawSource = Data(count: 200_000); full.isRead = true
            try list.save()
        case "upsert":
            let dup = MailMessage(uid: "m0", subject: "again"); list.insert(dup); try list.save()
        case "upsert-other":
            let other = ModelContext(c); other.insert(MailMessage(uid: "m0", subject: "again")); try other.save()
        case "other-delete":
            let other = ModelContext(c)
            let o = try other.fetch(FetchDescriptor<MailMessage>(predicate: #Predicate { $0.uid == "m0" }))[0]
            other.delete(o); try other.save()
        case "touch-delete-save":
            touch(m); list.delete(m); try list.save()
        case "render-refetch-delete":
            _ = m.tags; m.isRead = true; try list.save(); _ = try list.fetch(d)
            list.delete(m); try list.save()
        case "render-refetch-touch-delete":
            _ = m.tags; m.isRead = true; try list.save(); _ = try list.fetch(d)
            touch(m); list.delete(m); try list.save()
        case "refetch-after-save":
            m.isRead = true; try list.save()
            _ = try list.fetch(d)
        default: print("unknown")
        }
        row(m)
        print("  ok")
    }
}
