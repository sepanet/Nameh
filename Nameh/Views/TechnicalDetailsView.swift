import SwiftUI

/// Icon and colour for a signature result, used in the e-mail header and in the details.
extension SignatureCheck {
    var symbol: String {
        switch status {
        case .valid: "checkmark.seal.fill"
        case .untrusted: "exclamationmark.triangle.fill"
        case .invalid: "xmark.seal.fill"
        case .unchecked: "seal"
        }
    }

    var color: Color {
        switch status {
        case .valid: .green
        case .untrusted: .orange
        case .invalid: .red
        case .unchecked: .secondary
        }
    }

    var title: LocalizedStringKey {
        switch status {
        case .valid: "Valid signature"
        case .untrusted: "Signature not trusted"
        case .invalid: "Invalid signature"
        case .unchecked: "Signed"
        }
    }

    var reason: String? {
        switch status {
        case .valid: nil
        case .untrusted(let r), .invalid(let r), .unchecked(let r): r.isEmpty ? nil : r
        }
    }
}

/// The e-mail's headers, route and digital signature: everything technical, behind one small button.
struct TechnicalDetailsSheet: View {
    let message: MailMessage
    @Environment(MailStore.self) private var mail
    @Environment(SettingsStore.self) private var settings
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var loading = false
    @State private var copied = false

    private var info: MessageTechnical? { mail.technical[message.uid] }
    private var headers: [(name: String, value: String)] { Self.parse(info?.headerText ?? "") }

    var body: some View {
        if message.isLive { content } else { GoneMessageView() }
    }

    private var content: some View {
        NavigationStack {
            List {
                if let signature = info?.signature { signatureSection(signature) }
                if info?.encrypted == true {
                    Section {
                        Label("Encrypted with S/MIME. Nameh cannot open encrypted e-mails yet.", systemImage: "lock.fill")
                            .font(.callout)
                    }
                    .listRowBackground(theme.surface)
                }
                summarySection
                let auth = authentication
                if !auth.isEmpty {
                    Section("Sender checks") {
                        HStack(spacing: 8) {
                            ForEach(Array(auth.enumerated()), id: \.offset) { _, item in
                                Text(verbatim: "\(item.name) \(item.result)")
                                    .font(.caption.weight(.semibold).monospaced())
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .foregroundStyle(item.result == "pass" ? .green : (item.result == "fail" ? .red : theme.secondaryText))
                                    .background((item.result == "pass" ? Color.green : (item.result == "fail" ? Color.red : Color.gray)).opacity(0.12),
                                                in: Capsule())
                            }
                        }
                    }
                    .listRowBackground(theme.surface)
                }
                let route = hops
                if !route.isEmpty {
                    Section("Route") {
                        ForEach(Array(route.enumerated()), id: \.offset) { index, hop in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: "\(index + 1). \(hop.from) → \(hop.by)").font(.footnote.monospaced())
                                if !hop.detail.isEmpty {
                                    Text(verbatim: hop.detail).font(.caption).foregroundStyle(theme.secondaryText)
                                }
                            }
                            .textSelection(.enabled)
                        }
                    }
                    .listRowBackground(theme.surface)
                }
                rawSection
            }
            .themedList(theme)
            .environment(\.layoutDirection, .leftToRight)
            .navigationTitle("Technical details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task {
                guard info?.headerText == nil else { return }
                loading = true
                await mail.loadHeaders(message)
                loading = false
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: Sections

    private func signatureSection(_ s: SignatureCheck) -> some View {
        Section {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: s.symbol).font(.title2).foregroundStyle(s.color)
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.title).font(.headline)
                    if let reason = s.reason { Text(verbatim: reason).font(.footnote).foregroundStyle(theme.secondaryText) }
                }
            }
            if let name = s.signerName { row("Signed by", name) }
            if !s.signerEmails.isEmpty { row("Certificate", s.signerEmails.joined(separator: ", ")) }
            if let issuer = s.issuer { row("Issued by", issuer) }
            if let until = s.validUntil { row("Valid until", settings.format(until, date: .abbreviated, time: .omitted)) }
            if let at = s.signedAt { row("Signed at", settings.format(at)) }
        } header: {
            Text(verbatim: s.kind == .smime ? "S/MIME" : "PGP")
        }
        .listRowBackground(theme.surface)
    }

    private var summarySection: some View {
        Section("Summary") {
            row("From", value("from").map(MIME.decodeHeader) ?? "\(message.senderDisplay) <\(message.fromAddress)>")
            if let replyTo = value("reply-to") { row("Reply-To", MIME.decodeHeader(replyTo)) }
            row("To", value("to").map(MIME.decodeHeader) ?? message.toAddresses.joined(separator: ", "))
            if let cc = value("cc").map(MIME.decodeHeader) ?? (message.ccAddresses.isEmpty ? nil : message.ccAddresses.joined(separator: ", ")) {
                row("Cc", cc)
            }
            row("Date", value("date") ?? settings.format(message.date))
            if let id = value("message-id") ?? message.messageIDHeader { row("Message-ID", id) }
            if let reply = value("in-reply-to") { row("In-Reply-To", reply) }
            if let path = value("return-path") { row("Return-Path", path) }
            if let mailer = value("x-mailer") ?? value("user-agent") { row("Mailer", mailer) }
            if let type = value("content-type") { row("Content-Type", type) }
        }
        .listRowBackground(theme.surface)
    }

    private var rawSection: some View {
        Section {
            if let text = info?.headerText {
                Text(verbatim: text)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if loading {
                HStack { ProgressView(); Spacer() }
            } else {
                Text("The server did not provide the headers of this e-mail.")
                    .font(.footnote).foregroundStyle(theme.secondaryText)
            }
        } header: {
            HStack {
                Text("All headers")
                Spacer()
                if let text = info?.headerText {
                    Button {
                        UIPasteboard.general.string = text
                        copied = true
                    } label: {
                        Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc").font(.caption)
                    }
                    .textCase(nil)
                }
            }
        }
        .listRowBackground(theme.surface)
    }

    private func row(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: label).font(.caption.weight(.semibold)).foregroundStyle(theme.secondaryText)
            Text(verbatim: value).font(.footnote).textSelection(.enabled)
        }
    }

    // MARK: Reading the headers

    private func value(_ name: String) -> String? {
        headers.first { $0.name.lowercased() == name }?.value
    }

    /// SPF, DKIM and DMARC as the receiving server recorded them.
    private var authentication: [(name: String, result: String)] {
        guard let results = value("authentication-results") ?? value("arc-authentication-results") else { return [] }
        return ["spf", "dkim", "dmarc"].compactMap { key in
            guard let c = results.captures("(?i)\\b\(key)=([a-z]+)") else { return nil }
            return (key.uppercased(), c[1].lowercased())
        }
    }

    /// Every server the e-mail passed, the first one first.
    private var hops: [(from: String, by: String, detail: String)] {
        headers.filter { $0.name.lowercased() == "received" }.reversed().map { h in
            let v = h.value.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            let from = v.captures("(?i)\\bfrom\\s+([^\\s;()]+)")?[1] ?? "?"
            let by = v.captures("(?i)\\bby\\s+([^\\s;()]+)")?[1] ?? "?"
            var detail: [String] = []
            if let with = v.captures("(?i)\\bwith\\s+([^\\s;()]+)")?[1] { detail.append(with) }
            if let semicolon = v.lastIndex(of: ";") { detail.append(String(v[v.index(after: semicolon)...]).trimmed) }
            return (from, by, detail.joined(separator: " · "))
        }
    }

    /// Header lines in order, with folded lines joined.
    static func parse(_ text: String) -> [(name: String, value: String)] {
        var out: [(name: String, value: String)] = []
        for line in text.components(separatedBy: .newlines) where !line.isEmpty {
            if let first = line.first, first == " " || first == "\t", !out.isEmpty {
                out[out.count - 1].value += " " + line.trimmed
            } else if let colon = line.firstIndex(of: ":") {
                out.append((String(line[..<colon]).trimmed, String(line[line.index(after: colon)...]).trimmed))
            }
        }
        return out
    }
}
