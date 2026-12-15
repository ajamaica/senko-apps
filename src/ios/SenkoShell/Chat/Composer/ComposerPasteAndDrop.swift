import os
import UIKit
import UniformTypeIdentifiers

private let importLog = Logger(subsystem: "com.usesenko.app", category: "ComposerImport")

/// What the pasteboard holds, checked without reading it (reading shows the paste notice).
enum ComposerPasteboard {
    @MainActor static var hasSomethingToPaste: Bool {
        let board = UIPasteboard.general
        if board.hasImages || board.hasURLs || board.hasStrings { return true }
        return board.contains(pasteboardTypes: [UTType.fileURL.identifier, UTType.image.identifier,
                                                UTType.png.identifier, UTType.jpeg.identifier,
                                                UTType.heic.identifier])
            || ComposerPasteAttachment.typeIdentifier(in: board.types) != nil
    }
}

/// File representations copied by document apps need not include a file URL.
/// Prefer a document's bytes over its preview image or extracted text.
enum ComposerPasteAttachment {
    nonisolated static func typeIdentifier(in identifiers: [String], suggestedName: String? = nil) -> String? {
        let named = !(suggestedName.map { ($0 as NSString).pathExtension } ?? "").isEmpty
        let types = identifiers.compactMap { identifier in UTType(identifier).map { (identifier, $0) } }
        let content = types.filter { _, type in
            type.conforms(to: .data) && !type.conforms(to: .url) && !type.conforms(to: .image)
                && type != .data && type != .content
        }
        if let file = content.first(where: { _, type in
            !type.conforms(to: .text) && type != .rtfd && type != .flatRTFD && type != .webArchive
        }) { return file.0 }
        // A named text document is an attachment. Copied text, HTML and RTF remain text.
        if named, let file = content.first { return file.0 }
        let hasTextOrImage = types.contains { _, type in
            type.conforms(to: .text) || type.conforms(to: .image) || type.conforms(to: .url)
                || type == .rtfd || type == .flatRTFD || type == .webArchive
        }
        return hasTextOrImage ? nil : types.first { $0.1 == .data }?.0
    }

    nonisolated static func fileName(_ suggested: String?, type: String) -> String {
        let name = suggested?.trimmingCharacters(in: .whitespacesAndNewlines)
        var result = name.flatMap { $0.isEmpty ? nil : $0 } ?? "attachment" // l10n-ok: fallback file name
        if (result as NSString).pathExtension.isEmpty {
            result += "." + (UTType(type)?.preferredFilenameExtension ?? "bin")
        }
        return result.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
    }
}

/// When pasted text becomes a file instead.
enum ComposerPasteRules {
    static let maxWords = 1000
    static let maxCharacters = 1200

    /// Mostly ASCII letters (more than half the characters): more than 1000
    /// words is long. Otherwise more than 1200 characters is long.
    nonisolated static func isLongText(_ text: String) -> Bool {
        // The word rule needs over 2000 characters and the character rule over 1200.
        guard text.utf16.count > maxCharacters else { return false }
        var characters = 0
        var letters = 0
        for character in text {
            characters += 1
            if character.isASCII, character.isLetter { letters += 1 }
        }
        if letters * 2 > characters {
            return text.split(whereSeparator: \.isWhitespace).count > maxWords
        }
        return characters > maxCharacters
    }

    /// Writes long text to `<directory>/pasted_<8>.txt` (the temp directory in
    /// the app). Nil when it can't be written.
    nonisolated static func writeLongText(_ text: String, in directory: URL) -> URL? {
        let url = directory.appendingPathComponent("pasted_\(UUID().uuidString.prefix(8)).txt")
        do {
            try Data(text.utf8).write(to: url, options: .withoutOverwriting)
            return url
        } catch {
            if (error as? CocoaError)?.code != .fileWriteFileExists { try? FileManager.default.removeItem(at: url) }
            importLog.error("long paste not written: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}

/// Copies picked, pasted and dropped files somewhere they outlive the source.
enum ComposerFileImport {
    /// `<tmp>/<8 chars of a UUID>_<name>`. The copy is of the link's target, never a link.
    nonisolated static func copyToTemporary(_ source: URL, preferredName: String?) throws -> URL {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let resolved = source.resolvingSymlinksInPath()
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString.prefix(8))_\(fileName(preferredName, source: resolved))")
        do {
            try FileManager.default.copyItem(at: resolved, to: destination)
            return destination
        } catch {
            // A copy that stopped part way leaves a file nobody will read; one that already existed isn't ours.
            if (error as? CocoaError)?.code != .fileWriteFileExists { try? FileManager.default.removeItem(at: destination) }
            throw error
        }
    }

    /// The suggested name (with the source's extension when it has none), else the source's own name.
    nonisolated static func fileName(_ preferred: String?, source: URL) -> String {
        var name = preferred?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if name.isEmpty { name = source.lastPathComponent }
        if (name as NSString).pathExtension.isEmpty, !source.pathExtension.isEmpty {
            name += "." + source.pathExtension
        }
        return name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
    }
}

// MARK: - Paste

extension PastableUITextView {
    /// Edit-menu Paste and ⌘V. The first match wins: file URLs, providers that
    /// carry a file (before images, which they carry as a thumbnail), images,
    /// image-only providers, long text as a file, then a normal paste.
    override func paste(_ sender: Any?) {
        let board = UIPasteboard.general
        let providers = board.itemProviders
        if board.hasURLs, providers.allSatisfy({
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
                && ComposerPasteAttachment.typeIdentifier(in: $0.registeredTypeIdentifiers, suggestedName: $0.suggestedName) == nil
        }),
           let files = board.urls?.filter(\.isFileURL), !files.isEmpty {
            files.forEach { onPasteFile?($0) }
            return
        }
        let files = providers.compactMap { provider -> (NSItemProvider, String)? in
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) { return (provider, UTType.fileURL.identifier) }
            return ComposerPasteAttachment.typeIdentifier(in: provider.registeredTypeIdentifiers, suggestedName: provider.suggestedName)
                .map { (provider, $0) }
        }
        if !files.isEmpty {
            for (provider, type) in files {
                if type == UTType.fileURL.identifier { importPastedFile(provider) }
                else { Self.loadPastedFile(provider, type: type, name: ComposerPasteAttachment.fileName(provider.suggestedName, type: type), to: self, attemptsLeft: 3) }
            }
            // A batch can contain both documents and photos. Each provider is imported once.
            for provider in providers where !files.contains(where: { $0.0 === provider })
                && provider.hasItemConformingToTypeIdentifier(UTType.image.identifier)
                && !provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                importPastedImage(provider)
            }
            return
        }
        if board.hasImages, let images = board.images, !images.isEmpty {
            images.forEach { onPasteImage?($0) }
            return
        }
        let imageOnly = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.image.identifier)
                && !$0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)
        }
        if !imageOnly.isEmpty {
            imageOnly.forEach(importPastedImage)
            return
        }
        if board.hasStrings, let string = board.string, ComposerPasteRules.isLongText(string) {
            if let file = ComposerPasteRules.writeLongText(string, in: longPasteDirectory) {
                onPasteFile?(file)
            } else {
                // The file couldn't be written: the text goes in as a normal paste would.
                insertText(string)
            }
            return
        }
        super.paste(sender)
    }

    /// Files copied in the Files app: copied to a temp name, reported only once the copy exists.
    func importPastedFile(_ provider: NSItemProvider) {
        let name = provider.suggestedName
        let representation = ComposerPasteAttachment.typeIdentifier(in: provider.registeredTypeIdentifiers, suggestedName: name)
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { [weak self] item, _ in
            let source = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
            if let source, source.isFileURL, Self.reportPastedCopy(of: source, name: name, to: self) { return }
            // A URL may be unavailable outside the source app. Ask this same provider for the document itself.
            let type = representation ?? UTType.fileURL.identifier
            let fileName = representation.map { ComposerPasteAttachment.fileName(name, type: $0) } ?? name
            Self.loadPastedFile(provider, type: type, name: fileName, to: self, attemptsLeft: 3)
        }
    }

    /// The pasteboard can refuse a file representation for a moment right after
    /// it was published; a short retry rides that out.
    nonisolated private static func loadPastedFile(_ provider: NSItemProvider, type: String = UTType.fileURL.identifier, name: String?,
                                                   to view: PastableUITextView?, attemptsLeft: Int) {
        _ = provider.loadFileRepresentation(forTypeIdentifier: type) { [weak view] file, error in
            if let file, reportPastedCopy(of: file, name: name, to: view) { return }
            if attemptsLeft > 1, view != nil {
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.3) { [weak view] in
                    loadPastedFile(provider, type: type, name: name, to: view, attemptsLeft: attemptsLeft - 1)
                }
            } else if type == UTType.fileURL.identifier {
                if let representation = ComposerPasteAttachment.typeIdentifier(in: provider.registeredTypeIdentifiers, suggestedName: name) {
                    loadPastedFile(provider, type: representation, name: ComposerPasteAttachment.fileName(name, type: representation), to: view, attemptsLeft: 3)
                } else {
                    importLog.error("pasted file has no URL: \(error?.localizedDescription ?? "none", privacy: .public)")
                }
            } else {
                // Data-only providers may not vend a temporary file. Keep the captured provider, never reread the clipboard.
                loadPastedData(provider, type: type, name: name, to: view)
            }
        }
    }

    nonisolated private static func loadPastedData(_ provider: NSItemProvider, type: String, name: String?, to view: PastableUITextView?) {
        _ = provider.loadDataRepresentation(forTypeIdentifier: type) { [weak view] data, error in
            guard let data else {
                importLog.error("pasted file has no data: \(error?.localizedDescription ?? "none", privacy: .public)")
                return
            }
            let destination = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString.prefix(8))_\(ComposerPasteAttachment.fileName(name, type: type))")
            do { try data.write(to: destination, options: .withoutOverwriting) }
            catch {
                if (error as? CocoaError)?.code != .fileWriteFileExists { try? FileManager.default.removeItem(at: destination) }
                importLog.error("pasted data not written: \(error.localizedDescription, privacy: .public)")
                return
            }
            Task { @MainActor [weak view] in deliver(destination, to: view) }
        }
    }

    /// Copies a pasted file, then reports the copy on main; a failed copy reports nothing.
    @discardableResult
    nonisolated private static func reportPastedCopy(of source: URL, name: String?, to view: PastableUITextView?) -> Bool {
        guard let copy = try? ComposerFileImport.copyToTemporary(source, preferredName: name) else {
            importLog.error("pasted file not copied")
            return false
        }
        Task { @MainActor [weak view] in deliver(copy, to: view) }
        return true
    }

    /// Hands a copied file to the field, or deletes it when the field (or its
    /// handler) went away while the copy was being made.
    static func deliver(_ copy: URL, to view: PastableUITextView?) {
        guard let view, let onPasteFile = view.onPasteFile else {
            try? FileManager.default.removeItem(at: copy)
            return
        }
        onPasteFile(copy)
    }

    private func importPastedImage(_ provider: NSItemProvider) {
        _ = provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
            guard let image = object as? UIImage else { return }
            Task { @MainActor in self?.onPasteImage?(image) }
        }
    }
}

// MARK: - Drop

/// A composer chip being dragged to reorder carries this private type, visible to this process only.
enum ComposerChipDrag {
    static let typeIdentifier = "com.usesenko.composer-chip"
}

extension PastableUITextView: UIDropInteractionDelegate {
    /// A chip being reordered is never dropped into the field.
    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        isEditable && !Self.isChipReorder(local: session.localDragSession != nil,
                                           providers: session.items.map(\.itemProvider))
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        UIDropProposal(operation: .copy)
    }

    /// Files become attachments, named ones too even when they read as text.
    /// An unnamed selection that reads as text (plain, rich, a web page's)
    /// goes in as plain text at the caret.
    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
        for item in session.items {
            let provider = item.itemProvider
            if provider.hasItemConformingToTypeIdentifier(ComposerChipDrag.typeIdentifier) { continue }
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                importDroppedFileURL(provider)
            } else if Self.isNamedFile(provider) {
                importDroppedFile(provider)
            } else if provider.canLoadObject(ofClass: NSString.self) {
                _ = provider.loadObject(ofClass: NSString.self) { [weak self] object, _ in
                    guard let text = object as? String else { return }
                    // A field that left the screen while the text loaded takes nothing.
                    Task { @MainActor in
                        guard let self, self.window != nil else { return }
                        self.insertText(text)
                    }
                }
            } else if Self.isFile(provider) {
                importDroppedFile(provider)
            }
        }
    }

    static func isChipReorder(local: Bool, providers: [NSItemProvider]) -> Bool {
        local && !providers.isEmpty
            && providers.allSatisfy { $0.hasItemConformingToTypeIdentifier(ComposerChipDrag.typeIdentifier) }
    }

    /// A file by name (a suggested name with an extension) or by a declared file
    /// type (image, movie, PDF). Rich text and HTML alone don't count.
    static func isNamedFile(_ provider: NSItemProvider) -> Bool {
        if let name = provider.suggestedName, !(name as NSString).pathExtension.isEmpty { return true }
        return provider.registeredTypeIdentifiers.compactMap(UTType.init).contains {
            $0.conforms(to: .image) || $0.conforms(to: .movie) || $0.conforms(to: .pdf)
        }
    }

    /// Images, movies, PDFs, any data that isn't plain text, or anything named with an extension.
    static func isFile(_ provider: NSItemProvider) -> Bool {
        let types = provider.registeredTypeIdentifiers.compactMap(UTType.init)
        if types.contains(where: { $0.conforms(to: .fileURL) || $0.conforms(to: .image)
            || $0.conforms(to: .movie) || $0.conforms(to: .pdf) }) { return true }
        if types.contains(where: { $0.conforms(to: .data) && !$0.conforms(to: .plainText) }) { return true }
        if let name = provider.suggestedName, !(name as NSString).pathExtension.isEmpty { return true }
        return false
    }

    /// A dropped file URL is copied under its security scope, as a pasted one is.
    private func importDroppedFileURL(_ provider: NSItemProvider) {
        let name = provider.suggestedName
        _ = provider.loadObject(ofClass: URL.self) { [weak self] url, _ in
            guard let url, url.isFileURL else { return }
            guard let copy = try? ComposerFileImport.copyToTemporary(url, preferredName: name) else {
                importLog.error("dropped file not copied")
                return
            }
            Task { @MainActor [weak self] in Self.deliver(copy, to: self) }
        }
    }

    private func importDroppedFile(_ provider: NSItemProvider) {
        let types = provider.registeredTypeIdentifiers
        guard let type = types.first(where: { UTType($0).map { !$0.conforms(to: .plainText) && $0.conforms(to: .data) } ?? false })
                ?? types.first else { return }
        let name = provider.suggestedName.map { suggested -> String in
            guard (suggested as NSString).pathExtension.isEmpty,
                  let ext = UTType(type)?.preferredFilenameExtension else { return suggested }
            return suggested + "." + ext
        }
        _ = provider.loadFileRepresentation(forTypeIdentifier: type) { [weak self] url, error in
            guard let url else {
                importLog.error("dropped file not loaded: \(error?.localizedDescription ?? "none", privacy: .public)")
                return
            }
            guard let copy = try? ComposerFileImport.copyToTemporary(url, preferredName: name) else {
                importLog.error("dropped file not copied")
                return
            }
            Task { @MainActor [weak self] in Self.deliver(copy, to: self) }
        }
    }
}
