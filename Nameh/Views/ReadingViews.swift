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
        view.onWordAction = onAction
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

final class RulerTextView: UITextView, UIEditMenuInteractionDelegate {
    var rulerEnabled = false { didSet { ruler.isHidden = !rulerEnabled } }
    var rulerColor: UIColor = .systemBlue.withAlphaComponent(0.13) { didSet { ruler.backgroundColor = rulerColor } }
    /// Dictionary / Translate / Speak for the word selected by tapping twice (iPhone and iPad).
    var onWordAction: ((SelectionAction, String) -> Void)?
    private let ruler = UIView()
    private let tapDelegate = SimultaneousGestureDelegate()
    private lazy var wordMenu = UIEditMenuInteraction(delegate: self)
    private var word = ""
    private var wordRect = CGRect.zero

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
        if !Platform.isMac {
            addInteraction(wordMenu)
            let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
            doubleTap.numberOfTapsRequired = 2
            doubleTap.cancelsTouchesInView = false
            doubleTap.delegate = tapDelegate
            addGestureRecognizer(doubleTap)
        }
    }

    /// Tapping a word twice selects it and shows the menu with the dictionary, translation and reading aloud.
    @objc private func doubleTapped(_ gesture: UITapGestureRecognizer) {
        guard let position = closestPosition(to: gesture.location(in: self)),
              let range = tokenizer.rangeEnclosingPosition(position, with: .word, inDirection: .storage(.forward))
                ?? tokenizer.rangeEnclosingPosition(position, with: .word, inDirection: .storage(.backward)),
              let text = self.text(in: range)?.trimmed, !text.isEmpty else { return }
        selectedTextRange = range
        word = text
        wordRect = firstRect(for: range)
        wordMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: "nameh.word",
                                                               sourcePoint: CGPoint(x: wordRect.midX, y: wordRect.minY)))
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        let text = word
        let custom = SelectionAction.allCases.map { action in
            UIAction(title: action.title, image: UIImage(systemName: action.symbol)) { [weak self] _ in
                self?.onWordAction?(action, text)
            }
        }
        let copy = UIAction(title: String(localized: "Copy"), image: UIImage(systemName: "doc.on.doc")) { _ in
            UIPasteboard.general.string = text
        }
        return UIMenu(children: [UIMenu(options: .displayInline, children: custom), copy])
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, targetRectFor configuration: UIEditMenuConfiguration) -> CGRect {
        wordRect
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

    /// Every block of an e-mail takes its direction from its first letter (`unicode-bidi: plaintext`), so a Persian
    /// line that starts with an English name ran left to right. Each line whose first and last letters disagree is
    /// weighed like `String.isRTL`; when the first letter would choose wrongly, an invisible direction mark (RLM or
    /// LRM) goes in front of it. Tables and the layout of the e-mail stay exactly as they were.
    static let directionScript = """
    (function(){
      var BLOCK = /^(P|DIV|TD|TH|LI|BLOCKQUOTE|H[1-6]|PRE|DD|DT|DL|SECTION|ARTICLE|CENTER|CAPTION|TABLE|TBODY|THEAD|TFOOT|TR|UL|OL|HEADER|FOOTER|NAV|ASIDE|MAIN|FIGURE|FIGCAPTION|ADDRESS|FORM|FIELDSET|HR|BODY)$/;
      var SKIP = /^(SCRIPT|STYLE|HEAD|TITLE|NOSCRIPT|TEXTAREA|SVG)$/;
      function rtl(c){ return (c>=0x590&&c<=0x8FF)||(c>=0xFB1D&&c<=0xFDFF)||(c>=0xFE70&&c<=0xFEFF); }
      function letter(ch){ return ch.toLowerCase()!==ch.toUpperCase() || /\\p{L}/u.test(ch); }
      var lines = [], cur = [];
      function flush(){ if (cur.length) { lines.push(cur); cur = []; } }
      function walk(node){
        for (var c = node.firstChild; c; c = c.nextSibling) {
          if (c.nodeType === 3) { cur.push(c); continue; }
          if (c.nodeType !== 1) continue;
          var t = c.tagName.toUpperCase();
          if (SKIP.test(t)) continue;
          if (t === 'BR') { flush(); continue; }
          if (BLOCK.test(t)) { flush(); walk(c); flush(); } else { walk(c); }
        }
      }
      try {
        walk(document.body); flush();
        lines.forEach(function(nodes){
          var first = null, last = null, r = 0, l = 0;
          nodes.forEach(function(n){
            for (var ch of n.data) {
              if (!letter(ch)) continue;
              var x = rtl(ch.codePointAt(0));
              if (first === null) first = x;
              last = x; if (x) r++; else l++;
            }
          });
          if (first === null || first === last) return;
          var want = (r * 2 >= l);
          if (want === first) return;
          nodes[0].data = (want ? '\\u200F' : '\\u200E') + nodes[0].data;
        });
      } catch (e) {}
    })();
    """

    /// Like Gmail: an e-mail laid out wider than the screen (a fixed 600–800 px newsletter on an iPhone) is shrunk
    /// as a whole until it fits, instead of being cut off at the side; one narrower than the window (a newsletter
    /// on a big Mac window) sits in the middle instead of at one side.
    static let fitScript = """
    (function(){
      function fit(){
        var b = document.body; if (!b) return;
        b.style.zoom = 1;
        var vw = document.documentElement.clientWidth;
        var w = Math.max(document.documentElement.scrollWidth, b.scrollWidth);
        if (w > vw + 4) { b.style.zoom = Math.max(0.3, vw / w).toFixed(3); }
        var tables = document.querySelectorAll('body > table, body > div > table, body > center > table, body > div > div > table');
        for (var i = 0; i < tables.length; i++) {
          var t = tables[i], tw = t.getBoundingClientRect().width;
          if (tw > 240 && tw < vw * 0.92) { t.style.marginLeft = 'auto'; t.style.marginRight = 'auto'; }
        }
      }
      try {
        fit();
        window.addEventListener('load', fit);
        var last = document.documentElement.clientWidth;
        window.addEventListener('resize', function(){
          var now = document.documentElement.clientWidth;
          if (Math.abs(now - last) > 2) { last = now; fit(); }
        });
        Array.prototype.forEach.call(document.images, function(img){ if (!img.complete) img.addEventListener('load', fit); });
      } catch (e) {}
    })();
    """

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
            WKUserScript(source: Self.directionScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        config.userContentController.addUserScript(
            WKUserScript(source: Self.fitScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        config.userContentController.addUserScript(
            WKUserScript(source: measure, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        config.userContentController.add(WeakScriptHandler(context.coordinator), contentWorld: .defaultClient, name: "height")
        if !Platform.isMac {
            // iPhone and iPad: one word selected (by holding or by tapping twice) gets the app's menu as well.
            config.userContentController.addUserScript(
                WKUserScript(source: LookupWebView.wordScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
            config.userContentController.add(WeakScriptHandler(context.coordinator), contentWorld: .defaultClient, name: "word")
        }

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
            if message.name == "word" {
                guard let body = message.body as? [String: Any], let web = message.webView as? LookupWebView else { return }
                web.selectedWord(body)
                return
            }
            guard let value = (message.body as? NSNumber)?.doubleValue else { return }
            #if NAMEH_DEMO
            DemoRun.pageShown = CACurrentMediaTime()
            #endif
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
/// iPhone and iPad: a single word gets that menu too, also after tapping a word twice (which selects it).
final class LookupWebView: WKWebView, UIEditMenuInteractionDelegate, UIGestureRecognizerDelegate {
    var onAction: ((SelectionAction, String) -> Void)?
    private lazy var wordMenu = UIEditMenuInteraction(delegate: self)
    private var word = ""
    private var wordRect = CGRect.zero
    /// The word the double tap just showed the menu for (its selection reports it again a moment later).
    private var shownWord: (text: String, time: Date)?

    override init(frame: CGRect, configuration: WKWebViewConfiguration) {
        super.init(frame: frame, configuration: configuration)
        guard !Platform.isMac else { return }
        addInteraction(wordMenu)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.cancelsTouchesInView = false
        doubleTap.delegate = self
        addGestureRecognizer(doubleTap)
    }

    required init?(coder: NSCoder) { nil }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    /// Selects the word under the finger and shows the menu for it.
    @objc private func doubleTapped(_ gesture: UITapGestureRecognizer) {
        let p = gesture.location(in: self)
        evaluateJavaScript("window.namehSelectWordAt && window.namehSelectWordAt(\(p.x), \(p.y))", in: nil, in: .defaultClient) { [weak self] result in
            guard let self, case .success(let value) = result, let info = value as? [String: Any] else { return }
            self.present(info)
            self.shownWord = (self.word, .now)
        }
    }

    /// One word was selected (reported by the page once the selection stays put).
    func selectedWord(_ info: [String: Any]) {
        if let shown = shownWord, shown.text == (info["text"] as? String), Date.now.timeIntervalSince(shown.time) < 1.5 { return }
        present(info)
    }

    private func present(_ info: [String: Any]) {
        guard let text = (info["text"] as? String)?.trimmed, !text.isEmpty else { return }
        func number(_ key: String) -> CGFloat { CGFloat((info[key] as? NSNumber)?.doubleValue ?? 0) }
        word = text
        wordRect = CGRect(x: number("x"), y: number("y"), width: max(number("w"), 1), height: max(number("h"), 1))
        wordMenu.dismissMenu()
        wordMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: "nameh.word",
                                                               sourcePoint: CGPoint(x: wordRect.midX, y: wordRect.minY)))
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        let text = word
        let custom = SelectionAction.allCases.map { action in
            UIAction(title: action.title, image: UIImage(systemName: action.symbol)) { [weak self] _ in
                self?.onAction?(action, text)
            }
        }
        let copy = UIAction(title: String(localized: "Copy"), image: UIImage(systemName: "doc.on.doc")) { _ in
            UIPasteboard.general.string = text
        }
        return UIMenu(children: [UIMenu(options: .displayInline, children: custom), copy])
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, targetRectFor configuration: UIEditMenuConfiguration) -> CGRect {
        wordRect
    }

    /// Selects the word at a point (double tap) and reports a single selected word once the selection stays put.
    /// Word boundaries come from the browser's word segmenter, so Persian and other scripts work too.
    static let wordScript = """
    (function(){
      function box(range){ var b = range.getBoundingClientRect(); return {x:b.left, y:b.top, w:b.width, h:b.height}; }
      window.namehSelectWordAt = function(x, y){
        var range = document.caretRangeFromPoint(x, y);
        if (!range || range.startContainer.nodeType !== 3) return null;
        var node = range.startContainer, text = node.textContent, i = range.startOffset, start = -1, end = -1;
        if (window.Intl && Intl.Segmenter) {
          for (const s of new Intl.Segmenter(undefined, {granularity: 'word'}).segment(text)) {
            if (s.isWordLike && s.index <= i && i <= s.index + s.segment.length) { start = s.index; end = s.index + s.segment.length; break; }
          }
        }
        if (start < 0) {
          var letter = /[\\p{L}\\p{N}\\p{M}\\u200C]/u;
          start = i; end = i;
          while (start > 0 && letter.test(text[start - 1])) start--;
          while (end < text.length && letter.test(text[end])) end++;
        }
        if (end <= start) return null;
        var r = document.createRange();
        r.setStart(node, start); r.setEnd(node, end);
        var sel = window.getSelection();
        sel.removeAllRanges(); sel.addRange(r);
        var b = box(r);
        return {text: text.substring(start, end), x: b.x, y: b.y, w: b.w, h: b.h};
      };
      var touching = false, timer = null;
      document.addEventListener('touchstart', function(){ touching = true; }, {passive: true, capture: true});
      document.addEventListener('touchend', function(){ touching = false; check(); }, {passive: true, capture: true});
      document.addEventListener('touchcancel', function(){ touching = false; check(); }, {passive: true, capture: true});
      document.addEventListener('selectionchange', check);
      function check(){
        clearTimeout(timer);
        timer = setTimeout(function(){
          if (touching) return;
          var sel = window.getSelection();
          if (!sel.rangeCount) return;
          var t = sel.toString().trim();
          if (!t || /\\s/.test(t) || t.length > 48) return;
          var b = box(sel.getRangeAt(0));
          window.webkit.messageHandlers.word.postMessage({text: t, x: b.x, y: b.y, w: b.w, h: b.h});
        }, 450);
      }
    })();
    """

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
