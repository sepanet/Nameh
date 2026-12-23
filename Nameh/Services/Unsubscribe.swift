import Foundation

/// How to leave a mailing list, as the e-mail itself offers it: the List-Unsubscribe header (RFC 2369), one click
/// without a page (RFC 8058), or the link at the end of the text.
struct Unsubscribe: Equatable, Sendable {
    enum Way: Equatable, Sendable {
        /// One request to the sender's server.
        case oneClick(URL)
        /// An e-mail to the list's address.
        case mail(to: String, subject: String, body: String)
        /// The sender's page in the browser.
        case page(URL)
    }

    let way: Way
    /// The page to open when the request is not accepted.
    var page: URL?

    /// Who gets the request: the server or the address, shown before anything is sent.
    var target: String {
        switch way {
        case .oneClick(let url), .page(let url): url.host() ?? url.absoluteString
        case .mail(let to, _, _): to
        }
    }

    // MARK: From the headers

    /// What is kept with the e-mail: the header's value, with a mark when one click is enough. Empty: no list.
    static func stored(fromHeaders text: String) -> String {
        guard text.range(of: "list-unsubscribe", options: .caseInsensitive) != nil else { return "" }
        let headers = MIME.parseHeaders(text)
        guard let value = headers["list-unsubscribe"], value.contains("<") else { return "" }
        let oneClick = headers["list-unsubscribe-post"]?.range(of: "one-click", options: .caseInsensitive) != nil
        return (oneClick ? "1 " : "0 ") + value
    }

    /// nil when the headers name no way that can be used.
    init?(stored: String) {
        guard stored.count > 2 else { return nil }
        let oneClick = stored.hasPrefix("1 ")
        var web: URL?, mail: Way?
        // <https://…>, <mailto:…> – long ones are folded, so spaces inside are not part of the address.
        for piece in stored.components(separatedBy: "<").dropFirst() {
            guard let end = piece.firstIndex(of: ">") else { continue }
            let address = piece[..<end].components(separatedBy: .whitespacesAndNewlines).joined()
            if address.lowercased().hasPrefix("mailto:") {
                if mail == nil { mail = Self.mail(address) }
            } else if web == nil, let url = Self.webURL(address) {
                web = url
            }
        }
        if oneClick, let web, web.scheme?.lowercased() == "https" {
            self.init(way: .oneClick(web), page: web)
        } else if let mail {
            self.init(way: mail, page: web)
        } else if let web {
            self.init(way: .page(web), page: web)
        } else {
            return nil
        }
    }

    init(way: Way, page: URL?) {
        self.way = way
        self.page = page
    }

    private static func webURL(_ text: String) -> URL? {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              url.host()?.isEmpty == false else { return nil }
        return url
    }

    private static func mail(_ address: String) -> Way? {
        guard let parts = URLComponents(string: address) else { return nil }
        // One address only: a list has one, and nothing else may be written to in the user's name.
        let to = (parts.path.removingPercentEncoding ?? parts.path).components(separatedBy: ",").first?.trimmed ?? ""
        guard to.contains("@"), !to.contains(where: \.isWhitespace) else { return nil }
        func field(_ name: String) -> String? {
            let value = parts.queryItems?.first { $0.name.lowercased() == name }?.value
            return value?.components(separatedBy: .newlines).joined(separator: " ").trimmed
        }
        let subject = field("subject") ?? ""
        return .mail(to: to, subject: subject.isEmpty ? "unsubscribe" : subject, body: field("body") ?? "unsubscribe")
    }

    // MARK: From the text

    private static let words = #"unsubscribe|opt[ -]?out|abmelden|abbestellen|austragen|désabonner|desabonner|désinscri|desinscri|"#
        + #"darse de baja|dar de baja|cancelar (?:la |tu |su )?suscripci|لغو اشتراک|لغو عضویت|انصراف از دریافت"#
    private static let anchor = try? NSRegularExpression(
        pattern: #"<a\b[^>]*?\bhref\s*=\s*["']?(https?:[^"'\s>]+)["']?[^>]*>(.*?)</a>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators])

    /// The last link of the text that says so (in the languages of the app), for e-mails whose headers are not known
    /// or name nothing. The earlier e-mails quoted below are left out: their lists are not this sender's.
    static func link(in html: String) -> URL? {
        guard let anchor, html.range(of: words, options: [.regularExpression, .caseInsensitive]) != nil else { return nil }
        var text = html as NSString
        if let quote = HTMLComposer.quoteStart(html) { text = text.substring(to: quote) as NSString }
        // It stands at the end: a long newsletter is not searched from its first line.
        if text.length > 80_000 { text = text.substring(from: text.length - 80_000) as NSString }
        let part = text as String
        for found in anchor.matches(in: part, range: NSRange(location: 0, length: text.length)).reversed() {
            let label = text.substring(with: found.range(at: 2)).replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            let address = text.substring(with: found.range(at: 1)).replacingOccurrences(of: "&amp;", with: "&")
            let says = label.range(of: words, options: [.regularExpression, .caseInsensitive]) != nil
                || address.range(of: "unsubscribe|opt-?out|abmeld|desabonn|desinscri", options: [.regularExpression, .caseInsensitive]) != nil
            if says, let url = webURL(address) { return url }
        }
        return nil
    }

    // MARK: One click

    /// The request of RFC 8058, without cookies or anything else about the user. True when the server accepted it.
    static func post(to url: URL) async -> Bool {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("List-Unsubscribe=One-Click".utf8)
        request.httpShouldHandleCookies = false
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        guard let (_, response) = try? await session.data(for: request), let http = response as? HTTPURLResponse else { return false }
        return (200..<300).contains(http.statusCode)
    }
}
