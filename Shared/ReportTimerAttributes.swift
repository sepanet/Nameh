import Foundation
#if canImport(ActivityKit) && !targetEnvironment(macCatalyst)
import ActivityKit

/// A running report timer as the lock screen and the Dynamic Island show it.
/// Used by the app (which starts and ends it) and by the NamehLive extension (which draws it).
struct ReportTimerAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var start: Date
    }

    /// The timer's id in the app.
    var timerID: String
    /// The category colour, "#RRGGBB".
    var colorHex: String
}
#endif
