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
        let copy = UIAction(title: String(app: "Copy"), image: UIImage(systemName: "doc.on.doc")) { _ in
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
    var layout = Layout.reflow
    /// Whether the layout was changed to fit the screen (the original view is then worth offering).
    var onReflow: ((Bool) -> Void)? = nil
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

    /// How an e-mail that is laid out wider than the screen is shown.
    enum Layout: String {
        /// Its fixed widths are dropped and its columns go below each other, so the text keeps the reader's size.
        case reflow
        /// As the sender made it, the whole page smaller until it fits.
        case original = "fit"
    }

    /// Fits an e-mail to the screen without anything to push sideways (that gesture opens the next e-mail).
    /// Most newsletters are made 600 to 800 px wide. Shrunk to a phone their text is half its size, whatever the
    /// reader chose. So: fixed widths go, columns are stacked, tables of data stay tables with tighter cells, and only
    /// what still does not fit is made smaller, within a limit. The original view shrinks the page as a whole.
    /// The other way round on the Mac and the iPad (`namehWide`): senders fix their e-mails at about 600 px, a narrow
    /// strip in a big window. There a letter grows up to 1000 px, and a newsletter made of pictures gets a little bigger.
    static let fitScript = """
    (function(){
      var root = document.documentElement, mode = root.getAttribute('data-nameh') || 'fit';
      var done = false, read = false;
      function width(){ return root.clientWidth; }
      function needed(){ var b = document.body; return Math.max(root.scrollWidth, b ? b.scrollWidth : 0); }
      function px(v){ var m = /^\\s*(\\d+(?:\\.\\d+)?)(px)?\\s*$/i.exec(v || ''); return m ? parseFloat(m[1]) : 0; }
      // The style each element came with, for `namehRestyle`: a new reading style starts from the sender's page again.
      var touched = new Map();
      function keep(e){ if (!touched.has(e)) touched.set(e, e.getAttribute('style')); }
      function set(e, name, value){ keep(e); e.style.setProperty(name, value, 'important'); }
      function each(list, f){ Array.prototype.forEach.call(list, f); }
      function textLength(e){ return (e.textContent || '').replace(/[\\s\\u200B-\\u200F\\u00A0]+/g, ' ').trim().length; }
      function shown(e){ return e.offsetWidth > 0 || e.offsetHeight > 0; }

      // Narrow e-mails (a newsletter on a big window) sit in the middle.
      function centre(){
        var vw = width();
        each(document.querySelectorAll('body > table, body > div > table, body > center > table, body > div > div > table'), function(t){
          var tw = t.getBoundingClientRect().width;
          if (tw > 240 && tw < vw * 0.92) { keep(t); t.style.marginLeft = 'auto'; t.style.marginRight = 'auto'; }
        });
      }
      // Big screens. Everything done here is taken back first when the page is measured again.
      var grown = [];
      function grow(e, name, value){
        grown.push([e, name, e.style.getPropertyValue(name), e.style.getPropertyPriority(name)]);
        set(e, name, value);
      }
      function ungrow(){
        while (grown.length) {
          var g = grown.pop();
          if (g[2]) g[0].style.setProperty(g[1], g[2], g[3]); else g[0].style.removeProperty(g[1]);
        }
        root.removeAttribute('data-nameh-grown');
      }
      // The width the sender fixed, 0 when there is none.
      function fixedWidth(e){
        var most = getComputedStyle(e).maxWidth;
        return px(e.getAttribute('width')) || px(e.style.width) || px(e.style.maxWidth) || (/px$/.test(most) ? parseFloat(most) : 0);
      }
      // The columns the e-mail stands in: the outermost blocks of a fixed width with nothing beside them.
      function columns(vw){
        var found = [];
        function beside(e, r){
          return Array.prototype.some.call(e.parentElement.children, function(o){
            if (o === e || !shown(o) || !(textLength(o) || o.querySelector('img'))) return false;
            var q = o.getBoundingClientRect();
            return Math.min(q.bottom, r.bottom) - Math.max(q.top, r.top) > Math.min(q.height, r.height) / 2;
          });
        }
        function walk(e, depth){
          each(e.children, function(c){
            if (!shown(c) || /^(IMG|A|SPAN|P|H[1-6]|UL|OL|PRE|BUTTON)$/.test(c.tagName)) return;
            var r = c.getBoundingClientRect(), css = getComputedStyle(c);
            if (css.display === 'inline') return;
            var own = fixedWidth(c);
            if (r.width >= 320 && (r.width < vw * 0.92 || (own >= 320 && own < r.width))) {
              if ((own >= 320 || css.display === 'table') && !beside(c, r)) found.push(c);
            } else if (r.width >= vw * 0.92 && depth < 14) { walk(c, depth + 1); }
          });
        }
        walk(document.body, 0);
        return found;
      }
      // Made of pictures or of columns beside each other: its proportions belong to it.
      function designed(list){
        return list.some(function(col){
          var box = col.getBoundingClientRect(), area = 0, big = false;
          each(col.querySelectorAll('img'), function(i){
            var r = i.getBoundingClientRect();
            if (r.width < 40 || r.height < 24) return;
            area += r.width * r.height;
            if (r.width > box.width * 0.5) big = true;
          });
          if (big || area > box.width * box.height * 0.12) return true;
          return Array.prototype.some.call(col.querySelectorAll('tr'), function(r){
            var full = Array.prototype.filter.call(r.cells, function(c){
              return shown(c) && c.getBoundingClientRect().width > 90 && (c.querySelector('img') || textLength(c) > 60);
            });
            return full.length > 1 && !isData(r.closest('table'));
          });
        });
      }
      function enlarge(){
        var vw = width();
        if (!window.namehWide || mode !== 'reflow' || done || vw < 700 || needed() > vw + 4) return;
        var list = columns(vw), most = Math.min(vw, 1000);
        if (!list.length) return;
        var pictures = designed(list);
        list.forEach(function(col){
          var w = col.getBoundingClientRect().width, cell = col.tagName === 'TD' || col.tagName === 'TH';
          if (!cell) {
            if (getComputedStyle(col).float !== 'none') grow(col, 'float', 'none');
            grow(col, 'margin-left', 'auto'); grow(col, 'margin-right', 'auto');
          }
          // The app's own style sheet lets every table fill the page: back to the sender's width first.
          var own = fixedWidth(col);
          if (!cell && own >= 320 && own < w) { grow(col, 'max-width', own + 'px'); w = own; }
          if (pictures) {
            var z = down(Math.min(1.25, most / w));
            if (z > 1.02) grow(col, 'zoom', String(z));
            return;
          }
          if (w >= most) return;
          // What is as wide as the column grows with it; buttons, logos and small boxes stay as they are.
          each(col.querySelectorAll('table, tbody, tr, td, th, div, p, section, article, center'), function(e){
            var own = fixedWidth(e);
            if (own < w * 0.7 || own > w * 1.1) return;
            grow(e, 'width', e.tagName === 'DIV' || e.tagName === 'P' ? 'auto' : '100%');
            grow(e, 'max-width', '100%');
          });
          grow(col, 'box-sizing', 'border-box');
          grow(col, 'max-width', most + 'px');
          grow(col, 'width', cell ? most + 'px' : '100%');
        });
        // It must never push the page wider than the window.
        if (needed() > vw + 4) { ungrow(); return; }
        if (grown.length) root.setAttribute('data-nameh-grown', '');
      }
      // Rounded down, so the last line of a table is not cut off.
      function down(z){ return Math.floor(z * 1000) / 1000; }
      // The whole page smaller until it fits, never below `least`.
      function shrink(least){
        var b = document.body;
        keep(b);
        b.style.zoom = 1;
        var vw = width(), w = needed();
        if (w > vw) { b.style.zoom = down(Math.max(least, vw / w)); }
      }

      // Rows and columns that belong together (prices, bookings), as opposed to tables that only place things.
      function isData(t){
        if (t.querySelector('table, img[width], center')) return false;
        var rows = Array.prototype.filter.call(t.rows, function(r){ return shown(r); });
        if (rows.length < 2) return false;
        var many = rows.filter(function(r){ return r.cells.length > 1; });
        if (many.length < 2 || many.length < rows.length / 2) return false;
        if (t.querySelector('th') || px(t.getAttribute('border')) > 0) return true;
        var long = 0, cells = 0;
        many.forEach(function(r){ each(r.cells, function(c){ cells++; if (textLength(c) > 60) long++; }); });
        return long <= cells * 0.15;
      }

      // Columns one below the other.
      function stack(t){
        var parts = [t];
        each(t.tBodies, function(x){ parts.push(x); });
        if (t.tHead) parts.push(t.tHead);
        if (t.tFoot) parts.push(t.tFoot);
        each(t.rows, function(r){
          parts.push(r);
          each(r.cells, function(c){
            // Empty cells were only gaps between the columns.
            if (textLength(c) === 0 && !c.querySelector('img, table, a, hr') ) { if (r.cells.length > 1) set(c, 'display', 'none'); return; }
            parts.push(c);
          });
        });
        parts.forEach(function(p){
          set(p, 'display', 'block'); set(p, 'width', 'auto'); set(p, 'max-width', '100%'); set(p, 'min-width', '0');
          set(p, 'height', 'auto'); set(p, 'box-sizing', 'border-box');
        });
      }

      // Fixed widths go away where they are wider than the screen; the text keeps its size.
      function loosen(vw){
        each(document.body.querySelectorAll('*'), function(e){
          var t = e.tagName, s = e.style;
          if (t === 'IMG' || t === 'VIDEO') {
            if (px(e.getAttribute('width')) > vw || px(s.width) > vw) { set(e, 'width', 'auto'); }
            set(e, 'min-width', '0');
            return;
          }
          var c = getComputedStyle(e);
          if (c.display === 'none' || c.display === 'inline') {
            if (c.whiteSpace === 'nowrap' && textLength(e) > 24) set(e, 'white-space', 'normal');
            return;
          }
          if (px(c.minWidth) > vw * 0.5) set(e, 'min-width', '0');
          var fixed = px(e.getAttribute('width')) || px(s.width) || (t !== 'TD' && t !== 'TH' ? px(c.width) : 0);
          if (fixed > vw - 8) {
            set(e, 'width', t === 'TABLE' ? '100%' : 'auto');
            set(e, 'max-width', '100%');
            set(e, 'box-sizing', 'border-box');
          }
          if (c.whiteSpace === 'nowrap' && textLength(e) > 24) set(e, 'white-space', 'normal');
          // Side space made for a wide page.
          var room = vw < 500 ? 12 : 24;
          if (parseFloat(c.paddingLeft) > room) set(e, 'padding-left', room + 'px');
          if (parseFloat(c.paddingRight) > room) set(e, 'padding-right', room + 'px');
          if (parseFloat(c.marginLeft) > room) set(e, 'margin-left', '0');
          if (parseFloat(c.marginRight) > room) set(e, 'margin-right', '0');
          if (parseFloat(c.textIndent) > vw / 2) set(e, 'text-indent', '0');
        });
      }

      function crowded(t, vw){
        // Two or more columns of real text beside each other need about 230 points each.
        var bad = false;
        each(t.rows, function(r){
          if (bad || !shown(r)) return;
          var texts = 0, narrow = 0, sum = 0;
          each(r.cells, function(c){
            sum += px(c.getAttribute('width')) || px(c.style.width);
            var n = textLength(c), w = c.getBoundingClientRect().width;
            if (n > 24 || c.querySelector('table')) { texts++; if (w < 230 && n > 24) narrow++; }
          });
          if (texts > 1 && (narrow > 0 || sum > vw)) bad = true;
          if (texts > 0 && r.cells.length > 1 && r.getBoundingClientRect().width > vw + 4) bad = true;
        });
        return bad;
      }

      function reflow(){
        var b = document.body, vw = width();
        if (!done) {
          keep(b);
          b.style.zoom = 1;
          if (needed() <= vw + 4) { shrink(0.6); return; }
          // On a wide window a slightly too wide e-mail is only made a little smaller, as designed.
          if (vw >= 600 && vw / needed() >= 0.8) { shrink(0.8); return; }
          done = true;
          root.setAttribute('data-nameh-reflowed', '');
          loosen(vw);
          var tables = Array.prototype.slice.call(b.querySelectorAll('table'));
          var data = tables.filter(isData);
          tables.forEach(function(t){ if (data.indexOf(t) < 0 && crowded(t, vw)) stack(t); });
          // What still does not fit: layout tables are stacked anyway, tables of data get tighter, then smaller.
          if (needed() > vw + 4) {
            tables.forEach(function(t){
              if (data.indexOf(t) < 0 && t.getBoundingClientRect().right > vw + 4) stack(t);
            });
          }
          data.forEach(function(t){
            var cells = t.querySelectorAll('td, th');
            // Words and prices stay whole; longer texts wrap between words.
            each(cells, function(c){
              var short = textLength(c) <= 9;
              set(c, 'overflow-wrap', 'break-word'); set(c, 'word-break', 'normal');
              set(c, 'white-space', short ? 'nowrap' : 'normal'); set(c, 'width', 'auto');
              each(c.children, function(x){ if (!short) set(x, 'white-space', 'normal'); });
            });
            function room(){ return Math.max(200, Math.min(vw, t.parentElement ? t.parentElement.clientWidth : vw)); }
            set(t, 'max-width', 'none');
            if (t.getBoundingClientRect().width <= room() + 0.5) return;
            each(cells, function(c){ set(c, 'padding-left', '4px'); set(c, 'padding-right', '4px'); });
            set(t, 'width', 'auto');
            var w = t.getBoundingClientRect().width, r = room();
            if (w > r + 0.5) { keep(t); t.style.zoom = down(Math.max(0.6, r / w)); }
          });
        }
        shrink(0.6);
      }
      // Lines set tighter than the text needs (a fixed line height made for small print) follow the reading settings.
      function lines(){
        var c = getComputedStyle(document.body), ratio = parseFloat(c.lineHeight) / parseFloat(c.fontSize);
        if (!(ratio > 1)) return;
        each(document.body.querySelectorAll('*'), function(e){
          var own = false;
          for (var n = e.firstChild; n; n = n.nextSibling) { if (n.nodeType === 3 && n.data.trim()) { own = true; break; } }
          if (!own) return;
          var x = getComputedStyle(e), h = parseFloat(x.lineHeight), f = parseFloat(x.fontSize);
          if (h > 0 && f > 0 && h < f * Math.min(ratio, 1.3) - 0.5) set(e, 'line-height', String(ratio));
        });
      }
      // Invisible 1-pixel pictures stretched to make space keep the height the sender gave them.
      function spacers(){
        each(document.images, function(i){
          if (i.complete && i.naturalWidth > 0 && i.naturalWidth <= 4 && i.naturalHeight <= 4) {
            set(i, 'height', (px(i.getAttribute('height')) || px(i.style.height) || 1) + 'px');
          }
        });
      }

      // The app's style lets the height follow the width. A picture that was given only a height (a logo of 40 px) would
      // then be shown in its own size, which can fill the page: it is marked, and keeps the height it came with.
      function heights(){
        var list = Array.prototype.slice.call(document.images);
        list.forEach(function(i){ i.setAttribute('data-nameh-tall', ''); });
        var tall = list.map(function(i){
          if (i.computedStyleMap) {
            var m = i.computedStyleMap(), w = m.get('width'), h = m.get('height');
            if (w && h) return String(w) === 'auto' && String(h) !== 'auto';
          }
          return !i.getAttribute('width') && !px(i.style.width) && !!(px(i.getAttribute('height')) || px(i.style.height));
        });
        list.forEach(function(i, n){ if (!tall[n]) i.removeAttribute('data-nameh-tall'); });
      }

      function fit(){
        // Not on screen yet: the resize that follows starts it again.
        if (!document.body || width() < 100) return;
        ungrow();
        spacers();
        if (mode === 'reflow') { if (!read) { read = true; lines(); } reflow(); } else { shrink(0.3); }
        centre();
        enlarge();
      }
      // The sender's page again, as it came.
      function restore(){
        touched.forEach(function(old, e){ if (old === null) e.removeAttribute('style'); else e.setAttribute('style', old); });
        touched.clear(); grown = [];
        done = false; read = false;
        root.removeAttribute('data-nameh-reflowed'); root.removeAttribute('data-nameh-grown');
      }
      // Another reading style, theme or layout for the page on screen, without loading it again.
      window.namehRestyle = function(css, layout){
        var style = document.getElementById('nameh-style');
        if (!style || !document.body) return false;
        restore();
        mode = layout;
        root.setAttribute('data-nameh', layout);
        style.textContent = css;
        fit();
        if (window.namehPost) window.namehPost();
        // A font used for the first time arrives a moment later and is wider or narrower.
        if (document.fonts) document.fonts.ready.then(function(){ fit(); if (window.namehPost) window.namehPost(); });
        return true;
      };
      try {
        heights();
        fit();
        window.addEventListener('load', fit);
        var last = width(), reflowedAt = done ? last : 0, wider = 0;
        window.addEventListener('resize', function(){
          var now = width();
          if (Math.abs(now - last) <= 2) return;
          last = now; fit();
          if (!done) return;
          if (!reflowedAt || now < reflowedAt) reflowedAt = now;
          // Laid out for a narrow window that has become wide: once it stays that size, start from the sender's page.
          clearTimeout(wider);
          if (now > reflowedAt + 40) wider = setTimeout(function(){
            restore(); reflowedAt = 0; fit();
            if (done) reflowedAt = width();
            if (window.namehPost) window.namehPost();
          }, 150);
        });
        // Several pictures that arrive together are one change on a big screen.
        var soon = 0;
        function arrived(){
          if (!window.namehWide) { fit(); return; }
          clearTimeout(soon); soon = setTimeout(function(){ fit(); if (window.namehPost) window.namehPost(); }, 40);
        }
        each(document.images, function(img){ if (!img.complete) img.addEventListener('load', arrived); });
      } catch (e) {}
    })();
    """

    func makeUIView(context: Context) -> LookupWebView {
        let web = MailWebViews.take()
        let content = web.configuration.userContentController
        content.add(WeakScriptHandler(context.coordinator), contentWorld: .defaultClient, name: "height")
        if !Platform.isMac {
            content.add(WeakScriptHandler(context.coordinator), contentWorld: .defaultClient, name: "word")
        }
        web.navigationDelegate = context.coordinator
        return web
    }

    /// A web view with the app's scripts, ready for any e-mail.
    static func makeWebView() -> LookupWebView {
        let config = WKWebViewConfiguration()
        config.dataDetectorTypes = [.link, .phoneNumber, .calendarEvent, .address]
        // E-mail JavaScript never runs; our measuring script lives in a separate content world.
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        // Tiny print (9–11px footers) is unreadable on a desktop screen.
        if Platform.isMac { config.preferences.minimumFontSize = 12 }
        let measure = """
        (function(){
          function post(){
            var h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.height;
            if (!h || document.documentElement.clientWidth < 100) return;
            // scrollHeight is never less than the view's own height, so a page that became shorter (a picture
            // arrived, another view was chosen) kept empty space under it: then the page's own height counts.
            var root = document.documentElement, whole = root.scrollHeight;
            if (whole <= root.clientHeight + 1) {
              whole = Math.max(root.getBoundingClientRect().height, document.body.getBoundingClientRect().bottom);
            }
            h.postMessage({height: Math.ceil(whole), reflowed: root.hasAttribute('data-nameh-reflowed') || root.hasAttribute('data-nameh-grown')});
          }
          window.namehPost = post;
          new ResizeObserver(post).observe(document.body);
          window.addEventListener('load', post);
          post();
        })();
        """
        config.userContentController.addUserScript(
            WKUserScript(source: Self.directionScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        // The Mac and the iPad have room for more than the 600 px most e-mails are made for.
        if Platform.isMac || UIDevice.current.userInterfaceIdiom == .pad {
            config.userContentController.addUserScript(
                WKUserScript(source: "window.namehWide = true;", injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
        }
        config.userContentController.addUserScript(
            WKUserScript(source: Self.fitScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        config.userContentController.addUserScript(
            WKUserScript(source: measure, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        if !Platform.isMac {
            // iPhone and iPad: one word selected (by holding or by tapping twice) gets the app's menu as well.
            config.userContentController.addUserScript(
                WKUserScript(source: LookupWebView.wordScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        }

        let web = LookupWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        web.scrollView.bounces = false
        return web
    }

    func updateUIView(_ web: LookupWebView, context: Context) {
        let c = context.coordinator
        c.parent = self
        web.onAction = onAction
        // Most redraws change nothing here: skip building and hashing the whole page.
        let inputs = Inputs(html: html, reading: reading, theme: theme, dominantRTL: dominantRTL,
                            allowRemoteContent: allowRemoteContent, hideQuoted: hideQuoted, layout: layout)
        if c.lastInputs == inputs { return }
        let before = c.lastInputs
        c.lastInputs = inputs
        c.turn += 1
        // The same e-mail in another reading style: only the style sheet of the page changes. Loading the page again
        // (building it, decoding its pictures) made switching between the styles slow.
        if let before, c.pageReady, before.samePage(as: inputs) {
            restyle(web, inputs, c)
        } else {
            load(web, inputs, c)
        }
    }

    private func restyle(_ web: LookupWebView, _ inputs: Inputs, _ c: Coordinator) {
        let turn = c.turn
        let css = HTMLComposer.css(reading: inputs.reading, theme: inputs.theme, size: HTMLComposer.baseSize(inputs.reading),
                                   dominantRTL: inputs.dominantRTL, hideQuoted: inputs.hideQuoted)
        c.loadedKey = nil
        web.callAsyncJavaScript("return window.namehRestyle ? window.namehRestyle(css, layout) : false",
                                arguments: ["css": css, "layout": inputs.layout.rawValue], in: nil, in: .defaultClient) { result in
            if case .success(let value) = result, (value as? NSNumber)?.boolValue == true { return }
            if c.turn == turn { self.load(web, inputs, c) }
        }
    }

    private func load(_ web: LookupWebView, _ inputs: Inputs, _ c: Coordinator) {
        c.pageReady = false
        let (turn, size) = (c.turn, HTMLComposer.baseSize(inputs.reading))
        Task { @MainActor in
            // The page is put together off the main thread: with pictures inside it can be several megabytes.
            let (document, key) = await Task.detached(priority: .userInitiated) {
                let document = HTMLComposer.document(inputs.html, reading: inputs.reading, theme: inputs.theme, size: size,
                                                     dominantRTL: inputs.dominantRTL, hideQuoted: inputs.hideQuoted,
                                                     layout: inputs.layout.rawValue)
                var hasher = Hasher()
                hasher.combine(document)
                hasher.combine(inputs.allowRemoteContent)
                return (document, hasher.finalize())
            }.value
            guard c.turn == turn else { return }
            guard c.loadedKey != key else { c.pageReady = c.committed; return }
            let rules = inputs.allowRemoteContent ? nil : await RemoteContentBlocker.ruleList()
            // A newer version of the page was asked for in the meantime.
            guard c.turn == turn else { return }
            c.loadedKey = key
            c.committed = false
            web.configuration.userContentController.removeAllContentRuleLists()
            if let rules { web.configuration.userContentController.add(rules) }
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
        let layout: Layout

        /// Only the style differs (what `HTMLComposer.css` and the fitting decide).
        func samePage(as other: Inputs) -> Bool {
            allowRemoteContent == other.allowRemoteContent && html == other.html
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var parent: HTMLMessageView
        var loadedKey: Int?
        var lastInputs: Inputs?
        /// Counts the versions of the page asked for; only the latest one is loaded.
        var turn = 0
        /// The page asked for last has replaced the one before it, and its scripts have run.
        var committed = false
        var pageReady = false
        init(_ parent: HTMLMessageView) { self.parent = parent }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            if message.name == "word" {
                guard let body = message.body as? [String: Any], let web = message.webView as? LookupWebView else { return }
                web.selectedWord(body)
                return
            }
            guard let info = message.body as? [String: Any], let value = (info["height"] as? NSNumber)?.doubleValue else { return }
            let reflowed = (info["reflowed"] as? NSNumber)?.boolValue ?? false
            if committed { pageReady = true }
            #if NAMEH_DEMO
            DemoRun.pageShown = CACurrentMediaTime()
            #endif
            let height = max(60, CGFloat(value))
            if abs(height - parent.height) > 1 {
                DispatchQueue.main.async { self.parent.height = height }
            }
            if let onReflow = parent.onReflow { DispatchQueue.main.async { onReflow(reflowed) } }
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { committed = true }

        #if NAMEH_DEMO
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            let script = "Array.from(document.images).slice(0, 3).map(i => i.src.slice(0, 22) + ' ' + i.complete + ' ' + i.naturalWidth).join(', ')"
            webView.evaluateJavaScript(script, in: nil, in: .defaultClient) { result in
                if case .success(let value) = result, let text = value as? String, !text.isEmpty { print("DEMO pictures: \(text)") }
            }
        }
        #endif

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

/// Keeps one web view ready: making the first one starts a process of its own, which was most of the wait when
/// opening an e-mail.
@MainActor
enum MailWebViews {
    private static var spare: LookupWebView?
    private static var planned = false

    static func take() -> LookupWebView {
        let web = spare ?? HTMLMessageView.makeWebView()
        spare = nil
        prepareSoon()
        return web
    }

    /// Makes the next one a moment later, when the e-mail that was just opened is on screen.
    static func prepareSoon() {
        guard spare == nil, !planned else { return }
        planned = true
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            planned = false
            guard spare == nil else { return }
            let web = HTMLMessageView.makeWebView()
            web.loadHTMLString("<!doctype html><html><body></body></html>", baseURL: Bundle.main.resourceURL)
            spare = web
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
        let copy = UIAction(title: String(app: "Copy"), image: UIImage(systemName: "doc.on.doc")) { _ in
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
