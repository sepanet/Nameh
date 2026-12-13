import SwiftUI
import UniformTypeIdentifiers

/// Files dropped on the composer or the assistant (from Finder, Files, Photos or another app).
enum DroppedFiles {
    struct File {
        var name: String
        var mimeType: String
        var data: Data
    }

    /// What a drop target accepts; text and links still go to the text fields under the pointer.
    static let types: [UTType] = [.item]

    /// True when at least one of the dragged things is a file (not just text or a link).
    static func hasFiles(_ providers: [NSItemProvider]) -> Bool {
        providers.contains { fileType(of: $0) != nil }
    }

    static func load(_ providers: [NSItemProvider]) async -> [File] {
        var files: [File] = []
        for provider in providers {
            if let file = await load(provider) { files.append(file) }
        }
        return files
    }

    /// The type to read a file in: its own type, not the link to it. Plain text counts only when it comes as a file.
    private static func fileType(of provider: NSItemProvider) -> UTType? {
        let ids = provider.registeredTypeIdentifiers
        let isFile = ids.contains(UTType.fileURL.identifier) || provider.suggestedName != nil
        return ids.compactMap(UTType.init).first { type in
            type.conforms(to: .data) && !type.conforms(to: .url) && (isFile || !type.conforms(to: .text))
        }
    }

    private static func load(_ provider: NSItemProvider) async -> File? {
        guard let type = fileType(of: provider) else { return nil }
        return await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
                // The file exists only until this returns: read it now.
                guard let url, let data = try? Data(contentsOf: url) else {
                    continuation.resume(returning: nil)
                    return
                }
                let ext = url.pathExtension.isEmpty ? (type.preferredFilenameExtension ?? "") : url.pathExtension
                var name = provider.suggestedName ?? url.deletingPathExtension().lastPathComponent
                if name.isEmpty { name = String(localized: "Attachment") }
                if !ext.isEmpty && (name as NSString).pathExtension.isEmpty { name += "." + ext }
                let mime = UTType(filenameExtension: ext)?.preferredMIMEType ?? type.preferredMIMEType ?? "application/octet-stream"
                continuation.resume(returning: File(name: name, mimeType: mime, data: data))
            }
        }
    }
}

/// The frame shown while files are dragged over a drop target.
struct DropHighlight: ViewModifier {
    var active: Bool
    var title: LocalizedStringKey
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content.overlay {
            if active {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(theme.accent.opacity(0.08))
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(theme.accent, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                    Label(title, systemImage: "paperclip")
                        .font(.headline)
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(theme.surface, in: Capsule())
                }
                .padding(8)
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
    }
}
