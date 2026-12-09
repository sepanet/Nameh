import Foundation
import Security
import CryptoKit

/// What an e-mail's digital signature says about it.
struct SignatureCheck: Sendable, Equatable {
    enum Kind: String, Sendable { case smime, pgp }

    enum Status: Sendable, Equatable {
        /// The content is unchanged since signing and the certificate is trusted.
        case valid
        /// The content is unchanged, but the certificate is not trusted (unknown issuer, expired, another address).
        case untrusted(String)
        /// The content was changed after signing, or the signature does not belong to it.
        case invalid(String)
        /// Not checked (PGP, an algorithm Nameh does not know).
        case unchecked(String)
    }

    var kind: Kind
    var status: Status
    var signerName: String? = nil
    var signerEmails: [String] = []
    var issuer: String? = nil
    var validUntil: Date? = nil
    var signedAt: Date? = nil
}

/// Checks S/MIME signatures (RFC 5751 / CMS, RFC 5652): detached (multipart/signed) and opaque (application/pkcs7-mime).
/// The CMS structure is read here; Apple's Security framework checks the certificate and the signature itself.
enum SMIME {
    /// Detached signature: `content` is the signed MIME part exactly as it was in the message.
    static func verify(signature der: Data, content: Data, sender: String?) -> SignatureCheck {
        do {
            let signed = try SignedData(Array(der))
            return check(signed, content: Array(canonical(content)), sender: sender)
        } catch {
            return SignatureCheck(kind: .smime, status: .invalid(String(localized: "The signature could not be read.")))
        }
    }

    /// Opaque signature: the content is inside the signature. Returns the content and the result.
    static func openSigned(_ der: Data, sender: String?) -> (content: Data, check: SignatureCheck)? {
        guard let signed = try? SignedData(Array(der)), let content = signed.encapsulated else { return nil }
        return (Data(content), check(signed, content: content, sender: sender))
    }

    /// MIME canonical form: every line ends in CRLF (some servers hand out bare LF).
    static func canonical(_ data: Data) -> Data {
        guard data.contains(0x0A) else { return data }
        var out = Data(capacity: data.count + data.count / 40)
        var previous: UInt8 = 0
        for b in data {
            if b == 0x0A && previous != 0x0D { out.append(0x0D) }
            out.append(b)
            previous = b
        }
        return out
    }

    // MARK: Checking

    private static func check(_ signed: SignedData, content: [UInt8], sender: String?) -> SignatureCheck {
        var result = SignatureCheck(kind: .smime, status: .unchecked(""))
        guard let signer = signed.signers.first else {
            result.status = .invalid(String(localized: "The signature has no signer."))
            return result
        }
        result.signedAt = signer.signingTime
        guard let digest = Digest(oid: signer.digestOID) else {
            result.status = .unchecked(String(localized: "The signature uses an algorithm Nameh cannot check."))
            return result
        }

        // With signed attributes the signature covers them, and they carry the content's hash.
        let message: [UInt8]
        if let attributes = signer.signedAttributes {
            guard let expected = signer.messageDigest else {
                result.status = .invalid(String(localized: "The signature is incomplete."))
                return result
            }
            guard digest.hash(content) == expected else {
                result.status = .invalid(String(localized: "The e-mail was changed after it was signed."))
                return result
            }
            message = attributes
        } else {
            message = content
        }

        let certificates = signed.certificates.compactMap { SecCertificateCreateWithData(nil, Data($0) as CFData) }
        guard let cert = certificates.first(where: { verifies($0, digest: digest, message: message, signature: signer.signature) }) else {
            result.status = certificates.isEmpty
                ? .unchecked(String(localized: "The signer's certificate is not included."))
                : .invalid(String(localized: "The signature does not match the e-mail."))
            return result
        }

        // Who signed.
        result.signerName = SecCertificateCopySubjectSummary(cert) as String?
        var emails: CFArray?
        if SecCertificateCopyEmailAddresses(cert, &emails) == errSecSuccess, let list = emails as? [String] {
            result.signerEmails = list
        }
        if let info = CertificateInfo(Array(SecCertificateCopyData(cert) as Data)) {
            result.issuer = info.issuer
            result.validUntil = info.notAfter
        }

        // Is the certificate trusted? Checked at signing time when the signature says when that was.
        var trust: SecTrust?
        let others = certificates.filter { $0 !== cert }
        guard SecTrustCreateWithCertificates(([cert] + others) as CFArray, SecPolicyCreateBasicX509(), &trust) == errSecSuccess,
              let trust else {
            result.status = .untrusted(String(localized: "The certificate could not be checked."))
            return result
        }
        if let date = signer.signingTime { SecTrustSetVerifyDate(trust, date as CFDate) }
        var error: CFError?
        if !SecTrustEvaluateWithError(trust, &error) {
            let reason = (error as Error?)?.localizedDescription ?? ""
            result.status = .untrusted(String(localized: "The certificate is not trusted.") + (reason.isEmpty ? "" : " " + reason))
            return result
        }
        if let sender = sender?.lowercased(), !sender.isEmpty, !result.signerEmails.isEmpty,
           !result.signerEmails.contains(where: { $0.lowercased() == sender }) {
            result.status = .untrusted(String(localized: "The certificate belongs to \(result.signerEmails.joined(separator: ", ")), not to the sender's address."))
            return result
        }
        result.status = .valid
        return result
    }

    private static func verifies(_ cert: SecCertificate, digest: Digest, message: [UInt8], signature: [UInt8]) -> Bool {
        guard let key = SecCertificateCopyKey(cert),
              let attributes = SecKeyCopyAttributes(key) as? [CFString: Any],
              let type = attributes[kSecAttrKeyType] as? String else { return false }
        let algorithm: SecKeyAlgorithm
        if type == (kSecAttrKeyTypeRSA as String) {
            algorithm = digest.rsa
        } else if type == (kSecAttrKeyTypeECSECPrimeRandom as String) {
            algorithm = digest.ecdsa
        } else {
            return false
        }
        guard SecKeyIsAlgorithmSupported(key, .verify, algorithm) else { return false }
        var error: Unmanaged<CFError>?
        let ok = SecKeyVerifySignature(key, algorithm, Data(message) as CFData, Data(signature) as CFData, &error)
        error?.release()
        return ok
    }

    private enum Digest {
        case sha1, sha256, sha384, sha512

        init?(oid: String) {
            switch oid {
            case "1.3.14.3.2.26": self = .sha1
            case "2.16.840.1.101.3.4.2.1": self = .sha256
            case "2.16.840.1.101.3.4.2.2": self = .sha384
            case "2.16.840.1.101.3.4.2.3": self = .sha512
            default: return nil
            }
        }

        func hash(_ bytes: [UInt8]) -> [UInt8] {
            switch self {
            case .sha1: Array(Insecure.SHA1.hash(data: bytes))
            case .sha256: Array(SHA256.hash(data: bytes))
            case .sha384: Array(SHA384.hash(data: bytes))
            case .sha512: Array(SHA512.hash(data: bytes))
            }
        }

        var rsa: SecKeyAlgorithm {
            switch self {
            case .sha1: .rsaSignatureMessagePKCS1v15SHA1
            case .sha256: .rsaSignatureMessagePKCS1v15SHA256
            case .sha384: .rsaSignatureMessagePKCS1v15SHA384
            case .sha512: .rsaSignatureMessagePKCS1v15SHA512
            }
        }

        var ecdsa: SecKeyAlgorithm {
            switch self {
            case .sha1: .ecdsaSignatureMessageX962SHA1
            case .sha256: .ecdsaSignatureMessageX962SHA256
            case .sha384: .ecdsaSignatureMessageX962SHA384
            case .sha512: .ecdsaSignatureMessageX962SHA512
            }
        }
    }
}

// MARK: - CMS SignedData

/// The parts of a CMS SignedData structure that checking needs.
private struct SignedData {
    struct Signer {
        var digestOID: String
        /// The signed attributes re-tagged as a SET, i.e. the bytes the signature covers.
        var signedAttributes: [UInt8]?
        var messageDigest: [UInt8]?
        var signingTime: Date?
        var signature: [UInt8]
    }

    var encapsulated: [UInt8]?
    var certificates: [[UInt8]] = []
    var signers: [Signer] = []

    init(_ bytes: [UInt8]) throws {
        let ber = BER(bytes)
        let root = try ber.node(at: 0)
        let rootKids = try ber.children(root)
        guard rootKids.count >= 2, ber.oid(rootKids[0]) == "1.2.840.113549.1.7.2",
              let signedData = try ber.children(rootKids[1]).first else { throw BER.Failure.structure }
        let parts = try ber.children(signedData)
        guard parts.count >= 4 else { throw BER.Failure.structure }

        // encapContentInfo: the content itself, for opaque signatures.
        let encap = try ber.children(parts[2])
        if encap.count > 1, let octets = try ber.children(encap[1]).first {
            encapsulated = try ber.octets(octets)
        }
        for part in parts.dropFirst(3) {
            switch part.tag {
            case 0xA0:
                certificates = try ber.children(part).filter { $0.tag == 0x30 }.map { ber.raw($0) }
            case 0x31:
                signers = try ber.children(part).map { try Self.signer($0, ber) }
            default: break
            }
        }
    }

    private static func signer(_ node: BER.Node, _ ber: BER) throws -> Signer {
        let kids = try ber.children(node)
        guard kids.count >= 5 else { throw BER.Failure.structure }
        guard let digestOID = try ber.children(kids[2]).first.flatMap({ ber.oid($0) }) else { throw BER.Failure.structure }
        var signer = Signer(digestOID: digestOID, signature: [])
        var i = 3
        if kids[i].tag == 0xA0 {
            var attributes = ber.raw(kids[i])
            attributes[0] = 0x31
            signer.signedAttributes = attributes
            for attribute in try ber.children(kids[i]) {
                let pair = try ber.children(attribute)
                guard pair.count == 2, let type = ber.oid(pair[0]), let value = try ber.children(pair[1]).first else { continue }
                switch type {
                case "1.2.840.113549.1.9.4": signer.messageDigest = try ber.octets(value)
                case "1.2.840.113549.1.9.5": signer.signingTime = ber.time(value)
                default: break
                }
            }
            i += 1
        }
        i += 1 // signatureAlgorithm
        guard i < kids.count else { throw BER.Failure.structure }
        signer.signature = try ber.octets(kids[i])
        return signer
    }
}

/// Issuer and expiry, read from a certificate.
private struct CertificateInfo {
    var issuer: String?
    var notAfter: Date?

    init?(_ der: [UInt8]) {
        let ber = BER(der)
        guard let cert = try? ber.node(at: 0), let tbs = try? ber.children(cert).first,
              var fields = try? ber.children(tbs) else { return nil }
        if fields.first?.tag == 0xA0 { fields.removeFirst() } // version
        // serialNumber, signature, issuer, validity, subject …
        guard fields.count >= 4 else { return nil }
        var cn: String?, org: String?
        for rdn in (try? ber.children(fields[2])) ?? [] {
            for pair in (try? ber.children(rdn)) ?? [] {
                guard let kv = try? ber.children(pair), kv.count == 2, let type = ber.oid(kv[0]) else { continue }
                let value = ber.string(kv[1])
                if type == "2.5.4.3" { cn = value } else if type == "2.5.4.10" { org = value }
            }
        }
        issuer = cn ?? org
        if let validity = try? ber.children(fields[3]), validity.count == 2 { notAfter = ber.time(validity[1]) }
    }
}

// MARK: - BER / DER reader

/// Reads BER-encoded ASN.1, including indefinite lengths and constructed strings (OpenSSL writes both).
private struct BER {
    enum Failure: Error { case truncated, structure }

    struct Node {
        let tag: UInt8
        let start: Int
        let contentStart: Int
        /// End of the content (before the end-of-contents octets of an indefinite length).
        let contentEnd: Int
        /// End of the whole element.
        let end: Int
        var constructed: Bool { tag & 0x20 != 0 }
    }

    let bytes: [UInt8]
    init(_ bytes: [UInt8]) { self.bytes = bytes }

    func node(at start: Int) throws -> Node {
        var i = start
        guard i < bytes.count else { throw Failure.truncated }
        let tag = bytes[i]
        i += 1
        if tag & 0x1F == 0x1F { // high tag number: skip its bytes
            while i < bytes.count, bytes[i] & 0x80 != 0 { i += 1 }
            i += 1
        }
        guard i < bytes.count else { throw Failure.truncated }
        let first = bytes[i]
        i += 1
        if first == 0x80 {
            guard tag & 0x20 != 0 else { throw Failure.structure }
            var p = i
            while true {
                guard p + 1 < bytes.count else { throw Failure.truncated }
                if bytes[p] == 0, bytes[p + 1] == 0 { return Node(tag: tag, start: start, contentStart: i, contentEnd: p, end: p + 2) }
                p = try node(at: p).end
            }
        }
        var length = 0
        if first & 0x80 == 0 {
            length = Int(first)
        } else {
            let count = Int(first & 0x7F)
            guard count <= 4, i + count <= bytes.count else { throw Failure.truncated }
            for _ in 0..<count { length = length << 8 | Int(bytes[i]); i += 1 }
        }
        guard i + length <= bytes.count else { throw Failure.truncated }
        return Node(tag: tag, start: start, contentStart: i, contentEnd: i + length, end: i + length)
    }

    func children(_ n: Node) throws -> [Node] {
        guard n.constructed else { return [] }
        var out: [Node] = []
        var p = n.contentStart
        while p < n.contentEnd {
            let child = try node(at: p)
            out.append(child)
            p = child.end
        }
        return out
    }

    /// The element's bytes as they were encoded.
    func raw(_ n: Node) -> [UInt8] { Array(bytes[n.start..<n.end]) }

    /// An OCTET STRING's value, joining the pieces of a constructed one.
    func octets(_ n: Node) throws -> [UInt8] {
        guard n.constructed else { return Array(bytes[n.contentStart..<n.contentEnd]) }
        return try children(n).flatMap { try octets($0) }
    }

    func oid(_ n: Node) -> String? {
        guard n.tag == 0x06, n.contentEnd > n.contentStart else { return nil }
        let content = bytes[n.contentStart..<n.contentEnd]
        var parts: [Int] = []
        var value = 0
        for b in content {
            value = value << 7 | Int(b & 0x7F)
            guard b & 0x80 == 0 else { continue }
            if parts.isEmpty {
                let first = min(value / 40, 2)
                parts += [first, value - first * 40]
            } else {
                parts.append(value)
            }
            value = 0
        }
        return parts.map(String.init).joined(separator: ".")
    }

    func string(_ n: Node) -> String {
        let content = Data(bytes[n.contentStart..<n.contentEnd])
        if n.tag == 0x1E { // BMPString
            return String(data: content, encoding: .utf16BigEndian) ?? ""
        }
        return String(data: content, encoding: .utf8) ?? String(decoding: content, as: UTF8.self)
    }

    /// UTCTime or GeneralizedTime.
    func time(_ n: Node) -> Date? {
        let text = string(n)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        switch n.tag {
        case 0x17: f.dateFormat = text.count > 11 ? "yyMMddHHmmss'Z'" : "yyMMddHHmm'Z'"
        case 0x18: f.dateFormat = "yyyyMMddHHmmss'Z'"
        default: return nil
        }
        return f.date(from: text)
    }
}
