import CoreGraphics
import Foundation
import UniformTypeIdentifiers

/// The picked-file tools' data: Reuse Slides, Compare and Photo Album (and Browse for Themes, which only picks a file).
/// Pure; Android twin: SlideImports.kt.
enum SlidePresentationFiles {
    /// The files Documents opens as presentations (OfficeDocumentsModel.presentationExtensions).
    static var types: [UTType] { OfficeDocumentsModel.presentationExtensions.sorted().compactMap { UTType(filenameExtension: $0) } }

    /// The import ids that take a presentation file (the others take media).
    static let ids: Set<String> = ["slide.reuse", "review.compare", "design.browseTheme"]
}

enum SlideReuse {
    /// A query's input is capped at 16 MiB of JSON, and the file rides in it as base64: 10 MB is the most that fits.
    static let maxBytes = 10 * 1024 * 1024

    struct Slide: Equatable, Identifiable {
        let index: Int
        let title: String
        let hidden: Bool
        var id: Int { index }
    }

    /// A picked file and its slides, as `slide.reuseList` lists them.
    struct Source: Identifiable {
        let id = UUID()
        let name: String
        let bytes: Data
        let slides: [Slide]
    }

    static func tooLarge(_ bytes: Int) -> Bool { bytes > maxBytes }

    /// `slide.reuseList`'s params.
    static func listParams(name: String, bytes: Data) -> [String: DeckValue] {
        ["name": .string(name), "data": .string(bytes.base64EncodedString())]
    }

    static func slides(_ result: DeckValue) -> [Slide] {
        result["slides"].array.enumerated().map { position, slide in
            Slide(index: slide["index"] == .null ? position : Int(slide["index"].number), title: slide["title"].text, hidden: slide["hidden"].flag)
        }
    }

    /// The `slide.reuse` import's params: the ticked slides in the file's order.
    static func importParams(_ selected: Set<Int>, keepFormatting: Bool) -> [String: DeckValue] {
        ["slides": .array(selected.sorted().map { .number(Double($0)) }), "keepFormatting": .bool(keepFormatting)]
    }

    /// "3. Title", or the number alone for a slide with no title.
    static func label(_ slide: Slide) -> String {
        slide.title.isEmpty ? "\(slide.index + 1)." : "\(slide.index + 1). \(slide.title)"
    }
}

enum SlideCompare {
    enum Kind: String { case inserted, deleted, changed }

    struct Change: Equatable, Identifiable {
        /// The change's index, as `review.accept` and `review.reject` take it.
        let id: Int
        let kind: Kind
        /// The slide's index, as `slide.go` takes it, and its number as shown.
        let slide: Int
        let number: Int
        let details: [String]
    }

    /// The most detail lines a row shows.
    static let detailLines = 3

    /// `review.revisions`' changes; an error's null or a deck with no comparison is none.
    static func changes(_ result: DeckValue) -> [Change] {
        result["changes"].array.enumerated().map { index, change in
            let slide = Int(change["slide"].number)
            return Change(id: index, kind: Kind(rawValue: change["kind"].text) ?? .changed, slide: slide,
                          number: change["number"] == .null ? slide + 1 : Int(change["number"].number),
                          details: Array(change["details"].array.map(\.text).filter { !$0.isEmpty }.prefix(detailLines)))
        }
    }

    static func words(_ kind: Kind) -> String {
        switch kind {
        case .inserted: AppLocalized("Slide added")
        case .deleted: AppLocalized("Slide removed")
        case .changed: AppLocalized("Slide changed")
        }
    }

    /// `review.accept` / `review.reject`'s params: one change, or all of them.
    static func params(_ change: Change?) -> [String: DeckValue] {
        change.map { ["index": .number(Double($0.id))] } ?? ["all": .bool(true)]
    }
}

enum SlideAlbum {
    /// A command's input is capped at 16 MiB of JSON: at most 24 photos, each no larger than 1600 on its long side, and
    /// no more once they add up to 10 MB.
    static let maxPhotos = 24
    static let maxBytes = 10 * 1024 * 1024
    static let maxSide = 1600.0
    static let quality = 0.8

    enum Layout: String, CaseIterable, Hashable {
        case fit, one = "1", two = "2", four = "4", oneTitle = "1title", twoTitle = "2title", fourTitle = "4title"
    }

    enum Frame: String, CaseIterable, Hashable {
        case none, rect, rounded, simple
    }

    struct Photo: Equatable, Identifiable {
        let id = UUID()
        let name: String
        let data: Data

        static func == (a: Photo, b: Photo) -> Bool { a.id == b.id }
    }

    struct Options: Equatable {
        var layout = Layout.fit
        var frame = Frame.rect
        var captions = false
        var grayscale = false
    }

    /// Fit to slide fills the slide: no frame to choose there.
    static func offersFrame(_ layout: Layout) -> Bool { layout != .fit }

    /// A picture's size re-encoded: its long side at most `maxSide`, never larger than it was, at least one pixel.
    static func size(fitting size: CGSize) -> CGSize {
        let long = max(size.width, size.height)
        guard long > maxSide, long > 0 else { return CGSize(width: max(1, size.width.rounded()), height: max(1, size.height.rounded())) }
        let scale = maxSide / long
        return CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
    }

    /// How many of `sizes` (new photos' bytes, in order) join an album that already holds `count` photos of `bytes`
    /// in all: up to `maxPhotos` photos, stopping at the first one that would take the total past `maxBytes`.
    static func admitted(_ sizes: [Int], count: Int = 0, bytes: Int = 0) -> Int {
        var taken = 0, total = bytes
        for size in sizes {
            guard count + taken < maxPhotos, total + size <= maxBytes else { break }
            taken += 1
            total += size
        }
        return taken
    }

    /// `insert.photoAlbum`'s params.
    static func params(_ photos: [Photo], _ options: Options) -> [String: DeckValue] {
        ["pictures": .array(photos.map { .object(["name": .string($0.name), "data": .string($0.data.base64EncodedString())]) }),
         "layout": .string(options.layout.rawValue),
         "frame": .string((offersFrame(options.layout) ? options.frame : .none).rawValue),
         "captions": .bool(options.captions), "grayscale": .bool(options.grayscale)]
    }

    static func words(_ layout: Layout) -> String {
        switch layout {
        case .fit: AppLocalized("Fit to slide")
        case .one: AppLocalized("1 picture")
        case .two: AppLocalized("2 pictures")
        case .four: AppLocalized("4 pictures")
        case .oneTitle: AppLocalized("1 picture with title")
        case .twoTitle: AppLocalized("2 pictures with title")
        case .fourTitle: AppLocalized("4 pictures with title")
        }
    }

    static func words(_ frame: Frame) -> String {
        switch frame {
        case .none: AppLocalized("None")
        case .rect: AppLocalized("Rectangle")
        case .rounded: AppLocalized("Rounded rectangle")
        case .simple: AppLocalized("Simple frame, white")
        }
    }
}
