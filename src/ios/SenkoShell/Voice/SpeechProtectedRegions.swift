import SwiftUI

@MainActor
final class SpeechCapsulePlacement: ObservableObject {
    static let shared = SpeechCapsulePlacement()

    @Published private(set) var protectedRects: [String: CGRect] = [:]
    private var pending: [String: Task<Void, Never>] = [:]

    private init() {}

    func setRectDebounced(_ key: String, _ rect: CGRect?) {
        pending[key]?.cancel()
        pending[key] = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: 200_000_000) } catch { return }
            self?.pending[key] = nil
            self?.setRect(key, rect)
        }
    }

    func setRect(_ key: String, _ rect: CGRect?) {
        guard let rect else {
            if protectedRects[key] != nil { protectedRects.removeValue(forKey: key) }
            return
        }
        let window = WindowMetrics.bounds()
        let coordinates = [rect.origin.x, rect.origin.y, rect.size.width, rect.size.height]
        guard coordinates.allSatisfy(\.isFinite), rect.width >= 1, rect.height >= 1,
              rect.height <= window.height, rect.minX >= -2, rect.maxX <= window.width + 2,
              rect.maxY > 0, rect.minY < window.height + 2,
              protectedRects[key] != rect else { return }
        protectedRects[key] = rect
    }
}

struct CapsuleProtectedFrame: ViewModifier {
    let key: String

    func body(content: Content) -> some View {
        content.background {
            GeometryReader { geometry in
                let frame = geometry.frame(in: .global)
                Color.clear
                    .onAppear { SpeechCapsulePlacement.shared.setRectDebounced(key, frame) }
                    .onChange(of: frame) { updated in
                        SpeechCapsulePlacement.shared.setRectDebounced(key, updated)
                    }
            }
        }
        .onDisappear { SpeechCapsulePlacement.shared.setRectDebounced(key, nil) }
    }
}

extension View {
    func capsuleProtectedFrame(_ key: String) -> some View {
        modifier(CapsuleProtectedFrame(key: key))
    }
}
