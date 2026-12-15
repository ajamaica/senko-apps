#if DEBUG
import UIKit

@MainActor final class DebugViewOverlay {
    static let shared = DebugViewOverlay()
    enum Mode { case all, byType(String), byTypePrefix(String), byAddress(String) }
    private(set) var isEnabled = false
    private var mode = Mode.all
    private var displayLink: CADisplayLink?
    private let overlays = NSMapTable<UIView, CALayer>(keyOptions:.weakMemory,valueOptions:.strongMemory)
    private final class PendingView {
        weak var view: UIView?
        init(_ view: UIView) { self.view = view }
    }
    private var pending: [PendingView] = []
    private var matched = Set<ObjectIdentifier>()
    private var visited = Set<ObjectIdentifier>()

    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        if enabled {
            let link = CADisplayLink(target:self,selector:#selector(refresh))
            link.preferredFrameRateRange = CAFrameRateRange(minimum:10,maximum:30,preferred:30)
            link.add(to:.main,forMode:.common);displayLink=link
            refresh()
        } else {
            displayLink?.invalidate();displayLink=nil;clear()
        }
    }
    func setMode(_ newMode: Mode) { mode=newMode;clear();if isEnabled { refresh() } }
    private func clear() {
        for layer in overlays.objectEnumerator()?.allObjects as? [CALayer] ?? [] { layer.removeFromSuperlayer() }
        overlays.removeAllObjects()
        pending.removeAll(); matched.removeAll(); visited.removeAll()
    }
    @objc private func refresh() {
        guard isEnabled else { return }
        if pending.isEmpty {
            let windows=UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .filter { $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive }.flatMap(\.windows)
            pending = windows.filter { !$0.isHidden }.map(PendingView.init)
            matched.removeAll(); visited.removeAll()
        }
        let deadline=ProcessInfo.processInfo.systemUptime+0.016
        var processed = 0
        while !pending.isEmpty, processed < 5000, ProcessInfo.processInfo.systemUptime < deadline {
            processed += 1
            guard let view = pending.removeLast().view else { continue }
            guard visited.insert(ObjectIdentifier(view)).inserted, (view is UIWindow || view.window != nil), !view.isHidden, view.alpha > 0.01 else { continue }
            pending.append(contentsOf:view.subviews.map(PendingView.init))
            let type=String(describing:Swift.type(of:view))
            guard !(view is UIWindow),!type.hasPrefix("_UI"),view.bounds.width>0,view.bounds.height>0 else { continue }
            let address=String(format:"%p",Int(bitPattern:Unmanaged.passUnretained(view).toOpaque()))
            let accepts:Bool
            switch mode {
            case .all:accepts=true
            case .byType(let wanted):accepts=type==wanted
            case .byTypePrefix(let wanted):accepts=type.hasPrefix(wanted)
            case .byAddress(let wanted):accepts=address==wanted
            }
            guard accepts else { continue }
            matched.insert(ObjectIdentifier(view))
            let layer:CALayer
            if let existing=overlays.object(forKey:view){layer=existing}
            else{
                layer=CALayer();layer.zPosition=100000
                let text=CATextLayer();text.name="debug-frame-label";text.fontSize=9;text.alignmentMode = .left
                text.foregroundColor=UIColor.black.cgColor;text.contentsScale=max(1,view.traitCollection.displayScale)
                layer.addSublayer(text);view.layer.addSublayer(layer);overlays.setObject(layer,forKey:view)
            }
            var hash:UInt64=14695981039346656037
            for byte in type.utf8{hash=(hash ^ UInt64(byte)) &* 1099511628211}
            let color=UIColor(hue:CGFloat(hash%360)/360,saturation:0.65,brightness:0.95,alpha:1)
            CATransaction.begin();CATransaction.setDisableActions(true)
            layer.frame=view.bounds;layer.backgroundColor=color.withAlphaComponent(0.12).cgColor
            layer.borderColor=color.withAlphaComponent(0.85).cgColor;layer.borderWidth=SenkoBorder.regular
            if let label=layer.sublayers?.first as? CATextLayer {
                label.frame=CGRect(x:1,y:1,width:max(0,view.bounds.width-2),height:min(24,view.bounds.height))
                label.string="\(type) \(address) \(view.frame)"
                label.backgroundColor=color.withAlphaComponent(0.6).cgColor
            }
            CATransaction.commit()
        }
        guard pending.isEmpty else { return }
        for view in overlays.keyEnumerator().allObjects as? [UIView] ?? [] where !matched.contains(ObjectIdentifier(view)) || view.window == nil {
            overlays.object(forKey:view)?.removeFromSuperlayer();overlays.removeObject(forKey:view)
        }
    }
}
#endif
