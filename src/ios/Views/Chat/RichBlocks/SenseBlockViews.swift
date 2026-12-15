import SwiftUI
import UIKit

// MARK: - Model

/// Fixed card geometry and display text. Contract: src/shared/blocks/sense/README.md.
enum SenseCardLayout {
    static let padding: CGFloat = 12, spacing: CGFloat = 8, headerHeight: CGFloat = 20
    /// The footer holds the 48 Style Refresh button.
    static let tileHeight: CGFloat = 56, footerHeight: CGFloat = 48
    static let maxTiles = 4

    static var bodyHeight: CGFloat { padding * 2 + headerHeight + spacing + tileHeight }
    static var cardHeight: CGFloat { bodyHeight + spacing + footerHeight }

    /// Readings shown as inline tiles: the first four present, in contract order.
    static func tiles(_ block: SenseBlock) -> [SenseReading] { Array(block.readings.prefix(maxTiles)) }
}

/// Locale-aware display of readings. Blocks are metric; altitude follows the locale.
enum SenseFormat {
    private static let feetPerMetre = 3.280839895

    static func usesFeet(locale: Locale) -> Bool { locale.measurementSystem == .us }

    static func altitude(_ metres: Double, locale: Locale = .current) -> String {
        usesFeet(locale: locale) ? "\(whole(metres * feetPerMetre, locale)) ft" : "\(whole(metres, locale)) m"
    }

    static func heading(_ deg: Int, locale: Locale = .current) -> String {
        "\(whole(Double(deg), locale))° \(SenseBlock.compassPoint(Double(deg)))"
    }

    static func pressure(_ hpa: Double, locale: Locale = .current) -> String { "\(whole(hpa, locale)) hPa" }

    static func light(_ lux: Double, locale: Locale = .current) -> String { "\(whole(lux, locale)) lx" }

    private static func whole(_ value: Double, _ locale: Locale) -> String {
        Int(value.rounded()).formatted(.number.locale(locale))
    }

    /// Localized label of an enum reading value.
    static func enumText(_ value: String) -> String {
        switch value {
        case "stationary": return AppLocalized("sense.activity.stationary")
        case "walking": return AppLocalized("sense.activity.walking")
        case "running": return AppLocalized("sense.activity.running")
        case "cycling": return AppLocalized("sense.activity.cycling")
        case "automotive": return AppLocalized("sense.activity.automotive")
        case "still": return AppLocalized("sense.motion.still")
        case "moving": return AppLocalized("sense.motion.moving")
        case "vigorous": return AppLocalized("sense.motion.vigorous")
        case "face_up": return AppLocalized("sense.orientation.face_up")
        case "face_down": return AppLocalized("sense.orientation.face_down")
        case "portrait": return AppLocalized("sense.orientation.portrait")
        case "portrait_upside_down": return AppLocalized("sense.orientation.upside_down")
        case "landscape_left", "landscape_right": return AppLocalized("sense.orientation.landscape")
        case "near": return AppLocalized("sense.proximity.near")
        case "far": return AppLocalized("sense.proximity.far")
        default: return value
        }
    }

    /// Display text of one reading; "–" when absent.
    static func text(_ block: SenseBlock, _ reading: SenseReading, locale: Locale = .current) -> String {
        switch reading {
        case .activity: return block.activity.map(enumText) ?? "–"
        case .motion: return block.motion.map(enumText) ?? "–"
        case .orientation: return block.orientation.map(enumText) ?? "–"
        case .proximity: return block.proximity.map(enumText) ?? "–"
        case .heading: return block.headingDeg.map { heading($0, locale: locale) } ?? "–"
        case .altitude: return block.altitudeM.map { altitude($0, locale: locale) } ?? "–"
        case .pressure: return block.pressureHpa.map { pressure($0, locale: locale) } ?? "–"
        case .light: return block.lightLux.map { light($0, locale: locale) } ?? "–"
        }
    }

    static func asOf(_ block: SenseBlock) -> String {
        AppLocalized("As of \(block.time.formatted(date: .omitted, time: .shortened))")
    }
}

extension SenseReading {
    var title: String {
        switch self {
        case .activity: return AppLocalized("sense.label.activity")
        case .motion: return AppLocalized("sense.label.motion")
        case .orientation: return AppLocalized("sense.label.orientation")
        case .heading: return AppLocalized("sense.label.heading")
        case .altitude: return AppLocalized("sense.label.altitude")
        case .pressure: return AppLocalized("sense.label.pressure")
        case .light: return AppLocalized("sense.label.light")
        case .proximity: return AppLocalized("sense.label.proximity")
        }
    }
}

// MARK: - Attachment

/// Inline card for ```sense fences. Fixed height.
final class SenseAttachment: HostedCardAttachment {
    let block: SenseBlock

    init(block: SenseBlock) {
        self.block = block
        super.init(language: SenseBlockRenderer.language, cardHeight: SenseCardLayout.cardHeight)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func makeContent(container: CardContainerView) -> AnyView {
        let block = block
        let actions = cardActions()
        return AnyView(SenseCardView(block: block, actions: actions) { [weak container] in
            container?.presentFullScreen(SenseFullScreenView(block: block))
        })
    }
}

enum SenseBlockRenderer: RichBlockRenderer {
    static let language = "sense"
    static let maxBytes = SenseBlock.maxBytes
    static func makeAttachment(body: String, context: RichBlockContext) -> HostedCardAttachment? {
        SenseBlock.parse(body).map(SenseAttachment.init(block:))
    }
}

// MARK: - Inline card

struct SenseCardView: View {
    let block: SenseBlock
    @ObservedObject var actions: RichCardActions
    /// Presents every reading (wired by `SenseAttachment` to a UIKit presenter).
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: SenseCardLayout.spacing) {
            // Only the body opens the full view, so a Refresh tap in the footer never does.
            VStack(alignment: .leading, spacing: SenseCardLayout.spacing) {
                HStack {
                    Label(AppLocalized("sense.title"), systemImage: "sensor.fill")
                        .senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                    Spacer()
                    Image(systemName: "arrow.up.left.and.arrow.down.right").senkoIcon(SenkoIconSize.small).foregroundStyle(SenkoColor.secondary)
                }
                .frame(height: SenseCardLayout.headerHeight)
                HStack(spacing: 8) {
                    ForEach(SenseCardLayout.tiles(block), id: \.self) { SenseTile(block: block, reading: $0) }
                }
                .frame(height: SenseCardLayout.tileHeight)
            }
            .contentShape(Rectangle())
            .onTapGesture { onOpen() }
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(AppLocalized("sense.open.hint"))
            HStack {
                if let error = actions.lastError {
                    CardErrorLine(text: error).lineLimit(1)
                } else {
                    Text(SenseFormat.asOf(block)).senkoType(.footnote).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                }
                Spacer()
                RichCardRefresh(prompt: SenseBlock.refreshPrompt, actions: actions)
            }
            .frame(height: SenseCardLayout.footerHeight)
        }
        .padding(SenseCardLayout.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .chatRichCardSurface()
    }
}

struct SenseTile: View {
    let block: SenseBlock
    let reading: SenseReading

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(reading.title).senkoType(.micro).foregroundStyle(SenkoColor.secondary).lineLimit(1)
            Text(SenseFormat.text(block, reading))
                .senkoType(.headline).monospacedDigit().lineLimit(1).senkoFit(.most)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Full screen

struct SenseFullScreenView: View {
    let block: SenseBlock

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(block.readings, id: \.self) { reading in
                        LabeledContent(reading.title, value: SenseFormat.text(block, reading))
                    }
                } footer: {
                    Text(SenseFormat.asOf(block))
                }
            }
            .navigationTitle(AppLocalized("sense.title"))
            .navigationBarTitleDisplayMode(.inline)
            .richCardDetailBar()
        }
    }
}
