import SwiftUI
import UIKit

/// Print in Docs, Sheets and Slides: the editor makes its PDF, which then waits, like everything an editor presents, for
/// the tool panel's sheet and the Document menu to go, and shows in the system's print panel. One print at a time: a tap
/// while the PDF is made, waits or is being printed does nothing.
///
/// The editor holds one, counts `isWaiting` as something it wants to present (`OfficeShellPanelGate`) and adds
/// `.officePrint` to a view that lasts.
@MainActor @Observable final class OfficePrint {
    /// Why nothing was printed.
    enum Failure {
        /// The device can't print, or can't print this PDF.
        case refused(String)
        /// The system's print panel ended with an error.
        case failed(any Error)

        var message: String {
            switch self {
            case .refused(let reason): reason
            case .failed(let error): error.localizedDescription
            }
        }
    }

    fileprivate struct Job {
        let data: Data
        let title: String
    }

    private enum State {
        case idle, making, printing
        case waiting(Job)
    }

    private var state = State.idle
    /// Shows the print panel and calls back when it has closed; tests replace it.
    @ObservationIgnored var show: @MainActor (Data, String, UIWindow?, @escaping @MainActor @Sendable ((any Error)?) -> Void) -> Void = OfficePrint.showPanel

    /// The PDF is made and its panel is to be shown.
    var isWaiting: Bool { if case .waiting = state { true } else { false } }

    /// Makes the PDF (`make` says itself why there is none), then waits to show it as `title`.
    func start(title: String, _ make: @escaping @MainActor () async -> Data?) {
        guard case .idle = state else { return }
        state = .making
        Task {
            if let data = await make() { state = .waiting(Job(data: data, title: title)) } else { state = .idle }
        }
    }

    /// The way is clear: the panel comes, over `window`.
    fileprivate func present(in window: UIWindow?, failed: @escaping @MainActor (Failure) -> Void) {
        guard case .waiting(let job) = state else { return }
        if let problem = Self.problem(job.data) {
            state = .idle
            return failed(.refused(problem))
        }
        state = .printing
        show(job.data, job.title, window) { [weak self] error in
            self?.state = .idle
            if let error { failed(.failed(error)) }
        }
    }

    /// Why the PDF can't be printed here, or nil when it can.
    static func problem(_ data: Data) -> String? {
        guard UIPrintInteractionController.isPrintingAvailable else { return AppLocalized("Printing isn't available on this device.") }
        guard UIPrintInteractionController.canPrint(data) else { return AppLocalized("The PDF can't be printed.") }
        return nil
    }

    /// The system's panel; on an iPad it points at the document's title. The PDF goes to it as bytes, so no file is left.
    private static func showPanel(_ data: Data, title: String, in window: UIWindow?, done: @escaping @MainActor @Sendable ((any Error)?) -> Void) {
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo.printInfo()
        info.jobName = title
        info.outputType = .general
        controller.printInfo = info
        controller.printingItem = data
        let closed: UIPrintInteractionController.CompletionHandler = { _, _, error in
            MainActor.assumeIsolated {
                // The panel let go of the PDF: nothing of it stays.
                UIPrintInteractionController.shared.printingItem = nil
                done(error)
            }
        }
        let shown = if let window, UIDevice.current.userInterfaceIdiom == .pad || UIDevice.current.userInterfaceIdiom == .mac {
            controller.present(from: window.officeShellTitleFrame, in: window, animated: true, completionHandler: closed)
        } else {
            controller.present(animated: true, completionHandler: closed)
        }
        if !shown {
            controller.printingItem = nil
            done(nil)
        }
    }
}

extension View {
    /// Shows what `print` has made once `ready` (the editor's gate is open).
    func officePrint(_ print: OfficePrint, ready: Bool, in window: @escaping @MainActor () -> UIWindow?,
                     failed: @escaping @MainActor (OfficePrint.Failure) -> Void) -> some View {
        onChange(of: ready && print.isWaiting, initial: true) { _, shows in
            if shows { print.present(in: window(), failed: failed) }
        }
    }
}
