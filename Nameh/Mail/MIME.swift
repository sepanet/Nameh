import Foundation

struct ParsedEmail {
    var headers: [String: String] = [:]
    /// The message's header block as it arrived (for the technical details).
    var headerText = ""
    var plain: String?
    var html: String?
    var attachments: [(filename: String, mimeType: String, data: Data, contentID: String?)] = []
    /// The digital signature (S/MIME or PGP) and what checking it found.
    var signature: SignatureCheck?
    /// Encrypted with S/MIME: Nameh cannot read the content.
    var encrypted = false
}

/// RFC 5322 / MIME parser with RFC 2047 header decoding and legacy charset support
/// (windows-1256 / iso-8859-6 are still common in Persian mail).
enum MIME {
    struct Address: Hashable, Sendable {
        var name: String
        var email: String
    }

    static func parse(_ raw: Data) -> ParsedEmail {
        var result = ParsedEmail()
        walk(raw, into: &result, isRoot: true, depth: 0)
        return result
    }

    private static func walk(_ data: Data, into result: inout ParsedEmail, isRoot: Bool, depth: Int) {
        guard depth < 12 else { return }
        let (headerText, body) = splitHeaderBody(data)
        let headers = parseHeaders(headerText)
        if isRoot {
            result.headers = headers
            result.headerText = headerText
        }

        let contentType = headers["content-type"] ?? "text/plain; charset=us-ascii"
        let type = mainValue(contentType).lowercased()

        // Signed: the first part is the content, the second the signature (which is not an attachment).
        if type == "multipart/signed", let boundary = parameter("boundary", in: contentType) {
            let parts = splitMultipart(body, boundary: boundary)
            guard let content = parts.first else { return }
            let proto = (parameter("protocol", in: contentType) ?? "").lowercased()
            if result.signature == nil, parts.count > 1 {
                if proto.contains("pkcs7-signature") {
                    let (signatureHeader, signatureBody) = splitHeaderBody(parts[1])
                    let der = decodeTransfer(signatureBody, encoding: parseHeaders(signatureHeader)["content-transfer-encoding"])
                    result.signature = SMIME.verify(signature: der, content: content, sender: sender(result))
                } else if proto.contains("pgp-signature") {
                    result.signature = SignatureCheck(kind: .pgp, status: .unchecked(String(localized: "PGP signatures are not checked yet.")))
                }
            }
            walk(content, into: &result, isRoot: false, depth: depth + 1)
            return
        }

        // S/MIME with the content inside: signed (opened and checked here) or encrypted.
        if type == "application/pkcs7-mime" || type == "application/x-pkcs7-mime" {
            let smimeType = (parameter("smime-type", in: contentType) ?? "").lowercased()
            let der = decodeTransfer(body, encoding: headers["content-transfer-encoding"])
            if smimeType != "enveloped-data", smimeType != "authenveloped-data",
               let opened = SMIME.openSigned(der, sender: sender(result)) {
                if result.signature == nil { result.signature = opened.check }
                walk(opened.content, into: &result, isRoot: false, depth: depth + 1)
            } else {
                result.encrypted = true
            }
            return
        }

        if type.hasPrefix("multipart/"), let boundary = parameter("boundary", in: contentType) {
            for part in splitMultipart(body, boundary: boundary) {
                walk(part, into: &result, isRoot: false, depth: depth + 1)
            }
            return
        }

        let decoded = decodeTransfer(body, encoding: headers["content-transfer-encoding"])
        let disposition = headers["content-disposition"] ?? ""
        let isAttachment = disposition.lowercased().hasPrefix("attachment")
        let charset = parameter("charset", in: contentType)
        let filename = parameter("filename", in: disposition) ?? parameter("name", in: contentType)
        // Pictures inside the e-mail are referenced from the HTML as cid:<Content-ID>.
        let contentID = headers["content-id"].map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "<> \t\r\n")) }

        if type == "text/plain", !isAttachment, filename == nil, result.plain == nil {
            result.plain = string(from: decoded, charset: charset)
        } else if type == "text/html", !isAttachment, filename == nil, result.html == nil {
            result.html = string(from: decoded, charset: charset)
        } else if let filename {
            result.attachments.append((decodeHeader(filename), type, decoded, contentID))
        } else if type == "text/calendar" {
            result.attachments.append(("invite.ics", type, decoded, nil))
        } else if !type.hasPrefix("text/") {
            let ext = type.split(separator: "/").last.map(String.init) ?? "bin"
            result.attachments.append(("attachment.\(ext)", type, decoded, contentID))
        }
    }

    /// The sender's address, which a signing certificate should carry.
    private static func sender(_ result: ParsedEmail) -> String? {
        parseAddresses(result.headers["from"] ?? "").first?.email
    }

    // MARK: Structure

    static func splitHeaderBody(_ data: Data) -> (String, Data) {
        if data.starts(with: [0x0D, 0x0A]) { return ("", Data(data.dropFirst(2))) }
        if data.starts(with: [0x0A]) { return ("", Data(data.dropFirst(1))) }
        for separator in [Data("\r\n\r\n".utf8), Data("\n\n".utf8)] {
            if let r = data.range(of: separator) {
                return (String(decoding: data[data.startIndex..<r.lowerBound], as: UTF8.self),
                        Data(data[r.upperBound...]))
            }
        }
        return (String(decoding: data, as: UTF8.self), Data())
    }

    static func parseHeaders(_ text: String) -> [String: String] {
        var headers: [String: String] = [:]
        var currentKey: String?
        for line in text.components(separatedBy: .newlines) where !line.isEmpty {
            if let first = line.first, first == " " || first == "\t" {
                if let key = currentKey { headers[key, default: ""] += " " + line.trimmed }
            } else if let colon = line.firstIndex(of: ":") {
                let key = line[..<colon].trimmed.lowercased()
                let value = line[line.index(after: colon)...].trimmed
                if headers[key] == nil {
                    headers[key] = value
                    currentKey = key
                } else {
                    currentKey = nil
                }
            }
        }
        return headers
    }

    static func splitMultipart(_ body: Data, boundary: String) -> [Data] {
        let delimiter = Data(("--" + boundary).utf8)
        var ranges: [Range<Data.Index>] = []
        var searchStart = body.startIndex
        while searchStart < body.endIndex, let r = body.range(of: delimiter, in: searchStart..<body.endIndex) {
            ranges.append(r)
            searchStart = r.upperBound
        }
        guard ranges.count > 1 else { return [] }
        var parts: [Data] = []
        for i in 0..<(ranges.count - 1) {
            var start = ranges[i].upperBound
            if let newline = body.range(of: Data([0x0A]), in: start..<body.endIndex) { start = newline.upperBound }
            var end = ranges[i + 1].lowerBound
            if end > start, body[end - 1] == 0x0A { end -= 1 }
            if end > start, body[end - 1] == 0x0D { end -= 1 }
            if start < end { parts.append(Data(body[start..<end])) }
        }
        return parts
    }

    static func mainValue(_ header: String) -> String {
        String(header.split(separator: ";", maxSplits: 1).first ?? "").trimmed
    }

    static func parameter(_ name: String, in header: String) -> String? {
        let pattern = "(?i)(?:^|;)\\s*" + NSRegularExpression.escapedPattern(for: name)
            + "(\\*)?\\s*=\\s*(\"([^\"]*)\"|[^;]+)"
        guard let c = header.captures(pattern) else { return nil }
        var value = c[3].isEmpty ? c[2].trimmed : c[3]
        // RFC 2231: filename*=UTF-8''%D9%86%D8%A7%D9%85%D9%87.pdf
        if !c[1].isEmpty, let quote = value.range(of: "''") {
            value = String(value[quote.upperBound...]).removingPercentEncoding ?? value
        }
        return value.isEmpty ? nil : value
    }

    // MARK: Encodings

    static func decodeTransfer(_ data: Data, encoding: String?) -> Data {
        switch encoding?.trimmed.lowercased() {
        case "base64": Data(base64Encoded: data, options: .ignoreUnknownCharacters) ?? data
        case "quoted-printable": quotedPrintableDecode(data)
        default: data
        }
    }

    static func quotedPrintableDecode(_ data: Data, underscoreAsSpace: Bool = false) -> Data {
        let bytes = [UInt8](data)
        var out = Data(capacity: bytes.count)
        var i = 0
        while i < bytes.count {
            let b = bytes[i]
            if b == UInt8(ascii: "=") {
                if i + 1 < bytes.count, bytes[i + 1] == 0x0A { i += 2; continue }
                if i + 2 < bytes.count, bytes[i + 1] == 0x0D, bytes[i + 2] == 0x0A { i += 3; continue }
                if i + 2 < bytes.count, let h = hexValue(bytes[i + 1]), let l = hexValue(bytes[i + 2]) {
                    out.append(h << 4 | l)
                    i += 3
                    continue
                }
                out.append(b)
            } else if underscoreAsSpace, b == UInt8(ascii: "_") {
                out.append(0x20)
            } else {
                out.append(b)
            }
            i += 1
        }
        return out
    }

    private static func hexValue(_ c: UInt8) -> UInt8? {
        switch c {
        case 48...57: c - 48
        case 65...70: c - 55
        case 97...102: c - 87
        default: nil
        }
    }

    static func string(from data: Data, charset: String?) -> String {
        let name = (charset ?? "utf-8").trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")).lowercased()
        if ["utf-8", "utf8", "us-ascii", "ascii"].contains(name), let s = String(data: data, encoding: .utf8) {
            return s
        }
        let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
        if cf != kCFStringEncodingInvalidId,
           let s = String(data: data, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))) {
            return s
        }
        if let s = String(data: data, encoding: .utf8) { return s }
        let windowsArabic = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.windowsArabic.rawValue))
        if let s = String(data: data, encoding: String.Encoding(rawValue: windowsArabic)) { return s }
        return String(decoding: data, as: UTF8.self)
    }

    /// Decodes RFC 2047 encoded-words. Adjacent words are merged at the byte level, because
    /// many mailers split a single UTF-8 Persian character across two base64 chunks.
    static func decodeHeader(_ value: String) -> String {
        guard value.contains("=?") else { return value }
        let joined = value.replacingOccurrences(of: "\\?=\\s+=\\?", with: "?==?", options: .regularExpression)
        guard let re = try? NSRegularExpression(pattern: "=\\?([^?]+)\\?([bBqQ])\\?([^?]*)\\?=") else { return value }
        let ns = joined as NSString
        var out = ""
        var last = 0
        var pending = Data()
        var pendingCharset: String?

        func flush() {
            if let cs = pendingCharset { out += string(from: pending, charset: cs) }
            pending = Data()
            pendingCharset = nil
        }

        for m in re.matches(in: joined, range: NSRange(location: 0, length: ns.length)) {
            if m.range.location > last {
                flush()
                out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            }
            let charset = ns.substring(with: m.range(at: 1)).components(separatedBy: "*").first ?? "utf-8"
            let encoding = ns.substring(with: m.range(at: 2)).uppercased()
            let text = ns.substring(with: m.range(at: 3))
            let bytes = encoding == "B"
                ? (Data(base64Encoded: text.padBase64) ?? Data())
                : quotedPrintableDecode(Data(text.utf8), underscoreAsSpace: true)
            if let p = pendingCharset, p.lowercased() != charset.lowercased() { flush() }
            pendingCharset = charset
            pending.append(bytes)
            last = m.range.location + m.range.length
        }
        flush()
        out += ns.substring(from: last)
        return out
    }

    static func parseAddresses(_ header: String) -> [Address] {
        let decoded = decodeHeader(header)
        var parts: [String] = []
        var current = ""
        var inQuotes = false
        var depth = 0
        for ch in decoded {
            if ch == "\"" { inQuotes.toggle() }
            if ch == "<" { depth += 1 } else if ch == ">" { depth -= 1 }
            if ch == ",", !inQuotes, depth == 0 {
                parts.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        parts.append(current)
        return parts.compactMap { part in
            let t = part.trimmed
            guard !t.isEmpty else { return nil }
            if let lt = t.lastIndex(of: "<"), let gt = t.lastIndex(of: ">"), lt < gt {
                let email = String(t[t.index(after: lt)..<gt]).trimmed
                let name = String(t[..<lt]).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                return Address(name: name, email: email)
            }
            return Address(name: "", email: t.trimmingCharacters(in: CharacterSet(charactersIn: "<> ")))
        }
    }

    // MARK: Dates

    private static let rfc2822: [DateFormatter] = [
        "EEE, d MMM yyyy HH:mm:ss Z", "d MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm Z",
        "EEE, d MMM yyyy HH:mm:ss zzz", "EEE, d MMM yy HH:mm:ss Z",
    ].map {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = $0
        return f
    }

    private static let internalDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "d-MMM-yyyy HH:mm:ss Z"
        return f
    }()

    static func parseDate(_ string: String?) -> Date? {
        guard var s = string?.trimmed, !s.isEmpty else { return nil }
        if let paren = s.firstIndex(of: "(") { s = String(s[..<paren]).trimmed }
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        for f in rfc2822 { if let d = f.date(from: s) { return d } }
        return nil
    }

    static func parseInternalDate(_ s: String) -> Date? { internalDate.date(from: s.trimmed) }
}

// MARK: - Builder

enum MIMEBuilder {
    static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return f
    }()

    static func build(_ m: OutgoingMessage) -> Data {
        var h: [String] = []
        h.append("From: \(address(name: m.fromName, email: m.from))")
        h.append("To: \(m.to.map { address(name: "", email: $0) }.joined(separator: ", "))")
        if !m.cc.isEmpty { h.append("Cc: \(m.cc.joined(separator: ", "))") }
        h.append("Subject: \(encodeWord(m.subject))")
        h.append("Date: \(dateFormatter.string(from: m.date ?? Date()))")
        h.append("Message-ID: \(m.messageID ?? "<\(UUID().uuidString)@nameh.app>")")
        if let reply = m.inReplyTo {
            h.append("In-Reply-To: \(reply)")
            h.append("References: \(m.references ?? reply)")
        }
        h.append("MIME-Version: 1.0")
        h.append("X-Mailer: Nameh for iOS")

        let (contentType, body) = bodyPart(m)
        h.append("Content-Type: \(contentType)")
        return Data((h.joined(separator: "\r\n") + "\r\n\r\n" + body).utf8)
    }

    /// multipart/mixed (attachments) ⊃ multipart/alternative (text + HTML) ⊃ multipart/related (HTML + inline images).
    private static func bodyPart(_ m: OutgoingMessage) -> (String, String) {
        let text = leaf("text/plain; charset=utf-8", base64(m.body))
        var html = leaf("text/html; charset=utf-8", base64(m.html))
        if !m.inlineImages.isEmpty {
            html = multipart("related; type=\"text/html\"", [html] + m.inlineImages.map(filePart))
        }
        var alternatives = [text, html]
        if let ics = m.calendarReply {
            alternatives.append(leaf("text/calendar; charset=utf-8; method=REPLY", base64(ics)))
        }
        var root = multipart("alternative", alternatives)
        if !m.attachments.isEmpty {
            root = multipart("mixed", [root] + m.attachments.map(filePart))
        }
        // `root` starts with its own Content-Type header line; split it off for the message header.
        let split = root.components(separatedBy: "\r\n\r\n")
        let header = split[0].replacingOccurrences(of: "Content-Type: ", with: "")
        return (header, split.dropFirst().joined(separator: "\r\n\r\n"))
    }

    private static func leaf(_ type: String, _ base64Body: String, extra: [String] = []) -> String {
        (["Content-Type: \(type)", "Content-Transfer-Encoding: base64"] + extra).joined(separator: "\r\n")
            + "\r\n\r\n" + base64Body
    }

    private static func multipart(_ subtype: String, _ parts: [String]) -> String {
        let boundary = "nameh-\(UUID().uuidString)"
        var out = "Content-Type: multipart/\(subtype); boundary=\"\(boundary)\"\r\n\r\n"
        for part in parts { out += "--\(boundary)\r\n" + part + "\r\n" }
        out += "--\(boundary)--\r\n"
        return out
    }

    private static func filePart(_ p: OutgoingPart) -> String {
        let name = encodeWord(p.filename).replacingOccurrences(of: "\r\n ", with: " ")
        var extra = ["Content-Disposition: \(p.contentID == nil ? "attachment" : "inline"); filename=\"\(name)\""]
        if let cid = p.contentID { extra.append("Content-ID: <\(cid)>") }
        let encoded = p.data.base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed])
        return leaf("\(p.mimeType); name=\"\(name)\"", encoded, extra: extra)
    }

    /// Each paragraph says its own direction so mixed Persian/English mail is laid out correctly by recipients
    /// (a Persian line that starts with an English word stays right to left).
    static func autoDirectionHTML(_ text: String) -> String {
        let paragraphs = text.components(separatedBy: "\n").map { line -> String in
            line.trimmed.isEmpty ? "<div><br></div>" : "<div dir=\"\(line.htmlDirection)\">\(line.htmlEscaped)</div>"
        }
        let rtl = text.isRTL
        return """
        <!doctype html><html><head><meta charset="utf-8"></head>\
        <body dir="\(rtl ? "rtl" : "ltr")" style="font-family:-apple-system,Vazirmatn,Tahoma,sans-serif;line-height:1.7;">\
        \(paragraphs.joined())</body></html>
        """
    }

    static func base64(_ text: String) -> String {
        Data(text.utf8).base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed])
    }

    /// RFC 2047 encoding, split into chunks so no encoded-word exceeds 75 characters.
    static func encodeWord(_ s: String) -> String {
        guard !s.allSatisfy(\.isASCII) else { return s }
        var chunks: [String] = []
        var current = ""
        for ch in s {
            if (current + String(ch)).utf8.count > 42 {
                chunks.append(current)
                current = ""
            }
            current.append(ch)
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks.map { "=?UTF-8?B?\(Data($0.utf8).base64EncodedString())?=" }.joined(separator: "\r\n ")
    }

    static func address(name: String, email: String) -> String {
        guard !name.isEmpty else { return "<\(email)>" }
        let encodedName = name.allSatisfy(\.isASCII) ? "\"\(name.replacingOccurrences(of: "\"", with: ""))\"" : encodeWord(name)
        return "\(encodedName) <\(email)>"
    }
}
