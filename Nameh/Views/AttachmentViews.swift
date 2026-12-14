import SwiftUI
import QuickLook
import QuickLookThumbnailing
import UniformTypeIdentifiers
import UIKit

/// The attachments of an e-mail as cards with a small preview. A click (or tap) shows the file with Quick Look,
/// where it can be zoomed; the buttons and the menu open it in another app (Mac), save a copy where the user chooses,
/// or share it.
struct AttachmentList: View {
    let files: [MailAttachment]
    @Environment(\.theme) private var theme
    @State private var previewing: URL?

    var body: some View {
        let shown = files.filter { $0.fileURL != nil }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Attachments").font(.footnote.weight(.semibold)).foregroundStyle(theme.secondaryText)
                Text(verbatim: "(\(shown.count))").font(.footnote).foregroundStyle(theme.secondaryText)
                Spacer()
                if shown.count > 1 {
                    Button {
                        FileExporter.present(shown.compactMap(\.fileURL))
                    } label: {
                        Label("Save all", systemImage: "square.and.arrow.down.on.square")
                            .font(.footnote.weight(.medium))
                    }
                    .buttonStyle(.borderless)
                    .tint(theme.accent)
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 8, alignment: .leading)],
                      alignment: .leading, spacing: 8) {
                ForEach(shown) { file in
                    if let url = file.fileURL {
                        AttachmentCard(file: file, url: url,
                                       onPreview: { previewing = url },
                                       onSave: { FileExporter.present([url]) })
                    }
                }
            }
        }
        .quickLookPreview($previewing, in: shown.compactMap(\.fileURL))
    }
}

private struct AttachmentCard: View {
    let file: MailAttachment
    let url: URL
    var onPreview: () -> Void
    var onSave: () -> Void
    @Environment(\.theme) private var theme
    @State private var thumbnail: UIImage?
    @State private var hovering = false

    private var type: UTType? { UTType(filenameExtension: url.pathExtension) ?? UTType(mimeType: file.mimeType) }

    private var symbol: String {
        guard let type else { return "doc" }
        if type.conforms(to: .image) { return "photo" }
        if type.conforms(to: .pdf) { return "doc.richtext" }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return "film" }
        if type.conforms(to: .audio) { return "waveform" }
        if type.conforms(to: .archive) { return "doc.zipper" }
        if type.conforms(to: .spreadsheet) { return "tablecells" }
        if type.conforms(to: .presentation) { return "rectangle.on.rectangle" }
        if type.conforms(to: .calendarEvent) { return "calendar" }
        if type.conforms(to: .vCard) { return "person.crop.rectangle" }
        if type.conforms(to: .text) { return "doc.text" }
        return "doc"
    }

    private var size: String {
        ByteCountFormatter.string(fromByteCount: Int64(file.data.count), countStyle: .file)
    }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onPreview) {
                HStack(spacing: 10) {
                    preview
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: file.filename.isEmpty ? url.lastPathComponent : file.filename)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(theme.text)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(verbatim: [size, type?.localizedDescription].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(theme.secondaryText)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Shows the file"))

            Button(action: onSave) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 18))
                    .foregroundStyle(theme.accent)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .tint(theme.accent)
            .help(Text("Save…"))
            .accessibilityLabel(Text("Save…"))

            Menu { actions } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 18))
                    .foregroundStyle(theme.accent)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .tint(theme.accent)
            .accessibilityLabel(Text("More"))
        }
        .padding(8)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(hovering ? theme.accent.opacity(0.5) : theme.separator, lineWidth: hovering ? 1 : 0.5)
        )
        .onHover { hovering = $0 }
        .contextMenu { actions }
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .task(id: url) { thumbnail = await Self.thumbnail(for: url) }
    }

    @ViewBuilder private var actions: some View {
        Button(action: onPreview) { Label("Quick Look", systemImage: "eye") }
        if Platform.isMac {
            Button { AttachmentOpener.open(url, fallback: onPreview) } label: {
                Label("Open", systemImage: "arrow.up.forward.app")
            }
        }
        Button(action: onSave) { Label(Platform.isMac ? "Save…" : "Save to Files", systemImage: "square.and.arrow.down") }
        ShareLink(item: url) { Label("Share…", systemImage: "square.and.arrow.up") }
    }

    @ViewBuilder private var preview: some View {
        if let thumbnail {
            Image(uiImage: thumbnail)
                .resizable()
                .scaledToFill()
                .frame(width: 42, height: 42)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(theme.separator, lineWidth: 0.5))
        } else {
            Image(systemName: symbol)
                .font(.system(size: 19))
                .foregroundStyle(theme.accent)
                .frame(width: 42, height: 42)
                .background(theme.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
    }

    static func thumbnail(for url: URL) async -> UIImage? {
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 84, height: 84),
                                                   scale: 2, representationTypes: .thumbnail)
        return await withCheckedContinuation { continuation in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { rep, _ in
                continuation.resume(returning: rep?.uiImage)
            }
        }
    }
}

/// Opens a file with the app the system uses for it (Mac).
enum AttachmentOpener {
    @MainActor
    static func open(_ url: URL, fallback: @escaping () -> Void) {
        UIApplication.shared.open(url, options: [:]) { opened in
            if !opened { fallback() }
        }
    }
}

/// "Save…" on a Mac (a save panel), "Save to Files" on iPhone and iPad: a copy goes where the user chooses.
enum FileExporter {
    @MainActor
    static func present(_ urls: [URL]) {
        guard !urls.isEmpty, let top = topViewController() else { return }
        let picker = UIDocumentPickerViewController(forExporting: urls, asCopy: true)
        top.present(picker, animated: true)
    }

    /// The controller on top in the window in front, where the picker can be shown.
    @MainActor
    static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.filter { $0.activationState == .foregroundActive }.flatMap(\.windows).first(where: \.isKeyWindow)
            ?? scenes.flatMap(\.windows).first(where: \.isKeyWindow)
            ?? scenes.first?.windows.first
        var top = window?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }
}
