import SwiftUI
import UIKit
import GameController

/// Whether keys can be pressed: a Mac, or an iPad or iPhone with a hardware keyboard.
enum HardwareKeyboard {
    static var connected: Bool { Platform.isMac || GCKeyboard.coalesced != nil }
}

/// Keys for a list of suggestions under a text field.
enum SuggestionKey {
    case up, down, enter, escape
}

/// Up and down arrow, Return (and Escape if asked for) for a list of suggestions under a text field: the address
/// suggestions in the composer and the search over everything on the Mac. While the list is shown these keys reach
/// the list before the text field can use them to move the cursor; otherwise they do what they always do.
/// Put it in the background of the text field (or of the list next to it), so both share the same window content.
struct SuggestionKeys: UIViewRepresentable {
    var active: Bool
    var keys: [SuggestionKey] = [.up, .down, .enter]
    var onKey: (SuggestionKey) -> Void

    func makeUIView(context: Context) -> SuggestionKeysView { SuggestionKeysView() }

    func updateUIView(_ view: SuggestionKeysView, context: Context) {
        view.onKey = onKey
        view.setActive(active, keys: keys)
    }

    static func dismantleUIView(_ view: SuggestionKeysView, coordinator: ()) {
        view.setActive(false, keys: [])
    }
}

final class SuggestionKeysView: UIView {
    var onKey: ((SuggestionKey) -> Void)?
    /// The list whose keys are on: the one shown last.
    fileprivate static weak var current: SuggestionKeysView?
    /// Every list whose keys are on, in every window.
    fileprivate static let active = NSHashTable<SuggestionKeysView>.weakObjects()
    private weak var host: UIViewController?
    private var commands: [UIKeyCommand] = []
    private var wanted: [SuggestionKey] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) { nil }

    func setActive(_ on: Bool, keys: [SuggestionKey]) {
        if on {
            if keys != wanted { uninstall() }
            wanted = keys
            install()
        } else {
            wanted = []
            uninstall()
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { uninstall() } else if !wanted.isEmpty { install() }
    }

    /// The list whose keys each window's view controller carries (several windows on the Mac: the composer and
    /// the main window each have their own; a key goes to the list of the window it was pressed in).
    fileprivate static let owners = NSMapTable<UIViewController, SuggestionKeysView>.weakToWeakObjects()

    private func install() {
        Self.current = self
        Self.active.add(self)
        if let host { Self.owners.setObject(self, forKey: host) }
        guard commands.isEmpty, window != nil, let vc = nearestViewController() else { return }
        commands = wanted.map { key in
            let input: String = switch key {
            case .up: UIKeyCommand.inputUpArrow
            case .down: UIKeyCommand.inputDownArrow
            case .enter: "\r"
            case .escape: UIKeyCommand.inputEscape
            }
            let command = UIKeyCommand(input: input, modifierFlags: [], action: #selector(UIViewController.namehSuggestionKey(_:)))
            // Before the text field moves its cursor (or sends Return).
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
        commands.forEach(vc.addKeyCommand)
        host = vc
        Self.owners.setObject(self, forKey: vc)
    }

    private func uninstall() {
        if Self.current === self { Self.current = nil }
        Self.active.remove(self)
        if let host, Self.owners.object(forKey: host) === self { Self.owners.removeObject(forKey: host) }
        if let host { commands.forEach(host.removeKeyCommand) }
        commands = []
        host = nil
    }

    private func nearestViewController() -> UIViewController? {
        var responder: UIResponder? = self
        while let next = responder?.next {
            if let vc = next as? UIViewController { return vc }
            responder = next
        }
        return nil
    }

    fileprivate func handle(_ input: String?) {
        switch input {
        case UIKeyCommand.inputUpArrow: onKey?(.up)
        case UIKeyCommand.inputDownArrow: onKey?(.down)
        case "\r": onKey?(.enter)
        case UIKeyCommand.inputEscape: onKey?(.escape)
        default: break
        }
    }
}

extension UIViewController {
    /// The key goes to the list of the window it was pressed in. The first view controller on the way from the text
    /// field gets it, which need not be the one the list put its keys on.
    @objc func namehSuggestionKey(_ sender: UIKeyCommand) {
        let window = viewIfLoaded?.window
        let inWindow = SuggestionKeysView.active.allObjects.filter { $0.window != nil && $0.window === window }
        let target = SuggestionKeysView.owners.object(forKey: self)
            ?? (inWindow.contains { $0 === SuggestionKeysView.current } ? SuggestionKeysView.current : inWindow.last)
            ?? SuggestionKeysView.current
        target?.handle(sender.input)
    }
}
