import Foundation

/// The wide ribbon (spec §4.2; plan rulings 2, 3, 6, 11): Home · Insert · Design · Animate · Slide Show · Review ·
/// View, plus the Shape · Picture · Table · Chart context tabs. Every tool has a declared width (OfficeRibbonFit
/// decides what shows, as Sheets' SheetRibbon), its catalog command ids, any non-catalog engine ids it runs, and
/// how the view draws it. Also the Aa sheet's rows, the + grid and the tab rules. Pure; pinned by
/// src/shared/decks/ui/ribbon-cases.json. Android twin: decks/office/SlideRibbon.kt.
enum SlideRibbon {
    static let button = 44.0
    static let menu = 48.0
    static let swatch = 56.0
    static let labelled = 72.0
    /// How far a disabled Slides control dims: a little lighter than Docs' 0.4, so a row of tools that are off with nothing
    /// selected doesn't read as broken (S4 critique #20). Disabled controls stay exempt from 4.5 : 1.
    static let disabledOpacity = 0.55
    /// Minimums: the fields grow with their text (a long font name, large text); the view measures them.
    static let fontField = 100.0
    static let sizeField = 72.0
    /// The row's padding, both sides (16 each).
    static let rowPadding = 32.0

    /// A labelled tile keeps its caption this far inside each edge when it can, so two neighbouring captions never run
    /// together: German's "Hintergrund" beside "Foliengröße" sat 13 points apart and read as one line of text belonging
    /// to no control (S4 Task 8, the accessibility audit's "potentially inaccessible text").
    static let captionInset = 6.0
    /// How far a caption shrinks (the Style fit rule's 85 %, `SenkoFitScale.slight`).
    static let captionFit = SenkoFitScale.slight
    /// The smallest a caption is scaled to (`captionFit`'s factor).
    static let captionScale = Double(captionFit.factor)
    /// The ribbon row's height (OfficeRibbonRow's fixed frame): a labelled tile is exactly this tall, so a caption never
    /// spills out of the row however large the text is; two caption lines fit at the default size without shrinking.
    static func rowHeight(largeText: Bool) -> Double { largeText ? 64 : 56 }
    /// What sits above a tile's caption: 4 of padding, the 20-point symbol and 3 of spacing.
    static let captionTop = 27.0
    /// The height a tile's caption has in the row: the view caps the caption font so one line always fits in it.
    static func captionRoom(largeText: Bool) -> Double { rowHeight(largeText: largeText) - captionTop }

    /// How a labelled tile lays out its caption: the width it wraps in, the scale its font is drawn at, and its line limit.
    struct Caption: Equatable {
        let width: Double
        let scale: Double
        let lines: Int
    }

    /// A caption's layout from its line-break segments (UAX #14, so Japanese and Chinese break between characters and
    /// German after "Kopf-"), each measured at the caption font's full size without its trailing white space, and that
    /// white space; and the font's line height and the caption's room in the row. Lines: one or two, as many as the room
    /// holds at the scale drawn. The inset width at the largest scale, down to `captionScale`, at which every segment fits
    /// and they wrap into those lines (so no word is ever broken); else the whole tile at full scale, the font left to
    /// shrink as before. One point of slack keeps a measured fit from wrapping when drawn. A tile's declared width (so
    /// every fit) is unchanged. Pure; the view measures the segments.
    static func captionBox(_ segments: [(width: Double, space: Double)], lineHeight: Double, height: Double) -> Caption {
        let inner = labelled - 2 * captionInset, room = inner - 1
        func lines(_ scale: Double) -> Int { max(1, min(2, Int((height + 0.5) / max(1, lineHeight * scale)))) }
        guard let widest = segments.map(\.width).max(), widest > 0 else { return Caption(width: inner, scale: 1, lines: lines(1)) }
        var scale = min(1, room / widest)
        while scale >= captionScale - 0.0001 {
            if captionLines(segments, scale: scale, width: room) <= lines(scale) { return Caption(width: inner, scale: scale, lines: lines(scale)) }
            scale -= 0.01
        }
        return Caption(width: labelled, scale: 1, lines: lines(1))
    }

    /// The lines `segments` wrap into at `width`, drawn at `scale` (greedy, as text wraps).
    static func captionLines(_ segments: [(width: Double, space: Double)], scale: Double, width: Double) -> Int {
        var lines = 1, line = 0.0, pending = 0.0
        for segment in segments {
            let w = segment.width * scale
            if line > 0, line + pending + w > width { lines += 1; line = w } else { line += (line > 0 ? pending : 0) + w }
            pending = segment.space * scale
        }
        return lines
    }

    enum Tab: String, CaseIterable, Hashable {
        case home, insert, design, animate, slideShow = "slideshow", review, view, shape, picture, table, chart

        var isContext: Bool { [.shape, .picture, .table, .chart].contains(self) }
        var id: String { "slides.ribbon.tab." + rawValue }

        /// The ribbon tab that shows what an Aa tab showed, when a window turns wide with Aa open (spec §4.1).
        init(carrying format: SlidesFormatTab) {
            switch format {
            case .text, .arrange, .slide: self = .home
            case .shape: self = .shape
            case .table: self = .table
            case .picture: self = .picture
            case .chart: self = .chart
            case .design: self = .design
            case .animate: self = .animate
            }
        }

        init(_ context: SlideSelectionFormat.Context) {
            switch context {
            case .shape: self = .shape
            case .picture: self = .picture
            case .table: self = .table
            case .chart: self = .chart
            }
        }
    }

    enum Group: String, Hashable {
        case font, character, paragraph, clipboard, slides, arrange, tools, insert, graphics, media, symbols, themes, customize
        case master, transition, animation, start, setup, comments, proofing, views, show, text, style, size, accessibility
        case adjust, cells, rowsColumns = "rowscolumns", merge, distribute, chart
        case editing, compare, guides, diagram, links, pictureStyles = "picturestyles", alignment
    }

    /// How the view draws a tool and what a tap does.
    enum Action: Hashable {
        /// Font / size field.
        case field
        /// Runs its first command with `params(_:_:)` (toggles send `on`).
        case run
        /// A menu of related commands (Paste ▾, Arrange ▾, Line Spacing ▾, Background ▾, …).
        case menu
        /// A menu of every catalog entry of its commands, in catalog order (Shape Effects: Glow, Custom shadow, Reset;
        /// SmartArt: its eleven commands).
        case entries
        /// Opens the catalog's typed form for its command.
        case form
        /// Inserts a text box holding the localized word "Text" (plan ruling 4).
        case insertText
        /// The rows × columns picker.
        case picker
        /// A file importer for its native ids.
        case importer
        /// A popover (Playback: the media controls, Playback… and Poster Frame forms, relink).
        case popover
        /// Opens the review sheet with its native query.
        case review
        /// Play from start / current, Rehearse.
        case show
        /// A view mode or display toggle (UI state, not a command).
        case view
        /// Opens More Tools on the tab's catalog group.
        case moreTools
        /// Opens the native text or cell editor.
        case edit
        case swatch(SlideSwatches.Kind)
        case gallery(SlideGallery)
        /// The Find and Replace sheet.
        case find
        /// Picks a presentation, then the Reuse Slides sheet.
        case reuse
        /// Picks photos, then the Photo Album sheet.
        case album
        /// The Compare sheet: on the running review, else after picking the file to compare with.
        case compare
    }

    enum Tool: String, CaseIterable, Hashable {
        case font, size, grow, shrink, bold, italic, underline, strike, color, highlight, clearFormat = "clearformat", bullets, numbering, outdent, indent, alignLeft = "alignleft", alignCenter = "aligncenter", alignRight = "alignright", justify, lineSpacing = "linespacing", cut, copy, paste, painter, newSlide = "newslide", layout, duplicateSlide = "duplicateslide", deleteSlide = "deleteslide", hideSlide = "hideslide", arrange, moreTools = "moretools", textBox = "textbox", shape, picture, table, chart, smartArt = "smartart", wordArt = "wordart", media, link, symbol, dateTime = "datetime", slideNumber = "slidenumber", theme, colors, fonts, background, slideSize = "slidesize", headerFooter = "headerfooter", slideMaster = "slidemaster", transition, transitionOptions = "transitionoptions", transitionTiming = "transitiontiming", applyAll = "applyall", animation, animationOptions = "animationoptions", animationTiming = "animationtiming", animationPainter = "animationpainter", animationOrder = "animationorder", playStart = "playstart", playCurrent = "playcurrent", rehearse, customShows = "customshows", setupShow = "setupshow", newComment = "newcomment", showComments = "showcomments", reply, resolve, deleteComment = "deletecomment", spelling, accessibility, normal, outline, sorter, notesPage = "notespage", reading, ruler, gridlines, guides, notes, grayscale, objects, editText = "edittext", fill, line, effects, quickStyle = "quickstyle", position, altText = "alttext", crop, corrections, resetPicture = "resetpicture", replacePicture = "replacepicture", playback, editCells = "editcells", insertAbove = "insertabove", insertBelow = "insertbelow", insertLeft = "insertleft", insertRight = "insertright", deleteRows = "deleterows", deleteColumns = "deletecolumns", merge, split, tableStyle = "tablestyle", shading, tableOptions = "tableoptions", distributeRows = "distributerows", distributeColumns = "distributecolumns", chartType = "charttype", chartData = "chartdata", chartOptions = "chartoptions", find, reuseSlides = "reuseslides", icons, photoAlbum = "photoalbum", zoom, action, variants, themeEffects = "themeeffects", designIdeas = "designideas", browseTheme = "browsetheme", transitionSound = "transitionsound", previousComment = "previouscomment", nextComment = "nextcomment", compare, guidelines, textTransform = "texttransform", diagram, pictureStyle = "picturestyle", recolor, artistic, removeBackground = "removebackground", transparentColor = "transparentcolor", compress, borders, cellAlign = "cellalign", cellMargins = "cellmargins"

        var id: String { "slides.ribbon." + rawValue }
        var commands: [String] { SlideRibbon.specs[self]!.commands }
        var native: [String] { SlideRibbon.specs[self]!.native }
        var action: Action { SlideRibbon.specs[self]!.action }
        var width: Double { SlideRibbon.specs[self]!.width }
        /// The font and size fields, which grow with their text.
        var isField: Bool { if case .field = action { true } else { false } }
    }

    private struct Spec {
        let width: Double
        let commands: [String]
        let action: Action
        let native: [String]
        init(_ width: Double, _ commands: [String], _ action: Action, native: [String] = []) {
            (self.width, self.commands, self.action, self.native) = (width, commands, action, native)
        }
    }

    private static let specs: [Tool: Spec] = [
        .font: Spec(fontField, ["format.font"], .field),
        .size: Spec(sizeField, ["format.size"], .field),
        .grow: Spec(button, ["format.grow"], .run),
        .shrink: Spec(button, ["format.shrink"], .run),
        .bold: Spec(button, ["format.bold"], .run),
        .italic: Spec(button, ["format.italic"], .run),
        .underline: Spec(button, ["format.underline"], .run),
        .strike: Spec(button, ["format.strikethrough"], .run),
        .color: Spec(swatch, ["format.color"], .swatch(.text)),
        .highlight: Spec(swatch, ["format.highlight"], .swatch(.highlight)),
        .clearFormat: Spec(button, ["format.clear"], .run),
        .bullets: Spec(button, ["format.bullets"], .run),
        .numbering: Spec(button, ["format.numbering"], .run),
        .outdent: Spec(button, ["format.outdent"], .run),
        .indent: Spec(button, ["format.indent"], .run),
        .alignLeft: Spec(button, ["format.alignLeft"], .run),
        .alignCenter: Spec(button, ["format.alignCenter"], .run),
        .alignRight: Spec(button, ["format.alignRight"], .run),
        .justify: Spec(button, ["format.justify"], .run),
        .lineSpacing: Spec(menu, ["format.lineSpacing"], .menu),
        .cut: Spec(button, ["edit.cut"], .run),
        .copy: Spec(button, ["edit.copy"], .run),
        .paste: Spec(menu, ["edit.paste", "edit.pasteText"], .menu),
        .painter: Spec(menu, ["format.painter", "format.painterApply"], .menu),
        .newSlide: Spec(labelled, ["slide.new"], .gallery(.newSlide)),
        .layout: Spec(labelled, ["slide.layout"], .gallery(.slideLayout)),
        .duplicateSlide: Spec(button, ["slide.duplicate"], .run),
        .deleteSlide: Spec(button, ["slide.delete"], .run),
        .hideSlide: Spec(labelled, ["slide.hide"], .run),
        .arrange: Spec(menu, ["arrange.bringToFront", "arrange.bringForward", "arrange.sendBackward", "arrange.sendToBack", "arrange.group", "arrange.ungroup", "arrange.regroup", "arrange.rotateLeft", "arrange.rotateRight", "arrange.flipHorizontal", "arrange.flipVertical", "arrange.align", "arrange.distribute"], .menu),
        .moreTools: Spec(labelled, [], .moreTools),
        .textBox: Spec(labelled, ["insert.textBox"], .insertText),
        .shape: Spec(labelled, ["shape.insert"], .gallery(.shapes)),
        .picture: Spec(labelled, [], .importer, native: ["insert.picture"]),
        .table: Spec(labelled, ["insert.table"], .picker),
        .chart: Spec(labelled, ["insert.chart"], .form),
        .smartArt: Spec(labelled, ["insert.smartArt"], .form),
        .wordArt: Spec(labelled, ["insert.wordArt"], .form),
        .media: Spec(labelled, [], .importer, native: ["insert.audio", "insert.video"]),
        .link: Spec(labelled, ["insert.hyperlink"], .form),
        .symbol: Spec(labelled, ["insert.symbol"], .form),
        .dateTime: Spec(labelled, ["insert.dateTime"], .form),
        .slideNumber: Spec(labelled, ["insert.slideNumber"], .run),
        .theme: Spec(labelled, ["design.theme"], .gallery(.themes)),
        .colors: Spec(labelled, ["design.colors"], .gallery(.colors)),
        .fonts: Spec(labelled, ["design.fonts"], .gallery(.fonts)),
        .background: Spec(labelled, ["design.background", "design.hideBackgroundGraphics"], .menu),
        .slideSize: Spec(labelled, ["design.slideSize"], .entries),
        .headerFooter: Spec(labelled, ["design.headerFooter"], .form),
        .slideMaster: Spec(labelled, ["view.slideMaster", "view.closeMaster"], .menu),
        .transition: Spec(labelled, ["transition.set"], .gallery(.transitions)),
        .transitionOptions: Spec(labelled, ["transition.options"], .form),
        .transitionTiming: Spec(labelled, ["transition.timing"], .form),
        .applyAll: Spec(labelled, ["transition.applyAll"], .run),
        .animation: Spec(labelled, ["animation.set", "animation.add"], .gallery(.animations)),
        .animationOptions: Spec(labelled, ["animation.options"], .form),
        .animationTiming: Spec(labelled, ["animation.timing"], .form),
        .animationPainter: Spec(labelled, ["animation.painter", "animation.painterApply"], .menu),
        .animationOrder: Spec(labelled, ["animation.move"], .form),
        .playStart: Spec(labelled, [], .show),
        .playCurrent: Spec(labelled, [], .show),
        .rehearse: Spec(labelled, [], .show),
        .customShows: Spec(labelled, ["show.customShow"], .menu),
        .setupShow: Spec(labelled, ["show.setup"], .form),
        .newComment: Spec(labelled, ["comment.add"], .form),
        .showComments: Spec(labelled, [], .review, native: ["comment.list"]),
        .reply: Spec(labelled, ["comment.reply"], .form),
        .resolve: Spec(labelled, ["comment.resolve"], .form),
        .deleteComment: Spec(labelled, ["comment.delete"], .form),
        .spelling: Spec(labelled, [], .review, native: ["review.spelling"]),
        .accessibility: Spec(labelled, [], .review, native: ["review.accessibility"]),
        .normal: Spec(labelled, [], .view),
        .outline: Spec(labelled, [], .view),
        .sorter: Spec(labelled, [], .view),
        .notesPage: Spec(labelled, [], .view),
        .reading: Spec(labelled, [], .view),
        .ruler: Spec(button, [], .view),
        .gridlines: Spec(button, [], .view),
        .guides: Spec(button, [], .view),
        .notes: Spec(button, [], .view),
        .grayscale: Spec(button, [], .view),
        .objects: Spec(button, [], .view),
        .editText: Spec(labelled, [], .edit, native: ["ui.textDraft"]),
        .fill: Spec(swatch, ["shape.fill"], .swatch(.fill)),
        .line: Spec(swatch, ["shape.line"], .swatch(.line)),
        .effects: Spec(menu, ["shape.effects"], .entries),
        .quickStyle: Spec(menu, ["shape.quickStyle"], .form),
        .position: Spec(labelled, ["shape.setBounds"], .form),
        .altText: Spec(labelled, ["shape.altText"], .form),
        .crop: Spec(labelled, ["picture.crop"], .form),
        .corrections: Spec(labelled, ["picture.adjust"], .form),
        .resetPicture: Spec(labelled, ["picture.reset"], .run),
        .replacePicture: Spec(labelled, [], .importer, native: ["picture.change"]),
        .playback: Spec(labelled, ["media.options", "media.posterFrame"], .popover, native: ["media.gifPlay", "media.relink"]),
        .editCells: Spec(labelled, [], .edit, native: ["ui.table"]),
        .insertAbove: Spec(labelled, ["table.insertRowAbove"], .run),
        .insertBelow: Spec(labelled, ["table.insertRowBelow"], .run),
        .insertLeft: Spec(labelled, ["table.insertColumnLeft"], .run),
        .insertRight: Spec(labelled, ["table.insertColumnRight"], .run),
        .deleteRows: Spec(labelled, ["table.deleteRow"], .run),
        .deleteColumns: Spec(labelled, ["table.deleteColumn"], .run),
        .merge: Spec(labelled, ["table.merge"], .form),
        .split: Spec(labelled, ["table.split"], .form),
        .tableStyle: Spec(labelled, ["table.style"], .gallery(.tableStyles)),
        .shading: Spec(swatch, ["table.cellFill"], .swatch(.shading)),
        .tableOptions: Spec(labelled, ["table.options"], .form),
        .distributeRows: Spec(labelled, ["table.distributeRows"], .run),
        .distributeColumns: Spec(labelled, ["table.distributeColumns"], .run),
        .chartType: Spec(labelled, ["chart.type"], .form),
        .chartData: Spec(labelled, ["chart.data"], .form),
        .chartOptions: Spec(labelled, ["chart.options"], .form),
        .find: Spec(labelled, ["text.replace"], .find, native: ["ui.find"]),
        .reuseSlides: Spec(labelled, [], .reuse, native: ["slide.reuseList", "slide.reuse"]),
        .icons: Spec(labelled, ["insert.icon"], .gallery(.icons), native: ["ui.icons"]),
        .photoAlbum: Spec(labelled, [], .album, native: ["insert.photoAlbum"]),
        .zoom: Spec(labelled, ["insert.zoom"], .entries),
        .action: Spec(labelled, ["shape.action"], .form),
        .variants: Spec(labelled, ["design.variant"], .gallery(.variants)),
        .themeEffects: Spec(labelled, ["design.effects"], .form),
        .designIdeas: Spec(labelled, ["design.applyIdea"], .form),
        .browseTheme: Spec(labelled, [], .importer, native: ["design.browseTheme"]),
        .transitionSound: Spec(labelled, ["transition.sound"], .entries),
        .previousComment: Spec(labelled, ["comment.prev"], .run),
        .nextComment: Spec(labelled, ["comment.next"], .run),
        .compare: Spec(labelled, [], .compare, native: ["review.compare", "review.revisions", "review.accept", "review.reject", "review.endCompare"]),
        .guidelines: Spec(labelled, ["guide.add", "guide.move", "guide.delete"], .entries),
        .textTransform: Spec(labelled, ["format.textWarp"], .form),
        .diagram: Spec(labelled, ["smartArt.setNodes", "smartArt.addNode", "smartArt.removeNode", "smartArt.promote", "smartArt.demote", "smartArt.layout", "smartArt.style", "smartArt.colors", "smartArt.fromText", "smartArt.toText", "smartArt.toShapes"], .entries),
        .pictureStyle: Spec(labelled, ["picture.style"], .form),
        .recolor: Spec(labelled, ["picture.recolor"], .form),
        .artistic: Spec(labelled, ["picture.artisticEffect"], .form),
        .removeBackground: Spec(labelled, ["picture.removeBackground"], .form),
        .transparentColor: Spec(labelled, ["picture.transparentColor"], .entries),
        .compress: Spec(labelled, ["picture.compress"], .form),
        .borders: Spec(labelled, ["table.borders"], .entries),
        .cellAlign: Spec(labelled, ["table.cellAlign"], .form),
        .cellMargins: Spec(labelled, ["table.cellMargins"], .entries),
    ]

    static let tabs: [(tab: Tab, groups: [(group: Group, tools: [Tool])])] = [
        (.home, [
            (.font, [.font, .size, .grow, .shrink]),
            (.character, [.bold, .italic, .underline, .strike, .color, .highlight, .clearFormat]),
            (.paragraph, [.bullets, .numbering, .outdent, .indent, .alignLeft, .alignCenter, .alignRight, .justify, .lineSpacing]),
            (.clipboard, [.cut, .copy, .paste, .painter]),
            (.slides, [.newSlide, .layout, .duplicateSlide, .deleteSlide, .reuseSlides]),
            (.arrange, [.arrange]),
            (.editing, [.find]),
            (.tools, [.moreTools]),
        ]),
        (.insert, [
            (.insert, [.textBox, .shape, .picture, .table, .chart]),
            (.graphics, [.smartArt, .wordArt, .icons]),
            (.media, [.media, .photoAlbum]),
            (.symbols, [.link, .action, .zoom, .symbol, .dateTime, .slideNumber]),
            (.tools, [.moreTools]),
        ]),
        (.design, [
            (.themes, [.theme, .variants, .colors, .fonts, .themeEffects, .browseTheme]),
            (.customize, [.designIdeas, .background, .slideSize, .headerFooter]),
            (.master, [.slideMaster]),
            (.tools, [.moreTools]),
        ]),
        (.animate, [
            (.transition, [.transition, .transitionOptions, .transitionTiming, .transitionSound, .applyAll]),
            (.animation, [.animation, .animationOptions, .animationTiming, .animationPainter, .animationOrder]),
            (.tools, [.moreTools]),
        ]),
        (.slideShow, [
            (.start, [.playStart, .playCurrent]),
            (.setup, [.rehearse, .customShows, .setupShow]),
            (.tools, [.moreTools]),
        ]),
        (.review, [
            (.comments, [.newComment, .showComments, .previousComment, .nextComment, .reply, .resolve, .deleteComment]),
            (.proofing, [.spelling, .accessibility, .find]),
            (.compare, [.compare]),
            (.tools, [.moreTools]),
        ]),
        (.view, [
            (.views, [.normal, .outline, .sorter, .notesPage, .reading]),
            (.show, [.ruler, .gridlines, .guides, .notes, .grayscale, .objects]),
            (.guides, [.guidelines]),
            (.master, [.slideMaster]),
            (.tools, [.moreTools]),
        ]),
        (.shape, [
            (.text, [.editText, .textTransform]),
            (.style, [.fill, .line, .effects, .quickStyle]),
            (.arrange, [.arrange]),
            (.size, [.position]),
            (.diagram, [.diagram]),
            (.links, [.action]),
            (.accessibility, [.altText]),
            (.tools, [.moreTools]),
        ]),
        (.picture, [
            (.adjust, [.crop, .corrections, .recolor, .artistic, .removeBackground, .transparentColor, .resetPicture, .replacePicture]),
            (.pictureStyles, [.pictureStyle]),
            (.size, [.compress]),
            (.media, [.playback]),
            (.accessibility, [.altText]),
            (.arrange, [.arrange]),
            (.tools, [.moreTools]),
        ]),
        (.table, [
            (.cells, [.editCells]),
            (.rowsColumns, [.insertAbove, .insertBelow, .insertLeft, .insertRight, .deleteRows, .deleteColumns]),
            (.merge, [.merge, .split]),
            (.style, [.tableStyle, .shading, .borders, .tableOptions]),
            (.alignment, [.cellAlign, .cellMargins]),
            (.distribute, [.distributeRows, .distributeColumns]),
            (.tools, [.moreTools]),
        ]),
        (.chart, [
            (.chart, [.chartType, .chartData, .chartOptions]),
            (.arrange, [.arrange]),
            (.accessibility, [.altText]),
            (.tools, [.moreTools]),
        ]),
    ]

    static let mainTabs: [Tab] = [.home, .insert, .design, .animate, .slideShow, .review, .view]

    static func groups(_ tab: Tab) -> [[Tool]] { tabs.first { $0.tab == tab }?.groups.map(\.tools) ?? [] }

    /// A tab's declared item widths, as OfficeRibbonFit.fit takes them.
    static func widths(_ tab: Tab) -> [[Double]] { groups(tab).map { $0.map(\.width) } }

    /// The main tabs, and the selection's context tab while there is one.
    static func tabs(context: SlideSelectionFormat.Context?) -> [Tab] { mainTabs + (context.map { [Tab($0)] } ?? []) }

    /// The tab after a selection change (Docs' Table-tab rule): a new kind of selection opens its context tab;
    /// losing it while its tab is open selects Home; otherwise the user's tab stays.
    static func nextTab(current: Tab, old: SlideSelectionFormat.Context?, new: SlideSelectionFormat.Context?) -> Tab {
        if let new, new != old { return Tab(new) }
        if current.isContext, current != new.map(Tab.init) { return .home }
        return current
    }

    /// The Aa sheet's rows per tab (each row a line of controls; More Tools is not listed here, the phone sheet appends it itself after the last row).
    static func phoneRows(_ tab: SlidesFormatTab) -> [[Tool]] {
        switch tab {
        case .text: [[.font, .size], [.bold, .italic, .underline, .strike], [.color, .highlight, .clearFormat], [.alignLeft, .alignCenter, .alignRight, .justify], [.bullets, .numbering, .outdent, .indent], [.grow, .shrink, .lineSpacing], [.editText]]
        case .shape: [[.fill], [.line], [.effects, .quickStyle], [.textTransform, .diagram], [.action, .altText]]
        case .arrange: [[.arrange], [.position]]
        case .table: [[.editCells], [.insertAbove, .insertBelow, .insertLeft, .insertRight], [.deleteRows, .deleteColumns], [.merge, .split], [.tableStyle, .shading, .tableOptions], [.borders, .cellAlign, .cellMargins], [.distributeRows, .distributeColumns]]
        case .picture: [[.crop, .corrections, .resetPicture, .replacePicture], [.pictureStyle, .recolor, .artistic], [.removeBackground, .transparentColor, .compress], [.playback], [.altText]]
        case .chart: [[.chartType, .chartData, .chartOptions]]
        case .slide: [[.newSlide, .layout], [.duplicateSlide, .hideSlide, .deleteSlide], [.reuseSlides], [.background]]
        case .design: [[.theme, .variants, .colors, .fonts], [.themeEffects, .designIdeas, .browseTheme], [.slideSize, .headerFooter]]
        case .animate: [[.transition, .transitionOptions, .transitionTiming, .applyAll], [.transitionSound], [.animation, .animationOptions, .animationTiming]]
        }
    }

    /// The phone ⋯ menu's Review items (no ribbon on a phone): Find and Replace, the review sheet on a native query
    /// (comments, spelling, accessibility) and Compare. Pinned by ribbon-cases.json `phoneMenu`. Android twin:
    /// SlideRibbon.PHONE_MENU.
    static let phoneMenu: [Tool] = [.find, .showComments, .spelling, .accessibility, .compare]

    /// The + grid (spec §4.3): the Insert tab's tiles, then More Tools.
    static let insertGrid: [Tool] = [.textBox, .shape, .picture, .table, .chart, .smartArt, .wordArt, .media, .link, .symbol, .dateTime, .slideNumber, .icons, .photoAlbum, .action, .zoom, .moreTools]

    /// Arrange ▾'s items, in order; align and distribute open their forms (they have fields).
    static let arrangeItems: [(id: String, command: String)] = [
        ("front", "arrange.bringToFront"), ("forward", "arrange.bringForward"), ("backward", "arrange.sendBackward"),
        ("back", "arrange.sendToBack"), ("group", "arrange.group"), ("ungroup", "arrange.ungroup"), ("regroup", "arrange.regroup"),
        ("rotateleft", "arrange.rotateLeft"), ("rotateright", "arrange.rotateRight"), ("fliph", "arrange.flipHorizontal"),
        ("flipv", "arrange.flipVertical"), ("align", "arrange.align"), ("distribute", "arrange.distribute"),
    ]

    /// Engine ids outside controls.json a tool may use (plan ruling 11).
    static let nativeIDs: Set<String> = [
        "insert.picture", "insert.audio", "insert.video", "picture.change", "media.relink", "media.gifPlay",
        "comment.list", "review.spelling", "review.accessibility", "ui.textDraft", "ui.table",
        "ui.find", "ui.icons", "slide.reuseList", "slide.reuse", "insert.photoAlbum", "design.browseTheme",
        "review.compare", "review.revisions", "review.accept", "review.reject", "review.endCompare",
    ]

    /// A state control's state: the toggles and the alignment buttons; nil for anything else.
    static func isOn(_ tool: Tool, _ format: SlideSelectionFormat) -> Bool? {
        switch tool {
        case .bold: format.bold
        case .italic: format.italic
        case .underline: format.underline
        case .strike: format.strike
        case .bullets: format.bullets
        case .numbering: format.numbering
        case .alignLeft: format.align == .left
        case .alignCenter: format.align == .center
        case .alignRight: format.align == .right
        case .justify: format.align == .justify
        default: nil
        }
    }

    /// A `.run` tool's params: the toggles send the state they set, so a repeated tap can't flip twice.
    static func params(_ tool: Tool, _ format: SlideSelectionFormat) -> [String: DeckValue] {
        switch tool {
        case .bold, .italic, .underline, .strike, .bullets, .numbering: ["on": .bool(!(isOn(tool, format) ?? false))]
        default: [:]
        }
    }

    /// A tool with catalog commands is enabled while any of them is; a native or UI tool while the model isn't busy.
    static func enabled(_ tool: Tool, busy: Bool, command: (String) -> Bool) -> Bool {
        tool.commands.isEmpty ? !busy : tool.commands.contains(where: command)
    }

    /// The catalog group More Tools opens on, from a ribbon tab; a video or audio selection (`kind == .media`)
    /// opens the catalog's Media group from the Picture tab.
    static func moreToolsGroup(_ tab: Tab, kind: SlideSelectionFormat.Kind? = nil) -> String {
        if kind == .media, tab == .picture { return "Media" }
        return switch tab {
        case .home: "Text"
        case .insert: "Insert"
        case .design: "Design"
        case .animate: "Transitions"
        case .slideShow: "Slide show" // l10n-ok: catalog group id (More Tools' scroll target)
        case .review: "Review"
        case .view: "Masters"
        case .shape: "Fill and line" // l10n-ok: catalog group id (More Tools' scroll target)
        case .picture: "Pictures"
        case .table: "Table"
        case .chart: "Chart"
        }
    }

    /// The catalog group More Tools opens on, from an Aa tab.
    static func moreToolsGroup(_ tab: SlidesFormatTab, kind: SlideSelectionFormat.Kind? = nil) -> String {
        if kind == .media, tab == .picture { return "Media" }
        return switch tab {
        case .text: "Text"
        case .shape: "Fill and line" // l10n-ok: catalog group id (More Tools' scroll target)
        case .arrange: "Arrange"
        case .table: "Table"
        case .picture: "Pictures"
        case .chart: "Chart"
        case .slide: "Slides"
        case .design: "Design"
        case .animate: "Transitions"
        }
    }
}
