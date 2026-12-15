#if DEBUG
import UIKit

@MainActor final class DebugViewInspector {
    enum TapTarget {
        case view(UIView)
        case element(NSObject, frame: CGRect)
        var screenPoint: CGPoint {
            switch self {
            case .view(let view): let rect = view.convert(view.bounds, to: nil); return CGPoint(x: rect.midX, y: rect.midY)
            case .element(_, let frame): return CGPoint(x: frame.midX, y: frame.midY)
            }
        }
    }
    enum ActionableTarget {
        case control(UIControl)
        case collectionCell(UICollectionView, IndexPath, UICollectionViewCell)
        case tableCell(UITableView, IndexPath)
        case buttonElement(NSObject)
        case activatableView(UIView)
        case coordinate(CGPoint)
        var description: String {
            switch self {
            case .control(let control): return "control:\(NSStringFromClass(type(of: control)))"
            case .collectionCell(_, let index, _): return "collectionCell:\(index.section)-\(index.item)"
            case .tableCell(_, let index): return "tableCell:\(index.section)-\(index.row)"
            case .buttonElement(let object): return "buttonElement:\(String(describing:type(of: object)))"
            case .activatableView(let view): return "activatableView:\(NSStringFromClass(type(of: view)))"
            case .coordinate: return "coordinate"
            }
        }
    }
    private final class Budget {
        var seen = Set<ObjectIdentifier>()
        var truncated = false
        let deadline = ProcessInfo.processInfo.systemUptime + 1.5
        func accept(_ object: NSObject, depth: Int) -> Bool {
            guard !truncated else { return false }
            if depth > 40 || seen.count >= 5000 || ProcessInfo.processInfo.systemUptime >= deadline { truncated = true; return false }
            return seen.insert(ObjectIdentifier(object)).inserted
        }
    }
    private var windows: [UIWindow] {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive }
            .flatMap(\.windows).filter { $0.isKeyWindow || !$0.isHidden }
    }
    private func children(_ object: NSObject) -> [NSObject] {
        var result: [NSObject] = (object as? UIView)?.subviews ?? []
        if let elements = object.accessibilityElements {
            result.append(contentsOf: elements.prefix(512).compactMap { $0 as? NSObject })
        } else {
            let count = object.accessibilityElementCount()
            if count > 0 && count != NSNotFound {
                for index in 0..<min(512, count) {
                    if let element = object.accessibilityElement(at: index) as? NSObject { result.append(element) }
                }
            }
        }
        return result
    }
    private func address(_ object: AnyObject) -> String { String(format: "%p", Int(bitPattern: Unmanaged.passUnretained(object).toOpaque())) }
    private func rect(_ value: CGRect) -> [String: Double] { ["x":value.origin.x,"y":value.origin.y,"w":value.width,"h":value.height] }
    private func identifier(_ object: NSObject) -> String? {
        if let view = object as? UIView { return view.accessibilityIdentifier }
        if let element = object as? UIAccessibilityElement { return element.accessibilityIdentifier }
        return (object as? UIAccessibilityIdentification)?.accessibilityIdentifier
    }
    private func frame(_ object: NSObject) -> CGRect { (object as? UIView)?.frame ?? object.accessibilityFrame }
    private func texts(_ object: NSObject) -> [String] {
        var values = [object.accessibilityLabel, object.accessibilityValue]
        if let label = object as? UILabel { values.append(label.text) }
        if let field = object as? UITextField { values += [field.text, field.placeholder] }
        if let text = object as? UITextView { values.append(text.text) }
        if let button = object as? UIButton { values.append(button.currentTitle) }
        return values.compactMap { $0 }
    }
    private func text(_ object: NSObject) -> String? {
        if let label = object as? UILabel { return label.text }
        if let field = object as? UITextField { return field.text }
        if let view = object as? UITextView { return view.text }
        return nil
    }
    private func row(_ object: NSObject, tree: Bool) -> [String: Any] {
        let isView = object is UIView
        var value: [String: Any] = ["type": (tree && !isView ? "AX." : "") + String(describing:type(of: object)), "address":address(object),"frame":rect(frame(object))]
        if let label = object.accessibilityLabel, !label.isEmpty { value["label"] = label }
        if let content = object.accessibilityValue, !content.isEmpty { value["value"] = content }
        if let identifier = identifier(object), !identifier.isEmpty { value["identifier"] = identifier }
        if !tree, let text = text(object), text != object.accessibilityLabel { value["text"] = text }
        if tree, !isView {
            let traits: [(UIAccessibilityTraits, String)] = [(.button,"button"),(.link,"link"),(.header,"header"),(.selected,"selected"),(.staticText,"staticText"),(.image,"image"),(.searchField,"searchField"),(.tabBar,"tabBar"),(.updatesFrequently,"updatesFrequently"),(.notEnabled,"notEnabled")]
            let names = traits.filter { object.accessibilityTraits.contains($0.0) }.map(\.1)
            if !names.isEmpty { value["traits"] = names.joined(separator:"|") }
        }
        if tree, let view = object as? UIView {
            if !view.interactions.isEmpty {
                value["interactions"] = view.interactions.map { interaction in
                    let name = NSStringFromClass(type(of: interaction))
                    guard let drag = interaction as? UIDragInteraction else { return name }
                    return name + (drag.isEnabled ? "(enabled)" : "(DISABLED)")
                }
            }
            if let gestures = view.gestureRecognizers, !gestures.isEmpty {
                value["gestures"] = gestures.map { NSStringFromClass(type(of:$0)) + ($0.isEnabled ? "" : "(disabled)") }
            }
        }
        return value
    }
    private func objects(includeHiddenDescendants: Bool = false) -> [NSObject] {
        let budget = Budget(); var result: [NSObject] = []
        func walk(_ object: NSObject, _ depth: Int) {
            guard budget.accept(object, depth: depth) else { return }
            result.append(object)
            if !includeHiddenDescendants, let view = object as? UIView, view.isHidden || view.alpha <= 0.01 { return }
            for child in children(object) { if budget.truncated { break }; walk(child, depth+1) }
        }
        for window in windows { if budget.truncated { break }; walk(window,0) }
        return result
    }
    func buildTree(maxDepth: Int = 50) -> [[String: Any]] {
        let budget = Budget()
        func walk(_ object: NSObject, _ depth: Int) -> [String: Any]? {
            guard budget.accept(object,depth:depth) else { return nil }
            var value = row(object,tree:true)
            let visible = (object as? UIView).map { !$0.isHidden && $0.alpha > 0.01 } ?? true
            if visible && depth < max(0,maxDepth) {
                var descendants: [[String: Any]] = []
                for child in children(object) {
                    if budget.truncated { break }
                    if let node = walk(child,depth+1) { descendants.append(node) }
                }
                if !descendants.isEmpty { value["children"] = descendants }
            }
            if budget.truncated { value["truncated"] = true }
            return value
        }
        return windows.compactMap { budget.truncated ? nil : walk($0,0) }
    }
    func search(keyword: String, scope: String = "all") -> [[String: Any]] {
        objects().filter { object in
            var candidates: [String] = []
            if scope == "all" || scope == "type" { candidates.append(String(describing:type(of:object))) }
            if scope == "all" || scope == "identifier" { if let id = identifier(object) { candidates.append(id) } }
            if scope == "all" || scope == "text" { candidates += texts(object) }
            return candidates.contains { $0.localizedCaseInsensitiveContains(keyword) }
        }.map { row($0,tree:false) }
    }
    func findView(byAddress value: String) -> UIView? {
        objects(includeHiddenDescendants: true).first { $0 is UIView && address($0).caseInsensitiveCompare(value) == .orderedSame } as? UIView
    }
    func inspect(address value: String) -> [String: Any]? {
        guard let object = objects(includeHiddenDescendants: true).first(where: { address($0).caseInsensitiveCompare(value) == .orderedSame }) else { return nil }
        var result = row(object,tree:true)
        guard let view = object as? UIView else { return result }
        result["bounds"] = rect(view.bounds); result["alpha"] = view.alpha
        result["isHidden"] = view.isHidden; result["isUserInteractionEnabled"] = view.isUserInteractionEnabled
        result["clipsToBounds"] = view.clipsToBounds; result["cornerRadius"] = view.layer.cornerRadius
        if view.safeAreaInsets != .zero { result["safeAreaInsets"] = insets(view.safeAreaInsets) }
        if view.layer.opacity != 1 { result["layerOpacity"] = view.layer.opacity }
        if view.layer.shadowOpacity > 0 {
            result["shadow"] = ["opacity": view.layer.shadowOpacity, "radius": view.layer.shadowRadius,
                                "offset": ["w": view.layer.shadowOffset.width, "h": view.layer.shadowOffset.height]] as [String: Any]
        }
        if view.layer.mask != nil { result["hasMask"] = true }
        if view.hasAmbiguousLayout { result["hasAmbiguousLayout"] = true }
        if let color = view.backgroundColor { result["backgroundColor"] = colorDescription(color) }
        if view.layer.borderWidth > 0 {
            result["borderWidth"] = view.layer.borderWidth
            if let color = view.layer.borderColor { result["borderColor"] = colorDescription(UIColor(cgColor:color)) }
        }
        if !view.transform.isIdentity {
            let t=view.transform
            result["transform"] = ["a":t.a,"b":t.b,"c":t.c,"d":t.d,"tx":t.tx,"ty":t.ty]
        }
        if let gestures=view.gestureRecognizers,!gestures.isEmpty {
            result["gestureRecognizers"] = gestures.map { gesture -> [String:Any] in
                let states:[UIGestureRecognizer.State:String]=[.possible:"possible",.began:"began",.changed:"changed",.ended:"ended",.cancelled:"cancelled",.failed:"failed"]
                return ["type":NSStringFromClass(type(of:gesture)),"isEnabled":gesture.isEnabled,"state":states[gesture.state] ?? "unknown"]
            }
        }
        let modes: [UIView.ContentMode:String] = [.scaleToFill:"scaleToFill",.scaleAspectFit:"scaleAspectFit",.scaleAspectFill:"scaleAspectFill",.redraw:"redraw",.center:"center",.top:"top",.bottom:"bottom",.left:"left",.right:"right",.topLeft:"topLeft",.topRight:"topRight",.bottomLeft:"bottomLeft",.bottomRight:"bottomRight"]
        result["contentMode"] = modes[view.contentMode] ?? "unknown"
        result["childCount"] = view.subviews.count
        result["intrinsicContentSize"] = ["w":view.intrinsicContentSize.width,"h":view.intrinsicContentSize.height]
        if view.layoutMargins != .zero { result["layoutMargins"] = insets(view.layoutMargins) }
        if let parent = view.superview { result["superviewAddress"] = address(parent); result["superviewType"] = NSStringFromClass(type(of:parent)) }
        if let text = text(view) { result["text"] = text }
        if let label = view as? UILabel {
            result["font"] = "\(label.font.fontName) \(label.font.pointSize)"; result["textColor"] = colorDescription(label.textColor)
            result["numberOfLines"] = label.numberOfLines
            result["textAlignment"] = alignment(label.textAlignment)
            result["lineBreakMode"] = [NSLineBreakMode.byWordWrapping:"wordWrap",.byCharWrapping:"charWrap",.byClipping:"clip",.byTruncatingHead:"truncHead",.byTruncatingTail:"truncTail",.byTruncatingMiddle:"truncMiddle"][label.lineBreakMode]
        }
        if let field = view as? UITextField {
            result["placeholder"] = field.placeholder;result["keyboardType"] = Self.keyboardTypeName(field.keyboardType)
            result["isSecureTextEntry"] = field.isSecureTextEntry;result["isFirstResponder"] = field.isFirstResponder
            result["isEditing"] = field.isEditing;result["autocapitalizationType"] = field.autocapitalizationType.rawValue
            result["textContentType"] = field.textContentType?.rawValue ?? ""
        }
        if let textView=view as? UITextView {
            result["isEditable"] = textView.isEditable;result["isSelectable"] = textView.isSelectable;result["isFirstResponder"] = textView.isFirstResponder
        }
        if let button=view as? UIButton {
            result["title"] = button.currentTitle;result["isEnabled"] = button.isEnabled;result["isSelected"] = button.isSelected;result["isHighlighted"] = button.isHighlighted
        }
        if let image=view as? UIImageView {
            result["hasImage"] = image.image != nil;result["isAnimating"] = image.isAnimating
            if let value=image.image {result["imageSize"] = ["w":value.size.width,"h":value.size.height];result["imageScale"] = value.scale}
        }
        if let stack=view as? UIStackView {
            result["axis"] = stack.axis == .horizontal ? "horizontal" : "vertical";result["spacing"] = stack.spacing
            result["alignment"] = [UIStackView.Alignment.fill:"fill",.leading:"leading",.firstBaseline:"firstBaseline",.center:"center",.trailing:"trailing",.lastBaseline:"lastBaseline"][stack.alignment] ?? "unknown"
            result["distribution"] = [UIStackView.Distribution.fill:"fill",.fillEqually:"fillEqually",.fillProportionally:"fillProportionally",.equalSpacing:"equalSpacing",.equalCentering:"equalCentering"][stack.distribution] ?? "unknown"
        }
        if let scroll = view as? UIScrollView {
            result["contentOffset"] = ["x":scroll.contentOffset.x,"y":scroll.contentOffset.y];result["contentSize"] = ["w":scroll.contentSize.width,"h":scroll.contentSize.height]
            result["contentInset"] = insets(scroll.contentInset);result["adjustedContentInset"] = insets(scroll.adjustedContentInset)
            result["frameLayoutGuide"] = rect(scroll.frameLayoutGuide.layoutFrame);result["contentLayoutGuide"] = rect(scroll.contentLayoutGuide.layoutFrame)
            result["isScrollEnabled"] = scroll.isScrollEnabled;result["bounces"] = scroll.bounces
            result["alwaysBounceVertical"] = scroll.alwaysBounceVertical;result["alwaysBounceHorizontal"] = scroll.alwaysBounceHorizontal
            result["isPagingEnabled"] = scroll.isPagingEnabled;result["isTracking"] = scroll.isTracking;result["isDragging"] = scroll.isDragging;result["isDecelerating"] = scroll.isDecelerating
            result["showsVerticalScrollIndicator"] = scroll.showsVerticalScrollIndicator;result["showsHorizontalScrollIndicator"] = scroll.showsHorizontalScrollIndicator
            let scrollableHeight = scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
            if scrollableHeight > 0 {
                result["scrollableHeight"] = scrollableHeight
                result["scrollProgress"] = scroll.contentOffset.y / scrollableHeight
            }
        }
        if let collection = view as? UICollectionView {
            result["numberOfSections"] = collection.numberOfSections
            result["numberOfItemsPerSection"] = (0..<collection.numberOfSections).map { collection.numberOfItems(inSection: $0) }
            result["visibleCells"] = collection.visibleCells.count
            result["indexPathsForVisibleItems"] = collection.indexPathsForVisibleItems.map { "\($0.section)-\($0.item)" }
            result["layoutType"] = String(describing:type(of:collection.collectionViewLayout))
            if let flow = collection.collectionViewLayout as? UICollectionViewFlowLayout {
                result["flowLayout"] = ["itemSize": ["w": flow.itemSize.width, "h": flow.itemSize.height],
                    "minimumInteritemSpacing": flow.minimumInteritemSpacing, "minimumLineSpacing": flow.minimumLineSpacing,
                    "scrollDirection": flow.scrollDirection == .horizontal ? "horizontal" : "vertical", "sectionInset": insets(flow.sectionInset)] as [String: Any]
            }
        }
        if let table = view as? UITableView {
            result["numberOfSections"] = table.numberOfSections
            result["numberOfRowsPerSection"] = (0..<table.numberOfSections).map { table.numberOfRows(inSection: $0) }
            result["visibleCells"] = table.visibleCells.count
            result["rowHeight"] = table.rowHeight; result["estimatedRowHeight"] = table.estimatedRowHeight
            result["style"] = table.style == .plain ? "plain" : table.style == .grouped ? "grouped" : "insetGrouped"
        }
        if !view.constraints.isEmpty {
            result["constraints"] = view.constraints.map { constraint -> [String:Any] in
                ["id":address(constraint),"description":constraint.description,"priority":constraint.priority.rawValue,"constant":constraint.constant,"isActive":constraint.isActive]
            }
        }
        return result
    }
    func highlight(address value: String, color: String = "red", duration: Double = 2.0) -> Bool {
        guard let view = findView(byAddress:value) else { return false }
        let layer = view.layer
        let previousWidth = layer.borderWidth
        let previousColor = layer.borderColor
        layer.borderWidth = SenkoBorder.strong
        layer.borderColor = (["red":UIColor.systemRed,"green":.systemGreen,"blue":.systemBlue,"yellow":.systemYellow,"orange":.systemOrange,"purple":.systemPurple,"white":.white][color.lowercased()] ?? .red).cgColor
        DispatchQueue.main.asyncAfter(deadline:.now()+min(3600,max(0,duration.isFinite ? duration : 2))) {
            layer.borderWidth = previousWidth
            layer.borderColor = previousColor
        }
        return true
    }
    func findTarget(identifier value: String) -> TapTarget? {
        objects().first(where: { identifier($0) == value }).map(target)
    }
    func findTarget(text value: String, partial: Bool, preferHittable: Bool = true) -> TapTarget? {
        let matches = objects().filter { object in texts(object).contains { partial ? $0.localizedCaseInsensitiveContains(value) : $0 == value } }
        if preferHittable, let match = matches.first(where: { object in
            guard let view = object as? UIView else { return !object.accessibilityFrame.isEmpty }
            return view.window != nil && !view.isHidden && view.alpha >= 0.01 && view.isUserInteractionEnabled && view.bounds.width >= 1 && view.bounds.height >= 1
        }) { return target(match) }
        return matches.first.map(target)
    }
    private func target(_ object: NSObject) -> TapTarget { if let view = object as? UIView { return .view(view) }; return .element(object,frame:object.accessibilityFrame) }
    func resolveActionable(_ target: TapTarget) -> ActionableTarget {
        let point = target.screenPoint
        switch target {
        case .element(let object,_):
            if object.accessibilityTraits.contains(.button) { return .buttonElement(object) }
            for window in windows.reversed() {
                if let hit = window.hitTest(window.convert(point, from: nil), with: nil) {
                    let action = resolveActionable(.view(hit))
                    if case .coordinate = action { continue }
                    return action
                }
            }
            return .coordinate(point)
        case .view(let original):
            var candidate: UIView? = original
            for _ in 0..<24 {
                guard let view = candidate else { break }
                if let control = view as? UIControl, control.isEnabled { return .control(control) }
                if let cell = view as? UICollectionViewCell {
                    var ancestor = cell.superview
                    while let current = ancestor {
                        if let collection = current as? UICollectionView, let index = collection.indexPath(for:cell) { return .collectionCell(collection,index,cell) }
                        ancestor = current.superview
                    }
                }
                if let cell = view as? UITableViewCell {
                    var ancestor = cell.superview
                    while let current = ancestor {
                        if let table = current as? UITableView, let index = table.indexPath(for:cell) { return .tableCell(table,index) }
                        ancestor = current.superview
                    }
                }
                if view.accessibilityTraits.contains(.button) { return .buttonElement(view) }
                candidate = view.superview
            }
            return original.isAccessibilityElement ? .activatableView(original) : .coordinate(point)
        }
    }
    private func colorDescription(_ color: UIColor?) -> String {
        guard let color else { return "nil" }
        var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0
        guard color.getRed(&r,green:&g,blue:&b,alpha:&a) else { return color.description }
        return String(format:"rgba(%d,%d,%d,%.2f)",Int((r*255).rounded()),Int((g*255).rounded()),Int((b*255).rounded()),Double(a))
    }
    private func insets(_ value:UIEdgeInsets)->[String:CGFloat]{["top":value.top,"left":value.left,"bottom":value.bottom,"right":value.right]}
    private func alignment(_ value: NSTextAlignment) -> String { [.left:"left",.right:"right",.center:"center",.justified:"justified",.natural:"natural"][value] ?? "unknown" }
    static func keyboardTypeName(_ type: UIKeyboardType) -> String {
        [.default:"default",.asciiCapable:"asciiCapable",.numbersAndPunctuation:"numbersAndPunctuation",.URL:"URL",.numberPad:"numberPad",.phonePad:"phonePad",.namePhonePad:"namePhonePad",.emailAddress:"emailAddress",.decimalPad:"decimalPad",.twitter:"twitter",.webSearch:"webSearch",.asciiCapableNumberPad:"asciiCapableNumberPad"][type] ?? "unknown"
    }
}
#endif
