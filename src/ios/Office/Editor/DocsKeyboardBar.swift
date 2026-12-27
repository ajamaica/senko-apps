import UIKit

/// Docs' keyboard bar on phones (plan ruling 13), above the software keyboard while the WordCraft
/// canvas has it: B I U S and Bullets, then the shell's cluster (`OfficeKeyboardCluster`): what the rail has no room for,
/// and Hide Keyboard. Each formatting button runs the editor's command (`OfficeEditorModel.perform`), as the tool panel
/// and the ribbon do.
final class DocsKeyboardBar: UIToolbar {
    private weak var editor: OfficeEditorModel?
    private var traitButtons: [(OfficeEditorModel.Trait, UIButton)] = []
    private(set) var bulletButton: UIButton!
    /// B I U S and bullets, as one bar item.
    private(set) var formattingRow: UIStackView!
    private var formattingItem: UIBarButtonItem!
    static let rowSpacing: CGFloat = 4

    /// The rail tools the keyboard covers (`DocsKeyboardBarTools`), in the bar meanwhile.
    var dropped: [OfficeShellRail.Tool] = [] {
        didSet { if dropped != oldValue { refresh() } }
    }

    /// What the cluster's items were made for: they are a snapshot, made again when this changes.
    private struct Cluster: Equatable {
        var dropped: [OfficeShellRail.Tool]
        var canUndo: Bool
        var canRedo: Bool
    }
    private var cluster: Cluster?

    init(editor: OfficeEditorModel) {
        self.editor = editor
        // Taller than the 44 pt bar, so the floating buttons keep a gap above the keyboard.
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: 60))
        let traits: [(OfficeEditorModel.Trait, String, String, String)] = [
            (.bold, "bold", AppLocalized("Bold"), "office.editor.bold"),
            (.italic, "italic", AppLocalized("Italic"), "office.editor.italic"),
            (.underline, "underline", AppLocalized("Underline"), "office.editor.underline"),
            (.strike, "strikethrough", AppLocalized("Strikethrough"), "office.editor.strike"),
        ]
        // Buttons rather than plain bar items: the glass toolbar ignores item tints,
        // so an "on" trait needs its own filled look.
        traitButtons = traits.map { trait, symbol, label, id in
            let button = UIButton(configuration: Self.look(symbol: symbol, on: false), primaryAction: UIAction { [weak self] _ in
                self?.editor?.perform(Self.command(for: trait))
                self?.refresh()
            })
            button.accessibilityLabel = label
            button.accessibilityIdentifier = id
            return (trait, button)
        }
        bulletButton = UIButton(configuration: Self.look(symbol: "list.bullet", on: false), primaryAction: UIAction { [weak self] _ in
            self?.editor?.perform(.bullets)
            self?.refresh()
        })
        bulletButton.accessibilityLabel = AppLocalized("Bullets")
        bulletButton.accessibilityIdentifier = "office.editor.bullets"
        // One bar item for the formatting row: the glass toolbar pads every item, and with each
        // button its own item the row overflowed into a "more" menu on a phone (Hide Keyboard went there).
        let row = UIStackView(arrangedSubviews: traitButtons.map(\.1) + [bulletButton])
        row.axis = .horizontal
        row.spacing = Self.rowSpacing
        row.alignment = .center
        formattingRow = row
        formattingItem = UIBarButtonItem(customView: row)
        tintColor = UIColor(SenkoColor.ember)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// The command a trait button runs (plan ruling 8).
    static func command(for trait: OfficeEditorModel.Trait) -> OfficeCommand {
        switch trait {
        case .bold: .bold
        case .italic: .italic
        case .underline: .underline
        case .strike: .strikethrough
        }
    }

    private func symbol(for trait: OfficeEditorModel.Trait) -> String {
        switch trait {
        case .bold: "bold"
        case .italic: "italic"
        case .underline: "underline"
        case .strike: "strikethrough"
        }
    }

    /// Plain ink when off; an ember-tinted rounded fill when on.
    private static func look(symbol: String, on: Bool) -> UIButton.Configuration {
        var configuration: UIButton.Configuration = on ? .tinted() : .plain()
        configuration.image = UIImage(systemName: symbol)
        configuration.baseForegroundColor = on ? UIColor(SenkoColor.ember) : OfficeChrome.chromeInk
        configuration.baseBackgroundColor = UIColor(SenkoColor.ember)
        configuration.cornerStyle = .medium
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8)
        return configuration
    }

    private func refreshCluster(_ editor: OfficeEditorModel) {
        let commands = editor.shellCommands(close: {})
        let next = Cluster(dropped: dropped, canUndo: commands.canUndo, canRedo: commands.canRedo)
        guard cluster != next else { return }
        cluster = next
        items = [formattingItem, .flexibleSpace()] + OfficeKeyboardCluster.barButtonItems(dropped: dropped, commands: commands) {
            [weak editor] in editor?.endEditing()
        }
    }

    func refresh() {
        guard let editor else { return }
        refreshCluster(editor)
        for (trait, button) in traitButtons {
            let on = editor.traits.contains(trait)
            button.configuration = Self.look(symbol: symbol(for: trait), on: on)
            button.accessibilityValue = on ? AppLocalized("On") : AppLocalized("Off")
            button.accessibilityTraits = on ? [.button, .selected] : .button
        }
        let bullets = editor.format.list == .bullet
        bulletButton.configuration = Self.look(symbol: "list.bullet", on: bullets)
        bulletButton.accessibilityValue = bullets ? AppLocalized("On") : AppLocalized("Off")
        // Ask Senko holds the document: the bar's edits wait for the message to end.
        for (_, button) in traitButtons { button.isEnabled = editor.acceptsInput }
        bulletButton.isEnabled = editor.acceptsInput
    }
}

/// The table commands the ribbon's Table tab and the Insert panel offer (WordCraft's `table.*`),
/// with their symbols and accessibility identifiers.
enum OfficeTableCommands {
    /// Insert › Table's rows and columns (SPEC.md "Table editing" rule 7).
    static let rowRange = 1...20
    static let columnRange = 1...10

    struct Item {
        let command: OfficeEditorModel.TableCommand
        let symbol: String
        let id: String
    }

    static let inserts = [
        Item(command: .insertRowAbove, symbol: "rectangle.tophalf.inset.filled", id: "office.table.rowAbove"),
        Item(command: .insertRowBelow, symbol: "rectangle.bottomhalf.inset.filled", id: "office.table.rowBelow"),
        Item(command: .insertColumnLeft, symbol: "rectangle.lefthalf.inset.filled", id: "office.table.columnLeft"),
        Item(command: .insertColumnRight, symbol: "rectangle.righthalf.inset.filled", id: "office.table.columnRight"),
    ]

    static let deletes = [
        Item(command: .deleteRow, symbol: "rectangle.split.1x2", id: "office.table.deleteRow"),
        Item(command: .deleteColumn, symbol: "rectangle.split.2x1", id: "office.table.deleteColumn"),
        Item(command: .deleteTable, symbol: "tablecells", id: "office.table.deleteTable"),
    ]

    static func short(_ command: OfficeEditorModel.TableCommand) -> String {
        switch command {
        case .insertRowAbove: AppLocalized("Row Above")
        case .insertRowBelow: AppLocalized("Row Below")
        case .insertColumnLeft: AppLocalized("Column Left")
        case .insertColumnRight: AppLocalized("Column Right")
        default: command.title
        }
    }
}
