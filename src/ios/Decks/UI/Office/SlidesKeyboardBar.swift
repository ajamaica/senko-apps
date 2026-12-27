import SwiftUI
import UIKit

/// The keyboard bar while editing slide text (spec §4.3; ruling 13): B · I · U · S · Bullets · Numbering, then the shell's
/// cluster (`OfficeKeyboardClusterView`): the rail tools the keyboard covers and Hide Keyboard, above the software keyboard,
/// as Docs' bar (DocsKeyboardBar). Each button asks the editor to save
/// with its format; its On/Off is the selection's `format.state`. The editor leaves it out while a hardware keyboard is
/// attached. No glass (`.impeccable.md`): a `surface` bar with a `line` hairline, ink glyphs, ember when on. At large text
/// sizes the glyphs keep their size (the row must fit a phone) and a long press shows each button in the large content
/// viewer. Android twin: SlidesKeyboardBar.kt.
final class SlidesKeyboardBar: UIToolbar {
    enum Item: String, CaseIterable {
        case bold, italic, underline, strike, bullets, numbering

        var id: String { "slides.keyboard." + rawValue }

        /// The format the editor saves with (`DeckModel.saveText(_:selection:format:)`).
        var command: String {
            switch self {
            case .bold: "format.bold"
            case .italic: "format.italic"
            case .underline: "format.underline"
            case .strike: "format.strikethrough"
            case .bullets: "format.bullets"
            case .numbering: "format.numbering"
            }
        }

        var symbol: String {
            switch self {
            case .bold: "bold"
            case .italic: "italic"
            case .underline: "underline"
            case .strike: "strikethrough"
            case .bullets: "list.bullet"
            case .numbering: "list.number"
            }
        }

        /// The ribbon's words (SlidesControls), not new ones.
        var title: String {
            switch self {
            case .bold: AppLocalized("Bold")
            case .italic: AppLocalized("Italic")
            case .underline: AppLocalized("Underline")
            case .strike: AppLocalized("Strikethrough")
            case .bullets: AppLocalized("Bullets")
            case .numbering: AppLocalized("Numbering")
            }
        }

        func isOn(_ format: SlideSelectionFormat) -> Bool {
            switch self {
            case .bold: format.bold
            case .italic: format.italic
            case .underline: format.underline
            case .strike: format.strike
            case .bullets: format.bullets
            case .numbering: format.numbering
            }
        }
    }

    /// The minimum target (spec §6: 44 pt).
    static let target: CGFloat = 44
    /// The glyphs' fixed size: they don't grow with Dynamic Type, so the row fits a phone at every size.
    private static let glyph = UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)

    var onFormat: (String) -> Void = { _ in }
    var onHide: () -> Void = {}
    private(set) var buttons: [Item: UIButton] = [:]
    /// Undo, Redo or Ask Senko of the cluster.
    var onTool: (OfficeShellRail.Tool) -> Void = { _ in }
    /// The formatting row and the shell's cluster: the bar's one item.
    private var content: OfficeKeyboardBarContent!
    var clusterButtons: [UIButton] { content.cluster?.buttons ?? [] }

    override func layoutSubviews() {
        content.fit(in: self)
        super.layoutSubviews()
    }

    /// What the cluster's buttons are made for: they are a snapshot, made again when this changes.
    struct Cluster: Equatable {
        var dropped: [OfficeShellRail.Tool] = []
        var canUndo = false
        var canRedo = false

        init(dropped: [OfficeShellRail.Tool] = [], canUndo: Bool = false, canRedo: Bool = false) {
            self.dropped = dropped
            self.canUndo = canUndo
            self.canRedo = canRedo
        }

        /// Undo and Redo as the engine last allowed them, a task running or not, and only while they are in the bar: a
        /// save while typing leaves the buttons alone.
        @MainActor init(dropped: [OfficeShellRail.Tool], model: DeckModel) {
            let enabled = dropped.isEmpty ? [] : model.enabledCommands
            self.init(dropped: dropped, canUndo: dropped.contains(.undo) && enabled.contains("edit.undo"),
                      canRedo: dropped.contains(.redo) && enabled.contains("edit.redo"))
        }
    }
    var cluster = Cluster() {
        didSet { if cluster != oldValue { refreshCluster() } }
    }
    /// The state the buttons show (each item's On, and enabled); nil before the first refresh.
    private var shown: ([Bool], Bool)?

    init() {
        // Taller than the 44-pt bar, so the buttons keep a gap above the keyboard (Docs' bar).
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: 60))
        let row = UIStackView(arrangedSubviews: Item.allCases.map { item in
            let button = UIButton(configuration: Self.look(item.symbol, on: false, enabled: true), primaryAction: UIAction { [weak self] _ in
                self?.onFormat(item.command)
            })
            button.accessibilityLabel = item.title
            button.accessibilityIdentifier = item.id
            button.accessibilityValue = AppLocalized("Off")
            button.isPointerInteractionEnabled = true
            button.showsLargeContentViewer = true
            button.largeContentTitle = item.title
            button.largeContentImage = UIImage(systemName: item.symbol)
            button.scalesLargeContentImage = true
            button.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(greaterThanOrEqualToConstant: Self.target),
                button.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.target),
            ])
            buttons[item] = button
            return button
        })
        content = OfficeKeyboardBarContent(row: row, target: Self.target)
        let item = UIBarButtonItem(customView: content)
        item.hidesSharedBackground = true
        items = [item]
        refreshCluster()
        tintColor = UIColor(SenkoColor.ember)
        // The in-app theme's paper, not glass: a solid surface with the line colour's hairline above the keyboard.
        let appearance = UIToolbarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = UIColor(SenkoColor.surface)
        appearance.shadowColor = UIColor(SenkoColor.line)
        standardAppearance = appearance
        compactAppearance = appearance
        scrollEdgeAppearance = appearance
        compactScrollEdgeAppearance = appearance
        addInteraction(UILargeContentViewerInteraction())
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func refreshCluster() {
        let commands = OfficeShellCommands(close: {}, undo: { [weak self] in self?.onTool(.undo) }, redo: { [weak self] in self?.onTool(.redo) },
                                           canUndo: cluster.canUndo, canRedo: cluster.canRedo, ask: { [weak self] in self?.onTool(.ask) })
        content.show(OfficeKeyboardClusterView(dropped: cluster.dropped, commands: commands) { [weak self] in self?.onHide() })
        setNeedsLayout()
    }

    /// The selection's state, and whether the buttons can run (not while the model is busy or the keyboard composes).
    func refresh(_ format: SlideSelectionFormat, enabled: Bool) {
        // The editor calls this on every SwiftUI update: a new configuration re-lays out the bar (and the keyboard's
        // accessory frame, which updates the editor again), so only a changed state touches the buttons.
        let state = (Item.allCases.map { $0.isOn(format) }, enabled)
        if let shown, shown.0 == state.0, shown.1 == state.1 { return }
        shown = state
        for (item, button) in buttons {
            let on = item.isOn(format)
            button.configuration = Self.look(item.symbol, on: on, enabled: enabled)
            button.isEnabled = enabled
            button.accessibilityValue = on ? AppLocalized("On") : AppLocalized("Off")
            // Set traits replace UIButton's own, so .notEnabled is kept here (VoiceOver reads the button dimmed while busy).
            var traits: UIAccessibilityTraits = on ? [.button, .selected] : .button
            if !enabled { traits.insert(.notEnabled) }
            button.accessibilityTraits = traits
        }
    }

    /// Plain ink when off; an ember-tinted rounded fill when on (Docs' look); the secondary ink while disabled.
    private static func look(_ symbol: String, on: Bool, enabled: Bool) -> UIButton.Configuration {
        let ink = enabled ? (on ? SenkoColor.ember : SenkoColor.ink) : SenkoColor.secondary
        var configuration: UIButton.Configuration = on ? .tinted() : .plain()
        configuration.image = UIImage(systemName: symbol)
        configuration.preferredSymbolConfigurationForImage = glyph
        configuration.baseForegroundColor = UIColor(ink)
        configuration.baseBackgroundColor = UIColor(SenkoColor.ember)
        configuration.cornerStyle = .medium
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8)
        return configuration
    }
}
