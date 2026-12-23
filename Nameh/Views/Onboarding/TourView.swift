import SwiftUI
import UIKit

/// Where the buttons of the modules are on screen, for the tour's highlight. On the Mac the rail's buttons
/// report their frames here; on iPhone the tab bar's buttons are looked up in UIKit when a step is shown.
@Observable
@MainActor
final class TourTargets {
    static let shared = TourTargets()
    /// Mac: the rail's buttons, in global coordinates.
    private(set) var rail: [PhoneTab: CGRect] = [:]

    func set(_ item: PhoneTab, _ frame: CGRect) {
        if rail[item] != frame { rail[item] = frame }
    }
}

extension View {
    /// Reports the frame of a module's button in the Mac's rail, for the tour.
    func tourTarget(_ item: PhoneTab) -> some View {
        background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { TourTargets.shared.set(item, proxy.frame(in: .global)) }
                    .onChange(of: proxy.frame(in: .global)) { _, frame in TourTargets.shared.set(item, frame) }
            }
        }
    }
}

/// The tour: the app stays visible, dimmed, with a ring around the button of the module each step shows,
/// and a card that explains it. "Next" goes on; the first time it cannot be skipped.
struct TourOverlay: View {
    let select: (PhoneTab) -> Void
    let tabBar: [PhoneTab]
    let hasMore: Bool

    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.layoutDirection) private var direction
    /// iPhone and iPad: the tab bar's buttons, in window coordinates and in the order of the tabs.
    @State private var tabFrames: [CGRect]?
    @State private var pulse = false
    /// The card's height, so that on the Mac it can stand level with the highlighted button.
    @State private var cardHeight: CGFloat = 240

    private var onboarding: Onboarding { .shared }
    private var index: Int { min(max(onboarding.tourStep ?? 0, 0), TourStep.all.count - 1) }
    private var step: TourStep { TourStep.all[index] }
    private var isLast: Bool { index == TourStep.all.count - 1 }

    var body: some View {
        let hole = globalHole
        ZStack {
            // The dimmed app with a hole over the button; it takes every tap, so nothing beneath reacts.
            GeometryReader { proxy in
                let local = hole.map { localRect($0, in: proxy) }
                ZStack {
                    Dimming(hole: local)
                        .contentShape(Rectangle())
                        .onTapGesture {}
                    if let local {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(theme.accent, lineWidth: 3)
                            .frame(width: local.width + 12, height: local.height + 12)
                            .scaleEffect(pulse ? 1.08 : 1)
                            // Only the ring: an endless animation around the change itself would reach other views too.
                            .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulse)
                            .contentShape(Rectangle())
                            .onTapGesture { advance() }
                            .position(x: local.midX, y: local.midY)
                            .accessibilityHidden(true)
                    }
                }
            }
            .ignoresSafeArea()

            // The card, inside the safe area, beside the highlighted button.
            GeometryReader { proxy in
                let local = hole.map { localRect($0, in: proxy) }
                let place = placement(of: local, in: proxy.size)
                card
                    .environment(\.layoutDirection, direction)
                    .frame(maxWidth: 440)
                    .background {
                        GeometryReader { card in
                            Color.clear.onChange(of: card.size.height, initial: true) { _, height in cardHeight = height }
                        }
                    }
                    .padding(place.insets)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: place.alignment)
            }
            .padding(12)
        }
        // Frames are screen positions: the layers lay out left to right whatever the language.
        .environment(\.layoutDirection, .leftToRight)
        .onChange(of: index, initial: true) { _, new in
            if let target = TourStep.all[new].target { select(target) }
        }
        .task(id: index) {
            tabFrames = nil
            // After the switch to the step's module, when the tab bar has settled.
            try? await Task.sleep(for: .milliseconds(350))
            tabFrames = TabBarLocator.frames(count: tabBar.count + (hasMore ? 1 : 0))
            // Right after a change of language the bar still has its old direction: look again a little later.
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { tabFrames = TabBarLocator.frames(count: tabBar.count + (hasMore ? 1 : 0)) }
        }
        .onAppear {
            if DemoRun.oldSwap {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true }
            } else {
                pulse = true
            }
        }
    }

    // MARK: The card

    private var card: some View {
        let code = settings.uiLanguageCode
        let extra = Platform.isMac ? step.mac : step.touch
        let finishTitle: LocalizedStringKey = onboarding.replaying ? "Done" : "Start using Nameh"
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: step.icon)
                    .font(.title2)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(theme.accent, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(index + 1) / \(TourStep.all.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(theme.secondaryText)
                    Text(verbatim: step.title.resolved(code))
                        .font(.title3.bold())
                        .foregroundStyle(theme.text)
                }
                Spacer(minLength: 0)
                // The tour is never required: every step can end it (the last one has its own button).
                if !isLast {
                    Button {
                        finish()
                    } label: {
                        Text(onboarding.replaying ? "Close" : "Skip tour")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .keyboardShortcut(.cancelAction)
                }
            }
            Text(verbatim: step.body.resolved(code))
                .font(.callout)
                .foregroundStyle(theme.text)
                .fixedSize(horizontal: false, vertical: true)
            if let extra {
                Label {
                    Text(verbatim: extra.resolved(code)).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "lightbulb")
                }
                .font(.footnote)
                .foregroundStyle(theme.secondaryText)
            }
            if !Platform.isMac, let target = step.target, !tabBar.contains(target), hasMore {
                Label {
                    Text(verbatim: TourStep.underMore.resolved(code)).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: PhoneTab.more.icon)
                }
                .font(.footnote)
                .foregroundStyle(theme.secondaryText)
            }
            if step.setUpAI {
                Button {
                    AISetupCenter.present()
                } label: {
                    Label("Set up AI", systemImage: "wand.and.stars")
                }
                .buttonStyle(.bordered)
            }
            HStack(spacing: 10) {
                Dots(count: TourStep.all.count, current: index)
                Spacer(minLength: 8)
                if index > 0 {
                    Button("Back") { go(to: index - 1) }
                        .buttonStyle(.bordered)
                }
                Button {
                    advance()
                } label: {
                    Text(isLast ? finishTitle : "Next").fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 2)
        }
        .padding(18)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(theme.separator, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.25), radius: 22, y: 8)
        .animation(.easeInOut(duration: 0.25), value: index)
    }

    // MARK: Steps

    private func advance() {
        if isLast { finish() } else { go(to: index + 1) }
    }

    private func go(to new: Int) {
        withAnimation(.easeInOut(duration: 0.25)) { onboarding.tourStep = new }
    }

    private func finish() {
        let replay = onboarding.replaying
        withAnimation(.easeInOut(duration: 0.3)) { onboarding.finishTour() }
        select(replay ? .settings : .mail)
    }

    // MARK: Where the highlight and the card go

    /// The button of the step's module, in global (window) coordinates.
    private var globalHole: CGRect? {
        guard let target = step.target else { return nil }
        if Platform.isMac {
            guard let frame = TourTargets.shared.rail[target], frame.width > 1 else { return nil }
            return frame
        }
        guard let frames = tabFrames else { return nil }
        let position = tabBar.firstIndex(of: target) ?? (hasMore ? tabBar.count : nil)
        guard let position, position < frames.count else { return nil }
        return frames[position]
    }

    private func localRect(_ rect: CGRect, in proxy: GeometryProxy) -> CGRect {
        let origin = proxy.frame(in: .global).origin
        return rect.offsetBy(dx: -origin.x, dy: -origin.y)
    }

    private struct Placement {
        var alignment: Alignment
        var insets: EdgeInsets
    }

    /// No button: in the middle. The Mac's rail: beside it. A tab bar: above (or below) it.
    private func placement(of hole: CGRect?, in size: CGSize) -> Placement {
        guard let hole else { return Placement(alignment: .center, insets: EdgeInsets()) }
        if Platform.isMac {
            // Level with the button, as far as the window allows.
            let top = min(max(0, hole.midY - cardHeight / 2), max(0, size.height - cardHeight))
            if hole.midX < size.width / 2 {
                return Placement(alignment: .topLeading, insets: EdgeInsets(top: top, leading: max(0, hole.maxX + 24), bottom: 0, trailing: 0))
            }
            return Placement(alignment: .topTrailing, insets: EdgeInsets(top: top, leading: 0, bottom: 0, trailing: max(0, size.width - hole.minX + 24)))
        }
        if hole.midY > size.height / 2 {
            return Placement(alignment: .bottom, insets: EdgeInsets(top: 0, leading: 0, bottom: max(0, size.height - hole.minY + 18), trailing: 0))
        }
        return Placement(alignment: .top, insets: EdgeInsets(top: max(0, hole.maxY + 18), leading: 0, bottom: 0, trailing: 0))
    }
}

/// The app dimmed, with a rounded hole over the highlighted button.
private struct Dimming: View {
    let hole: CGRect?

    var body: some View {
        Canvas { context, size in
            var path = Path(CGRect(origin: .zero, size: size))
            if let hole {
                path.addPath(Path(roundedRect: hole.insetBy(dx: -6, dy: -6), cornerRadius: 12, style: .continuous))
            }
            context.fill(path, with: .color(.black.opacity(0.5)), style: FillStyle(eoFill: true))
        }
    }
}

private struct Dots: View {
    let count: Int
    let current: Int
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<count, id: \.self) { i in
                Circle()
                    .fill(i == current ? theme.accent : theme.secondaryText.opacity(0.3))
                    .frame(width: 6, height: 6)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Finds the buttons of the tab bar (iPhone, iPad with the tab bar at the bottom) in UIKit.
@MainActor
enum TabBarLocator {
    /// The frames of the tab bar's buttons in window coordinates, in the order of the tabs.
    /// None when the tab bar is not found or does not show `count` buttons (then no ring is drawn).
    static func frames(count: Int) -> [CGRect]? {
        guard !Platform.isMac, count > 0, let bar = currentBar() else { return nil }
        let all = descendants(of: bar).filter(visible)
        // Systems differ: plain controls in the bar, or buttons deeper inside its glass platter (iOS 26),
        // where a button can be drawn twice. The first way that finds one position per tab wins.
        let ways: [[UIView]] = [
            bar.subviews.filter { $0 is UIControl && visible($0) },
            all.filter { $0 is UIControl },
            all.filter { name($0).contains("Tab") && name($0).contains("Button") },
            all.filter { $0.isAccessibilityElement && !($0.accessibilityLabel ?? "").isEmpty },
        ]
        for views in ways {
            var frames = distinct(views.map { $0.convert($0.bounds, to: nil) }, in: bar)
            guard frames.count == count else { continue }
            if bar.effectiveUserInterfaceLayoutDirection == .rightToLeft { frames.reverse() }
            return frames
        }
        return nil
    }

    /// The UI check's log: what the tab bar is made of on this system.
    static func describe() -> String {
        guard let bar = currentBar() else { return "no tab bar" }
        return ([bar] + descendants(of: bar)).filter(visible).map { view in
            let f = view.convert(view.bounds, to: nil)
            return "\(name(view)) \(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))"
                + (view is UIControl ? " control" : "")
                + (view.isAccessibilityElement ? " ax=\(view.accessibilityLabel ?? "")" : "")
        }.joined(separator: "\n")
    }

    private static func currentBar() -> UITabBar? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow),
              let bar = tabBar(in: window), !bar.isHidden, bar.alpha > 0.01, bar.window != nil else { return nil }
        return bar
    }

    /// One frame per position, the biggest of those there (a button rather than its icon or title), left to right.
    /// Only frames inside the bar and of a button's size count.
    private static func distinct(_ frames: [CGRect], in bar: UITabBar) -> [CGRect] {
        let area = bar.convert(bar.bounds, to: nil).insetBy(dx: -2, dy: -2)
        var kept: [CGRect] = []
        for frame in frames.sorted(by: { $0.width * $0.height > $1.width * $1.height })
        where area.contains(frame) && frame.width >= 24 && frame.height >= 24 && frame.width < area.width * 0.6 {
            if !kept.contains(where: { abs($0.midX - frame.midX) < 12 }) { kept.append(frame) }
        }
        return kept.sorted { $0.minX < $1.minX }
    }

    private static func name(_ view: UIView) -> String { String(describing: type(of: view)) }

    private static func visible(_ view: UIView) -> Bool {
        !view.isHidden && view.alpha > 0.01 && view.bounds.width > 1 && view.bounds.height > 1
    }

    private static func tabBar(in view: UIView) -> UITabBar? {
        if let bar = view as? UITabBar { return bar }
        for sub in view.subviews {
            if let bar = tabBar(in: sub) { return bar }
        }
        return nil
    }

    private static func descendants(of view: UIView) -> [UIView] {
        view.subviews + view.subviews.flatMap { descendants(of: $0) }
    }
}
