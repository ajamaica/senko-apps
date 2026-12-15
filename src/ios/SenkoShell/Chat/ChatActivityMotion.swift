import SwiftUI

extension EnvironmentValues {
    /// Overrides the system Reduce Motion setting for hosted tests.
    @Entry var chatMotionOverride: Bool?
}

/// The motion of activity indicators, as a function of time. Time-driven
/// rather than state-driven: a reused cell has no appearance to restart a loop
/// from, and a paused or static indicator holds no animation at all.
enum ChatActivityMotion {
    static let frameInterval: TimeInterval = 1.0 / 30

    /// A dot's lift, 0...1: an eased rise over `duration`, an eased fall over
    /// the next, each dot `stagger` behind the one before.
    static func lift(time: TimeInterval, index: Int, duration: TimeInterval, stagger: TimeInterval) -> CGFloat {
        let period = duration * 2
        guard period > 0 else { return 0 }
        var phase = (time - Double(index) * stagger).truncatingRemainder(dividingBy: period)
        if phase < 0 { phase += period }
        let linear = phase <= duration ? phase / duration : (period - phase) / duration
        return CGFloat(linear * linear * (3 - 2 * linear))
    }

    /// The shimmer's position across its loop, 0..<1.
    static func sweep(time: TimeInterval, period: TimeInterval) -> CGFloat {
        guard period > 0 else { return 0 }
        var phase = time.truncatingRemainder(dividingBy: period)
        if phase < 0 { phase += period }
        return CGFloat(phase / period)
    }
}

/// Three bobbing dots. Static at offset 0 under Reduce Motion or when not
/// `animated`: the timeline that drives them is never created.
struct BobbingDots: View {
    let duration: TimeInterval
    let stagger: TimeInterval
    var animated = true
    var diameter: CGFloat = 3
    var travel: CGFloat = 3
    var color: Color = ChatColors.tertiaryText

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.chatMotionOverride) private var motionOverride

    var body: some View {
        Group {
            if !animated || (motionOverride ?? systemReduceMotion) {
                dots(at: nil)
            } else {
                TimelineView(.animation(minimumInterval: ChatActivityMotion.frameInterval)) { context in
                    dots(at: context.date.timeIntervalSinceReferenceDate)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func dots(at time: TimeInterval?) -> some View {
        HStack(spacing: diameter) {
            ForEach(0..<3, id: \.self) { index in
                let lift = time.map {
                    ChatActivityMotion.lift(time: $0, index: index, duration: duration, stagger: stagger)
                } ?? 0
                Circle()
                    .fill(color)
                    .frame(width: diameter, height: diameter)
                    .offset(y: -travel * lift)
            }
        }
    }
}

/// The waiting line under an assistant turn: "{name} is working" and three
/// dots. The header above already carries the mark or custom soul icon.
struct TypingIndicator: View {
    @State private var name = AssistantSoulName.current()

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(AppLocalized("\(name) is working"))
                // style: exception (Chat content: the working line under a reply)
                .font(SenkoType.manrope(15, relativeTo: .subheadline, medium: true))
                .foregroundStyle(ChatColors.tertiaryText)
            BobbingDots(duration: 0.4, stagger: 0.15)
        }
        .accessibilityElement(children: .combine)
        .onAppear { name = AssistantSoulName.current() }
        .onReceive(NotificationCenter.default.publisher(for: .soulMdChanged).receive(on: DispatchQueue.main)) { _ in
            name = AssistantSoulName.current()
        }
    }
}

/// A diagonal white band sweeping a capsule. The gradients are built once;
/// only the offset moves (rebuilding stops per frame crashed in Core Animation).
struct CapsuleShimmer: View {
    private static let period: TimeInterval = 2.8

    private static func band(peak: Double) -> LinearGradient {
        let samples = 9
        let stops = (0..<samples).map { index -> Gradient.Stop in
            let position = Double(index) / Double(samples - 1)
            let distance = (position - 0.5) / 0.22
            return .init(color: .white.opacity(peak * exp(-distance * distance / 2)), location: position)
        }
        return LinearGradient(stops: stops, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private static let lightBand = band(peak: 0.75)
    private static let darkBand = band(peak: 0.25)

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let band = colorScheme == .dark ? Self.darkBand : Self.lightBand
        TimelineView(.animation(minimumInterval: ChatActivityMotion.frameInterval)) { context in
            let sweep = ChatActivityMotion.sweep(time: context.date.timeIntervalSinceReferenceDate, period: Self.period)
            GeometryReader { proxy in
                let width = proxy.size.width
                band.frame(width: width).offset(x: (sweep * 2 - 1) * width)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
