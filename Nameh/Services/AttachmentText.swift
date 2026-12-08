import Foundation
import PDFKit
import Vision
import UIKit
import UniformTypeIdentifiers

/// Turns attachments into plain text so the assistant (and the user) can work with their content:
/// PDF (text layer, or OCR for scans), Word/Excel/PowerPoint (.docx/.xlsx/.pptx), OpenDocument,
/// pictures (OCR), RTF/HTML/text/CSV/JSON and attached e-mails.
enum AttachmentText {
    static func extract(_ a: MailAttachment, maxCharacters: Int = 60_000) async -> String? {
        let data = a.data
        let name = a.filename.lowercased()
        let mime = a.mimeType.lowercased()
        let ext = (name as NSString).pathExtension
        let text: String? = await Task.detached(priority: .userInitiated) {
            switch true {
            case ext == "pdf" || mime == "application/pdf":
                return pdf(data)
            case ext == "docx" || mime.contains("wordprocessingml"):
                return docx(data)
            case ext == "xlsx" || mime.contains("spreadsheetml"):
                return xlsx(data)
            case ext == "pptx" || mime.contains("presentationml"):
                return pptx(data)
            case ["odt", "ods", "odp"].contains(ext) || mime.contains("opendocument"):
                return Zip.entry("content.xml", in: data).map { xmlText(String(decoding: $0, as: UTF8.self), paragraph: "</text:p>") }
            case mime.hasPrefix("image/") || ["jpg", "jpeg", "png", "heic", "gif", "tiff", "bmp", "webp"].contains(ext):
                return UIImage(data: data).flatMap { ocr([$0]) }
            case ext == "rtf" || mime.contains("rtf"):
                return try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                               documentAttributes: nil).string
            case ["html", "htm"].contains(ext) || mime == "text/html":
                return String(decoding: data, as: UTF8.self).strippingHTML
            case ext == "eml" || mime == "message/rfc822":
                let parsed = MIME.parse(data)
                return MessageBody(parsed: parsed).plain ?? MessageBody(parsed: parsed).html?.strippingHTML
            case mime.hasPrefix("text/") || ["txt", "csv", "tsv", "json", "xml", "md", "log", "ics", "vcf", "yaml", "yml"].contains(ext):
                return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1)
            default:
                return nil
            }
        }.value
        guard let cleaned = text?.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression).trimmed,
              !cleaned.isEmpty else { return nil }
        return cleaned.count > maxCharacters ? String(cleaned.prefix(maxCharacters)) + "\n…[truncated]" : cleaned
    }

    /// Whether `extract` understands this kind of file.
    static func isReadable(_ a: MailAttachment) -> Bool {
        let ext = (a.filename.lowercased() as NSString).pathExtension
        let mime = a.mimeType.lowercased()
        return ["pdf", "docx", "xlsx", "pptx", "odt", "ods", "odp", "rtf", "html", "htm", "eml", "txt", "csv", "tsv", "json",
                "xml", "md", "log", "ics", "vcf", "jpg", "jpeg", "png", "heic", "gif", "tiff", "bmp", "webp"].contains(ext)
            || mime.hasPrefix("text/") || mime.hasPrefix("image/") || mime == "application/pdf"
    }

    // MARK: PDF

    private static func pdf(_ data: Data) -> String? {
        guard let doc = PDFDocument(data: data) else { return nil }
        if let s = doc.string, s.trimmed.count > 40 { return s }
        // Scanned PDF: render the first pages and read them with OCR.
        var images: [UIImage] = []
        for i in 0..<min(doc.pageCount, 8) {
            guard let page = doc.page(at: i) else { continue }
            let box = page.bounds(for: .mediaBox)
            let scale = 2000 / max(box.width, box.height, 1)
            images.append(page.thumbnail(of: CGSize(width: box.width * scale, height: box.height * scale), for: .mediaBox))
        }
        return ocr(images)
    }

    // MARK: OCR

    private static func ocr(_ images: [UIImage]) -> String? {
        var pages: [String] = []
        for image in images {
            guard let cg = image.cgImage else { continue }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            if #available(iOS 16.0, *) { request.automaticallyDetectsLanguage = true }
            try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([request])
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            if !lines.isEmpty { pages.append(lines.joined(separator: "\n")) }
        }
        return pages.isEmpty ? nil : "[Text recognised from image]\n" + pages.joined(separator: "\n\n")
    }

    // MARK: Office Open XML

    private static func docx(_ data: Data) -> String? {
        guard let xml = Zip.entry("word/document.xml", in: data) else { return nil }
        return xmlText(String(decoding: xml, as: UTF8.self), paragraph: "</w:p>")
    }

    private static func pptx(_ data: Data) -> String? {
        let slides = Zip.names(in: data)
            .filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let texts = slides.enumerated().compactMap { i, name -> String? in
            guard let xml = Zip.entry(name, in: data) else { return nil }
            return "— Slide \(i + 1) —\n" + xmlText(String(decoding: xml, as: UTF8.self), paragraph: "</a:p>")
        }
        return texts.isEmpty ? nil : texts.joined(separator: "\n\n")
    }

    private static func xlsx(_ data: Data) -> String? {
        var shared: [String] = []
        if let sst = Zip.entry("xl/sharedStrings.xml", in: data) {
            let xml = String(decoding: sst, as: UTF8.self)
            shared = matches(xml, #"(?s)<si>(.*?)</si>"#).map { si in
                matches(si, #"(?s)<t[^>]*>(.*?)</t>"#).joined().xmlDecoded
            }
        }
        let sheetNames = names(of: data)
        let sheets = Zip.names(in: data)
            .filter { $0.hasPrefix("xl/worksheets/sheet") && $0.hasSuffix(".xml") }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        var out: [String] = []
        for (i, name) in sheets.enumerated() {
            guard let raw = Zip.entry(name, in: data) else { continue }
            let xml = String(decoding: raw, as: UTF8.self)
            var rows: [String] = []
            for row in matches(xml, #"(?s)<row[^>]*>(.*?)</row>"#).prefix(2000) {
                let cells = allMatches(row, #"(?s)<c([^>]*?)(?:/>|>(.*?)</c>)"#).map { groups -> String in
                    let attrs = groups[0], inner = groups.count > 1 ? groups[1] : ""
                    let value = matches(inner, #"(?s)<v>(.*?)</v>"#).first ?? matches(inner, #"(?s)<t[^>]*>(.*?)</t>"#).joined()
                    if attrs.contains("t=\"s\""), let idx = Int(value), shared.indices.contains(idx) { return shared[idx] }
                    return value.xmlDecoded
                }
                if cells.contains(where: { !$0.isEmpty }) { rows.append(cells.joined(separator: "\t")) }
            }
            let title = i < sheetNames.count ? sheetNames[i] : "Sheet \(i + 1)"
            out.append("— \(title) —\n" + rows.joined(separator: "\n"))
        }
        return out.isEmpty ? nil : out.joined(separator: "\n\n")
    }

    private static func names(of xlsx: Data) -> [String] {
        guard let wb = Zip.entry("xl/workbook.xml", in: xlsx) else { return [] }
        return allMatches(String(decoding: wb, as: UTF8.self), #"<sheet [^>]*name="([^"]*)""#).map { $0[0].xmlDecoded }
    }

    // MARK: XML helpers

    private static func xmlText(_ xml: String, paragraph: String) -> String {
        xml.replacingOccurrences(of: paragraph, with: "\n")
            .replacingOccurrences(of: #"<(w:tab|text:tab)\s*/>"#, with: "\t", options: .regularExpression)
            .replacingOccurrences(of: #"<(w:br|text:line-break|a:br)[^>]*/>"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .xmlDecoded
    }

    private static func matches(_ s: String, _ pattern: String) -> [String] {
        allMatches(s, pattern).compactMap(\.first)
    }

    private static func allMatches(_ s: String, _ pattern: String) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { m in
            (1..<max(m.numberOfRanges, 2)).map { i in
                i < m.numberOfRanges && m.range(at: i).location != NSNotFound ? ns.substring(with: m.range(at: i)) : ""
            }
        }
    }
}

private extension String {
    var xmlDecoded: String {
        replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    var strippingHTML: String {
        replacingOccurrences(of: #"(?is)<(script|style)[^>]*>.*?</\1>"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)<br\s*/?>|</p>|</div>|</tr>|</li>|</h\d>"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ").xmlDecoded
            .replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
    }
}

// MARK: - Minimal ZIP reader (stored and deflated entries)

enum Zip {
    private struct Entry { var name: String; var method: UInt16; var compressed: Int; var size: Int; var localOffset: Int }

    private static func u16(_ d: Data, _ o: Int) -> Int { Int(d[d.startIndex + o]) | Int(d[d.startIndex + o + 1]) << 8 }
    private static func u32(_ d: Data, _ o: Int) -> Int { u16(d, o) | u16(d, o + 2) << 16 }

    private static func entries(_ d: Data) -> [Entry] {
        guard d.count > 22 else { return [] }
        // End of central directory record, searched from the end (it may be followed by a comment).
        var eocd = -1
        var i = d.count - 22
        let stop = max(0, d.count - 22 - 65_535)
        while i >= stop {
            if u32(d, i) == 0x06054b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { return [] }
        let count = u16(d, eocd + 10)
        var p = u32(d, eocd + 16)
        var out: [Entry] = []
        for _ in 0..<count {
            guard p + 46 <= d.count, u32(d, p) == 0x02014b50 else { break }
            let nameLen = u16(d, p + 28), extra = u16(d, p + 30), comment = u16(d, p + 32)
            guard p + 46 + nameLen <= d.count else { break }
            let name = String(decoding: d[(d.startIndex + p + 46)..<(d.startIndex + p + 46 + nameLen)], as: UTF8.self)
            out.append(Entry(name: name, method: UInt16(u16(d, p + 10)), compressed: u32(d, p + 20),
                             size: u32(d, p + 24), localOffset: u32(d, p + 42)))
            p += 46 + nameLen + extra + comment
        }
        return out
    }

    static func names(in data: Data) -> [String] { entries(data).map(\.name) }

    static func entry(_ name: String, in d: Data) -> Data? {
        guard let e = entries(d).first(where: { $0.name == name }) else { return nil }
        let p = e.localOffset
        guard p + 30 <= d.count, u32(d, p) == 0x04034b50 else { return nil }
        let start = p + 30 + u16(d, p + 26) + u16(d, p + 28)
        guard start + e.compressed <= d.count else { return nil }
        let raw = d[(d.startIndex + start)..<(d.startIndex + start + e.compressed)]
        switch e.method {
        case 0: return Data(raw)
        case 8: return try? (Data(raw) as NSData).decompressed(using: .zlib) as Data
        default: return nil
        }
    }
}

extension UIImage {
    /// Scales down so the long side is at most 1568 px (what vision models use anyway).
    func resizedForAI(maxSide: CGFloat = 1568) -> UIImage {
        let longest = max(size.width, size.height)
        guard longest > maxSide else { return self }
        let scale = maxSide / longest
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in draw(in: CGRect(origin: .zero, size: target)) }
    }
}
