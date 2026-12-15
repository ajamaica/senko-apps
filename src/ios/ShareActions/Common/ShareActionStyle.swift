import SwiftUI
import UIKit

/// Senko's paper, ink and copper for the share sheet rows, which can't link the app's design tokens.
/// The values are `SenkoColor`'s.
enum ShareActionStyle {
    static func color(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
    static let paper = color(0xF7F3E9, 0x201E1A)
    static let surface = color(0xFFFCF6, 0x292620)
    static let ink = color(0x332F27, 0xF2EADF)
    static let secondary = color(0x756A59, 0xC0B5A6)
    static let ember = color(0xAA421D, 0xFFAB7D)
    static let onEmber = color(0xFFFCF6, 0x201E1A)
    static let line = color(0xDED5C4, 0x534A3F)
    static let error = color(0xB3261E, 0xF2B8B5)
}

/// What a row shows while it works and when it is done: a spinner or a symbol over one line of text.
struct ShareActionStatusView: View {
    enum Phase: Equatable { case working, done, failed }
    let phase: Phase
    let message: String

    var body: some View {
        VStack(spacing: 14) {
            Group {
                switch phase {
                case .working: ProgressView().controlSize(.large).tint(ShareActionStyle.ember)
                case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(ShareActionStyle.ember)
                case .failed: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(ShareActionStyle.error)
                }
            }
            .font(.system(size: 44))
            .frame(height: 52)
            .accessibilityHidden(true)
            Text(message)
                .font(.headline)
                .foregroundStyle(ShareActionStyle.ink)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ShareActionStyle.paper)
        .accessibilityElement(children: .combine)
    }
}

extension UIViewController {
    /// Fills the controller with `view`, replacing what a previous call put there.
    func showShareAction<Content: View>(_ content: Content) {
        children.forEach { child in
            child.willMove(toParent: nil)
            child.view.removeFromSuperview()
            child.removeFromParent()
        }
        let host = UIHostingController(rootView: content)
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }
}
