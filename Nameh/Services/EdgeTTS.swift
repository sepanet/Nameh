import Foundation

// This file stands on its own (Foundation only): scripts/edge-voice-check compiles it to test the service.

/// The free neural voices Microsoft Edge uses for its Read Aloud feature (unofficial, may change).
/// They include natural Persian voices (fa-IR-DilaraNeural, fa-IR-FaridNeural).
enum EdgeTTS {
    fileprivate static let trustedToken = "6A5AA1D4EAFF4E9FB37E23D68491D6F4"
    private static let chromiumVersion = "143.0.3650.75"

    enum Failure: LocalizedError {
        /// The service has nothing to say for this text (only signs, a link …).
        case noAudio
        /// The connection was refused with this HTTP status.
        case refused(Int)

        var errorDescription: String? {
            switch self {
            case .noAudio:
                String(localized: "The voice service returned no sound for this text.")
            case .refused(let status):
                String(localized: "Microsoft's free Edge voice refused the connection (\(status)). Choose another voice in Settings › Reading & accessibility.")
            }
        }
    }

    /// How far this device's clock is off, taken from the service's own clock after it refused a token.
    private static let clock = ClockSkew()

    /// Tries a second time after a short pause (the service sometimes drops the first connection).
    static func synthesize(_ text: String, voice: String, lang: String) async throws -> Data {
        do {
            return try await attempt(text, voice: voice, lang: lang)
        } catch Failure.noAudio {
            throw Failure.noAudio
        } catch {
            try await Task.sleep(for: .milliseconds(400))
            return try await attempt(text, voice: voice, lang: lang)
        }
    }

    /// The text for the XML the service reads: without control characters (it refuses the whole request for one).
    private static func escaped(_ text: String) -> String {
        let clean = String(String.UnicodeScalarView(text.unicodeScalars.map { s in
            s.value < 32 && s != "\t" && s != "\n" && s != "\r" ? " " : s
        }))
        return clean.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func attempt(_ text: String, voice: String, lang: String) async throws -> Data {
        let connectionID = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        var comps = URLComponents(string: "wss://speech.platform.bing.com/consumer/speech/synthesize/readaloud/edge/v1")!
        comps.queryItems = [
            .init(name: "TrustedClientToken", value: trustedToken),
            .init(name: "ConnectionId", value: connectionID),
            .init(name: "Sec-MS-GEC", value: EdgeToken.value(at: Date().addingTimeInterval(clock.seconds))),
            .init(name: "Sec-MS-GEC-Version", value: "2-\(chromiumVersion)"),
        ]
        let major = chromiumVersion.split(separator: ".")[0]
        var request = URLRequest(url: comps.url!, timeoutInterval: 20)
        request.setValue("chrome-extension://jdiccldimpdaibmpdkjnbmckianbfold", forHTTPHeaderField: "Origin")
        request.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/\(major).0.0.0 Safari/537.36 Edg/\(major).0.0.0",
                         forHTTPHeaderField: "User-Agent")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        // Since 2025 the service also wants a random client id as a cookie, as Edge sends it.
        request.setValue("muid=\(UUID().uuidString.replacingOccurrences(of: "-", with: "").uppercased());", forHTTPHeaderField: "Cookie")
        let socket = URLSession.shared.webSocketTask(with: request)
        socket.resume()
        defer { socket.cancel(with: .normalClosure, reason: nil) }
        do {
            return try await talk(socket, connectionID: connectionID, text: text, voice: voice, lang: lang)
        } catch let error as Failure {
            throw error
        } catch {
            guard let answer = socket.response as? HTTPURLResponse, answer.statusCode != 101 else { throw error }
            // The token depends on the time: a clock that is off by minutes is refused. The answer has the right time.
            if answer.statusCode == 403, let date = answer.value(forHTTPHeaderField: "Date") { clock.set(from: date) }
            throw Failure.refused(answer.statusCode)
        }
    }

    private static func talk(_ socket: URLSessionWebSocketTask, connectionID: String, text: String,
                             voice: String, lang: String) async throws -> Data {
        let stamp = Date().formatted(.iso8601)
        let config = """
        X-Timestamp:\(stamp)\r\nContent-Type:application/json; charset=utf-8\r\nPath:speech.config\r\n\r\n\
        {"context":{"synthesis":{"audio":{"metadataoptions":{"sentenceBoundaryEnabled":"false","wordBoundaryEnabled":"false"},\
        "outputFormat":"audio-24khz-48kbitrate-mono-mp3"}}}}
        """
        try await socket.send(.string(config))
        let ssml = "<speak version='1.0' xmlns='http://www.w3.org/2001/10/synthesis' xml:lang='\(lang)'>"
            + "<voice name='\(voice)'><prosody pitch='+0Hz' rate='+0%' volume='+0%'>\(escaped(text))</prosody></voice></speak>"
        let message = "X-RequestId:\(connectionID)\r\nContent-Type:application/ssml+xml\r\nX-Timestamp:\(stamp)Z\r\nPath:ssml\r\n\r\n" + ssml
        try await socket.send(.string(message))

        var audio = Data()
        while true {
            switch try await socket.receive() {
            case .string(let s):
                if s.contains("Path:turn.end") {
                    guard !audio.isEmpty else { throw Failure.noAudio }
                    return audio
                }
            case .data(let d):
                // 2-byte big-endian header length, header text, then MP3 bytes.
                guard d.count > 2 else { continue }
                let headerLength = Int(d[d.startIndex]) << 8 | Int(d[d.startIndex + 1])
                let start = d.startIndex + 2 + headerLength
                guard start <= d.endIndex else { continue }
                let header = String(decoding: d[(d.startIndex + 2)..<start], as: UTF8.self)
                if header.contains("Path:audio") { audio.append(d[start...]) }
            @unknown default:
                continue
            }
        }
    }
}

private final class ClockSkew: @unchecked Sendable {
    private let lock = NSLock()
    private var value: TimeInterval = 0

    var seconds: TimeInterval { lock.withLock { value } }

    func set(from header: String) {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = f.date(from: header) else { return }
        lock.withLock { value = date.timeIntervalSinceNow }
    }
}

/// The time-based token the service asks for, version 2 (Edge has sent it since October 2026; version 1 is refused):
/// two checksums over the current time, rounded to five minutes, and the client token. The values were compared with
/// those of the open-source project edge-tts (github.com/rany2/edge-tts), which documents the format.
enum EdgeToken {
    static func value(at date: Date) -> String {
        var seconds = UInt64(max(0, date.timeIntervalSince1970)) + 11_644_473_600
        seconds -= seconds % 300
        let data = Array("\(seconds * 10_000_000)\(EdgeTTS.trustedToken)".utf8)
        let digest = sha256(data)
        let (low, high) = cs64(data, digest)
        func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02X", $0) }.joined() }
        return hex(littleEndian(low) + littleEndian(high)) + "-" + hex(digest)
    }

    // MARK: SHA-256, going on from a fixed beginning

    private static let rounds: [UInt32] = [
        0x428A2F98, 0x71374491, 0xB5C0FBCF, 0xE9B5DBA5, 0x3956C25B, 0x59F111F1, 0x923F82A4, 0xAB1C5ED5,
        0xD807AA98, 0x12835B01, 0x243185BE, 0x550C7DC3, 0x72BE5D74, 0x80DEB1FE, 0x9BDC06A7, 0xC19BF174,
        0xE49B69C1, 0xEFBE4786, 0x0FC19DC6, 0x240CA1CC, 0x2DE92C6F, 0x4A7484AA, 0x5CB0A9DC, 0x76F988DA,
        0x983E5152, 0xA831C66D, 0xB00327C8, 0xBF597FC7, 0xC6E00BF3, 0xD5A79147, 0x06CA6351, 0x14292967,
        0x27B70A85, 0x2E1B2138, 0x4D2C6DFC, 0x53380D13, 0x650A7354, 0x766A0ABB, 0x81C2C92E, 0x92722C85,
        0xA2BFE8A1, 0xA81A664B, 0xC24B8B70, 0xC76C51A3, 0xD192E819, 0xD6990624, 0xF40E3585, 0x106AA070,
        0x19A4C116, 0x1E376C08, 0x2748774C, 0x34B0BCB5, 0x391C0CB3, 0x4ED8AA4A, 0x5B9CCA4F, 0x682E6FF3,
        0x748F82EE, 0x78A5636F, 0x84C87814, 0x8CC70208, 0x90BEFFFA, 0xA4506CEB, 0xBEF9A3F7, 0xC67178F2,
    ]
    private static let initial: [UInt32] = [0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A,
                                            0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19]
    /// The state after the first 14 words, and what those words add to words 16–29.
    private static let started: [UInt32] = [0xFD9FBEA2, 0x91243CE7, 0xBE499094, 0xCD2E1E0A,
                                            0x6C006F49, 0x04BD35AB, 0xFEB0A7E4, 0x03EFFBD2]
    private static let startedWords: [UInt32] = [
        0xEB24BF9E, 0x1558691F, 0xA0C09EE2, 0x0CFA32BA, 0xA622EE8C, 0xA3DD9491, 0xC0DD25A0,
        0xF9E70AB6, 0xF0C31573, 0x7058CE4E, 0x7188E606, 0x00E5AB33, 0xD258B060, 0x72766564,
    ]

    private static func right(_ x: UInt32, _ n: UInt32) -> UInt32 { (x >> n) | (x << (32 - n)) }
    private static func small0(_ x: UInt32) -> UInt32 { right(x, 7) ^ right(x, 18) ^ (x >> 3) }
    private static func small1(_ x: UInt32) -> UInt32 { right(x, 17) ^ right(x, 19) ^ (x >> 10) }

    private static func compress(_ w: [UInt32], state: [UInt32], from first: Int = 0) -> [UInt32] {
        var s = state
        for i in first..<64 {
            let big1 = right(s[4], 6) ^ right(s[4], 11) ^ right(s[4], 25)
            let choice = (s[4] & s[5]) ^ (~s[4] & s[6])
            let t1 = s[7] &+ big1 &+ choice &+ rounds[i] &+ w[i]
            let big0 = right(s[0], 2) ^ right(s[0], 13) ^ right(s[0], 22)
            let majority = (s[0] & s[1]) ^ (s[0] & s[2]) ^ (s[1] & s[2])
            s = [t1 &+ big0 &+ majority, s[0], s[1], s[2], s[3] &+ t1, s[4], s[5], s[6]]
        }
        return s
    }

    private static func word(_ b: [UInt8], _ i: Int) -> UInt32 {
        UInt32(b[i]) << 24 | UInt32(b[i + 1]) << 16 | UInt32(b[i + 2]) << 8 | UInt32(b[i + 3])
    }

    private static func sha256(_ data: [UInt8]) -> [UInt8] {
        // The first block: 57 bytes that are always the same, then the first seven of the data.
        var w = [UInt32](repeating: 0, count: 64)
        w[14] = 0x2E00_0000 | UInt32(data[0]) << 16 | UInt32(data[1]) << 8 | UInt32(data[2])
        w[15] = word(data, 3)
        for i in 16..<64 {
            var v = i < 30 ? startedWords[i - 16] : w[i - 16]
            v = v &+ small1(w[i - 2])
            if i - 7 >= 14 { v = v &+ w[i - 7] }
            if i - 15 >= 14 { v = v &+ small0(w[i - 15]) }
            w[i] = v
        }
        var state = zip(initial, compress(w, state: started, from: 14)).map { $0 &+ $1 }

        var rest = Array(data[7...]) + [0x80]
        while rest.count % 64 != 56 { rest.append(0) }
        let bits = UInt64(57 + data.count) * 8
        rest += (0..<8).map { UInt8(truncatingIfNeeded: bits >> UInt64(56 - 8 * $0)) }
        for block in stride(from: 0, to: rest.count, by: 64) {
            for i in 0..<16 { w[i] = word(rest, block + i * 4) }
            for i in 16..<64 { w[i] = small1(w[i - 2]) &+ w[i - 7] &+ small0(w[i - 15]) &+ w[i - 16] }
            state = zip(state, compress(w, state: state)).map { $0 &+ $1 }
        }
        return state.flatMap { littleEndian($0).reversed() }
    }

    // MARK: The second checksum

    private static let coefficients: [(factor: UInt32, offset: UInt32)] = [
        (0xE82E91B1, 0xB32700D0), (0x44DE24C6, 0x88DFF51D), (0x3BEB65BC, 0x29514038), (0xC89C5933, 0xB328CBDF),
        (0x8D1EC211, 0xD405B4D5), (0x314EF5D5, 0x26E55F3C), (0xE92491B1, 0x607801C6), (0xF0A5B9D5, 0x82B2C1FB),
        (0x06064CF3, 0xFA51A3DA), (0xDA79FA60, 0x207CC464), (0xBED20560, 0x3C3C74F3), (0x89F9C9F8, 0xD2D14B61),
        (0x35FA38C6, 0xBB04A2C1), (0xCB49E3C6, 0xC5626167),
    ]

    private static func swapped(_ x: UInt32) -> UInt32 { (x << 16) | (x >> 16) }
    private static func littleEndian(_ x: UInt32) -> [UInt8] {
        [UInt8(truncatingIfNeeded: x), UInt8(truncatingIfNeeded: x >> 8),
         UInt8(truncatingIfNeeded: x >> 16), UInt8(truncatingIfNeeded: x >> 24)]
    }

    private static func cs64(_ data: [UInt8], _ digest: [UInt8]) -> (UInt32, UInt32) {
        func little(_ b: [UInt8], _ i: Int) -> UInt32 {
            UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24
        }
        let keyA = little(digest, 0) | 1, keyB = little(digest, 4) | 1
        let factorA = keyA &* 0x82893933, factorB = keyB &* 0x82893933
        var terms: [UInt32] = [], offsets: [UInt32] = []
        for (i, c) in coefficients.enumerated() {
            terms.append(c.factor &* (i % 2 == 0 ? factorA : factorB))
            offsets.append(c.offset)
        }
        var padded = [0] + data
        while padded.count % 8 != 0 { padded.append(0) }
        for i in 0..<(padded.count / 4) {
            let w = little(padded, i * 4)
            var term = w &* (i % 2 == 0 ? keyA : keyB)
            var offset = swapped(w) &* (i % 2 == 0 ? 0xEF0569FB : 0xC31713DB)
            if i == 0 {
                term = term &+ 0xF2F90B1A &* factorA
                offset = offset &+ 0x0B1A0000
            }
            terms.append(term)
            offsets.append(offset)
        }
        var sum: UInt32 = 0, last: UInt32 = 0, state: UInt32 = 0, total: UInt32 = 0
        for i in stride(from: 0, to: terms.count, by: 2) {
            let x = terms[i], y = terms[i + 1]
            var q = swapped(offsets[i] &+ x) &* 0x76F50F34
            sum = sum &+ swapped(q) &* 0xC3EFEA97 &+ q
            q = swapped(offsets[i + 1] &+ y) &* 0x1881CE3C
            last = swapped(q) &* 0x35BD1EC9 &+ q
            sum = sum &+ last

            state = state &* keyA &+ x
            for f in [0xCF98B111, 0x87085B9F, 0x12CEB96D, 0x257E1D83] as [UInt32] { state = swapped(state) &* f }
            total = total &+ state
            state = state &* keyB &+ y
            for f in [0xA27416F5, 0xD38396FF, 0x7C932B89, 0xBFA49F69] as [UInt32] { state = swapped(state) &* f }
            total = total &+ state
        }
        return (last ^ state, sum ^ total)
    }
}
