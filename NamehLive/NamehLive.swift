import ActivityKit
import SwiftUI
import WidgetKit

@main
struct NamehLiveBundle: WidgetBundle {
    var body: some Widget {
        ReportTimerLiveActivity()
        BoardWidget()
    }
}

/// A running report timer: on the lock screen, in the Dynamic Island and in the banner when the app is in the background.
/// The time counts by itself; the app only starts and ends the activity.
struct ReportTimerLiveActivity: Widget {
    private static let link = URL(string: "nameh://reports")

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ReportTimerAttributes.self) { context in
            LockScreenTimer(state: context.state, color: Color(liveHex: context.attributes.colorHex))
                .widgetURL(Self.link)
        } dynamicIsland: { context in
            let color = Color(liveHex: context.attributes.colorHex)
            let running = context.state.start...Date.distantFuture
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "timer")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(color)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(timerInterval: running, countsDown: false)
                        .font(.title3.monospacedDigit().weight(.semibold))
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 96, alignment: .trailing)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 2) {
                        Text(verbatim: context.state.title).font(.headline).lineLimit(1)
                        Text(context.state.start, style: .relative)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            } compactLeading: {
                Image(systemName: "timer").foregroundStyle(color)
            } compactTrailing: {
                Text(timerInterval: running, countsDown: false)
                    .monospacedDigit()
                    .frame(maxWidth: 52)
                    .foregroundStyle(color)
            } minimal: {
                Image(systemName: "timer").foregroundStyle(color)
            }
            .widgetURL(Self.link)
            .keylineTint(color)
        }
    }
}

private struct LockScreenTimer: View {
    let state: ReportTimerAttributes.ContentState
    let color: Color

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "timer")
                .font(.title.weight(.semibold))
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: state.title)
                    .font(.headline)
                    .lineLimit(2)
                // "12 minutes", later "1 hour, 5 minutes": counts by itself.
                Text(state.start, style: .relative)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(timerInterval: state.start...Date.distantFuture, countsDown: false)
                .font(.title2.monospacedDigit().weight(.semibold))
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 120, alignment: .trailing)
        }
        .padding(16)
    }
}

extension Color {
    init(liveHex hex: String) {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let value = UInt64(digits, radix: 16) ?? 0x3B5BDB
        self.init(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}
