import SwiftUI
import UIKit

/// The Docs editor on a private copy of any `.docx` (D2b, the U-8 prototype; Debug only): launched with
/// `-docsWordCraftPrototype <path to a .docx>`, so the screenshot tours can open fixtures without
/// touching the original. It is the normal Docs editor, `OfficeEditorView` on WordCraft.
struct DocsPrototypeScreen: View {
    let file: URL
    let onClose: () -> Void
    @State private var opened: Result<OfficeEditorModel, Error>?

    #if DEBUG
    /// The launch argument's file, or nil when the prototype isn't asked for.
    static var launchRequest: URL? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "-docsWordCraftPrototype"), flag + 1 < arguments.count else { return nil }
        return URL(fileURLWithPath: arguments[flag + 1])
    }
    #endif

    var body: some View {
        Group {
            switch opened {
            case .success(let model)?: OfficeEditorView(model: model, onClose: onClose)
            case .failure(let error)?: Text(error.localizedDescription).padding()
            case nil: SenkoSpinner()
            }
        }
        .task {
            guard opened == nil else { return }
            do {
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("docs-wordcraft-prototype", isDirectory: true)
                try? FileManager.default.removeItem(at: folder)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let copy = folder.appendingPathComponent(file.lastPathComponent)
                try FileManager.default.copyItem(at: file, to: copy)
                opened = .success(try await DocsEditorSetup.open(copy, scheduler: nil))
            } catch {
                opened = .failure(error)
            }
        }
    }
}

/// The WordCraft canvas where `OfficeEditorView` hosts the page, with Docs' keyboard bar.
struct DocsCanvasRepresentable: UIViewRepresentable {
    let model: OfficeEditorModel
    /// The page column's width on a wide window (the pages fit to it at rest); nil: the canvas's width.
    var pageColumnWidth: CGFloat? = nil
    /// The top of what covers the page's foot (Ask Senko's collapsed sheet) in the window's coordinates; nil: nothing does.
    /// The editor's bars are above and below the canvas, not over it.
    var coveredFrom: CGFloat? = nil

    func makeUIView(context: Context) -> DocsCanvasView { Self.canvas(for: model) }

    func updateUIView(_ view: DocsCanvasView, context: Context) {
        view.pageColumnWidth = pageColumnWidth
        view.coveredFrom = coveredFrom
        // SwiftUI's accessibilityHidden leaves a view's own accessibilityElements, the paragraphs, in the tree.
        view.accessibilityElementsHidden = context.environment.officeCanvasCovered
    }

    /// The page for `model`'s WordCraft session, wired to the editor (tests host it on its own too).
    static func canvas(for model: OfficeEditorModel) -> DocsCanvasView {
        guard let session = model.wordcraft else { preconditionFailure("DocsEditorSetup attaches a WordCraft session first") }
        let view = DocsCanvasView(session: session)
        model.wordcraftCanvas = view
        view.editor = model
        view.keyboardBar = model.keyboardBar
        // A picture's menu: the editor's alt text field and pickers, or Delete (review I-9).
        view.onPictureAction = { [weak model, weak view] action in
            guard let model else { return }
            switch action {
            case .altText: model.pictureRequest = .altText
            case .replaceWithPhoto: model.pictureRequest = .replace(.photos)
            case .replaceFromFiles: model.pictureRequest = .replace(.files)
            case .delete: view?.deleteBackward()
            }
        }
        // Tapping the page swaps the tool panel over it for the keyboard, as Word does; the panel beside it stays.
        view.onBeganEditing = { [weak model] in
            guard let model, !model.panelIsSide else { return }
            model.openGroup = nil
        }
        return view
    }
}
