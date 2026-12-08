import Foundation

/// Server settings found for an e-mail address.
struct DiscoveredSettings: Equatable {
    var kind: MailProtocolKind = .imap
    var inHost = ""
    var inPort = 993
    var inSecurity: ConnectionSecurity = .ssl
    var outHost = ""
    var outPort = 465
    var outSecurity: ConnectionSecurity = .ssl
    var username = ""
    var jmapURL = ""
    /// Where the settings came from, shown to the user.
    var source = ""
    /// The provider wants its own sign-in (Gmail, Outlook) – offered instead of a password.
    var preset: AccountPreset?
    var davProvider: DavAccount.Provider?
    var caldav: String?
    var carddav: String?
}

/// Finds mail, calendar and contacts servers from an address, the way desktop mail programs do:
/// built-in list → Thunderbird's ISP database → the domain's own autoconfig file → MX record → SRV records → common names.
enum AutoConfig {
    static func discover(email: String) async -> DiscoveredSettings {
        let address = email.trimmed.lowercased()
        let domain = String(address.split(separator: "@").last ?? "")
        let local = String(address.split(separator: "@").first ?? "")
        guard !domain.isEmpty else { return DiscoveredSettings() }

        if var known = builtIn(domain) {
            known.username = address
            return known
        }

        var found: DiscoveredSettings?
        for url in ["https://autoconfig.thunderbird.net/v1.1/\(domain)",
                    "https://autoconfig.\(domain)/mail/config-v1.1.xml?emailaddress=\(address)",
                    "https://\(domain)/.well-known/autoconfig/mail/config-v1.1.xml"] {
            if let s = await ispdb(url, email: address, local: local, domain: domain) { found = s; break }
        }

        // The MX record tells who really hosts the mail (Google Workspace, Microsoft 365, a hosting company …).
        if found == nil, let mx = await dns(domain, type: "MX").compactMap({ $0.split(separator: " ").last.map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased() } }).first {
            if mx.hasSuffix("google.com") || mx.hasSuffix("googlemail.com") {
                var s = builtIn("gmail.com")!
                s.source = "MX (Google Workspace)"
                s.username = address
                return s
            }
            if mx.hasSuffix("outlook.com") {
                var s = builtIn("outlook.com")!
                s.source = "MX (Microsoft 365)"
                s.username = address
                return s
            }
            let parts = mx.split(separator: ".")
            if parts.count >= 2 {
                let mxDomain = parts.suffix(2).joined(separator: ".")
                found = await ispdb("https://autoconfig.thunderbird.net/v1.1/\(mxDomain)", email: address, local: local, domain: domain)
                found?.source = "MX → \(mxDomain)"
            }
        }

        var result = found ?? DiscoveredSettings()
        if found == nil {
            // SRV records (RFC 6186), then the usual host names.
            if let srv = await srv("_imaps._tcp.\(domain)") {
                (result.inHost, result.inPort, result.inSecurity) = (srv.0, srv.1, .ssl)
            } else if let srv = await srv("_imap._tcp.\(domain)") {
                (result.inHost, result.inPort, result.inSecurity) = (srv.0, srv.1, .startTLS)
            } else {
                result.inHost = "imap.\(domain)"
            }
            if let srv = await srv("_submissions._tcp.\(domain)") {
                (result.outHost, result.outPort, result.outSecurity) = (srv.0, srv.1, .ssl)
            } else if let srv = await srv("_submission._tcp.\(domain)") {
                (result.outHost, result.outPort, result.outSecurity) = (srv.0, srv.1, .startTLS)
            } else {
                result.outHost = "smtp.\(domain)"
            }
            result.source = String(localized: "Guessed")
        }
        if result.username.isEmpty { result.username = address }
        if result.caldav == nil, let s = await srv("_caldavs._tcp.\(domain)") { result.caldav = "https://\(s.0):\(s.1)" }
        if result.carddav == nil, let s = await srv("_carddavs._tcp.\(domain)") { result.carddav = "https://\(s.0):\(s.1)" }
        return result
    }

    static func builtIn(_ domain: String) -> DiscoveredSettings? {
        func make(_ preset: AccountPreset?, _ inHost: String, _ inPort: Int, _ inSec: ConnectionSecurity,
                  _ outHost: String, _ outPort: Int, _ outSec: ConnectionSecurity, dav: DavAccount.Provider? = nil) -> DiscoveredSettings {
            var s = DiscoveredSettings(inHost: inHost, inPort: inPort, inSecurity: inSec, outHost: outHost, outPort: outPort,
                                       outSecurity: outSec, source: String(localized: "Built-in"), preset: preset)
            if let dav {
                s.davProvider = dav
                s.caldav = dav.server(.calendar)
                s.carddav = dav.server(.contacts)
            }
            return s
        }
        switch domain {
        case "gmail.com", "googlemail.com":
            return make(.gmail, "imap.gmail.com", 993, .ssl, "smtp.gmail.com", 465, .ssl, dav: .google)
        case "outlook.com", "hotmail.com", "live.com", "msn.com", "outlook.de", "hotmail.de", "hotmail.fr", "outlook.fr", "hotmail.es", "outlook.es":
            return make(.outlook, "outlook.office365.com", 993, .ssl, "smtp-mail.outlook.com", 587, .startTLS)
        case "icloud.com", "me.com", "mac.com":
            return make(nil, "imap.mail.me.com", 993, .ssl, "smtp.mail.me.com", 587, .startTLS, dav: .icloud)
        case _ where domain.hasPrefix("yahoo.") || domain == "ymail.com" || domain == "rocketmail.com":
            return make(nil, "imap.mail.yahoo.com", 993, .ssl, "smtp.mail.yahoo.com", 465, .ssl, dav: .yahoo)
        case "fastmail.com", "fastmail.fm", "fastmail.de":
            return make(nil, "imap.fastmail.com", 993, .ssl, "smtp.fastmail.com", 465, .ssl, dav: .fastmail)
        case "gmx.de", "gmx.net", "gmx.at", "gmx.ch":
            return make(nil, "imap.gmx.net", 993, .ssl, "mail.gmx.net", 587, .startTLS)
        case "web.de":
            return make(nil, "imap.web.de", 993, .ssl, "smtp.web.de", 587, .startTLS)
        case "t-online.de":
            return make(nil, "secureimap.t-online.de", 993, .ssl, "securesmtp.t-online.de", 465, .ssl)
        case "aol.com":
            return make(nil, "imap.aol.com", 993, .ssl, "smtp.aol.com", 465, .ssl)
        case "zoho.com", "zohomail.com":
            return make(nil, "imap.zoho.com", 993, .ssl, "smtp.zoho.com", 465, .ssl)
        case "mail.ru":
            return make(nil, "imap.mail.ru", 993, .ssl, "smtp.mail.ru", 465, .ssl)
        case "yandex.com", "yandex.ru":
            return make(nil, "imap.yandex.com", 993, .ssl, "smtp.yandex.com", 465, .ssl)
        default:
            return nil
        }
    }

    /// Parses a Thunderbird autoconfig (ISPDB) file.
    private static func ispdb(_ url: String, email: String, local: String, domain: String) async -> DiscoveredSettings? {
        guard let u = URL(string: url) else { return nil }
        var req = URLRequest(url: u, timeoutInterval: 8)
        req.setValue("application/xml", forHTTPHeaderField: "Accept")
        guard case let (data, response)? = try? await URLSession.shared.data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let root = XNode.parse(data), root.first("emailProvider") != nil || root.name == "clientConfig" else { return nil }
        func fill(_ s: String) -> String {
            s.replacingOccurrences(of: "%EMAILADDRESS%", with: email)
                .replacingOccurrences(of: "%EMAILLOCALPART%", with: local)
                .replacingOccurrences(of: "%EMAILDOMAIN%", with: domain)
        }
        func security(_ s: String?) -> ConnectionSecurity {
            switch s?.uppercased() { case "SSL": .ssl; case "STARTTLS": .startTLS; default: .none }
        }
        let incoming = root.all("incomingServer")
        guard let server = incoming.first(where: { $0.attributes["type"] == "imap" }) ?? incoming.first(where: { $0.attributes["type"] == "pop3" }),
              let host = server.child("hostname")?.value, !host.isEmpty else { return nil }
        var s = DiscoveredSettings()
        s.kind = server.attributes["type"] == "pop3" ? .pop3 : .imap
        s.inHost = fill(host)
        s.inPort = Int(server.child("port")?.value ?? "") ?? (s.kind == .pop3 ? 995 : 993)
        s.inSecurity = security(server.child("socketType")?.value)
        s.username = fill(server.child("username")?.value ?? email)
        if let out = root.all("outgoingServer").first {
            s.outHost = fill(out.child("hostname")?.value ?? "")
            s.outPort = Int(out.child("port")?.value ?? "") ?? 465
            s.outSecurity = security(out.child("socketType")?.value)
        }
        s.source = u.host == "autoconfig.thunderbird.net" ? "Thunderbird ISPDB" : (u.host ?? "autoconfig")
        return s
    }

    /// DNS over HTTPS (the system resolver has no API for MX/SRV).
    private static func dns(_ name: String, type: String) async -> [String] {
        var comps = URLComponents(string: "https://dns.google/resolve")!
        comps.queryItems = [URLQueryItem(name: "name", value: name), URLQueryItem(name: "type", value: type)]
        guard let url = comps.url, case let (data, _)? = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let answers = json["Answer"] as? [[String: Any]] else { return [] }
        return answers.compactMap { $0["data"] as? String }
            .sorted { (Int($0.split(separator: " ").first ?? "") ?? 0) < (Int($1.split(separator: " ").first ?? "") ?? 0) }
    }

    private static func srv(_ name: String) async -> (String, Int)? {
        for record in await dns(name, type: "SRV") {
            let p = record.split(separator: " ")
            guard p.count == 4, let port = Int(p[2]) else { continue }
            let host = String(p[3]).trimmingCharacters(in: CharacterSet(charactersIn: "."))
            if host.isEmpty || port == 0 { continue }
            return (host, port)
        }
        return nil
    }
}
