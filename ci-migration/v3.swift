import Foundation
import SwiftData
@Model final class MailMessage {
    var uid: String
    var toAddresses: [String]
    @Attribute(originalName: "tags") var tagList: [String]? = nil
    var tags: [String] {
        get { tagList ?? [] }
        set { tagList = newValue }
    }
    init(uid: String) { self.uid = uid; self.toAddresses = ["a@b.c"] }
}
@main struct Main {
    @MainActor static func main() throws {
        let c = try ModelContainer(for: MailMessage.self, configurations: ModelConfiguration(url: URL(fileURLWithPath: CommandLine.arguments[1])))
        let ctx = c.mainContext
        for m in try ctx.fetch(FetchDescriptor<MailMessage>(sortBy: [SortDescriptor(\.uid)])) {
            print("v3 read \(m.uid): \(m.tags)")
        }
        let n = try ctx.fetch(FetchDescriptor<MailMessage>(predicate: #Predicate { $0.tagList != nil }))
        print("v3 with a stored list: \(n.map(\.uid).sorted())")
        var d = FetchDescriptor<MailMessage>()
        d.propertiesToFetch = [\.uid, \.tagList]
        for m in try ctx.fetch(d) { print("v3 partial \(m.uid): \(m.tags)") }
        let m = try ctx.fetch(FetchDescriptor<MailMessage>(predicate: #Predicate { $0.uid == "old" }))[0]
        m.tags = ["y"]; try ctx.save()
        print("v3 wrote old: \(m.tags)")
    }
}
