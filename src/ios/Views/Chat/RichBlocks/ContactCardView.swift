import SwiftUI
import UIKit

/// Inline ```contact card. Contract: src/shared/blocks/contact/README.md.
final class ContactAttachment: HostedCardAttachment {
    let block: ContactBlock

    init(block: ContactBlock) {
        self.block = block
        super.init(language: ContactBlockRenderer.language,
                   cardHeight: ContactCardModel.cardHeight(for: block, stacked: ContactCardModel.stacksButtons(block)))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func makeContent(container: CardContainerView) -> AnyView {
        AnyView(ContactCardView(block: block, actions: cardActions()))
    }
}

enum ContactBlockRenderer: RichBlockRenderer {
    static let language = ContactBlock.language
    static let maxBytes = ContactBlock.maxBytes
    static func makeAttachment(body: String, context: RichBlockContext) -> HostedCardAttachment? {
        ContactBlock.parse(body).map(ContactAttachment.init(block:))
    }
}

/// One button on the contact card, in contract order.
enum ContactButton: Equatable { case call, email, directions, website }

/// Display logic of the contact card, kept free of views so it can be tested (Android: ContactCardModel).
enum ContactCardModel {
    /// Buttons with the URL each opens; only those whose data exists.
    static func buttons(_ block: ContactBlock) -> [(button: ContactButton, url: URL)] {
        [(ContactButton.call, block.dialURL), (.email, block.mailtoURL), (.directions, block.mapsURL), (.website, block.url)]
            .compactMap { b, url -> (button: ContactButton, url: URL)? in url.map { (button: b, url: $0) } }
    }

    /// 12 vertical padding + 44 header, address 36 (two lines), hours 18, the buttons + error 16.
    static func cardHeight(for block: ContactBlock, stacked: Bool = false) -> CGFloat {
        var h: CGFloat = 12 + 44
        if block.address != nil { h += 36 }
        if block.hours != nil { h += 18 }
        let count = buttons(block).count
        // Measured at the narrowest row the card is laid out in, so a stack that wraps more there still fits.
        if count > 0 { h += buttonsHeight(for: block, stacked: stacked, width: narrowestRowWidth) + 16 }
        return h
    }

    /// The least height of the buttons: 48 in one row, or stacked full width with a 6 gap.
    static func buttonsHeight(count: Int, stacked: Bool) -> CGFloat {
        stacked ? CGFloat(count) * SenkoControl.hitArea + CGFloat(max(count - 1, 0)) * SenkoSpace.s6 : SenkoControl.hitArea
    }

    /// The buttons' height as drawn at `width`: each stacked button is at least 48 and grows with a label that wraps
    /// (long translations, large text), so the card is made tall enough for all of them.
    static func buttonsHeight(for block: ContactBlock, stacked: Bool, width: CGFloat = referenceRowWidth) -> CGFloat {
        let items = buttons(block)
        guard !items.isEmpty else { return 0 }
        guard stacked else { return SenkoControl.hitArea }
        let heights = items.map { buttonHeight($0.button, width: width) }
        return heights.reduce(0, +) + CGFloat(items.count - 1) * SenkoSpace.s6
    }

    /// A stacked button at `width`: the 48 touch height, or its wrapped label's height when that is taller. Measured by
    /// laying out the button itself at the size the app draws text at, so the card's height is what is drawn.
    static func buttonHeight(_ button: ContactButton, width: CGFloat) -> CGFloat {
        guard Thread.isMainThread else { return labelHeight(button, width: width) }
        return MainActor.assumeIsolated {
            let category = SenkoType.appSizeCategory?() ?? UITraitCollection.current.preferredContentSizeCategory
            let view = ContactActionButton(button: button, stacked: true, action: {})
                .environment(\.dynamicTypeSize, DynamicTypeSize(category) ?? .large)
            let drawn = UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: 4000)).height
            return max(SenkoControl.hitArea, ceil(drawn))
        }
    }

    /// Off the main thread: the wrapped label's text height (the dense compact capsule pads its sides 12 each, then the
    /// icon and a 6 gap, and pads above and below a wrapped label).
    private static func labelHeight(_ button: ContactButton, width: CGFloat) -> CGFloat {
        let font = SenkoType.caption.uiFont(emphasis: true)
        let icon = UIImage(systemName: symbol(button), withConfiguration: UIImage.SymbolConfiguration(font: font))?
            .size.width ?? font.pointSize
        let room = max(1, width - SenkoSpace.s12 * 2 - SenkoSpace.s6 - ceil(icon))
        let text = (label(button) as NSString).boundingRect(
            with: CGSize(width: room, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil)
        return max(SenkoControl.hitArea, ceil(text.height) + SenkoControl.Action.paddingVertical * 2)
    }

    /// The card's inner width the row is measured against: the button row on the Duo outer display (326). Hosted
    /// cards keep a fixed height, so the choice is made when the card is made, not from the width it lands in.
    static let referenceRowWidth: CGFloat = 326

    /// The narrowest row the card is laid out in: a 320 pt window (iPad Slide Over, the narrow Split View column) less
    /// the chat's insets around the card's row, which take 140 of the Duo outer display's 466.
    static let narrowestRowWidth: CGFloat = 180

    /// One row while every label fits whole, at its own size, in its equal share; otherwise (four buttons, long
    /// translations, large text) stacked full width in the same order, so no label breaks or shrinks. As Android's
    /// contact card.
    static func stacksButtons(_ block: ContactBlock) -> Bool {
        let count = buttons(block).count
        guard count > 1 else { return false }
        let font = SenkoType.caption.uiFont(emphasis: true)
        // Each button's need: its label at 1.0, the 6 gap, and its icon as drawn (the SF Symbol at the label's font,
        // which is how the dense label draws it), inside the dense compact capsule's 12 each side.
        let widest = buttons(block).map { item -> CGFloat in
            let title = (label(item.button) as NSString).size(withAttributes: [.font: font]).width
            let icon = UIImage(systemName: symbol(item.button), withConfiguration: UIImage.SymbolConfiguration(font: font))?
                .size.width ?? font.pointSize
            return ceil(title) + SenkoSpace.s6 + ceil(icon) + SenkoSpace.s12 * 2
        }.max() ?? 0
        let share = (referenceRowWidth - SenkoSpace.s6 * CGFloat(count - 1)) / CGFloat(count)
        return widest > share
    }

    static func label(_ button: ContactButton) -> String {
        switch button {
        case .call: return AppLocalized("Call")
        case .email: return AppLocalized("Email")
        case .directions: return AppLocalized("Directions")
        case .website: return AppLocalized("Website")
        }
    }

    static func symbol(_ button: ContactButton) -> String {
        switch button {
        case .call: return "phone.fill"
        case .email: return "envelope.fill"
        case .directions: return "arrow.triangle.turn.up.right.diamond.fill" // direction: absolute (road-sign/Maps directions glyph, same in RTL locales)
        case .website: return "safari"
        }
    }
}

struct ContactCardView: View {
    let block: ContactBlock
    @ObservedObject var actions: RichCardActions

    var body: some View {
        let buttons = ContactCardModel.buttons(block)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: block.kind == .person ? "person.crop.circle.fill" : "mappin.circle.fill")
                    .senkoIcon(SenkoIconSize.large).foregroundStyle(SenkoColor.secondary)
                VStack(alignment: .leading, spacing: 0) {
                    Text(block.name).senkoType(.body, emphasis: true).lineLimit(1)
                    if let subtitle = block.subtitle {
                        Text(subtitle).senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(height: 44)
            .accessibilityElement(children: .combine)
            if let address = block.address {
                Text(address).senkoType(.footnote).lineLimit(2).frame(height: 36, alignment: .topLeading)
            }
            if let hours = block.hours {
                Text(hours).senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(1).frame(height: 18)
            }
            if !buttons.isEmpty {
                ContactActionStack(block: block, actions: actions, stacked: ContactCardModel.stacksButtons(block))
                CardErrorLine(text: actions.lastError).lineLimit(1).frame(height: 16, alignment: .leading)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .chatRichCardSurface()
    }
}

/// The contact card's buttons, in contract order: equal shares in a row, every label whole at its own size; when one
/// would not fit, the row stacks instead (`stacksButtons`), and a stacked label wraps rather than truncate. Each button
/// is at least 48 and grows with its label; the card's height (`cardHeight`) is measured the same way, so none is
/// clipped and none overlaps.
struct ContactActionStack: View {
    let block: ContactBlock
    @ObservedObject var actions: RichCardActions
    let stacked: Bool

    var body: some View {
        let buttons = ContactCardModel.buttons(block)
        let layout = stacked ? AnyLayout(VStackLayout(spacing: SenkoSpace.s6)) : AnyLayout(HStackLayout(spacing: SenkoSpace.s6))
        layout {
            ForEach(buttons.indices, id: \.self) { i in
                let item = buttons[i]
                ContactActionButton(button: item.button, stacked: stacked) {
                    Task { _ = await actions.open(item.url) }
                }
                .disabled(actions.busy)
            }
        }
        .frame(minHeight: ContactCardModel.buttonsHeight(count: buttons.count, stacked: stacked))
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A contact button: the compact dense secondary Style action whose label is one line in the row (the row only forms
/// when every label fits whole); stacked, the label wraps onto more lines rather than truncate in a row narrower than
/// the reference width.
// style: exception (Style composition: one compact dense secondary .senko action button; draws no control look of its own, only line wrapping and width)
struct ContactActionButton: View {
    let button: ContactButton
    let stacked: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(ContactCardModel.label(button), systemImage: ContactCardModel.symbol(button))
                .lineLimit(stacked ? nil : 1)
                .fixedSize(horizontal: false, vertical: stacked)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.senko(.secondary, size: .compact, dense: true))
    }
}
