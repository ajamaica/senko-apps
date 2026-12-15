import Combine
import SwiftUI
import UIKit

// MARK: - Coordinator

extension CollectionViewMessageListV3 {
    /// Owns the transcript's collection view: its state lives here, its
    /// behaviour in the `MessageListCoordinator+*.swift` extensions.
    @MainActor
    final class Coordinator: NSObject, UICollectionViewDelegate, UIScrollViewDelegate,
                             UICollectionViewDataSourcePrefetching {
        // MARK: Inputs from SwiftUI

        var openComputer: ((UUID) -> Void)?
        /// The chat's row actions; nil turns them all off.
        var actions: ChatTranscriptActions?
        /// Readable column width; 0 lets rows use the full width.
        var maxContentWidth: CGFloat = 0
        var lastInputFocused = false

        // MARK: Scroll state

        var scrollMode: ScrollMode = .autoScrolling {
            didSet { viewController?.messageListLayout?.isAutoScrollPinning = scrollMode == .autoScrolling }
        }
        /// Inside a snapshot apply / settle flush: the content-size observer stands down.
        var isFlushing = false
        /// An animated scroll to the bottom is running; growth must not write
        /// the offset mid-animation (it corrupts the interpolation).
        var isAnimatingScrollToBottom = false
        /// After a session load, keep the bottom pinned while heights settle.
        var clampAfterSessionLoad = false
        var clampDeadline: Date = .distantPast
        /// composer + floating bar + 8; compensation adds overflow on top.
        var baseBottomInset: CGFloat = 0
        /// The user message the up button last landed on (nil restarts the walk).
        var lastJumpedUserId: UUID?
        /// A settle just finished; a content shrink in the next 0.5s is clamped quietly.
        var settleJustFinished = false
        /// Numbers the settles, so only the latest one's timer clears `settleJustFinished`.
        var settleMarkGeneration = 0
        var lastLoggedOffset: CGFloat = 0
        var pendingScrollWork: DispatchWorkItem?

        // MARK: Snapshot state

        /// The messages (and lookup) the current snapshot was built from.
        var transcript = MessageListTranscript([])
        var previousSnapshotIds: [MessageListItem] = []
        /// A snapshot could not be applied (loading / suspended); apply later.
        var hasPendingSnapshot = false
        /// Assistant block counts at the last apply (first-block footer edge).
        var lastBlockCountByMessage: [UUID: Int] = [:]
        /// Footer shape per message at the last bridge update.
        var lastFooterShapeByMessage: [UUID: FooterShape] = [:]
        let seeder = MessageListHeightSeeder()
        /// Memo for the growing-message set used by cell configuration.
        var growingMemo: (key: String, ids: Set<UUID>)?
        /// Bumped per apply so `growingMemo` is never reused across snapshots.
        var streamGeneration = 0

        // MARK: Bridges and sheets

        var cellBridges: [UUID: CellStateBridgeV2] = [:]
        var bridgeSheetSubs: [UUID: AnyCancellable] = [:]
        /// Per assistant message: re-measures its footer when the footer's shape changes in place.
        var footerShapeSubs: [UUID: AnyCancellable] = [:]
        let sheetPresenter = ToolSheetPresenter()
        let compactSummaryPresenter = CompactSummaryPresenter()
        let fullErrorPresenter = FullErrorPresenter()
        var sheetOverlayHost: UIHostingController<SheetOverlayView>?

        // MARK: Streaming and observers

        var lastMessageId: UUID?
        var lastMessageSub: AnyCancellable?
        var lastMessageBlockCountSub: AnyCancellable?
        var lastSuspendedValue = false
        var suspendResumeSub: AnyCancellable?
        var lastStreamingLayoutTime: Date = .distantPast
        var pendingStreamingLayout: DispatchWorkItem?
        var thinkingToggleSub: AnyCancellable?
        var blockResizedSub: AnyCancellable?
        var attachMountSub: AnyCancellable?
        var attachmentSizeChangedSub: AnyCancellable?
        var attachmentSizeRefreshScheduled = false
        var pendingAttachmentSizeUrls: [String] = []
        /// Live content length when the app went to the background.
        var contentLengthAtBackground: Int?
        var subscriptions = Set<AnyCancellable>()
        var contentSizeObservation: NSKeyValueObservation?

        // MARK: References

        weak var viewController: MessageListViewController?
        weak var vm: AIChatViewModel?
        /// Whether this list publishes near-bottom / at-first-turn on the view model (the chat screen's list) or only
        /// keeps them here (an embedded list, so two lists on one chat don't overwrite each other's flags).
        var writesScrollFlagsToViewModel = true
        /// This list's own flags; the view model's mirror them when `writesScrollFlagsToViewModel`.
        var listNearBottom = true
        var listAtFirstTurn = false
        var dataSource: UICollectionViewDiffableDataSource<Section, MessageListItem>!

        var collectionView: UICollectionView? { viewController?.collectionView }
        var layout: MessageListLayout? { viewController?.messageListLayout }
        var listView: NoAnimationCollectionView? { collectionView as? NoAnimationCollectionView }

        // MARK: Diagnostics

        let screenshotLogger = AppLogger(category: "TurnScreenshot")
        /// Stage-by-stage screenshot trace (grep "ChatScreenshot").
        let chatScreenshotLogger = AppLogger(category: "ChatScreenshot")
        var scrollSamples = 0
        var lastScrollFlushOffset: CGFloat = 0
        var lastScrollFlush: CFTimeInterval = 0
        var decelStartTime: CFTimeInterval = 0
        var decelStartOffset: CGFloat = 0
        var decelTargetOffset: CGFloat = 0
        var decelLastFrameTime: CFTimeInterval = 0
        var decelFrameCount = 0
        var decelSlowFrameCount = 0
        /// A gap above this between decel frames counts as a dropped frame.
        let decelSlowFrameThreshold: CFTimeInterval = 0.032
        #if DEBUG
        var decelMeter: DecelFrameMeter?
        // Isolated: the meter is main-actor state.
        isolated deinit { decelMeter?.stop() }
        #endif

        // MARK: Setup

        /// Wires a freshly made controller: its collection view gets this
        /// coordinator as delegate and a diffable data source, the sheet host
        /// goes in, and the view model's publishers are bound.
        func attach(to controller: MessageListViewController, vm: AIChatViewModel) {
            viewController = controller
            self.vm = vm
            controller.loadViewIfNeeded()
            guard let cv = controller.collectionView else { return }
            cv.delegate = self
            cv.prefetchDataSource = self
            // Kept off on purpose: UIKit's prefetch self-sized offscreen cells
            // on the main thread (~44ms for one large cell); rows are sized
            // when they appear and pre-estimated meanwhile.
            cv.isPrefetchingEnabled = false
            dataSource = makeDataSource(for: cv)
            installSheetOverlay(in: controller, vm: vm)
            contentSizeObservation = cv.observe(\.contentSize, options: [.new, .old]) { [weak self] cv, change in
                MainActor.assumeIsolated {
                    self?.contentSizeChanged(cv, from: change.oldValue?.height ?? 0, to: change.newValue?.height ?? 0)
                }
            }
            bindViewModel(vm)
        }

        /// One registration per cell class; every row kind dequeues its own
        /// class so reuse never crosses kinds.
        private func makeDataSource(for cv: UICollectionView) -> UICollectionViewDiffableDataSource<Section, MessageListItem> {
            func registration<Cell: SelfSizingCell>(_: Cell.Type) -> UICollectionView.CellRegistration<Cell, MessageListItem> {
                UICollectionView.CellRegistration<Cell, MessageListItem> { [weak self] cell, indexPath, item in
                    self?.configureCell(cell, item: item, indexPath: indexPath)
                }
            }
            let whole = registration(WholeMessageCellV3.self)
            let header = registration(AssistantHeaderCellV3.self)
            let block = registration(AssistantBlockCellV3.self)
            let footer = registration(AssistantFooterCellV3.self)
            return UICollectionViewDiffableDataSource(collectionView: cv) { cv, indexPath, item in
                switch item {
                case .wholeMessage: return cv.dequeueConfiguredReusableCell(using: whole, for: indexPath, item: item)
                case .assistantHeader: return cv.dequeueConfiguredReusableCell(using: header, for: indexPath, item: item)
                case .assistantBlock: return cv.dequeueConfiguredReusableCell(using: block, for: indexPath, item: item)
                case .assistantFooter: return cv.dequeueConfiguredReusableCell(using: footer, for: indexPath, item: item)
                }
            }
        }

        /// Sheets are presented from a zero-size hosting controller outside
        /// the cells; dismissing the tool sheet flushes a deferred snapshot.
        private func installSheetOverlay(in vc: MessageListViewController, vm: AIChatViewModel) {
            guard sheetOverlayHost == nil else { return }
            let host = UIHostingController(rootView: sheetOverlay(vm: vm))
            host.view.backgroundColor = .clear
            host.view.isUserInteractionEnabled = true
            host.view.frame = .zero
            vc.addChild(host)
            vc.view.addSubview(host.view)
            host.didMove(toParent: vc)
            sheetOverlayHost = host
            sheetPresenter.onDismiss = { [weak self] in self?.flushPendingSnapshotIfNeeded(caller: "sheetDismiss") }
        }

        /// The sheets' root for `vm`; a rebind swaps it in so sheets act on the current chat.
        func sheetOverlay(vm: AIChatViewModel) -> SheetOverlayView {
            SheetOverlayView(toolPresenter: sheetPresenter, compactPresenter: compactSummaryPresenter,
                             errorPresenter: fullErrorPresenter, vm: vm)
        }
    }
}
