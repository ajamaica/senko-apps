import Combine
import SwiftUI

// Download UI for chat and the browser sheet (browser-automation spec §8.4
// "Downloads UI"), and the monogram site tile.

// MARK: - Live progress

/// Republishes a download's progress on the main actor (KVO on the
/// fraction, which WebKit updates off the main thread).
@MainActor
final class BrowserDownloadProgressObserver: ObservableObject {
    @Published private(set) var fraction: Double = 0
    @Published private(set) var completed: Int64 = 0
    @Published private(set) var total: Int64 = 0
    private var observation: NSKeyValueObservation?

    init(_ progress: Progress) {
        read(progress)
        observation = progress.observe(\.fractionCompleted, options: [.new]) { [weak self] p, _ in
            let fraction = p.fractionCompleted, done = p.completedUnitCount, total = p.totalUnitCount
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.update(fraction: fraction, completed: done, total: total) }
            }
        }
    }

    deinit { observation?.invalidate() }

    private func read(_ p: Progress) {
        update(fraction: p.fractionCompleted, completed: p.completedUnitCount, total: p.totalUnitCount)
    }

    private func update(fraction: Double, completed: Int64, total: Int64) {
        self.fraction = fraction.isFinite ? min(max(fraction, 0), 1) : 0
        self.completed = max(completed, 0)
        self.total = total
    }

    var text: String {
        let done = BrowserDownloadCenter.fileSize(completed)
        guard total > 0 else { return done }
        return "\(Int((fraction * 100).rounded(.down)))% · \(done) / \(BrowserDownloadCenter.fileSize(total))"
    }
}

// MARK: - Card (banner)

/// One download as a card, used by the browser sheet's banner.
struct BrowserDownloadCardRow: View {
    let entry: BrowserDownloadCenter.Entry
    var onOpen: (() -> Void)?
    var onDismiss: () -> Void

    var body: some View {
        HStack(spacing: SenkoSpace.s12) {
            BrowserDownloadStateIcon(state: entry.state)
            VStack(alignment: .leading, spacing: SenkoSpace.s4) {
                Text(entry.filename).senkoType(.body, emphasis: true).lineLimit(1).truncationMode(.middle)
                BrowserDownloadDetail(entry: entry, completedText: AppLocalized("Tap to view"))
            }
            Spacer(minLength: SenkoSpace.s4)
            if entry.isDownloading {
                SenkoIconButton("xmark.circle", label: "Cancel download") { BrowserDownloadCenter.shared.cancel(id: entry.id) }
            } else {
                SenkoIconButton("xmark", label: "Dismiss", action: onDismiss)
            }
        }
        .padding(.horizontal, SenkoSpace.s12)
        .padding(.vertical, SenkoSpace.s8)
        .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.lg, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture {
            if case .completed = entry.state { onOpen?() }
        }
        .accessibilityElement(children: .contain)
    }
}

struct BrowserDownloadStateIcon: View {
    let state: BrowserDownloadCenter.Entry.State

    var body: some View {
        Group {
            switch state {
            case .downloading: Image(systemName: "arrow.down.circle").senkoIcon(SenkoIconSize.large).foregroundStyle(SenkoColor.ember)
            case .completed: Image(systemName: "checkmark.circle.fill").senkoIcon(SenkoIconSize.large).foregroundStyle(SenkoColor.ember)
            case .failed: Image(systemName: "exclamationmark.circle.fill").senkoIcon(SenkoIconSize.large).foregroundStyle(SenkoColor.error)
            }
        }
        .frame(width: 28)
        .accessibilityHidden(true)
    }
}

/// Progress, size or failure line for an entry.
struct BrowserDownloadDetail: View {
    let entry: BrowserDownloadCenter.Entry
    var completedText: String

    var body: some View {
        switch entry.state {
        case .downloading:
            BrowserDownloadProgressLine(progress: entry.progress)
        case .completed(let size):
            Text(verbatim: "\(size) · \(completedText)").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
        case .failed(let reason):
            Text(reason).senkoType(.caption).foregroundStyle(SenkoColor.error).lineLimit(2)
        }
    }
}

private struct BrowserDownloadProgressLine: View {
    @StateObject private var observer: BrowserDownloadProgressObserver

    init(progress: Progress) {
        _observer = StateObject(wrappedValue: BrowserDownloadProgressObserver(progress))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s4) {
            Text(observer.text).senkoType(.caption).monospacedDigit().foregroundStyle(SenkoColor.secondary)
            if observer.total > 0 {
                SenkoProgressBar(value: observer.fraction)
            } else {
                SenkoProgressBar()
            }
        }
    }
}

// MARK: - Floating button (chat)

/// The chat's way to its downloads while the session has any: a `SenkoCircleButton` with the filled `SenkoBadge` count
/// on the circle's corner, counting what needs attention. The circle pulses while downloading (not under Reduce
/// Motion). It draws nothing of its own; it decides when the Style button shows and what its badge says.
// style: exception (Style composition: composes SenkoCircleButton and SenkoBadge(count:); draws no control look of its own)
struct BrowserDownloadFloatingButton: View {
    let sessionId: String
    var action: () -> Void
    @ObservedObject private var center = BrowserDownloadCenter.shared
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let entries = center.downloads(for: sessionId)
        let badge = center.badgeCount(for: sessionId)
        let active = entries.contains(where: \.isDownloading)
        if !sessionId.isEmpty, !entries.isEmpty {
            SenkoCircleButton("arrow.down.circle", label: "Downloads", action: action)
                .scaleEffect(active && pulse && !reduceMotion ? 1.08 : 1)
                .overlay(alignment: .topTrailing) {
                    if badge > 0 {
                        // On the 40 pt circle's corner as before: the circle sits 4 inside the 48 target, the badge 6 past it.
                        SenkoBadge(count: badge)
                            .readingOffset(x: SenkoSpace.s2)
                            .offset(y: -SenkoSpace.s2)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityValue(badge > 0 ? Text("\(badge) new") : Text(""))
                .onAppear { pulse = active }
                .onChange(of: active) { _, now in pulse = now }
                // Off under Reduce Motion.
                // style: exception (Motion: the button pulses in a loop while downloads run; 0.8 s is the loop's half-period)
                .animation(active && !reduceMotion ? .easeInOut(duration: 0.8).repeatForever(autoreverses: true) : .default, value: pulse)
        }
    }
}

// MARK: - Panel (chat)

/// Every download of the session, newest first. Appearing marks them seen.
struct BrowserDownloadPanelSheet: View {
    let sessionId: String
    var onLocate: (String) -> Void
    @ObservedObject private var center = BrowserDownloadCenter.shared
    @Environment(\.dismiss) private var dismiss

    private var entries: [BrowserDownloadCenter.Entry] {
        center.downloads(for: sessionId).sorted { $0.startedAt > $1.startedAt }
    }

    var body: some View {
        NavigationStack {
            Group {
                if entries.isEmpty {
                    SenkoSectionEmpty("No downloads", systemImage: "arrow.down.circle")
                        .frame(maxHeight: .infinity)
                } else {
                    List {
                        ForEach(entries) { entry in
                            row(entry)
                                .listRowBackground(SenkoColor.surface)
                                .swipeActions {
                                    if !entry.isDownloading {
                                        Button(role: .destructive) { center.dismiss(id: entry.id) } label: {
                                            Label("Clear", systemImage: "trash")
                                        }
                                    }
                                }
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .background(SenkoColor.paper)
            .senkoNavigationTitle(Text("Downloads"))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { center.clearFinished(for: sessionId) } label: { Label("Clear", systemImage: "trash") }
                        .labelStyle(.titleAndIcon)
                        .disabled(!entries.contains { !$0.isDownloading })
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Close", systemImage: "xmark") }
                        .labelStyle(.titleAndIcon)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .tint(SenkoColor.ember)
        .onAppear { center.markAllSeen(for: sessionId) }
    }

    @ViewBuilder
    private func row(_ entry: BrowserDownloadCenter.Entry) -> some View {
        HStack(spacing: SenkoSpace.s12) {
            BrowserDownloadStateIcon(state: entry.state)
            VStack(alignment: .leading, spacing: SenkoSpace.s4) {
                Text(entry.filename).senkoType(.body, emphasis: true).lineLimit(1).truncationMode(.middle)
                BrowserDownloadDetail(entry: entry, completedText: AppLocalized("Show in Files"))
            }
            Spacer(minLength: SenkoSpace.s4)
            switch entry.state {
            case .downloading:
                SenkoIconButton("xmark.circle", label: "Cancel download") { center.cancel(id: entry.id) }
            case .completed:
                Image(systemName: "chevron.forward").senkoIcon(SenkoIconSize.inline)
                    .foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
            case .failed:
                SenkoIconButton("trash", label: "Remove") { center.dismiss(id: entry.id) }
            }
        }
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        .onTapGesture {
            if case .completed = entry.state { onLocate(entry.filename) }
        }
    }
}

// MARK: - Site tile

/// A rounded monogram tile for a site. The colour comes from a stable hash
/// of the domain over ten fixed hues, so a site always looks the same.
struct BrowserSiteTile: View {
    let domain: String
    var size: CGFloat = 40

    static let hues: [Double] = [0.02, 0.08, 0.13, 0.30, 0.42, 0.50, 0.58, 0.66, 0.76, 0.88]

    /// FNV-1a over the UTF-8 bytes (stable across launches, unlike `hashValue`).
    static func hueIndex(for domain: String) -> Int {
        var hash: UInt32 = 2_166_136_261
        for byte in domain.lowercased().utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 16_777_619
        }
        return Int(hash % UInt32(hues.count))
    }

    static func monogram(for domain: String) -> String {
        var host = domain.lowercased()
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host.first(where: { $0.isLetter || $0.isNumber }).map { String($0).uppercased() } ?? "•"
    }

    var body: some View {
        let hue = Self.hues[Self.hueIndex(for: domain)]
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            // style: exception (Document and canvas content: the site's letter tile stands in for its favicon, coloured from the site's domain)
            .fill(Color(hue: hue, saturation: 0.45, brightness: 0.78))
            .frame(width: size, height: size)
            .overlay {
                Text(verbatim: Self.monogram(for: domain))
                    // style: exception (Document and canvas content: the site's letter, sized to its tile like an app icon)
                    .font(.system(size: size * 0.46, weight: .semibold, design: .rounded))
                    // style: exception (Document and canvas content: the site's letter on its own tile colour, white in both appearances)
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }
}
