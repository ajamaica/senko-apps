import QuartzCore
import UIKit

/// Fades freshly streamed text in, word by word, for one on-screen text view.
///
/// Display-layer only: the animator changes nothing but `.foregroundColor`, which in TextKit 1
/// invalidates no layout, and it never parses or re-renders. Each appended range is cut into
/// reveal units (a word with the gap after it) whose start times are staggered across
/// `stagger`; every unit eases from transparent to its exact original colour over `duration`.
/// One display link drives all units and stops as soon as none remain, so an idle animator
/// costs nothing. Under Reduce Motion nothing is scheduled: text appears at full colour.
final class TextFadeAnimator {
    /// Above this many units the append simply appears (a pasted block, a history reload).
    static let maxUnits = 160
    static let stagger: CFTimeInterval = 0.10
    static let duration: CFTimeInterval = 0.45

    /// One colour run inside a unit, so text with mixed colours (links, code) is restored
    /// exactly.
    private struct ColorRun {
        let range: NSRange
        let original: UIColor?

        var faded: UIColor { original ?? .label }
    }

    private struct Unit {
        let range: NSRange
        let runs: [ColorRun]
        let start: CFTimeInterval
    }

    private let requestRedraw: () -> Void
    private let reduceMotion: () -> Bool
    private weak var storage: NSTextStorage?
    private var units: [Unit] = []
    private var displayLink: CADisplayLink?

    init(reduceMotion: @escaping () -> Bool = { UIAccessibility.isReduceMotionEnabled },
         requestRedraw: @escaping () -> Void) {
        self.reduceMotion = reduceMotion
        self.requestRedraw = requestRedraw
    }

    deinit {
        displayLink?.invalidate()
    }

    // MARK: Scheduling

    /// Starts fading in `range` of `storage`. Batches overlap rather than queue: a new append
    /// starts at once while earlier units are still easing.
    func scheduleAnimation(for range: NSRange, in storage: NSTextStorage) {
        // Reduce Motion: the append stays at its own colour, and a fade begun before the setting
        // changed is finished at once, so nothing is left part-way.
        guard !reduceMotion() else {
            cancelAll()
            return
        }
        let length = storage.length
        guard range.location >= 0, range.location < length, range.length > 0 else { return }
        let clamped = NSRange(location: range.location, length: min(range.length, length - range.location))

        if self.storage !== storage {
            cancelAll()
            self.storage = storage
        }

        // The scan stops after `maxUnits + 1` units, so a huge paste costs no full pass on main.
        let pieces = Self.revealUnits(in: storage.string as NSString, range: clamped, limit: Self.maxUnits)
        guard pieces.count <= Self.maxUnits else { return }

        let now = CACurrentMediaTime()
        let step = Self.stagger / Double(pieces.count)
        storage.beginEditing()
        for (index, piece) in pieces.enumerated() {
            let runs = Self.colorRuns(in: storage, range: piece)
            for run in runs {
                storage.addAttribute(.foregroundColor, value: run.faded.withAlphaComponent(0), range: run.range)
            }
            units.append(Unit(range: piece, runs: runs, start: now + Double(index) * step))
        }
        storage.endEditing()
        requestRedraw()
        startDisplayLinkIfNeeded()
    }

    /// Stops animating and puts every unit's original colour back at once. Called on a new
    /// message, a width change and any update that is not a plain append.
    func cancelAll() {
        stopDisplayLink()
        if let storage, !units.isEmpty {
            let length = storage.length
            storage.beginEditing()
            for unit in units where NSMaxRange(unit.range) <= length {
                Self.restore(unit, in: storage)
            }
            storage.endEditing()
            requestRedraw()
        }
        units.removeAll()
    }

    // MARK: Frames

    private func tick(_ link: CADisplayLink) {
        guard let storage else {
            stopDisplayLink()
            units.removeAll()
            return
        }
        let now = CACurrentMediaTime()
        let length = storage.length
        var remaining: [Unit] = []
        remaining.reserveCapacity(units.count)
        storage.beginEditing()
        for unit in units {
            guard NSMaxRange(unit.range) <= length else { continue }
            let progress = min(1, max(0, (now - unit.start) / Self.duration))
            if progress >= 1 {
                Self.restore(unit, in: storage)
                continue
            }
            let alpha = Self.easeOutCubic(progress)
            for run in unit.runs {
                let target = run.faded
                storage.addAttribute(.foregroundColor,
                                     value: target.withAlphaComponent(target.cgColor.alpha * alpha),
                                     range: run.range)
            }
            remaining.append(unit)
        }
        storage.endEditing()
        units = remaining
        requestRedraw()
        if units.isEmpty { stopDisplayLink() }
    }

    private func startDisplayLinkIfNeeded() {
        guard displayLink == nil, !units.isEmpty else { return }
        let link = CADisplayLink(target: WeakTarget(self), selector: #selector(WeakTarget.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 60)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    fileprivate func handleTick(_ link: CADisplayLink) { tick(link) }

    // MARK: Helpers

    static func easeOutCubic(_ t: Double) -> Double {
        let inverse = 1 - t
        return 1 - inverse * inverse * inverse
    }

    private static func restore(_ unit: Unit, in storage: NSTextStorage) {
        for run in unit.runs {
            if let original = run.original {
                storage.addAttribute(.foregroundColor, value: original, range: run.range)
            } else {
                storage.removeAttribute(.foregroundColor, range: run.range)
            }
        }
    }

    private static func colorRuns(in storage: NSTextStorage, range: NSRange) -> [ColorRun] {
        var runs: [ColorRun] = []
        storage.enumerateAttribute(.foregroundColor, in: range) { value, runRange, _ in
            runs.append(ColorRun(range: runRange, original: value as? UIColor))
        }
        return runs
    }

    /// Cuts `range` into units that cover every character: each word together with the
    /// whitespace after it, any leading whitespace joining the first unit. A range with no
    /// words is one unit. With a `limit`, the scan stops as soon as there are more than
    /// `limit` units and returns only a count-signalling prefix (`limit + 1` units).
    static func revealUnits(in text: NSString, range: NSRange, limit: Int = .max) -> [NSRange] {
        let whitespace = CharacterSet.whitespacesAndNewlines
        var starts: [Int] = []
        var inWord = false
        var index = range.location
        let end = NSMaxRange(range)
        while index < end {
            let unit = text.character(at: index)
            let isSpace = UnicodeScalar(unit).map { whitespace.contains($0) } ?? false
            if !isSpace, !inWord {
                starts.append(index)
                if starts.count > limit { break }
            }
            inWord = !isSpace
            index += 1
        }
        guard !starts.isEmpty else { return [range] }
        starts[0] = range.location
        var units: [NSRange] = []
        for (offset, start) in starts.enumerated() {
            let unitEnd = offset + 1 < starts.count ? starts[offset + 1] : end
            units.append(NSRange(location: start, length: unitEnd - start))
        }
        return units
    }
}

/// Display-link target that doesn't keep the animator alive.
private final class WeakTarget: NSObject {
    private weak var animator: TextFadeAnimator?

    init(_ animator: TextFadeAnimator) {
        self.animator = animator
    }

    @objc func tick(_ link: CADisplayLink) {
        guard let animator else {
            link.invalidate()
            return
        }
        animator.handleTick(link)
    }
}
