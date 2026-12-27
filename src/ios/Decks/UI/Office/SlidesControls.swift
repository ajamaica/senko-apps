import SwiftUI

extension OfficeFormatPalette {
    /// The Slides chrome follows the in-app theme (spec §3.4), with Sheets' tokens.
    static var slides: OfficeFormatPalette { .sheets }
}

/// What a Slides control asks its screen to do besides a command (SlidesRouting presents these sheets and pickers).
struct SlidesRouter {
    /// Open the typed form of one catalog control (DeckControlForm).
    var form: (DeckValue) -> Void = { _ in }
    /// Open More Tools on a catalog group.
    var moreTools: (String) -> Void = { _ in }
    /// Run a file importer for a native id (`insert.picture`, `picture.change`, `shape.fill`, `media.relink` + media id, …).
    var importer: (String, DeckValue?) -> Void = { _, _ in }
    /// Open the review sheet on a query (`comment.list`, `review.spelling`, `review.accessibility`).
    var review: (String) -> Void = { _ in }
    /// Start one of the tools with a sheet and a flow of their own (Find and Replace, Reuse Slides, Photo Album, Compare).
    var tool: (Flow) -> Void = { _ in }
    /// Close the + grid / Aa sheet after an insert on a phone.
    var dismiss: () -> Void = {}
    /// Runs something that presents over the editor without the router (the text or table editor, a slide show): at
    /// once, or, from the ribbon's More popover, once More has closed (final review I3).
    var present: (@escaping () -> Void) -> Void = { $0() }

    enum Flow: Hashable { case find, reuse, album, compare }
}

extension EnvironmentValues {
    @Entry var slidesRouter = SlidesRouter()
    /// Set by the ribbon's fixed row on its tools (S4 Task 8 fix rounds 1-2): their faces (symbol and caption) stop
    /// growing at xxxLarge so nothing spills out of the row. Only the faces read it; what a tool presents (a gallery,
    /// a picker, playback) is reset to false and keeps the full text size.
    @Entry var slidesRowCapsGlyphs = false
}

// MARK: Words

/// The Slides chrome's own words (the catalog's command, group and field names come from SlideCatalogNames).
enum SlidesWords {
    static func tab(_ tab: SlideRibbon.Tab) -> String {
        switch tab {
        case .home: AppLocalized("Home (Format tab)")
        case .insert: AppLocalized("Insert")
        case .design: AppLocalized("Design (Slides tab)")
        case .animate: AppLocalized("Animate")
        case .slideShow: AppLocalized("Slide Show")
        case .review: AppLocalized("Review")
        case .view: AppLocalized("View (Slides tab)")
        case .shape: AppLocalized("Shape")
        case .picture: AppLocalized("Picture")
        case .table: AppLocalized("Table")
        case .chart: AppLocalized("Chart (Slides)")
        }
    }

    static func phoneTab(_ tab: SlidesFormatTab) -> String {
        switch tab {
        case .text: AppLocalized("Text")
        case .shape: AppLocalized("Shape")
        case .arrange: AppLocalized("Arrange")
        case .table: AppLocalized("Table")
        case .picture: AppLocalized("Picture")
        case .chart: AppLocalized("Chart (Slides)")
        case .slide: AppLocalized("Slide")
        case .design: AppLocalized("Design (Slides tab)")
        case .animate: AppLocalized("Animate")
        }
    }

    static func arrange(_ id: String) -> String {
        switch id {
        case "front": AppLocalized("Bring to Front")
        case "forward": AppLocalized("Bring Forward")
        case "backward": AppLocalized("Send Backward")
        case "back": AppLocalized("Send to Back")
        case "group": AppLocalized("Group (arrange)")
        case "ungroup": AppLocalized("Ungroup")
        case "regroup": AppLocalized("Regroup")
        case "rotateleft": AppLocalized("Rotate Left 90°")
        case "rotateright": AppLocalized("Rotate Right 90°")
        case "fliph": AppLocalized("Flip Horizontal")
        case "flipv": AppLocalized("Flip Vertical")
        case "align": AppLocalized("Align…")
        case "distribute": AppLocalized("Distribute…")
        default: id
        }
    }

    /// A gallery section heading: the animation classes are ours; the engine's shape and transition categories arrive
    /// already in the app language (SlideGallery.tiles names them through SlideCatalogNames).
    static func section(_ raw: String) -> String {
        switch raw {
        case "entrance": AppLocalized("Entrance")
        case "emphasis": AppLocalized("Emphasis")
        case "exit": AppLocalized("Exit (animation)")
        case "motionPath": AppLocalized("Motion Paths")
        default: raw
        }
    }

    /// `name` is what VoiceOver reads; `short` is what a 72-wide button shows.
    static func tool(_ tool: SlideRibbon.Tool) -> (name: String, short: String) {
        func w(_ name: String.LocalizationValue, _ short: String.LocalizationValue? = nil) -> (name: String, short: String) {
            (AppLocalized(name), AppLocalized(short ?? name))
        }
        /// A tool that is one catalog command has the catalog's name for it (as More Tools shows it); `short` is the
        /// tile's caption where that name is long.
        func c(_ label: String, _ short: (name: String, short: String)? = nil) -> (name: String, short: String) {
            let name = SlideCatalogNames.word(label)
            return (name, short?.short ?? name)
        }
        return switch tool {
        case .font: w("Font")
        case .size: w("Font Size", "Size") // l10n-keys
        case .grow: w("Increase Font Size", "Grow") // l10n-keys
        case .shrink: w("Decrease Font Size", "Shrink") // l10n-keys
        case .bold: w("Bold")
        case .italic: w("Italic")
        case .underline: w("Underline")
        case .strike: w("Strikethrough")
        case .color: w("Font Color", "Color") // l10n-keys
        case .highlight: w("Text Highlight Color", "Highlight") // l10n-keys
        case .clearFormat: w("Clear Formatting", "Clear") // l10n-keys
        case .bullets: w("Bullets")
        case .numbering: w("Numbering")
        case .outdent: w("Decrease List Level", "Outdent") // l10n-keys
        case .indent: w("Increase List Level", "Indent") // l10n-keys
        case .alignLeft: w("Align Left", "Left") // l10n-keys
        case .alignCenter: w("Center")
        case .alignRight: w("Align Right", "Right") // l10n-keys
        case .justify: w("Justify")
        case .lineSpacing: w("Line Spacing", "Spacing") // l10n-keys
        case .cut: w("Cut")
        case .copy: w("Copy")
        case .paste: w("Paste")
        case .painter: w("Format Painter", "Painter") // l10n-keys
        case .newSlide: w("New Slide")
        case .layout: w("Layout")
        case .duplicateSlide: w("Duplicate Slide", "Duplicate (slide)") // l10n-keys
        case .deleteSlide: w("Delete Slide", "Delete") // l10n-keys
        case .hideSlide: w("Hide Slide", "Hide") // l10n-keys
        case .arrange: w("Arrange")
        case .moreTools: w("More Tools", "More Tools (short)") // l10n-keys
        case .textBox: w("Text Box")
        case .shape: w("Shapes")
        case .picture: w("Picture")
        case .table: w("Table")
        case .chart: w("Chart (Slides)")
        case .smartArt: w("SmartArt")
        case .wordArt: w("WordArt")
        case .media: w("Audio or Video", "Media") // l10n-keys
        case .link: w("Link")
        case .symbol: w("Symbol")
        case .dateTime: w("Date & Time")
        case .slideNumber: w("Slide Number", "Slide Number (short)") // l10n-keys
        case .theme: w("Themes")
        case .colors: w("Theme Colors", "Colors") // l10n-keys
        case .fonts: w("Theme Fonts", "Fonts") // l10n-keys
        case .background: w("Format Background", "Background (slide)") // l10n-keys
        case .slideSize: w("Slide Size")
        case .headerFooter: w("Header & Footer")
        case .slideMaster: w("Slide Master")
        case .transition: w("Transition")
        case .transitionOptions: w("Transition Options", "Options") // l10n-keys
        case .transitionTiming: w("Transition Timing", "Timing") // l10n-keys
        case .applyAll: w("Apply To All")
        case .animation: w("Animation")
        case .animationOptions: w("Animation Options", "Options") // l10n-keys
        case .animationTiming: w("Animation Timing", "Timing") // l10n-keys
        case .animationPainter: w("Animation Painter", "Painter (animation)") // l10n-keys
        case .animationOrder: w("Reorder Animation", "Order") // l10n-keys
        case .playStart: w("Play from Start", "From Start") // l10n-keys
        case .playCurrent: w("Play from Current Slide", "From Current") // l10n-keys
        case .rehearse: w("Rehearse Timings", "Rehearse") // l10n-keys
        case .customShows: w("Custom Shows", "Custom Shows (short)") // l10n-keys
        case .setupShow: w("Set Up Slide Show", "Set Up") // l10n-keys
        case .newComment: w("New Comment", "New") // l10n-keys
        case .showComments: w("Show Comments", "Comments") // l10n-keys
        case .reply: w("Reply (comment)")
        case .resolve: w("Resolve Thread", "Resolve") // l10n-keys
        case .deleteComment: w("Delete Comment", "Delete") // l10n-keys
        case .spelling: w("Check Spelling", "Spelling") // l10n-keys
        case .accessibility: w("Check Accessibility", "Accessibility (short)") // l10n-keys
        case .normal: w("Normal (view)")
        case .outline: w("Outline")
        case .sorter: w("Slide Sorter", "Sorter") // l10n-keys
        case .notesPage: w("Notes Page")
        case .reading: w("Reading View", "Reading") // l10n-keys
        case .ruler: w("Ruler")
        case .gridlines: w("Gridlines")
        case .guides: w("Guides")
        case .notes: w("Speaker Notes")
        case .grayscale: w("Grayscale")
        case .objects: w("Object List")
        case .editText: w("Edit Text")
        case .editCells: w("Edit Cells")
        case .fill: w("Shape Fill", "Fill (shape)") // l10n-keys
        case .line: w("Shape Outline", "Outline (shape outline)") // l10n-keys
        case .effects: w("Shape Effects", "Effects") // l10n-keys
        case .quickStyle: w("Quick Styles", "Styles") // l10n-keys
        case .position: w("Position and Size", "Size") // l10n-keys
        case .altText: w("Alt Text", "Alt Text (short)") // l10n-keys
        case .crop: w("Crop")
        case .corrections: w("Corrections", "Corrections (short)") // l10n-keys
        case .resetPicture: w("Reset Picture", "Reset (picture)") // l10n-keys
        case .replacePicture: w("Change Picture", "Change") // l10n-keys
        case .playback: w("Playback", "Playback (short)") // l10n-keys
        case .insertAbove: w("Insert Row Above", "Above") // l10n-keys
        case .insertBelow: w("Insert Row Below", "Below") // l10n-keys
        case .insertLeft: w("Insert Column Left", "Left (insert column)") // l10n-keys
        case .insertRight: w("Insert Column Right", "Right (insert column)") // l10n-keys
        case .deleteRows: w("Delete Rows")
        case .deleteColumns: w("Delete Columns")
        case .merge: w("Merge Cells", "Merge") // l10n-keys
        case .split: w("Split Cells", "Split") // l10n-keys
        case .tableStyle: w("Table Styles", "Styles (table)") // l10n-keys
        case .shading: w("Shading")
        case .tableOptions: w("Table Style Options", "Options") // l10n-keys
        case .distributeRows: w("Distribute Rows", "Rows") // l10n-keys
        case .distributeColumns: w("Distribute Columns", "Columns") // l10n-keys
        case .chartType: w("Change Chart Type", "Type") // l10n-keys
        case .chartData: w("Edit Data", "Data") // l10n-keys
        case .chartOptions: w("Chart Elements", "Elements") // l10n-keys
        case .find: w("Find and Replace", "Find") // l10n-keys
        case .reuseSlides: w("Reuse Slides", "Reuse Slides (short)") // l10n-keys
        case .icons: c("Icons")
        case .photoAlbum: w("Photo Album")
        case .zoom: w("Zoom")
        case .action: c("Action Settings", w("Action")) // l10n-ok: catalog label (SlideCatalogNames)
        case .variants: c("Variants")
        case .themeEffects: c("Theme Effects", w("Effects")) // l10n-ok: catalog label (SlideCatalogNames)
        case .designIdeas: c("Design Ideas") // l10n-ok: catalog label (SlideCatalogNames)
        case .browseTheme: w("Browse for Themes", "Browse") // l10n-keys
        case .transitionSound: w("Transition Sound", "Sound") // l10n-keys
        case .previousComment: c("Previous Comment", w("Previous")) // l10n-ok: catalog label (SlideCatalogNames)
        case .nextComment: c("Next Comment", w("Next")) // l10n-ok: catalog label (SlideCatalogNames)
        case .compare: w("Compare")
        case .guidelines: w("Edit Guides")
        case .textTransform: c("Text Transform", w("Transform")) // l10n-ok: catalog label (SlideCatalogNames)
        case .diagram: w("Edit SmartArt", "SmartArt") // l10n-keys
        case .pictureStyle: c("Picture Styles", w("Styles")) // l10n-ok: catalog label (SlideCatalogNames)
        case .recolor: c("Recolor")
        case .artistic: c("Artistic Effects", w("Artistic")) // l10n-ok: catalog label (SlideCatalogNames)
        case .removeBackground: c("Remove Background") // l10n-ok: catalog label (SlideCatalogNames)
        case .transparentColor: c("Set Transparent Color", w("Transparent")) // l10n-ok: catalog label (SlideCatalogNames)
        case .compress: c("Compress Pictures", w("Compress")) // l10n-ok: catalog label (SlideCatalogNames)
        case .borders: c("Borders")
        case .cellAlign: c("Align Cell Text", w("Align")) // l10n-ok: catalog label (SlideCatalogNames)
        case .cellMargins: c("Cell Margins", w("Margins")) // l10n-ok: catalog label (SlideCatalogNames)
        }
    }
}

// MARK: Symbols

enum SlidesSymbols {
    static func tool(_ tool: SlideRibbon.Tool) -> String {
        switch tool {
        case .font: "textformat"
        case .size: "textformat.size"
        case .grow: "textformat.size.larger"
        case .shrink: "textformat.size.smaller"
        case .bold: "bold"
        case .italic: "italic"
        case .underline: "underline"
        case .strike: "strikethrough"
        case .color: "character"
        case .highlight: "highlighter"
        case .clearFormat: "eraser"
        case .bullets: "list.bullet"
        case .numbering: "list.number"
        case .outdent: "decrease.indent"
        case .indent: "increase.indent"
        case .alignLeft: "text.alignleft"
        case .alignCenter: "text.aligncenter"
        case .alignRight: "text.alignright"
        case .justify: "text.justify"
        case .lineSpacing: "arrow.up.and.down.text.horizontal"
        case .cut: "scissors"
        case .copy: "doc.on.doc"
        case .paste: "doc.on.clipboard"
        case .painter: "paintbrush.pointed"
        case .newSlide: "plus.rectangle"
        case .layout: "rectangle.split.2x1"
        case .duplicateSlide: "plus.square.on.square"
        case .deleteSlide: "trash"
        case .hideSlide: "eye.slash"
        case .arrange: "square.3.layers.3d"
        case .moreTools: "ellipsis.rectangle"
        case .textBox: "character.textbox"
        case .shape: "square.on.circle"
        case .picture: "photo"
        case .table: "tablecells"
        case .chart: "chart.bar"
        case .smartArt: "rectangle.3.group"
        case .wordArt: "textformat.alt"
        case .media: "play.rectangle"
        case .link: "link"
        case .symbol: "textformat.123"
        case .dateTime: "calendar.badge.clock"
        case .slideNumber: "number"
        case .theme: "paintpalette"
        case .colors: "swatchpalette"
        case .fonts: "textformat.abc"
        case .background: "photo.artframe"
        case .slideSize: "aspectratio"
        case .headerFooter: "rectangle.topthird.inset.filled"
        case .slideMaster: "rectangle.stack"
        case .transition: "arrow.forward.square"
        case .transitionOptions: "slider.horizontal.3"
        case .transitionTiming: "timer"
        case .applyAll: "square.stack.3d.down.forward"
        case .animation: "circle.dashed.inset.filled"
        case .animationOptions: "slider.horizontal.3"
        case .animationTiming: "timer"
        case .animationPainter: "paintbrush"
        case .animationOrder: "arrow.up.arrow.down"
        case .playStart: "backward.end.fill"
        case .playCurrent: "play.fill"
        case .rehearse: "stopwatch"
        case .customShows: "list.bullet.rectangle"
        case .setupShow: "gearshape"
        case .newComment: "text.bubble"
        case .showComments: "bubble.left.and.bubble.right"
        case .reply: "arrowshape.turn.up.backward"
        case .resolve: "checkmark.bubble"
        case .deleteComment: "trash"
        case .spelling: "textformat.abc.dottedunderline"
        case .accessibility: "accessibility"
        case .normal: "rectangle"
        case .outline: "list.bullet.indent"
        case .sorter: "square.grid.2x2"
        case .notesPage: "note.text"
        case .reading: "book"
        case .ruler: "ruler"
        case .gridlines: "grid"
        case .guides: "squareshape.split.2x2.dotted"
        case .notes: "text.below.photo"
        case .grayscale: "circle.lefthalf.filled"
        case .objects: "list.bullet"
        case .editText: "character.cursor.ibeam"
        case .fill: "paintbrush.fill"
        case .line: "pencil.line"
        case .effects: "shadow"
        case .quickStyle: "square.fill.on.square.fill"
        case .position: "arrow.up.left.and.arrow.down.right"
        case .altText: "text.below.photo"
        case .crop: "crop"
        case .corrections: "slider.horizontal.3"
        case .resetPicture: "arrow.counterclockwise"
        case .replacePicture: "photo.on.rectangle"
        case .playback: "playpause"
        case .editCells: "tablecells.badge.ellipsis"
        case .insertAbove: "arrow.up.to.line"
        case .insertBelow: "arrow.down.to.line"
        case .insertLeft: "arrow.left.to.line" // direction: absolute (slide table column side, the slide canvas does not mirror)
        case .insertRight: "arrow.right.to.line" // direction: absolute (slide table column side, the slide canvas does not mirror)
        case .deleteRows: "minus.rectangle"
        case .deleteColumns: "minus.square"
        case .merge: "rectangle.compress.vertical"
        case .split: "rectangle.split.2x1"
        case .tableStyle: "tablecells"
        case .shading: "paintbrush"
        case .tableOptions: "checklist"
        case .distributeRows: "arrow.up.and.down"
        case .distributeColumns: "arrow.left.and.right"
        case .chartType: "chart.pie"
        case .chartData: "tablecells"
        case .chartOptions: "list.bullet.rectangle"
        case .find: "text.magnifyingglass"
        case .reuseSlides: "rectangle.stack.badge.plus"
        case .icons: "star.circle"
        case .photoAlbum: "photo.on.rectangle.angled"
        case .zoom: "arrow.up.left.and.down.right.magnifyingglass"
        case .action: "cursorarrow.click"
        case .variants: "circle.grid.2x2"
        case .themeEffects: "cube.transparent"
        case .designIdeas: "lightbulb"
        case .browseTheme: "folder"
        case .transitionSound: "speaker.wave.2"
        case .previousComment: "chevron.backward.circle"
        case .nextComment: "chevron.forward.circle"
        case .compare: "arrow.left.arrow.right.square"
        case .guidelines: "squareshape.split.2x2"
        case .textTransform: "skew"
        case .diagram: "rectangle.3.group.fill"
        case .pictureStyle: "photo.stack"
        case .recolor: "eyedropper.halffull"
        case .artistic: "paintbrush.pointed.fill"
        case .removeBackground: "person.and.background.dotted"
        case .transparentColor: "eyedropper"
        case .compress: "arrow.down.right.and.arrow.up.left"
        case .borders: "squareshape.split.3x3"
        case .cellAlign: "align.vertical.center"
        case .cellMargins: "rectangle.inset.filled"
        }
    }

    static func arrange(_ id: String) -> String {
        switch id {
        case "front": "square.3.layers.3d.top.filled"
        case "forward": "square.2.layers.3d.top.filled"
        case "backward": "square.2.layers.3d.bottom.filled"
        case "back": "square.3.layers.3d.bottom.filled"
        case "group": "square.on.square.dashed"
        case "ungroup": "square.on.square"
        case "regroup": "arrow.triangle.2.circlepath"
        case "rotateleft": "rotate.left" // direction: absolute (rotation direction)
        case "rotateright": "rotate.right" // direction: absolute (rotation direction)
        case "fliph": "arrow.left.and.right.righttriangle.left.righttriangle.right"
        case "flipv": "arrow.up.and.down.righttriangle.up.righttriangle.down"
        case "align": "align.horizontal.left" // direction: absolute (object alignment on the slide canvas)
        case "distribute": "distribute.horizontal"
        default: "square.3.layers.3d"
        }
    }
}

// MARK: The tool view

private func slidesColor(_ hex: String?) -> Color? {
    guard let hex, let value = UInt32(hex, radix: 16), hex.count == 6 else { return nil }
    // style: exception (Document and canvas content: a colour from the deck, shown as its swatch)
    return Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
}

private func slidesUIColor(_ hex: String?) -> UIColor? { slidesColor(hex).map(UIColor.init) }

/// Presents `content` as a popover in the ribbon and as a medium/large sheet elsewhere. With a `queue`, what the panel
/// hands on (a form, a file importer) waits for the popover or sheet to have gone (the + grid's OfficeFormatQueue):
/// presented while it is still leaving, UIKit drops it (final review I3).
private struct SlidesPresenter<Panel: View>: ViewModifier {
    @Binding var isPresented: Bool
    let ribbon: Bool
    let title: String
    var queue: OfficeFormatQueue? = nil
    @ViewBuilder let panel: () -> Panel

    func body(content: Content) -> some View {
        if ribbon {
            // A popover has no onDismiss: its content's disappearance is the signal, with the queue's fallback.
            content.popover(isPresented: $isPresented) {
                panel().tint(SenkoColor.ember).presentationCompactAdaptation(.popover)
                    // The row's glyph cap is the row's own: a popover keeps the full text size (fix round 2).
                    .environment(\.slidesRowCapsGlyphs, false)
                    .onAppear { queue?.sheetAppeared() }
                    .onDisappear { queue?.sheetDismissed() }
            }
            .onChange(of: isPresented) { _, presented in if !presented { queue?.sheetUnwanted { isPresented } } }
        } else {
            content.sheet(isPresented: $isPresented, onDismiss: { queue?.sheetDismissed() }) {
                NavigationStack {
                    panel()
                        .senkoNavigationTitle(Text(title))
                        // style: exception (System alerts, menus and lists: Done in the sheet a control opens, in its own navigation bar, not the editor's)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(AppLocalized("Done")) { isPresented = false } } }
                }
                .presentationDetents([.medium, .large])
                .tint(SenkoColor.ember)
                .environment(\.slidesRowCapsGlyphs, false)
                .onAppear { queue?.sheetAppeared() }
            }
            .onChange(of: isPresented) { _, presented in if !presented { queue?.sheetUnwanted { isPresented } } }
        }
    }
}

/// A ribbon tile's caption (S4 Task 8): its line-break segments measured in the caption font at the text size and
/// weight in use, laid out by SlideRibbon.captionBox, and the font drawn at its scale. Cached by text, size and weight,
/// so a body evaluation measures nothing it has measured before.
@MainActor
enum SlidesCaptionLayout {
    struct Laid {
        let box: SlideRibbon.Caption
        let font: Font
    }

    private static var cache: [String: Laid] = [:]

    static func caption(_ text: String, typeSize: DynamicTypeSize, bold: Bool) -> Laid {
        let key = "\(text)\u{1F}\(typeSize)\u{1F}\(bold)"
        if let laid = cache[key] { return laid }
        let largeText = typeSize > .large
        let base = font(typeSize: typeSize, bold: bold)
        let box = SlideRibbon.captionBox(segments(text, font: base), lineHeight: Double(base.lineHeight),
                                         height: SlideRibbon.captionRoom(largeText: largeText))
        let laid = Laid(box: box, font: Font(SenkoFitText.font(base, scale: box.scale) as CTFont))
        cache[key] = laid
        return laid
    }

    /// The caption font (`micro`, Manrope medium; bold under Bold Text) at a text size, capped so one line fits
    /// the caption's room in the fixed row (fix round 1): at the accessibility sizes the row doesn't grow, so the caption
    /// stops growing where it would spill out, and the tile's Large Content Viewer shows the full name.
    static func font(typeSize: DynamicTypeSize, bold: Bool) -> UIFont {
        let role = SenkoType.micro.uiFont(sizeCategory: UIContentSizeCategory(typeSize))
        let font = bold ? (role.fontDescriptor.withSymbolicTraits(.traitBold).map { UIFont(descriptor: $0, size: role.pointSize) } ?? role) : role
        let room = SlideRibbon.captionRoom(largeText: typeSize > .large)
        return SenkoFitText.font(font, lineHeightAtMost: room)
    }

    /// `text`'s line-break segments (CFStringTokenizer's UAX #14 units), each its width without trailing white space and
    /// that white space's width, in `font`.
    static func segments(_ text: String, font: UIFont) -> [(width: Double, space: Double)] {
        func width(_ s: String) -> Double { Double(ceil((s as NSString).size(withAttributes: [.font: font]).width)) }
        let string = text as NSString
        guard let tokenizer = CFStringTokenizerCreate(nil, text as CFString, CFRange(location: 0, length: string.length),
                                                      kCFStringTokenizerUnitLineBreak, nil) else { return [(width(text), 0)] }
        var starts: [Int] = []
        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] { starts.append(CFStringTokenizerGetCurrentTokenRange(tokenizer).location) }
        guard !starts.isEmpty else { return [(width(text), 0)] }
        starts[0] = 0
        // Each segment runs to the next one's start, so white space the tokenizer leaves between them is its trailing space.
        return starts.indices.map { index in
            let end = index + 1 < starts.count ? starts[index + 1] : string.length
            let piece = string.substring(with: NSRange(location: starts[index], length: end - starts[index]))
            let trimmed = String(piece.reversed().drop { $0.isWhitespace }.reversed())
            let w = width(trimmed)
            return (w, max(0, width(piece) - w))
        }
    }
}

/// One Slides control, drawn by its SlideRibbon.Action at its declared width in the ribbon (`.ribbon`), as a wide
/// row in the Aa sheet (`.sheet`), or as a tile in the + grid (`.grid`). Ids are `<owner>.<tool>`.
struct SlidesToolView: View {
    enum Style { case ribbon, sheet, grid }

    @Bindable var model: DeckModel
    let tool: SlideRibbon.Tool
    var style: Style = .ribbon
    var owner = "slides.ribbon"
    /// The catalog group More Tools opens on (the tab's, SlideRibbon.moreToolsGroup).
    var moreGroup = "Text"
    @Environment(\.slidesRouter) private var router
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.legibilityWeight) private var legibility
    @Environment(\.slidesRowCapsGlyphs) private var rowCapsGlyphs
    @State private var showingGallery = false
    @State private var showingPicker = false
    @State private var showingPlayback = false
    /// Playback's hand-offs wait for its popover or sheet to have gone (I3).
    @State private var playbackQueue = OfficeFormatQueue()
    @State private var rows = 3
    @State private var columns = 3
    private let palette = OfficeFormatPalette.slides

    init(model: DeckModel, tool: SlideRibbon.Tool, style: Style = .ribbon, owner: String = "slides.ribbon", moreGroup: String = "Text") {
        self.model = model
        self.tool = tool
        self.style = style
        self.owner = owner
        self.moreGroup = moreGroup
    }

    private var id: String { owner + "." + tool.rawValue }
    private var words: (name: String, short: String) { SlidesWords.tool(tool) }
    private var format: SlideSelectionFormat { model.selectionFormat }
    private var enabled: Bool { SlideRibbon.enabled(tool, busy: model.busy) { model.enabled($0) } }
    private var catalog: DeckValue { model.snapshot?.catalog ?? .null }
    private var symbol: String { SlidesSymbols.tool(tool) }

    var body: some View {
        content
            .hoverEffect(.highlight)
            .contentShape(.hoverEffect, RoundedRectangle(cornerRadius: SenkoRadius.md))
    }

    @ViewBuilder private var content: some View {
        switch tool.action {
        case .field: tool == .font ? AnyView(fontField) : AnyView(sizeField)
        case .run: runButton
        case .swatch(let kind): swatchMenu(kind)
        case .gallery(let gallery): galleryButton(gallery)
        case .menu: menuButton
        case .entries: entriesMenu
        case .form: button(enabledOverride: enabled && control(tool.commands[0]) != nil) { openForm(tool.commands[0], then: handOff) }
        case .insertText: button { runThen({ await model.insertTextBox(AppLocalized("Text")) }) { router.dismiss() } }
        case .picker: pickerButton
        case .importer: importerButton
        case .popover: playbackButton
        case .review: button { router.review(tool.native[0]) }
        case .show: button { router.present { show() } }
        case .view: viewControl
        case .moreTools: button(enabledOverride: true) { router.moreTools(moreGroup); handOff() }
        case .edit: button(enabledOverride: tool == .editCells ? format.kind == .table : [.text, .shape].contains(format.kind)) {
            router.present { Task { if tool == .editCells { await model.beginTable() } else { await model.beginText() } } }
        }
        case .find: button { router.tool(.find); handOff() }
        case .reuse: button { router.tool(.reuse); handOff() }
        case .album: button { router.tool(.album); handOff() }
        case .compare: button { router.tool(.compare); handOff() }
        }
    }

    // MARK: Faces

    /// `face` capped as the ribbon row asks (`slidesRowCapsGlyphs`): only a face, never what its control presents.
    private func rowCapped<Face: View>(_ face: Face) -> some View {
        face.dynamicTypeSize(rowCapsGlyphs ? ...DynamicTypeSize.xxxLarge : ...DynamicTypeSize.accessibility5)
    }

    /// The text size a face is drawn at (the row's cap applied), for measuring its caption.
    private var faceTypeSize: DynamicTypeSize { rowCapsGlyphs ? min(typeSize, .xxxLarge) : typeSize }

    /// The control as it is drawn, by declared width and style; the button or menu wrapping it adds the behaviour.
    private func face(enabled: Bool, chevron: Bool = false, on: Bool = false) -> some View {
        rowCapped(faceBody(enabled: enabled, chevron: chevron, on: on))
    }

    @ViewBuilder private func faceBody(enabled: Bool, chevron: Bool, on: Bool) -> some View {
        if tool.width == SlideRibbon.labelled {
            switch style {
            case .ribbon:
                VStack(spacing: 3) {
                    // The symbol's box is 20 high: it grows no further than fits it.
                    Image(systemName: symbol).senkoIcon(SenkoIconSize.control, weight: .medium).foregroundStyle(palette.accent).frame(height: 20)
                        .dynamicTypeSize(...DynamicTypeSize.large)
                    let caption = SlidesCaptionLayout.caption(words.short, typeSize: faceTypeSize, bold: legibility == .bold)
                    Text(words.short)
                        .font(caption.font)
                        .foregroundStyle(palette.ink)
                        .lineLimit(caption.box.lines)
                        .multilineTextAlignment(.center)
                        // The inset layout already fits its two lines; the whole-tile fallback shrinks as it always did,
                        // and either shrinks rather than spilling when the largest text sizes outgrow the row.
                        .senkoFit(SlideRibbon.captionFit)
                        .frame(width: caption.box.width)
                    Spacer(minLength: 0)
                }
                .padding(.top, 4)
                // Exactly the row's height (S4 Task 8 fix round 1): the caption wraps in it and never spills past the row.
                .frame(width: SlideRibbon.labelled, height: SlideRibbon.rowHeight(largeText: typeSize > .large), alignment: .top)
                // Its caption stops growing at the row's height: a long press shows the whole name large.
                .accessibilityShowsLargeContentViewer { Label(words.name, systemImage: symbol) }
                .background(on ? palette.accent.opacity(SenkoOpacity.toneFill) : Color.clear, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
                .contentShape(Rectangle())
                .opacity(enabled ? 1 : SlideRibbon.disabledOpacity)
            case .sheet:
                HStack(spacing: 8) {
                    Image(systemName: symbol).foregroundStyle(enabled ? palette.accent : palette.secondary)
                    Text(words.name).foregroundStyle(enabled ? palette.ink : palette.secondary).lineLimit(2).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    if chevron { Image(systemName: "chevron.down").senkoIcon(SenkoIconSize.small).foregroundStyle(palette.secondary) }
                }
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(on ? palette.accent.opacity(SenkoOpacity.toneFill) : palette.field, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
                .contentShape(Rectangle())
            case .grid:
                VStack(spacing: 6) {
                    Image(systemName: symbol).senkoIcon(SenkoIconSize.large).foregroundStyle(enabled ? SenkoColor.ember : palette.secondary)
                    Text(words.name).senkoType(.footnote).foregroundStyle(enabled ? palette.ink : palette.secondary).lineLimit(2).multilineTextAlignment(.center)
                }
                .padding(8)
                .frame(maxWidth: .infinity, minHeight: 88)
                .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
                .contentShape(Rectangle())
            }
        } else {
            HStack(spacing: 1) {
                Image(systemName: symbol).senkoIcon(SenkoIconSize.control, weight: .medium)
                if chevron { Image(systemName: "chevron.down").senkoIcon(SenkoIconSize.small, weight: .semibold).foregroundStyle(palette.secondary) }
            }
            .foregroundStyle(on ? palette.accent : palette.ink)
            .frame(width: tool.width, height: 44)
            .background(on ? palette.accent.opacity(SenkoOpacity.toneFill) : palette.field, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : SlideRibbon.disabledOpacity)
        }
    }

    /// In the + grid every insert closes the grid once it has run and succeeded or been handed to the router (a form,
    /// importer or More Tools opens over the editor, not over the grid). The ribbon and the Aa sheet stay open.
    private func handOff() {
        if style == .grid { router.dismiss() }
    }

    /// Runs `work` as a one-shot (SlidesOneShot) and calls `then` only when it ran and succeeded: a busy-skipped tap
    /// or a failure leaves the grid open (Android twin: runThen in SlidesControls.kt).
    private func runThen(_ work: @escaping () async -> Void, then: @escaping () -> Void) {
        Task {
            if await SlidesOneShot.run(busy: model.busy, error: { model.error }, work) == .succeeded { then() }
        }
    }

    /// A one-shot button: a 44-wide icon button, a 48-wide icon field, or the labelled / wide / tile face.
    @ViewBuilder private func button(enabledOverride: Bool? = nil, action: @escaping () -> Void) -> some View {
        let on = enabledOverride ?? enabled
        if tool.width == SlideRibbon.button {
            rowCapped(OfficeFormatControls.toggleButton(symbol, words.name, id: id, on: false, isToggle: false, enabled: on, palette: palette, disabledOpacity: SlideRibbon.disabledOpacity, action: action))
        } else {
            Button(action: action) { face(enabled: on) }
                .buttonStyle(.plain)
                .disabled(!on)
                .accessibilityLabel(words.name)
                .accessibilityIdentifier(id)
        }
    }

    /// A control that opens a menu, drawn like `button`.
    private func menuControl<Items: View>(enabled on: Bool, selected: Bool = false, @ViewBuilder _ items: () -> Items) -> some View {
        Menu { items() } label: { face(enabled: on, chevron: tool.width != SlideRibbon.labelled || style == .sheet, on: selected) }
            .disabled(!on)
            .accessibilityLabel(words.name)
            .accessibilityIdentifier(id)
    }

    // MARK: Forms and catalog entries

    private func control(_ command: String) -> DeckValue? { SlideMoreTools.control(.id, command, in: catalog) }

    /// A control with fields opens its form (handed to the router: `then` runs at once); one without runs with its
    /// preset params, and `then` runs only when that run succeeded.
    private func open(_ control: DeckValue, then: @escaping () -> Void = {}) {
        if SlideMoreTools.needsForm(control) {
            router.form(control)
            then()
        } else {
            var params: [String: DeckValue] = [:]
            if case .object(let preset) = control["params"] { params = preset }
            runThen({ await model.command(control["id"].text, params) }, then: then)
        }
    }

    /// Callers disable their control while the catalog entry is missing, so this is never a silent tap.
    private func openForm(_ command: String, then: @escaping () -> Void = {}) {
        if let control = control(command) { open(control, then: then) }
    }

    private func openForm(label: String) {
        if let control = SlideMoreTools.control(.label, label, in: catalog) { open(control) }
    }

    @ViewBuilder private func entryItems(_ command: String) -> some View { entryItems([command]) }

    /// The catalog entries of `commands`, in catalog order; each is off while its own command is.
    @ViewBuilder private func entryItems(_ commands: [String], then: @escaping () -> Void = {}) -> some View {
        ForEach(SlideMoreTools.entries(for: commands, in: catalog), id: \.index) { entry in
            let entryControl = SlideMoreTools.control(entry, in: catalog)
            Button { open(entryControl, then: then) } label: { Label(SlideMoreTools.label(entryControl), systemImage: symbol) }
                .disabled(!model.enabled(entry.command))
                .accessibilityIdentifier(id + "." + String(entry.index))
        }
    }

    // MARK: Run, fields, swatches

    @ViewBuilder private var runButton: some View {
        let isOn = SlideRibbon.isOn(tool, format)
        let run: () -> Void = { runThen({ await model.command(tool.commands[0], SlideRibbon.params(tool, format)) }, then: handOff) }
        if tool.width == SlideRibbon.button {
            rowCapped(OfficeFormatControls.toggleButton(symbol, words.name, id: id, on: isOn ?? false, isToggle: isOn != nil, enabled: enabled,
                                              palette: palette, disabledOpacity: SlideRibbon.disabledOpacity, action: run))
        } else {
            button(action: run)
        }
    }

    private var fontNames: [String] {
        let all = catalog["galleries"]["fonts"].array.map { $0.text.isEmpty ? $0["name"].text : $0.text }.filter { !$0.isEmpty }
        let sorted = Array(Set(all)).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        guard let current = format.font else { return sorted }
        return [current] + sorted.filter { $0 != current }
    }

    private var fontField: some View {
        Menu {
            ForEach(fontNames, id: \.self) { name in
                Button { Task { await model.command("format.font", ["family": .string(name)]) } } label: {
                    if name == format.font { Label(name, systemImage: "checkmark") } else { Text(name) }
                }
                .accessibilityIdentifier(id + "." + name)
            }
        } label: {
            OfficeFormatControls.fieldLabel(format.font ?? AppLocalized("Font"), minWidth: 100, width: style == .sheet ? nil : 100,
                                            cap: style == .sheet ? nil : OfficeFormatControls.fontFieldMax, probe: id, palette: palette)
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : SlideRibbon.disabledOpacity)
        .accessibilityLabel(AppLocalized("Font"))
        .accessibilityValue(format.font ?? "")
        .accessibilityIdentifier(id)
    }

    private var sizeText: String { format.size.map { AppLocalized("\(Int($0)) pt") } ?? "—" }

    private var sizeField: some View {
        Menu {
            ForEach(OfficeFormatControls.sizes, id: \.self) { size in
                Button { Task { await model.command("format.size", ["size": .number(Double(size))]) } } label: {
                    if format.size.map({ Int($0) }) == size { Label("\(size)", systemImage: "checkmark") } else { Text("\(size)") }
                }
                .accessibilityIdentifier(id + ".\(size)")
            }
        } label: {
            OfficeFormatControls.fieldLabel(sizeText, minWidth: 72, width: style == .sheet ? nil : 72, probe: id, palette: palette)
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : SlideRibbon.disabledOpacity)
        .accessibilityLabel(AppLocalized("Font Size"))
        .accessibilityValue(sizeText)
        .accessibilityIdentifier(id)
    }

    @ViewBuilder private func swatchMenu(_ kind: SlideSwatches.Kind) -> some View {
        if style == .sheet {
            VStack(alignment: .leading, spacing: 6) {
                Text(words.name).senkoType(.footnote).foregroundStyle(palette.secondary)
                SlidesSwatchGrid(model: model, kind: kind, owner: id, current: kind == .fill ? format.fill : nil)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(words.name)
            .accessibilityIdentifier(id)
        } else {
            Menu {
                swatchItems(kind)
                Divider()
                if kind == .fill || kind == .background {
                    Button(AppLocalized("Picture…")) { router.importer(kind == .fill ? "shape.fill" : "design.background", nil) }
                        .accessibilityIdentifier(id + ".picture")
                }
                Button(AppLocalized("Custom…")) { openForm(label: SlideSwatches.customLabel(kind)) }
                    .disabled(SlideMoreTools.control(.label, SlideSwatches.customLabel(kind), in: catalog) == nil)
                    .accessibilityIdentifier(id + ".custom")
            } label: {
                rowCapped(OfficeFormatControls.swatchLabel(symbol, color: slidesUIColor(kind == .fill ? format.fill : nil), label: words.name, palette: palette))
                    .opacity(enabled ? 1 : SlideRibbon.disabledOpacity)
            }
            .disabled(!enabled)
            .accessibilityLabel(words.name)
            .accessibilityIdentifier(id)
        }
    }

    @ViewBuilder private func swatchItems(_ kind: SlideSwatches.Kind) -> some View {
        ForEach(SlideSwatches.choices(kind), id: \.name) { choice in
            Button {
                Task { await model.command(SlideSwatches.command(kind), SlideSwatches.params(kind, hex: choice.hex)) }
            } label: {
                Label(AppLocalized(String.LocalizationValue(choice.name)), systemImage: choice.hex == nil ? "circle.slash" : "circle.fill")
            }
            .tint(slidesColor(choice.hex) ?? palette.secondary)
            .accessibilityIdentifier(id + "." + (choice.hex ?? "none"))
        }
    }

    // MARK: Galleries and the table picker

    private func galleryButton(_ gallery: SlideGallery) -> some View {
        Button { showingGallery = true } label: { face(enabled: enabled) }
            .buttonStyle(.plain)
            .disabled(!enabled)
            .accessibilityLabel(words.name)
            .accessibilityIdentifier(id)
            .modifier(SlidesPresenter(isPresented: $showingGallery, ribbon: style == .ribbon, title: words.name) {
                if gallery == .icons {
                    SlidesIconsGallery(model: model, owner: id, wide: style == .ribbon, name: words.name) { apply($0, gallery) }
                } else {
                    SlidesGalleryGrid(tiles: SlideGallery.tiles(gallery, catalog: catalog), owner: id, wide: style == .ribbon, name: words.name) { apply($0, gallery) }
                }
            })
    }

    private func apply(_ tile: SlideGallery.Tile, _ gallery: SlideGallery) {
        var params = tile.params
        if gallery == .shapes { params["rect"] = DeckPlacement.parameter(width: 200, height: 120, state: model.state) }
        showingGallery = false
        runThen({ await model.command(gallery.command, params) }) { router.dismiss() }
    }

    private var pickerButton: some View {
        Button { showingPicker = true } label: { face(enabled: enabled) }
            .buttonStyle(.plain)
            .disabled(!enabled)
            .accessibilityLabel(words.name)
            .accessibilityIdentifier(id)
            .modifier(SlidesPresenter(isPresented: $showingPicker, ribbon: style == .ribbon, title: words.name) {
                OfficeFormatControls.tablePicker(rows: $rows, columns: $columns, idPrefix: id, palette: palette) {
                    showingPicker = false
                    runThen({ await model.command("insert.table", ["rows": .number(Double(rows)), "cols": .number(Double(columns))]) }) {
                        router.dismiss()
                    }
                }
                .padding(12)
                .frame(width: style == .ribbon ? 320 : nil)
            })
    }

    // MARK: Menus

    private var lineSpacingChoices: [Double] { [1.0, 1.15, 1.5, 2.0, 2.5, 3.0] }

    @ViewBuilder private var menuButton: some View {
        switch tool {
        case .lineSpacing:
            menuControl(enabled: enabled) {
                ForEach(lineSpacingChoices, id: \.self) { lines in
                    Button("\(lines.formatted())") { Task { await model.command("format.lineSpacing", ["lines": .number(lines)]) } }
                        .accessibilityIdentifier(id + "." + lines.formatted(.number.locale(Locale(identifier: "en_US_POSIX"))))
                }
                Divider()
                entryItems("format.lineSpacing")
            }
        case .paste:
            menuControl(enabled: enabled) {
                Button(AppLocalized("Paste")) { Task { await model.command("edit.paste") } }
                    .disabled(!model.enabled("edit.paste"))
                    .accessibilityIdentifier(id + ".paste")
                Button(AppLocalized("Paste and Match Formatting")) { Task { await model.command("edit.pasteText") } }
                    .disabled(!model.enabled("edit.pasteText"))
                    .accessibilityIdentifier(id + ".match")
            }
        case .painter:
            menuControl(enabled: enabled) {
                Button(AppLocalized("Format Painter")) { Task { await model.command("format.painter") } }
                    .disabled(!model.enabled("format.painter"))
                    .accessibilityIdentifier(id + ".copy")
                Button(AppLocalized("Paste Formatting")) { Task { await model.command("format.painterApply") } }
                    .disabled(!model.enabled("format.painterApply"))
                    .accessibilityIdentifier(id + ".apply")
            }
        case .animationPainter:
            menuControl(enabled: enabled) {
                Button(AppLocalized("Animation Painter")) { Task { await model.command("animation.painter") } }
                    .disabled(!model.enabled("animation.painter"))
                    .accessibilityIdentifier(id + ".copy")
                Button(AppLocalized("Apply Animation")) { Task { await model.command("animation.painterApply") } }
                    .disabled(!model.enabled("animation.painterApply"))
                    .accessibilityIdentifier(id + ".apply")
            }
        case .arrange:
            if style == .sheet { arrangeGrid } else { arrangeMenu }
        case .background:
            menuControl(enabled: enabled) {
                Section(AppLocalized("Color")) { swatchItems(.background) }
                Button(AppLocalized("Picture…")) { router.importer("design.background", nil) }
                    .accessibilityIdentifier(id + ".picture")
                Divider()
                entryItems("design.background")
                entryItems("design.hideBackgroundGraphics")
            }
        case .slideMaster:
            menuControl(enabled: enabled) {
                Button(AppLocalized("Slide Master")) { Task { await model.command("view.slideMaster", ["master": .number(0)]) } }
                    .disabled(!model.enabled("view.slideMaster"))
                    .accessibilityIdentifier(id + ".open")
                Button(AppLocalized("Close Master View")) { Task { await model.command("view.closeMaster") } }
                    .disabled(!model.enabled("view.closeMaster"))
                    .accessibilityIdentifier(id + ".close")
            }
        case .customShows:
            menuControl(enabled: true) {
                ForEach(Array(model.state["document"]["customShows"].array.enumerated()), id: \.offset) { index, show in
                    Button(show["name"].text) { Task { await model.show("start", params: ["customShow": show["name"]]) } }
                        .disabled(model.busy)
                        .accessibilityIdentifier(id + ".show\(index)")
                }
                Divider()
                entryItems("show.customShow")
            }
        default:
            button(enabledOverride: enabled && control(tool.commands[0]) != nil) { openForm(tool.commands[0]) }
        }
    }

    private var entriesMenu: some View {
        menuControl(enabled: enabled) { entryItems(tool.commands, then: handOff) }
    }

    private func runArrange(_ item: (id: String, command: String)) {
        if let control = control(item.command) {
            open(control)
        } else {
            Task { await model.command(item.command) }
        }
    }

    private var arrangeMenu: some View {
        menuControl(enabled: enabled) {
            let items = SlideRibbon.arrangeItems
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                if [4, 7, 11].contains(index) { Divider() }
                Button { runArrange(item) } label: {
                    Label(SlidesWords.arrange(item.id), systemImage: SlidesSymbols.arrange(item.id))
                }
                .disabled(!model.enabled(item.command))
                .accessibilityIdentifier(id + "." + item.id)
            }
        }
    }

    /// The Aa sheet's Arrange: the same items as buttons, four to a row, Align and Distribute as wide rows.
    private var arrangeGrid: some View {
        let items = SlideRibbon.arrangeItems
        let small = items.filter { $0.id != "align" && $0.id != "distribute" }
        let wide = items.filter { $0.id == "align" || $0.id == "distribute" }
        return VStack(alignment: .leading, spacing: 8) {
            Text(words.name).senkoType(.footnote).foregroundStyle(palette.secondary)
            OfficeFlowLayout(spacing: 8) {
                ForEach(small, id: \.id) { item in
                    OfficeFormatControls.toggleButton(SlidesSymbols.arrange(item.id), SlidesWords.arrange(item.id), id: id + "." + item.id, on: false,
                                                      isToggle: false, enabled: model.enabled(item.command), palette: palette, disabledOpacity: SlideRibbon.disabledOpacity) { runArrange(item) }
                }
            }
            ForEach(wide, id: \.id) { item in
                let on = model.enabled(item.command)
                Button { runArrange(item) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: SlidesSymbols.arrange(item.id)).foregroundStyle(on ? palette.accent : palette.secondary)
                        Text(SlidesWords.arrange(item.id)).foregroundStyle(on ? palette.ink : palette.secondary)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(palette.field, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!on)
                .accessibilityIdentifier(id + "." + item.id)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id)
    }

    // MARK: Importers, playback, show, views

    @ViewBuilder private var importerButton: some View {
        if tool == .media {
            menuControl(enabled: enabled) {
                Button(AppLocalized("Audio…")) { router.importer("insert.audio", nil); handOff() }.accessibilityIdentifier(id + ".audio")
                Button(AppLocalized("Video…")) { router.importer("insert.video", nil); handOff() }.accessibilityIdentifier(id + ".video")
            }
        } else {
            button { router.importer(tool.native[0], nil); handOff() }
        }
    }

    private var playbackButton: some View {
        let available = SlidesPlayback.available(model.state)
        return Button { showingPlayback = true } label: { face(enabled: available) }
            .buttonStyle(.plain)
            .disabled(!available)
            .accessibilityLabel(words.name)
            .accessibilityIdentifier(id)
            .modifier(SlidesPresenter(isPresented: $showingPlayback, ribbon: style == .ribbon, title: words.name, queue: playbackQueue) {
                SlidesPlaybackPanel(model: model, id: id, ribbon: style == .ribbon, openForm: { openForm($0) }) { action in
                    // Close Playback first; the form or importer presents once it has gone (I3).
                    playbackQueue.run(formatOpen: showingPlayback, asPanel: false, leave: { showingPlayback = false },
                                      sheetWanted: { showingPlayback }, action)
                }
            })
    }

    private func show() {
        Task {
            switch tool {
            case .playCurrent: await model.show("start", from: Int(model.state["document"]["selection"]["slide"].number))
            case .rehearse: await model.show("start", params: ["rehearse": .bool(true)])
            default: await model.show("start")
            }
        }
    }

    private var viewMode: String? {
        switch tool {
        case .normal: "Normal"
        case .outline: "Outline"
        case .sorter: "Sorter"
        case .notesPage: "Notes page" // l10n-ok: view-mode id
        case .reading: "Reading"
        default: nil
        }
    }

    @ViewBuilder private var viewControl: some View {
        if let mode = viewMode {
            let selected = model.viewMode == mode
            // Reading View presents the show: from the More popover it waits for More to close.
            Button { router.present { Task { await model.setView(mode) } } } label: { face(enabled: !model.busy, on: selected) }
                .buttonStyle(.plain)
                .disabled(model.busy)
                .accessibilityLabel(words.name)
                .accessibilityValue(selected ? AppLocalized("On") : AppLocalized("Off"))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier(id)
        } else {
            let on = viewToggle
            rowCapped(OfficeFormatControls.toggleButton(symbol, words.name, id: id, on: on.wrappedValue, isToggle: true, enabled: true, palette: palette) {
                on.wrappedValue.toggle()
            })
        }
    }

    private var viewToggle: Binding<Bool> {
        switch tool {
        case .ruler: $model.ruler
        case .gridlines: $model.gridlines
        case .guides: $model.guides
        case .notes: $model.showNotes
        case .grayscale: $model.grayscale
        default: $model.showObjects
        }
    }
}

// MARK: Playback

/// Playback's data (final review I2): the slide's audio and video (the media controls), and the deck's linked media,
/// which is what Relink offers. `media.relink` looks its target up in `document.media` by that item's id (not the
/// shape's). Android twin: SlidesPlayback.
enum SlidesPlayback {
    struct Relink: Equatable { let media: DeckValue; let name: String }

    /// The current slide has audio or video, or the deck has animated GIFs: Playback has something to control.
    static func available(_ state: DeckValue) -> Bool {
        state["slide"]["shapes"].array.contains { ["audio", "video"].contains($0["kind"].text) } || !state["gifs"].array.isEmpty
    }

    /// One Relink row per linked media item of the deck, carrying the media item's id and named by its file.
    static func relinkable(_ state: DeckValue) -> [Relink] {
        state["document"]["media"].array.filter { $0["linked"] == .bool(true) && $0["id"] != .null }
            .map { Relink(media: $0["id"], name: $0["name"].text) }
    }
}

/// Picture › Playback's panel: the media controls, Playback Options…, Poster Frame… and Relink ‹name› for each linked
/// media item. Every button hands on through `handOff`, which closes Playback and runs it once Playback has gone.
struct SlidesPlaybackPanel: View {
    @Bindable var model: DeckModel
    /// The Playback tool's id; the rows are `<id>.options`, `<id>.poster`, `<id>.relink<n>`.
    let id: String
    let ribbon: Bool
    let openForm: (String) -> Void
    let handOff: (@escaping () -> Void) -> Void
    @Environment(\.slidesRouter) private var router

    private func control(_ command: String) -> DeckValue? { SlideMoreTools.control(.id, command, in: model.snapshot?.catalog ?? .null) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                DeckMediaControls(model: model)
                Button(AppLocalized("Playback Options…")) { handOff { openForm("media.options") } }
                    .frame(minHeight: 44)
                    .disabled(control("media.options") == nil)
                    .accessibilityIdentifier(id + ".options")
                Button(AppLocalized("Poster Frame…")) { handOff { openForm("media.posterFrame") } }
                    .frame(minHeight: 44)
                    .disabled(control("media.posterFrame") == nil)
                    .accessibilityIdentifier(id + ".poster")
                ForEach(Array(SlidesPlayback.relinkable(model.state).enumerated()), id: \.offset) { index, item in
                    let router = router
                    Button(AppLocalized("Relink \(item.name)")) { handOff { router.importer("media.relink", item.media) } }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier(id + ".relink\(index)")
                }
            }
            .padding(16)
            .frame(width: ribbon ? 340 : nil, alignment: .leading)
        }
    }
}

// MARK: Galleries

/// A gallery's tiles (spec §4.4): a labelled grid; a tile that can't be drawn is a labelled placeholder.
struct SlidesGalleryGrid: View {
    let tiles: [SlideGallery.Tile]
    /// The gallery's owner id: tiles are `<owner>.<key>`, the empty state `<owner>.empty`.
    let owner: String
    /// A popover (fixed 420 wide) or a sheet (full width).
    let wide: Bool
    /// The gallery's name ("Shapes"): VoiceOver gives a tile its gallery (spec §6; Android: the grid's contentDescription).
    var name: String? = nil
    let pick: (SlideGallery.Tile) -> Void

    var body: some View {
        ScrollView {
            if tiles.isEmpty {
                Text("No items").senkoType(.headline, plain: true).foregroundStyle(SenkoColor.secondary)
                    .frame(maxWidth: .infinity, minHeight: 88)
                    .accessibilityLabel(AppLocalized("No items"))
                    .accessibilityIdentifier(owner + ".empty")
            } else {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(sections, id: \.title) { section in
                        if let title = section.title { Text(SlidesWords.section(title)).senkoType(.footnote, emphasis: true).foregroundStyle(SenkoColor.secondary) }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8)], spacing: 8) {
                            ForEach(section.tiles, id: \.key) { tile in
                                Button { pick(tile) } label: {
                                    VStack(spacing: 6) {
                                        SlidesTileArt(tile: tile).frame(height: 52)
                                        Text(tile.label).senkoType(.caption).foregroundStyle(SenkoColor.ink).lineLimit(3).multilineTextAlignment(.center)
                                    }
                                    .padding(6)
                                    // Art at the top, so a row of tiles with one- and three-line names keeps its glyphs level and its tiles one height (S4 polish).
                                    .frame(maxWidth: .infinity, minHeight: 96, maxHeight: .infinity, alignment: .top)
                                    .background(tile.current ? SenkoColor.ember.opacity(SenkoOpacity.toneFill) : SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
                                    // The one in use (the theme's current variant) wears the selection's ember edge.
                                    .overlay { if tile.current { RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(SenkoColor.ember, lineWidth: SenkoBorder.strong) } }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .hoverEffect(.highlight)
                                .accessibilityLabel(tile.label)
                                .accessibilityAddTraits(tile.current ? .isSelected : [])
                                .accessibilityIdentifier("\(owner).\(tile.key)")
                            }
                        }
                    }
                }
                .padding(12)
            }
        }
        .frame(width: wide ? 420 : nil)
        .frame(maxHeight: wide ? 480 : nil)
        .background(SenkoColor.surface)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name ?? "")
        .accessibilityIdentifier(owner + ".gallery")
    }

    /// Tiles under their section headings, in order of first appearance; nil is no heading.
    private var sections: [(title: String?, tiles: [SlideGallery.Tile])] {
        var order: [String?] = []
        var groups: [String?: [SlideGallery.Tile]] = [:]
        for tile in tiles {
            if groups[tile.section] == nil { order.append(tile.section) }
            groups[tile.section, default: []].append(tile)
        }
        return order.map { ($0, groups[$0] ?? []) }
    }
}

/// The Icons gallery (Insert › Graphics, the + grid): a search field over the engine's icons (`ui.icons`), grouped under
/// their categories. Read when it opens; a failed read shows the empty gallery. Android twin: SlidesIconsGallery.
struct SlidesIconsGallery: View {
    @Bindable var model: DeckModel
    let owner: String
    let wide: Bool
    var name: String? = nil
    let pick: (SlideGallery.Tile) -> Void
    @State private var icons: DeckValue?
    @State private var search = ""

    var body: some View {
        VStack(spacing: SenkoSpace.s0) {
            SenkoSearchField(text: $search, prompt: "Search icons") // l10n-keys
                .submitLabel(.search)
                .accessibilityLabel(AppLocalized("Search icons"))
                .accessibilityIdentifier(owner + ".search")
                .padding(.horizontal, SenkoSpace.s12)
                .padding(.vertical, SenkoSpace.s8)
            if let icons {
                SlidesGalleryGrid(tiles: SlideGallery.iconTiles(icons, search: search), owner: owner, wide: wide, name: name, pick: pick)
            } else {
                SenkoSpinner().frame(maxWidth: .infinity, minHeight: 88)
            }
        }
        .frame(width: wide ? 420 : nil)
        .background(SenkoColor.surface)
        .task {
            icons = (try? await model.worker.query("ui.icons", projectID: model.snapshot?.projectID)) ?? .array([])
        }
    }
}

/// What a tile draws: the shape, the theme's colour bar and "Aa", the layout's schematic, a category icon, or (when
/// it can't be drawn) a dashed placeholder. Hidden from VoiceOver: the tile's label speaks.
struct SlidesTileArt: View {
    let tile: SlideGallery.Tile

    var body: some View {
        art.accessibilityHidden(true)
    }

    @ViewBuilder private var art: some View {
        if !tile.drawn {
            ZStack {
                RoundedRectangle(cornerRadius: SenkoRadius.sm)
                    .strokeBorder(SenkoColor.line, style: StrokeStyle(lineWidth: SenkoBorder.regular, dash: [4, 3]))
                Image(systemName: "square.dashed").foregroundStyle(SenkoColor.secondary)
            }
        } else if let sketch = tile.sketch {
            SlideLayoutSketch(sketch: sketch)
        } else if let path = tile.path {
            GeometryReader { proxy in
                let side = min(proxy.size.width, proxy.size.height, 40)
                // style: exception (Document and canvas content: the icon previewed as the slide draws it, a round stroke in ink)
                SlideIconShape(segments: SlideIconPath.parse(path)).stroke(SenkoColor.ink, style: StrokeStyle(lineWidth: SlideIconPath.lineWidth(tile.stroke, side: side), lineCap: .round, lineJoin: .round))
                    .frame(width: side, height: side)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .keepsLeftToRight() // a picture of the icon, which the slide doesn't mirror
        } else if tile.strip {
            HStack(spacing: 0) {
                ForEach(Array(tile.colors.enumerated()), id: \.offset) { _, hex in
                    Rectangle().fill(slidesColor(SlideSwatches.normalized(hex)) ?? SenkoColor.line)
                }
            }
            .frame(height: 28)
            // style: exception (Document and canvas content: the variant's colours as a strip of swatches)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            // style: exception (Document and canvas content: the strip's own edge)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.hairline))
            .frame(maxHeight: .infinity)
        } else if !tile.colors.isEmpty {
            VStack(spacing: 2) {
                // style: exception (Document and canvas content: the theme's own font, previewed)
                Text("Aa").font(.custom(tile.font ?? "", size: 22)).foregroundStyle(SenkoColor.ink)
                HStack(spacing: 0) {
                    ForEach(Array(tile.colors.prefix(6).enumerated()), id: \.offset) { _, hex in
                        Rectangle().fill(slidesColor(SlideSwatches.normalized(hex)) ?? SenkoColor.line).frame(height: 10)
                    }
                }
                // style: exception (Document and canvas content: the theme's colour bar)
                .clipShape(RoundedRectangle(cornerRadius: 3))
            }
        } else if tile.font != nil {
            // style: exception (Document and canvas content: the font previewed in itself)
            Text("Aa").font(.custom(tile.font ?? "", size: 28)).foregroundStyle(SenkoColor.ink)
        } else if SlideGallery.drawnShapes.contains(tile.key) {
            ZStack {
                SlideShapeGlyph(tile.key, .fill).fill(SenkoColor.ember.opacity(0.25), style: FillStyle(eoFill: SlideShapeGlyph(tile.key).evenOdd))
                // style: exception (Document and canvas content: the shape previewed)
                SlideShapeGlyph(tile.key).stroke(SenkoColor.ink, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
            .aspectRatio(1.4, contentMode: .fit)
        } else {
            Image(systemName: icon).senkoIcon(SenkoIconSize.large).foregroundStyle(SenkoColor.ember)
        }
    }

    /// An animation's section is its class; a transition's key is its effect (S4 critique #2: one glyph each).
    private var icon: String {
        SlideGallery.animationClasses.values.contains(tile.section ?? "") ? Self.animationClassSymbol(tile.section) : Self.transitionSymbol(tile.key)
    }

    /// A transition tile's glyph, one per effect of the engine's `transition.list` (deckcraft 99f845c), so None, Morph,
    /// Fade and Push no longer look alike. An id the table doesn't know gets the generic forward arrow. Android twin:
    /// SlidesGlyphs.transition.
    static func transitionSymbol(_ id: String) -> String { transitionSymbols[id] ?? "arrow.forward.square" }

    static let transitionSymbols: [String: String] = [
        "none": "nosign", "morph": "square.on.circle", "fade": "circle.lefthalf.filled",
        // direction: absolute (push transition glyph shows the slide's motion on the canvas)
        "push": "rectangle.portrait.and.arrow.right",
        "wipe": "rectangle.lefthalf.filled", "split": "rectangle.split.2x1", "reveal": "eye", "cut": "scissors",
        "randomBar": "barcode", "shape": "circle.circle", "uncover": "square.stack.3d.up.slash", "cover": "square.on.square",
        "flash": "bolt", "fallOver": "chart.line.downtrend.xyaxis", "drape": "flag", "curtains": "theatermasks", "wind": "wind",
        "prestige": "trophy", "fracture": "bolt.horizontal", "crush": "arrow.down.right.and.arrow.up.left",
        "peelOff": "doc.richtext", "pageCurlDouble": "book", "airplane": "airplane", "origami": "square.on.square.dashed",
        "dissolve": "aqi.medium", "checker": "checkerboard.rectangle", "blinds": "blinds.vertical.open", "clock": "clock",
        "ripple": "water.waves", "honeycomb": "hexagon", "glitter": "circle.grid.3x3", "vortex": "tornado",
        "shred": "rectangle.split.3x1", "switch": "arrow.left.arrow.right", "flip": "arrow.left.and.right.righttriangle.left.righttriangle.right",
        "gallery": "photo.on.rectangle", "cube": "cube", "box": "shippingbox",
        // direction: absolute (physical door glyph)
        "doors": "door.left.hand.open",
        "comb": "line.3.horizontal", "zoom": "plus.magnifyingglass", "random": "shuffle", "pan": "hand.draw",
        "ferris": "circle.dotted", "conveyor": "arrow.forward.to.line", "window": "macwindow",
        // direction: absolute (rotation direction)
        "rotate": "rotate.right",
        "orbit": "circle.dashed", "flythrough": "scope",
    ]

    /// An animation tile's glyph by class; no sparkle (the Senko-mark rule keeps sparkles off Slides' tools, S4 critique
    /// #18). Android twin: SlidesGlyphs.animationClass.
    static func animationClassSymbol(_ cls: String?) -> String {
        switch cls {
        case "entrance": "rectangle.portrait.and.arrow.forward"
        case "emphasis": "scope"
        case "exit": "arrow.up.forward.square"
        case "motionPath": "scribble"
        default: "arrow.forward.square"
        }
    }
}

/// A layout tile's schematic: a 16:9 slide with a title bar and one or two content boxes.
private struct SlideLayoutSketch: View {
    let sketch: SlideGallery.Sketch

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            ZStack(alignment: .topLeading) {
                // style: exception (Document and canvas content: the layout's slide outline)
                RoundedRectangle(cornerRadius: 3).strokeBorder(SenkoColor.line, lineWidth: 1)
                ForEach(Array(boxes.enumerated()), id: \.offset) { _, box in
                    // style: exception (Document and canvas content: the layout's content boxes)
                    RoundedRectangle(cornerRadius: 1.5).fill(SenkoColor.line)
                        .frame(width: box.width * w, height: box.height * h)
                        .offset(x: box.minX * w, y: box.minY * h)
                }
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .keepsLeftToRight() // a picture of the slide, whose geometry doesn't mirror
    }

    /// Fractions of the slide.
    private var boxes: [CGRect] {
        switch sketch {
        case .title: [CGRect(x: 0.15, y: 0.25, width: 0.7, height: 0.2), CGRect(x: 0.25, y: 0.55, width: 0.5, height: 0.12)]
        case .titleContent: [CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.15), CGRect(x: 0.1, y: 0.35, width: 0.8, height: 0.5)]
        case .twoContent: [CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.15), CGRect(x: 0.1, y: 0.35, width: 0.38, height: 0.5), CGRect(x: 0.52, y: 0.35, width: 0.38, height: 0.5)]
        case .comparison: [CGRect(x: 0.1, y: 0.08, width: 0.8, height: 0.14), CGRect(x: 0.1, y: 0.3, width: 0.38, height: 0.1), CGRect(x: 0.52, y: 0.3, width: 0.38, height: 0.1), CGRect(x: 0.1, y: 0.45, width: 0.38, height: 0.4), CGRect(x: 0.52, y: 0.45, width: 0.38, height: 0.4)]
        case .titleOnly: [CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.15)]
        case .blank: []
        case .section: [CGRect(x: 0.1, y: 0.4, width: 0.8, height: 0.18)]
        case .picture: [CGRect(x: 0.1, y: 0.1, width: 0.4, height: 0.2), CGRect(x: 0.55, y: 0.1, width: 0.35, height: 0.8), CGRect(x: 0.1, y: 0.4, width: 0.4, height: 0.4)]
        case .caption: [CGRect(x: 0.1, y: 0.1, width: 0.35, height: 0.2), CGRect(x: 0.1, y: 0.4, width: 0.35, height: 0.45), CGRect(x: 0.5, y: 0.1, width: 0.4, height: 0.75)]
        }
    }
}

/// A Shapes gallery preset's glyph (S4 critique #1): the engine's own outline of the preset (SlideShapeGlyphs.swift,
/// generated by scripts/office/slides_shape_glyphs), fitted to the rect. `fill` is the tinted part, `stroke` the outline.
/// A preset the table doesn't know is an empty path (never reached: those tiles are placeholders). Android twin:
/// SlideShapeGlyph in SlidesControls.kt.
struct SlideShapeGlyph: Shape {
    struct Outline {
        /// The outline's extent in its own coordinates.
        let box: CGRect
        let fill: String
        let stroke: String
        /// The fill has holes (donut, frame).
        let evenOdd: Bool
    }
    enum Part { case fill, stroke }

    let preset: String
    let part: Part

    init(_ preset: String, _ part: Part = .stroke) {
        self.preset = preset
        self.part = part
    }

    /// Whether the fill takes the even-odd rule.
    var evenOdd: Bool { Self.table[preset]?.evenOdd ?? false }

    func path(in rect: CGRect) -> Path {
        guard let outline = Self.table[preset], let parts = Self.parsed[preset] else { return Path() }
        let r = rect.insetBy(dx: 1, dy: 1)
        let box = outline.box
        let scale = min(r.width / max(box.width, 1), r.height / max(box.height, 1))
        let x = r.midX - (box.minX + box.width / 2) * scale
        let y = r.midY - (box.minY + box.height / 2) * scale
        let transform = CGAffineTransform(translationX: x, y: y).scaledBy(x: scale, y: scale)
        return (part == .fill ? parts.fill : parts.stroke).applying(transform)
    }

    /// Every glyph parsed once.
    private static let parsed: [String: (fill: Path, stroke: Path)] = table.mapValues { (fill: path($0.fill), stroke: path($0.stroke)) }

    /// An SVG-style path of absolute M, L, Q, C and Z commands, the only ones the generator writes.
    static func path(_ data: String) -> Path {
        var path = Path()
        var command: Character = "M"
        var numbers: [CGFloat] = []
        func point(_ i: Int) -> CGPoint { CGPoint(x: numbers[i], y: numbers[i + 1]) }
        func flush() {
            switch command {
            case "M" where numbers.count >= 2: path.move(to: point(0))
            case "L" where numbers.count >= 2: path.addLine(to: point(0))
            case "Q" where numbers.count >= 4: path.addQuadCurve(to: point(2), control: point(0))
            case "C" where numbers.count >= 6: path.addCurve(to: point(4), control1: point(0), control2: point(2))
            default: break
            }
            numbers.removeAll()
        }
        for token in data.split(whereSeparator: { $0 == " " || $0 == "," }) {
            var token = Substring(token)
            if let first = token.first, first.isLetter {
                flush()
                command = first
                token = token.dropFirst()
                if command == "Z" { path.closeSubpath() }
                if token.isEmpty { continue }
            }
            if let value = Double(token) { numbers.append(CGFloat(value)) }
        }
        flush()
        return path
    }
}

// MARK: Swatches

/// The Aa sheet's colour row: a wrapping grid of swatches, then Custom… (a typed colour form, never raw hex here).
struct SlidesSwatchGrid: View {
    @Bindable var model: DeckModel
    let kind: SlideSwatches.Kind
    let owner: String
    let current: String?
    @Environment(\.slidesRouter) private var router

    private var enabled: Bool { !model.busy && model.enabled(SlideSwatches.command(kind)) }
    private var customControl: DeckValue? {
        SlideMoreTools.control(.label, SlideSwatches.customLabel(kind), in: model.snapshot?.catalog ?? .null)
    }

    var body: some View {
        OfficeFlowLayout(spacing: 8) {
            ForEach(SlideSwatches.choices(kind), id: \.name) { choice in
                let selected = choice.hex != nil && choice.hex?.uppercased() == current?.uppercased()
                Button {
                    Task { await model.command(SlideSwatches.command(kind), SlideSwatches.params(kind, hex: choice.hex)) }
                } label: {
                    ZStack {
                        Circle().fill(slidesColor(choice.hex) ?? SenkoColor.raised)
                        Circle().stroke(SenkoColor.line, lineWidth: SenkoBorder.regular)
                        if choice.hex == nil { Image(systemName: "circle.slash").foregroundStyle(SenkoColor.secondary) }
                        if selected { Circle().stroke(SenkoColor.ember, lineWidth: SenkoBorder.strong).padding(-SenkoSpace.s4) }
                    }
                    .frame(width: 32, height: 32)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(AppLocalized(String.LocalizationValue(choice.name)))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("\(owner).\(choice.hex ?? "none")")
            }
            Button {
                if let control = customControl { router.form(control) }
            } label: {
                Label("Custom…", systemImage: "paintpalette")
            }
            .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
            .disabled(customControl == nil)
            .accessibilityIdentifier(owner + ".custom")
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : SlideRibbon.disabledOpacity)
    }
}

// MARK: Review

/// Comments, spelling and accessibility results (DeckReview), opened by the Review tab's tools (and the phone ⋯ menu).
/// Its query waits for a busy model, and closing the sheet ends the review (final review M6).
struct SlidesReviewSheet: View {
    @Bindable var model: DeckModel
    let kind: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView { DeckReview(model: model).padding(16) }
                .senkoNavigationTitle(Text(AppLocalized("Review")))
                // style: exception (System alerts, menus and lists: Done in the Review sheet's own navigation bar, not the editor's)
                .toolbar { ToolbarItem(placement: .confirmationAction) {
                    Button(AppLocalized("Done")) { dismiss() }.accessibilityIdentifier("slides.review.done")
                } }
        }
        .task { await model.review(kind) }
        .onDisappear { model.endReview() }
        .tint(SenkoColor.ember)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("slides.review")
    }
}
