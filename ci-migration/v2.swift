import Foundation
import SwiftData
@Model final class MailMessage {
    var uid: String
    var toAddresses: [String]
    var tags: [String] = []
    init(uid: String) { self.uid = uid; self.toAddresses = ["a@b.c"] }
}
@main struct Main {
    @MainActor static func main() throws {
        let c = try ModelContainer(for: MailMessage.self, configurations: ModelConfiguration(url: URL(fileURLWithPath: CommandLine.arguments[1])))
        let ctx = c.mainContext
        if CommandLine.arguments.count > 2 {
            for m in try ctx.fetch(FetchDescriptor<MailMessage>(sortBy: [SortDescriptor(\.uid)])) {
                print("v2 read \(m.uid): ", terminator: ""); fflush(stdout)
                print(m.tags)
            }
            return
        }
        let m = MailMessage(uid: "new"); m.tags = ["x"]
        ctx.insert(m)
        try ctx.save()
        print("v2: saved an e-mail with tags")
    }
}
