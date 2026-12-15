import SwiftUI
import UIKit

struct ScrollRestoringDismissWrapper<Content: View>: View {
    private weak var scrollTarget: UIScrollView?
    private let returnPosition: CGPoint?
    private let presentedContent: Content

    init(scrollView: UIScrollView?, savedOffset: CGPoint?, @ViewBuilder content: () -> Content) {
        scrollTarget = scrollView
        returnPosition = savedOffset
        presentedContent = content()
    }

    var body: some View {
        presentedContent.onDisappear {
            guard let target = scrollTarget, let position = returnPosition else { return }
            // Keep the target alive only for the pending restoration after dismissal.
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(100)) {
                target.setContentOffset(position, animated: false)
            }
        }
    }
}
