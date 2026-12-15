#if DEBUG
import QuartzCore
import SwiftUI

/// The transcript alone, replaying a canned session, for `MessageListV3UITests`.
/// Reached only through the `--uitest-message-list` launch argument. The tests
/// pick the replay with `UITEST_MODE` and `UITEST_SCENARIO`.
struct MessageListTestView: View {
    @StateObject private var simulator = SessionDataSimulator()
    @State private var didStartReplay = false

    var body: some View {
        VStack(spacing: 0) {
            CollectionViewMessageListV3(
                vm: simulator.vm,
                inputFocused: false,
                maxContentWidth: 0,
                floatingBarHeight: 60,
                inputBarHeight: 50
            )
            Button {
                simulator.vm.forceScrollToBottom.send()
            } label: {
                Label {
                    Text(verbatim: "Scroll to bottom")
                } icon: {
                    Image(systemName: "arrow.down.to.line")
                }
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .tint(SenkoColor.ember)
            .background(SenkoColor.surface)
            .accessibilityIdentifier("scrollToBottomButton")
        }
        .background(SenkoColor.paper)
        // Without `.contain` this identifier would replace those of the rows.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("messageListTestView")
        // Sits outside the identified container so it keeps `fpsData`.
        .overlay(alignment: .topLeading) { FrameRateProbe(simulator: simulator) }
        .onAppear(perform: startReplayOnce)
    }

    private func startReplayOnce() {
        guard !didStartReplay else { return }
        didStartReplay = true
        let environment = ProcessInfo.processInfo.environment
        let scenario = environment["UITEST_SCENARIO"].flatMap(SessionDataSimulator.Scenario.init(rawValue:))
        simulator.loadBuiltinSample(scenario: scenario ?? .mixed)
        guard environment["UITEST_MODE"] == "stream" else {
            simulator.loadAllInstantly()
            return
        }
        simulator.charsPerTick = 50
        simulator.tickInterval = 0.02
        simulator.play()
    }
}

/// Frame-rate arithmetic: half-second windows, each giving one whole-number sample.
struct FrameRateWindow {
    static let minimumSpan: CFTimeInterval = 0.5
    /// A sample under this counts as a drop.
    static let dropThreshold = 45

    private var windowStart: CFTimeInterval?
    private var framesInWindow = 0
    private(set) var samples: [Int] = []

    /// Records a frame. Returns true when it closed a window and added a sample.
    @discardableResult
    mutating func recordFrame(at time: CFTimeInterval) -> Bool {
        guard let windowStart else {
            self.windowStart = time
            return false
        }
        framesInWindow += 1
        let elapsed = time - windowStart
        guard elapsed >= Self.minimumSpan, elapsed.isFinite else { return false }
        samples.append(Int(Double(framesInWindow) / elapsed))
        self.windowStart = time
        framesInWindow = 0
        return true
    }

    /// `FPS:<avg>/<min>/<max>/<drops>`, the format the tests parse.
    var label: String {
        let average = samples.isEmpty ? 0 : samples.reduce(0, +) / samples.count
        let drops = samples.count { $0 < Self.dropThreshold }
        return "FPS:\(average)/\(samples.min() ?? 0)/\(samples.max() ?? 0)/\(drops)"
    }
}

/// Owns the display link. The link retains this object until `stop()`.
@MainActor
private final class FrameRateMonitor: NSObject, ObservableObject {
    @Published private(set) var label = FrameRateWindow().label
    private var window = FrameRateWindow()
    private var link: CADisplayLink?

    func start() {
        stop()
        window = FrameRateWindow()
        label = window.label
        let link = CADisplayLink(target: self, selector: #selector(displayLinkFired))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func displayLinkFired(_ link: CADisplayLink) {
        if window.recordFrame(at: link.timestamp) { label = window.label }
    }
}

/// Invisible text the tests read. It observes the monitor by itself, so a sample
/// redraws this view and not the transcript being measured.
private struct FrameRateProbe: View {
    @ObservedObject var simulator: SessionDataSimulator
    @StateObject private var monitor = FrameRateMonitor()

    var body: some View {
        Text(verbatim: monitor.label)
            .foregroundStyle(.clear)
            .frame(width: 1, height: 1)
            .clipped()
            .allowsHitTesting(false)
            .accessibilityLabel(Text(verbatim: monitor.label))
            .accessibilityValue(Text(verbatim: simulator.state == .finished ? "finished" : "unfinished"))
            .accessibilityIdentifier("fpsData")
            .onAppear { monitor.start() }
            .onDisappear { monitor.stop() }
    }
}
#endif
