import SwiftUI
import UIKit
import WebKit

// MARK: - Reading mode (clean, fully customisable text)

struct ReadingView: View {
    let text: String
    /// A temporary reading style; nil uses the saved settings.
    var reading: ReadingSettings? = nil
    @Environment(SettingsStore.self) private var settings
    @Environment(LookupCoordinator.self) private var lookup
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let r = reading ?? settings.data.reading
        ReadableTextView(
            attributed: ReadingFormatter.attributed(text, settings: r, theme: theme),
            accent: UIColor(theme.accent),
            showRuler: r.readingRuler,
            onAction: { action, selection in
                switch action {
                case .dictionary: lookup.lookup(selection, context: text)
                case .translate: lookup.translate(selection)
                case .speak: SpeechReader.shared.speak(selection)
                }
            })
        .id(dynamicTypeSize)
        .frame(maxWidth: r.maxLineWidth)
        .frame(maxWidth: .infinity)
    }
}

/// Non-editable UITextView: real text selection, data detectors, custom edit-menu actions
/// (dictionary / translate / speak) and an optional reading ruler that follows taps.
struct ReadableTextView: UIViewRepresentable {
    let attributed: NSAttributedString
    let accent: UIColor
    let showRuler: Bool
    var onAction: (SelectionAction, String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> RulerTextView {
        let view = RulerTextView(frame: .zero, textContainer: nil)
        view.isEditable = false
        view.isSelectable = true
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.dataDetectorTypes = [.link, .phoneNumber, .address, .calendarEvent]
        view.delegate = context.coordinator
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: RulerTextView, context: Context) {
        context.coordinator.parent = self
        if !view.attributedText.isEqual(to: attributed) { view.attributedText = attributed }
        view.linkTextAttributes = [.foregroundColor: accent, .underlineStyle: NSUnderlineStyle.single.rawValue]
        view.rulerEnabled = showRuler
        view.rulerColor = accent.withAlphaComponent(0.13)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: RulerTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let size = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: ceil(size.height))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ReadableTextView
        init(_ parent: ReadableTextView) { self.parent = parent }

        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange,
                      suggestedActions: [UIMenuElement]) -> UIMenu? {
            let selected = (textView.text as NSString).substring(with: range).trimmed
            guard !selected.isEmpty else { return nil }
            let custom = SelectionAction.allCases.map { action in
                UIAction(title: action.title, image: UIImage(systemName: action.symbol)) { [weak self] _ in
                    self?.parent.onAction(action, selected)
                }
            }
            return UIMenu(children: [UIMenu(options: .displayInline, children: custom)] + suggestedActions)
        }
    }
}

final class RulerTextView: UITextView {
    var rulerEnabled = false { didSet { ruler.isHidden = !rulerEnabled } }
    var rulerColor: UIColor = .systemBlue.withAlphaComponent(0.13) { didSet { ruler.backgroundColor = rulerColor } }
    private let ruler = UIView()
    private let tapDelegate = SimultaneousGestureDelegate()

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        ruler.isUserInteractionEnabled = false
        ruler.isHidden = true
        ruler.layer.cornerRadius = 8
        ruler.layer.cornerCurve = .continuous
        insertSubview(ruler, at: 0)
        let tap = UITapGestureRecognizer(target: self, action: #selector(moveRuler(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = tapDelegate
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func moveRuler(_ gesture: UITapGestureRecognizer) {
        guard rulerEnabled, let position = closestPosition(to: gesture.location(in: self)) else { return }
        let caret = caretRect(for: position)
        let frame = CGRect(x: -8, y: caret.minY - 4, width: bounds.width + 16, height: caret.height + 8)
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.18) {
            self.ruler.frame = frame
        }
    }
}

private final class SimultaneousGestureDelegate: NSObject, UIGestureRecognizerDelegate {
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

// MARK: - Original HTML layout

struct HTMLMessageView: UIViewRepresentable {
    let html: String
    let reading: ReadingSettings
    let theme: Theme
    let dominantRTL: Bool
    let allowRemoteContent: Bool
    @Binding var height: CGFloat
    var hideQuoted = false
    var onAction: (SelectionAction, String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> LookupWebView {
        let config = WKWebViewConfiguration()
        config.dataDetectorTypes = [.link, .phoneNumber, .calendarEvent, .address]
        // E-mail JavaScript never runs; our measuring script lives in a separate content world.
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        // Tiny print (9–11px footers) is unreadable on a desktop screen.
        if Platform.isMac { config.preferences.minimumFontSize = 12 }
        let measure = """
        (function(){
          function post(){ window.webkit.messageHandlers.height.postMessage(Math.ceil(document.documentElement.scrollHeight)); }
          new ResizeObserver(post).observe(document.body);
          window.addEventListener('load', post);
          post();
        })();
        """
        config.userContentController.addUserScript(
            WKUserScript(source: measure, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        config.userContentController.add(WeakScriptHandler(context.coordinator), contentWorld: .defaultClient, name: "height")

        let web = LookupWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        web.scrollView.bounces = false
        web.navigationDelegate = context.coordinator
        return web
    }

    func updateUIView(_ web: LookupWebView, context: Context) {
        let c = context.coordinator
        c.parent = self
        web.onAction = onAction
        // Most redraws change nothing here: skip building and hashing the whole page.
        let inputs = Inputs(html: html, reading: reading, theme: theme, dominantRTL: dominantRTL,
                            allowRemoteContent: allowRemoteContent, hideQuoted: hideQuoted)
        if c.lastInputs == inputs { return }
        c.lastInputs = inputs
        let document = HTMLComposer.document(html, reading: reading, theme: theme, dominantRTL: dominantRTL,
                                             hideQuoted: hideQuoted)
        var hasher = Hasher()
        hasher.combine(document)
        hasher.combine(allowRemoteContent)
        let key = hasher.finalize()
        guard context.coordinator.loadedKey != key else { return }
        context.coordinator.loadedKey = key
        let allowRemote = allowRemoteContent
        Task { @MainActor in
            web.configuration.userContentController.removeAllContentRuleLists()
            if !allowRemote, let rules = await RemoteContentBlocker.ruleList() {
                web.configuration.userContentController.add(rules)
            }
            web.loadHTMLString(document, baseURL: Bundle.main.resourceURL)
        }
    }

    static func dismantleUIView(_ web: LookupWebView, coordinator: Coordinator) {
        web.configuration.userContentController.removeAllScriptMessageHandlers()
    }

    struct Inputs: Equatable {
        let html: String
        let reading: ReadingSettings
        let theme: Theme
        let dominantRTL: Bool
        let allowRemoteContent: Bool
        let hideQuoted: Bool
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var parent: HTMLMessageView
        var loadedKey: Int?
        var lastInputs: Inputs?
        init(_ parent: HTMLMessageView) { self.parent = parent }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let value = (message.body as? NSNumber)?.doubleValue else { return }
            let height = max(60, CGFloat(value))
            if abs(height - parent.height) > 1 {
                DispatchQueue.main.async { self.parent.height = height }
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated, let url = action.request.url {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        }
    }
}

private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(c, didReceive: message)
    }
}

/// Adds Dictionary / Translate / Speak to the text-selection menu of the web view.
final class LookupWebView: WKWebView {
    var onAction: ((SelectionAction, String) -> Void)?

    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard builder.system == .context else { return }
        let actions = SelectionAction.allCases.map { action in
            UIAction(title: action.title, image: UIImage(systemName: action.symbol)) { [weak self] _ in
                self?.withSelection { self?.onAction?(action, $0) }
            }
        }
        builder.insertChild(UIMenu(options: .displayInline, children: actions), atStartOfMenu: .root)
    }

    private func withSelection(_ handler: @escaping (String) -> Void) {
        evaluateJavaScript("window.getSelection().toString()", in: nil, in: .defaultClient) { result in
            if case .success(let value) = result, let text = (value as? String)?.trimmed, !text.isEmpty {
                handler(text)
            }
        }
    }
}

// MARK: - Simple web view (dictionary sites)

struct WebView: UIViewRepresentable {
    let url: URL
    @Binding var isLoading: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let web = WKWebView()
        web.navigationDelegate = context.coordinator
        web.allowsBackForwardNavigationGestures = true
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        context.coordinator.parent = self
        if web.url == nil || context.coordinator.requested != url {
            context.coordinator.requested = url
            web.load(URLRequest(url: url))
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: WebView
        var requested: URL?
        init(_ parent: WebView) { self.parent = parent }
        func webView(_ w: WKWebView, didStartProvisionalNavigation n: WKNavigation!) { parent.isLoading = true }
        func webView(_ w: WKWebView, didFinish n: WKNavigation!) { parent.isLoading = false }
        func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { parent.isLoading = false }
        func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { parent.isLoading = false }
    }
}

/// iOS system dictionary (offline, includes Persian if the user downloaded it in iOS Settings).
struct SystemDictionaryView: UIViewControllerRepresentable {
    let term: String
    func makeUIViewController(context: Context) -> UIReferenceLibraryViewController {
        UIReferenceLibraryViewController(term: term)
    }
    func updateUIViewController(_ vc: UIReferenceLibraryViewController, context: Context) {}
}

// MARK: - Conversation view

/// A reply / forward chain shown like a chat: each person in their own coloured box, my own messages on the other side.
struct ConversationView: View {
    let parts: [ThreadPart]
    let myNames: [String]
    let reading: ReadingSettings
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let palette: [Color] = [.blue, .green, .orange, .purple, .pink, .teal, .brown, .indigo]

    /// Oldest first, as in a chat.
    private var ordered: [ThreadPart] { parts.reversed() }

    private var authors: [String] {
        var seen: [String] = []
        for p in ordered where !seen.contains(p.author.lowercased()) { seen.append(p.author.lowercased()) }
        return seen
    }

    private func isMine(_ part: ThreadPart) -> Bool {
        let a = part.author.lowercased()
        return myNames.contains { !$0.isEmpty && (a == $0 || a.contains($0) || $0.contains(a)) }
    }

    private func color(_ part: ThreadPart) -> Color {
        if isMine(part) { return theme.accent }
        let index = authors.firstIndex(of: part.author.lowercased()) ?? 0
        return Self.palette[index % Self.palette.count]
    }

    var body: some View {
        let size = HTMLComposer.baseSize(reading)
        VStack(spacing: 12) {
            if parts.count < 2 {
                Text("No earlier messages were found in this e-mail.")
                    .font(.footnote).foregroundStyle(theme.secondaryText)
            }
            ForEach(ordered) { part in
                let mine = isMine(part)
                let tint = color(part)
                HStack {
                    if mine { Spacer(minLength: 40) }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Circle().fill(tint).frame(width: 8, height: 8)
                            Text(verbatim: part.author).font(.caption.weight(.bold)).foregroundStyle(tint)
                            if let date = part.date {
                                Text(verbatim: date).font(.caption2).foregroundStyle(theme.secondaryText).lineLimit(1)
                            }
                        }
                        BidiText(part.text)
                            .font(.system(size: size))
                            .lineSpacing(size * max(0, reading.lineSpacing - 1))
                            .textSelection(.enabled)
                    }
                    .padding(12)
                    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(tint.opacity(0.35), lineWidth: 1))
                    if !mine { Spacer(minLength: 40) }
                }
            }
        }
        .frame(maxWidth: reading.maxLineWidth + 80)
        .frame(maxWidth: .infinity)
    }
}
