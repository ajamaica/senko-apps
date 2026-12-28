import Combine
import Foundation
import SwiftUI

@MainActor
final class BackgroundInterruptionTracker: ObservableObject {
    static let shared = BackgroundInterruptionTracker()
    @Published var showBanner = false

    private let intervalKey = "enhancedBackgroundRemindInterval"
    private let countKey = "enhancedBackgroundInterruptionCount"
    private var pending = false
    private var enabledSubscription: AnyCancellable?

    private init() {}

    var remindInterval: Int {
        get { max(1, UserDefaults.standard.integer(forKey: intervalKey)) }
        set { UserDefaults.standard.set(newValue, forKey: intervalKey) }
    }

    func startObservingIfNeeded() {
        guard enabledSubscription == nil else { return }
        enabledSubscription = BackgroundKeepAliveManager.shared.$enhancedBackgroundEnabled
            .removeDuplicates()
            .sink { [weak self] enabled in
                if enabled { self?.showBanner = false }
            }
    }

    func recordInterruption() { pending = true }

    func checkOnForeground() {
        guard pending else { return }
        pending = false
        guard !BackgroundKeepAliveManager.shared.enhancedBackgroundEffective else { return }
        let count = UserDefaults.standard.integer(forKey: countKey)
        if count >= remindInterval - 1 {
            UserDefaults.standard.set(0, forKey: countKey)
            showBanner = true
        } else {
            UserDefaults.standard.set(count + 1, forKey: countKey)
        }
    }

    func dismiss() { showBanner = false }

    func remindLaterAndDismiss() {
        let interval = remindInterval
        remindInterval = interval >= 5 ? 10 : interval * 2
        UserDefaults.standard.set(0, forKey: countKey)
        showBanner = false
    }
}

struct BackgroundInterruptionNotice: View {
    @ObservedObject private var tracker = BackgroundInterruptionTracker.shared
    @State private var presentsSettings = false
    @State private var dragOffset: CGFloat = 0
    @State private var dismissArmed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if tracker.showBanner {
                // The sentence wraps in full (never truncates). The actions sit beside it only while it keeps half
                // the notice; on a phone they go under it in one row, "Enable" (the primary) trailing.
                // The title over its message, each on its own line, as before the clean-up.
                SenkoBanner(text: Text("Background Task Interrupted"),
                            message: Text("Enable enhanced background to keep tasks running"),
                            symbol: "exclamationmark.triangle.fill", floating: true, lines: .wrap, severity: .warning) {
                    Button { tracker.remindLaterAndDismiss() } label: {
                        Label("Remind me later", systemImage: "clock")
                    }
                    .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                    Button {
                        DeepLinkCoordinator.shared.pendingFocus = [
                            "enhancedBackgroundExecution": true,
                            "backgroundSpeakEnabled": true,
                            "locationTrackingEnabled": true,
                        ]
                        presentsSettings = true
                        tracker.dismiss()
                    } label: {
                        Label("Enable", systemImage: "bolt.fill")
                    }
                    .buttonStyle(.senko(.primary, size: .compact, fullWidth: false))
                }
                .senkoCard(large: true)
                .shadow(color: SenkoColor.shadow, radius: SenkoElevation.popup, y: SenkoSpace.s4)
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .offset(y: dragOffset)
                .gesture(
                    DragGesture()
                        .onChanged {
                            dragOffset = min(0, $0.translation.height)
                            let armed = DismissGesture.isArmed(translation: -$0.translation.height, surface: .small)
                            if armed, !dismissArmed { SenkoHaptics.play(.thresholdCrossed) }
                            dismissArmed = armed
                        }
                        .onEnded { value in
                            dismissArmed = false
                            // Upward is the dismiss direction.
                            if DismissGesture.shouldDismiss(translation: -value.translation.height,
                                                            velocity: -value.velocity.height, surface: .small) {
                                withSenkoAnimation(.standard, reduceMotion: reduceMotion) {
                                    dragOffset = 0
                                    tracker.dismiss()
                                }
                            } else {
                                withAnimation(reduceMotion ? nil : SenkoMotion.settle) { dragOffset = 0 }
                            }
                        }
                )
                .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                .onAppear { tracker.startObservingIfNeeded() }
                .sheet(isPresented: $presentsSettings) {
                    NavigationStack { EnhancedBackgroundSettingsView() }
                }
            }
        }
        // Not gated: under Reduce Motion the transition above is a plain fade.
        .animation(.senko(.standard), value: tracker.showBanner)
    }
}
