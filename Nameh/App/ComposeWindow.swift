import SwiftUI
import UIKit

/// Messages being written in their own window on the Mac, by window ID.
@MainActor
final class ComposeRegistry {
    static let shared = ComposeRegistry()
    private var contexts: [UUID: ComposeContext] = [:]

    func store(_ context: ComposeContext) { contexts[context.id] = context }

    /// The message for a window; a window brought back after a restart starts empty.
    func take(_ id: UUID?) -> ComposeContext {
        guard let id, let context = contexts.removeValue(forKey: id) else { return ComposeContext() }
        return context
    }
}

/// Closes the composer: the sheet on iPhone and iPad, the window on the Mac.
struct CloseComposerKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    var closeComposer: (() -> Void)? {
        get { self[CloseComposerKey.self] }
        set { self[CloseComposerKey.self] = newValue }
    }
}

/// A new message in a window of its own (Mac). It can be resized, moved aside and kept open next to the mail.
struct ComposeWindow: View {
    let id: UUID?
    @Environment(SettingsStore.self) private var settings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var context: ComposeContext?
    @State private var lookup = LookupCoordinator()

    var body: some View {
        let theme = settings.theme(for: colorScheme)
        Group {
            if let context {
                ComposeView(context: context)
            } else {
                Color.clear
            }
        }
        .environment(\.theme, theme)
        .environment(\.calendar, settings.calendar)
        .environment(lookup)
        .environment(\.closeComposer, { close() })
        .tint(theme.accent)
        .background(WindowSceneReader { scene in
            scene.sizeRestrictions?.minimumSize = CGSize(width: 640, height: 520)
        })
        .background(KeyWindowReader { isKey in CommandCenter.shared.composerIsKey = isKey })
        .onAppear { if context == nil { context = ComposeRegistry.shared.take(id) } }
        .onDisappear { CommandCenter.shared.composerIsKey = false }
    }

    private func close() {
        CommandCenter.shared.composerIsKey = false
        if let id { dismissWindow(id: ComposeWindow.sceneID, value: id) } else { dismissWindow() }
    }

    static let sceneID = "compose"
}

/// Tells whether the window a view lives in is the key (front) window.
struct KeyWindowReader: UIViewRepresentable {
    var onChange: (Bool) -> Void

    func makeUIView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onChange = onChange
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: ReaderView, context: Context) { view.onChange = onChange }

    final class ReaderView: UIView {
        var onChange: ((Bool) -> Void)?
        nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

        override func didMoveToWindow() {
            super.didMoveToWindow()
            observers.forEach { NotificationCenter.default.removeObserver($0) }
            observers = []
            guard let window else { return }
            let center = NotificationCenter.default
            observers.append(center.addObserver(forName: UIWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onChange?(true) }
            })
            observers.append(center.addObserver(forName: UIWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onChange?(false) }
            })
            onChange?(window.isKeyWindow)
        }

        deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }
    }
}

/// Opens a composer: a sheet on iPhone and iPad, a separate window on the Mac.
struct ComposerPresenter: ViewModifier {
    @Binding var item: ComposeContext?
    @Environment(\.openWindow) private var openWindow

    @ViewBuilder
    func body(content: Content) -> some View {
        if Platform.isMac {
            content.onChange(of: item?.id) { _, _ in
                guard let context = item else { return }
                ComposeRegistry.shared.store(context)
                openWindow(id: ComposeWindow.sceneID, value: context.id)
                item = nil
            }
        } else {
            content.sheet(item: $item) { ComposeView(context: $0) }
        }
    }
}

extension View {
    /// Shows `item` in a composer while it is set (a window of its own on the Mac).
    func composer(item: Binding<ComposeContext?>) -> some View {
        modifier(ComposerPresenter(item: item))
    }
}
