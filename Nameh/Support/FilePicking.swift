import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// What the picture and paperclip buttons ask for.
struct FileRequest: Equatable {
    enum Kind { case pictures, files }
    var kind = Kind.pictures
    var isPresented = false

    mutating func ask(_ kind: Kind) { self = FileRequest(kind: kind, isPresented: true) }
}

extension DroppedFiles {
    /// Reads files the user chose in a file panel.
    static func read(_ urls: [URL]) -> [File] {
        urls.compactMap { url in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { return nil }
            return File(name: url.lastPathComponent,
                        mimeType: UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream", data: data)
        }
    }
}

/// Pictures come from the photo library on iPhone and iPad; on the Mac both buttons open the panel of the Finder,
/// the picture button with pictures only.
struct FilePicking: ViewModifier {
    @Binding var request: FileRequest
    var limit = 6
    var onFiles: ([DroppedFiles.File]) -> Void
    @State private var photos: [PhotosPickerItem] = []

    private var fromLibrary: Bool { request.kind == .pictures && !Platform.isMac }

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: Binding(get: { request.isPresented && fromLibrary }, set: { if !$0 { request.isPresented = false } }),
                          selection: $photos, maxSelectionCount: limit, matching: .images)
            .onChange(of: photos) { _, items in
                guard !items.isEmpty else { return }
                Task {
                    var files: [DroppedFiles.File] = []
                    for (i, item) in items.enumerated() {
                        if let data = try? await item.loadTransferable(type: Data.self) {
                            files.append(.init(name: String(app: "Picture \(i + 1)"), mimeType: "image/jpeg", data: data))
                        }
                    }
                    photos = []
                    onFiles(files)
                }
            }
            .fileImporter(isPresented: Binding(get: { request.isPresented && !fromLibrary }, set: { if !$0 { request.isPresented = false } }),
                          allowedContentTypes: request.kind == .pictures ? [.image] : [.item], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { onFiles(DroppedFiles.read(urls)) }
            }
    }
}

/// Makes sure a sheet is gone after its button asked for it. On the Mac a sheet could stay on screen while the page
/// behind it already believed it was closed.
@MainActor
final class SheetCloser {
    fileprivate weak var view: UIView?

    func close(_ ask: () -> Void) {
        ask()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let view = self?.view, view.window != nil else {
                #if NAMEH_DEMO
                print("DEMO sheet: closed by itself")
                #endif
                return
            }
            var next: UIResponder? = view
            while let r = next, !(r is UIViewController) { next = r.next }
            let controller = next as? UIViewController
            #if NAMEH_DEMO
            print("DEMO sheet: STILL THERE after its button, closed through UIKit \(controller?.isBeingDismissed ?? false)")
            #endif
            // On its way out already: nothing to do.
            if controller?.isBeingDismissed == true || controller?.presentingViewController?.presentedViewController?.isBeingDismissed == true { return }
            if controller?.presentingViewController != nil { controller?.presentingViewController?.dismiss(animated: true) }
        }
    }
}

struct SheetCloserAnchor: UIViewRepresentable {
    let closer: SheetCloser
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        closer.view = view
        return view
    }
    func updateUIView(_ view: UIView, context: Context) { closer.view = view }
}

/// Mac: a double click anywhere in the window this view stands in, also when the first click already changed the page.
struct WindowDoubleClick: UIViewRepresentable {
    var action: () -> Void

    func makeUIView(context: Context) -> WatchView {
        let view = WatchView()
        view.isUserInteractionEnabled = false
        view.action = action
        return view
    }

    func updateUIView(_ view: WatchView, context: Context) { view.action = action }

    static func dismantleUIView(_ view: WatchView, coordinator: ()) { view.remove() }

    final class WatchView: UIView, UIGestureRecognizerDelegate {
        var action: (() -> Void)?
        private var recognizer: UITapGestureRecognizer?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            remove()
            guard let window else { return }
            let tap = UITapGestureRecognizer(target: self, action: #selector(fired))
            tap.numberOfTapsRequired = 2
            tap.cancelsTouchesInView = false
            tap.delaysTouchesEnded = false
            tap.delegate = self
            window.addGestureRecognizer(tap)
            recognizer = tap
        }

        func remove() {
            if let recognizer { recognizer.view?.removeGestureRecognizer(recognizer) }
            recognizer = nil
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        @objc private func fired() { action?() }
    }
}
