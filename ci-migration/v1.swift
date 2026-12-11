import Foundation
import SwiftData
@Model final class MailMessage {
    var uid: String
    var toAddresses: [String]
    init(uid: String) { self.uid = uid; self.toAddresses = ["a@b.c"] }
}
@main struct Main {
    @MainActor static func main() throws {
        let c = try ModelContainer(for: MailMessage.self, configurations: ModelConfiguration(url: URL(fileURLWithPath: CommandLine.arguments[1])))
        c.mainContext.insert(MailMessage(uid: "old"))
        try c.mainContext.save()
        print("v1: saved an e-mail without tags")
    }
}
