import UIKit

/// The gutter's lightbulb inside the text view (Phase 5 fix round 2): a lane of `CodeTextView.lightbulbLane` points before
/// the line numbers while a server serves the file (`showsLightbulbLane`), and in it, on `lightbulbLine`, a 44-point
/// button placed in `layoutSubviews` — so it follows every scroll in the same pass that draws the gutter, and is hidden
/// once its line is off screen. It never covers the line numbers (they start after the lane). Spoken "Code actions for
/// line N". The text view is one accessibility element, so VoiceOver reaches the bulb as the text view's custom action
/// of that name, present only while a bulb shows (final fix wave, ruling 5); the glyph follows Dynamic Type inside the
/// lane. Android twin: code/ui/CodeLightbulb.kt (its 48 dp lane).
extension CodeTextView {
    /// The lane's width (also the button's), the minimum tap target.
    static let lightbulbLane: CGFloat = 44

    /// The button, made on first use (tests read it).
    var lightbulbButton: UIButton {
        if let made = lightbulbButtonStorage { return made }
        var look = UIButton.Configuration.plain()
        look.image = UIImage(systemName: "lightbulb.fill")
        // 13 pt at the default size, following Dynamic Type (the 44-point lane holds the largest).
        look.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .footnote)
            .applying(UIImage.SymbolConfiguration(weight: .medium))
        look.baseForegroundColor = UIColor(SenkoColor.ember)
        look.contentInsets = .zero
        let button = UIButton(configuration: look, primaryAction: UIAction { [weak self] _ in self?.onLightbulb?() })
        button.accessibilityIdentifier = "code.editor.lightbulb"
        button.isHidden = true
        addSubview(button)
        lightbulbButtonStorage = button
        return button
    }

    /// Places the button on its line in the lane (called from `layoutSubviews`, so on every scroll).
    func layoutLightbulb() {
        guard let line = lightbulbLine, showsLightbulbLane, let visible = visibleLines, visible.contains(line) else {
            lightbulbButtonStorage?.isHidden = true
            return
        }
        let button = lightbulbButton
        let height = max(44, lineHeight)
        // Content coordinates: the lane stays at the left edge however far the text scrolls sideways.
        button.frame = CGRect(x: contentOffset.x, y: y(ofLine: line) + lineHeight / 2 - height / 2, width: Self.lightbulbLane, height: height)
        button.accessibilityLabel = AppLocalized("Code actions for line \(line + 1)")
        button.isHidden = false
        bringSubviewToFront(button)
    }

    /// The bulb as VoiceOver reaches it: one custom action on the text view, named with its line, that does what the tap
    /// does; none while no bulb shows. Announced when a bulb appears.
    func updateLightbulbAccessibility() {
        guard let line = showsLightbulbLane ? lightbulbLine : nil else {
            if accessibilityCustomActions?.isEmpty == false { accessibilityCustomActions = nil }
            return
        }
        let name = AppLocalized("Code actions for line \(line + 1)")
        if accessibilityCustomActions?.map(\.name) == [name] { return }
        let appeared = accessibilityCustomActions?.isEmpty != false
        accessibilityCustomActions = [UIAccessibilityCustomAction(name: name, image: UIImage(systemName: "lightbulb.fill")) { [weak self] _ in
            guard let open = self?.onLightbulb else { return false }
            open()
            return true
        }]
        if appeared { UIAccessibility.post(notification: .layoutChanged, argument: nil) }
    }
}
