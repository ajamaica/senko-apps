import SwiftUI

/// A circular action: `SenkoCircleLabel` as a button, spoken as `label`.
///
/// The filled form (`filled: true`) is a bar's main action (Videos' Play/Pause): an ember disc with an `onEmber` glyph
/// and no hairline, `raised` with a 40% `ink` glyph when disabled. `progress` (0…1) draws a 4 ember ring over a 20% ember
/// track around an ember glyph on a `raised` disc (Play's preparing ring; a tap cancels). `glyphSize` sets the glyph
/// (`control`, 18, by default). Android's `filled`, `progress` and `glyphSize`.
///
/// Pressed: the filled form, and the plain one where it draws its own surface circle, shrink and dim (`senkoPress`).
/// As half of a `SenkoJoinedControl` or in iPhone Duo's side rail the plain one is an ordinary `.plain` button.
struct SenkoCircleButton: View {
    let symbol: String
    let spoken: Text
    private var ember = false
    var filled = false
    var progress: Double?
    var glyphSize: CGFloat = SenkoControl.Circle.glyph
    let action: () -> Void

    init(_ symbol: String, label: LocalizedStringKey, ember: Bool = false, action: @escaping () -> Void) {
        self.symbol = symbol; self.spoken = Text(label); self.ember = ember; self.action = action
    }

    /// The filled form (see above), spoken as `spoken` (already localized: Play's title changes with its state).
    init(_ symbol: String, spoken: Text, filled: Bool, progress: Double? = nil,
         glyphSize: CGFloat = SenkoControl.Circle.glyph, action: @escaping () -> Void) {
        self.symbol = symbol; self.spoken = spoken; self.filled = filled; self.progress = progress
        self.glyphSize = glyphSize; self.action = action
    }

    var body: some View {
        if filled || progress != nil {
            Button(action: action) { Image(systemName: symbol) }
                .buttonStyle(SenkoCircleFilledStyle(progress: progress, glyphSize: glyphSize))
                .accessibilityLabel(spoken)
        } else {
            Button(action: action) { SenkoCircleLabel(symbol: symbol, ember: ember) }
                .buttonStyle(.senkoCircle).accessibilityLabel(spoken)
        }
    }
}

/// For a button whose label is a `SenkoCircleLabel`: `.plain`, with the press pattern where the label draws its own
/// surface circle. Half of a joined control is a bare glyph on a shared surface, and a circle in the side rail is the
/// rail's glass, so there it is `.plain` alone and matches the buttons beside it.
///
/// A primitive style, because only that can hand the button on to the system's own `.plain`.
struct SenkoCircleButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SenkoCircleButtonBody(configuration: configuration)
    }
}

extension PrimitiveButtonStyle where Self == SenkoCircleButtonStyle {
    /// A circle button's press, for a button whose label is a `SenkoCircleLabel` (`SenkoCircleButtonStyle`).
    static var senkoCircle: SenkoCircleButtonStyle { SenkoCircleButtonStyle() }
}

/// A view of its own, so the surroundings are read where the button sits.
private struct SenkoCircleButtonBody: View {
    let configuration: PrimitiveButtonStyleConfiguration
    @Environment(\.isInJoinedControl) private var joined
    @Environment(\.isInSideRail) private var inSideRail

    var body: some View {
        if joined || inSideRail {
            Button(configuration).buttonStyle(.plain)
        } else {
            Button(configuration).buttonStyle(SenkoPressButtonStyle())
        }
    }
}

/// The filled form's face: the disc (or the progress ring on `raised`) in the 48 touch area.
private struct SenkoCircleFilledStyle: ButtonStyle {
    let progress: Double?
    let glyphSize: CGFloat
    @Environment(\.isEnabled) private var enabled
    @Environment(\.senkoReduceMotion) private var reduceMotion
    /// The preparing ring's stroke and its track's opacity.
    private static let ringWidth: CGFloat = 4
    private static let trackOpacity = 0.2

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: glyphSize, weight: .semibold))
            .foregroundStyle(foreground)
            .frame(width: SenkoControl.Circle.diameter, height: SenkoControl.Circle.diameter)
            .background(progress != nil || !enabled ? SenkoColor.raised : SenkoColor.ember, in: Circle())
            .overlay {
                if let progress {
                    ZStack {
                        Circle().stroke(SenkoColor.ember.opacity(Self.trackOpacity), lineWidth: Self.ringWidth)
                        Circle().trim(from: 0, to: max(0.02, progress))
                            .stroke(SenkoColor.ember, style: StrokeStyle(lineWidth: Self.ringWidth, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            // Linear on purpose: the ring is real progress, so it advances evenly.
                            .animation(reduceMotion ? nil : .linear(duration: 0.25), value: progress)
                    }
                    .padding(SenkoSpace.s2).accessibilityHidden(true)
                }
            }
            .senkoPress(configuration.isPressed)
            .frame(width: SenkoControl.hitArea, height: SenkoControl.hitArea)
            .contentShape(Rectangle())
    }

    private var foreground: Color {
        if progress != nil { return SenkoColor.ember }
        return enabled ? SenkoColor.onEmber : SenkoColor.ink.opacity(SenkoOpacity.disabled)
    }
}

/// UIKit menu and dismissal controls above arbitrary full-screen web content.
struct SenkoOverlayCircle: UIViewRepresentable {
    let symbol: String
    let label: String
    var action: (() -> Void)? = nil
    var menu: UIMenu? = nil

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        let face = UIView()
        face.isUserInteractionEnabled = false
        face.translatesAutoresizingMaskIntoConstraints = false
        face.backgroundColor = UIColor(SenkoColor.overlay)
        face.layer.cornerRadius = SenkoControl.Circle.diameter / 2
        button.insertSubview(face, at: 0)
        NSLayoutConstraint.activate([
            face.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            face.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            face.widthAnchor.constraint(equalToConstant: SenkoControl.Circle.diameter),
            face.heightAnchor.constraint(equalToConstant: SenkoControl.Circle.diameter)
        ])
        button.tintColor = UIColor(SenkoColor.onOverlay)
        if let action { button.addAction(UIAction { _ in action() }, for: .touchUpInside) }
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        button.accessibilityLabel = label
        button.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: SenkoControl.Circle.glyph)), for: .normal)
        button.menu = menu
        button.showsMenuAsPrimaryAction = menu != nil
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIButton, context: Context) -> CGSize? {
        CGSize(width: SenkoControl.hitArea, height: SenkoControl.hitArea)
    }
}
