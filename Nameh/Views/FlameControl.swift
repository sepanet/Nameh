import SwiftUI

/// A small gas flame that shows how important a task is: a tiny blue flame when it can wait,
/// a big orange-red one when it burns.
struct FlameView: View {
    /// 0…1
    var heat: Double
    var size: CGFloat = 22
    /// A gentle flicker (only for the big control; rows stay still to save battery).
    var flicker = false

    private static let stops: [(Double, (Double, Double, Double))] = [
        (0, (0.25, 0.52, 1.0)),     // blue gas flame
        (0.45, (1.0, 0.70, 0.15)),  // yellow-orange
        (0.75, (1.0, 0.45, 0.10)),  // orange
        (1, (0.93, 0.16, 0.12)),    // red
    ]

    static func color(_ heat: Double) -> Color {
        let h = min(max(heat, 0), 1)
        var lower = stops[0], upper = stops[stops.count - 1]
        for (a, b) in zip(stops, stops.dropFirst()) where h >= a.0 && h <= b.0 { lower = a; upper = b; break }
        let t = upper.0 == lower.0 ? 0 : (h - lower.0) / (upper.0 - lower.0)
        func mix(_ x: Double, _ y: Double) -> Double { x + (y - x) * t }
        return Color(red: mix(lower.1.0, upper.1.0), green: mix(lower.1.1, upper.1.1), blue: mix(lower.1.2, upper.1.2))
    }

    /// Short words for the level, used next to the big control and for VoiceOver.
    static func label(_ heat: Double) -> LocalizedStringKey {
        switch heat {
        case ..<0.15: "Can wait"
        case ..<0.45: "A little important"
        case ..<0.75: "Important"
        default: "Burning"
        }
    }

    var body: some View {
        if flicker {
            TimelineView(.animation(minimumInterval: 1 / 15)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                flame(wobble: 1 + 0.045 * sin(t * 11) * (0.3 + heat), sway: 0.06 * sin(t * 7.3) * heat)
            }
        } else {
            flame(wobble: 1, sway: 0)
        }
    }

    private func flame(wobble: Double, sway: Double) -> some View {
        let h = min(max(heat, 0), 1)
        let scale = (0.38 + 0.62 * h) * wobble
        return ZStack(alignment: .bottom) {
            Image(systemName: "flame.fill")
                .font(.system(size: size))
                .foregroundStyle(LinearGradient(colors: [Self.color(h), Self.color(min(h + 0.25, 1)).opacity(0.85)],
                                                startPoint: .top, endPoint: .bottom))
                .shadow(color: Self.color(h).opacity(0.25 + 0.35 * h), radius: 2 + 4 * h)
            Image(systemName: "flame.fill")
                .font(.system(size: size * 0.48))
                .foregroundStyle(h < 0.3 ? Color(red: 0.75, green: 0.9, blue: 1) : Color(red: 1, green: 0.93, blue: 0.6))
                .offset(y: -size * 0.03)
        }
        .scaleEffect(scale, anchor: .bottom)
        .rotationEffect(.radians(sway), anchor: .bottom)
        .frame(width: size * 1.15, height: size * 1.2, alignment: .bottom)
        .animation(.spring(duration: 0.25), value: h)
    }
}

/// The flame in a task row: drag up for more important, down for less.
struct FlameKnob: View {
    let heat: Double
    var enabled = true
    var onChange: (Double) -> Void
    @State private var start: Double?
    @State private var live: Double?
    @Environment(\.theme) private var theme

    var body: some View {
        let h = live ?? heat
        FlameView(heat: enabled ? h : 0, size: 19)
            .opacity(enabled ? 1 : 0.35)
            .frame(width: 34, height: 36)
            .overlay(alignment: .trailing) {
                if live != nil {
                    // A small gauge while dragging.
                    ZStack(alignment: .bottom) {
                        Capsule().fill(theme.secondaryText.opacity(0.2))
                        Capsule().fill(FlameView.color(h)).frame(height: max(4, 30 * h))
                    }
                    .frame(width: 4, height: 30)
                    .offset(x: 6)
                    .transition(.opacity)
                }
            }
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { g in
                        guard enabled else { return }
                        if start == nil { start = heat }
                        let moved = Double(g.translation.height) / 110
                        live = min(max((start ?? heat) - moved, 0), 1)
                    }
                    .onEnded { _ in
                        if let live { onChange((live * 20).rounded() / 20) }
                        live = nil
                        start = nil
                    }
            )
            .sensoryFeedback(.selection, trigger: Int((h * 10).rounded()))
            .accessibilityElement()
            .accessibilityLabel(Text("Importance"))
            .accessibilityValue(Text(FlameView.label(heat)))
            .accessibilityHint(Text("Drag up or down to change how important this is."))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: onChange(min(heat + 0.1, 1))
                case .decrement: onChange(max(heat - 0.1, 0))
                @unknown default: break
                }
            }
    }
}

/// The big flame control in the task editor: drag along the track (or on the flame) to turn it up or down.
struct FlameSlider: View {
    @Binding var heat: Double
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Importance")
                Spacer()
                Text(FlameView.label(heat))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(FlameView.color(heat))
                    .contentTransition(.opacity)
            }
            GeometryReader { geo in
                let w = max(geo.size.width, 1)
                let flame: CGFloat = 40
                ZStack(alignment: .bottomLeading) {
                    Capsule()
                        .fill(LinearGradient(colors: [FlameView.color(0), FlameView.color(0.5), FlameView.color(1)],
                                             startPoint: .leading, endPoint: .trailing))
                        .opacity(0.22)
                        .frame(height: 8)
                    Capsule()
                        .fill(LinearGradient(colors: [FlameView.color(0), FlameView.color(heat)],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(8, w * heat), height: 8)
                    FlameView(heat: heat, size: flame, flicker: true)
                        .offset(x: min(max(w * heat - flame * 0.57, 0), w - flame * 1.15), y: -6)
                        .allowsHitTesting(false)
                }
                .frame(width: w, height: geo.size.height, alignment: .bottomLeading)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                    let x = Double(min(max(g.location.x / w, 0), 1))
                    heat = (x * 20).rounded() / 20
                })
            }
            .frame(height: 62)
            // Low on the left, high on the right, in every language.
            .environment(\.layoutDirection, .leftToRight)
            .sensoryFeedback(.selection, trigger: Int((heat * 10).rounded()))
            .accessibilityElement()
            .accessibilityLabel(Text("Importance"))
            .accessibilityValue(Text(FlameView.label(heat)))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: heat = min(heat + 0.1, 1)
                case .decrement: heat = max(heat - 0.1, 0)
                @unknown default: break
                }
            }
        }
    }
}
