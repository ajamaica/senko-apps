import CryptoKit
import Foundation
import UIKit
import XCTest

@testable import Senko

final class OwnedMathAttachmentTransfer: @unchecked Sendable {
    let value: MathAttachment
    var bounds: CGRect?
    var threadIsMain = true
    init(_ value: MathAttachment) { self.value = value }
}

@MainActor enum OwnedMathAttachmentObservations {
    static func rect(_ r: CGRect) -> [Double] { [r.minX, r.minY, r.width, r.height].map(Double.init) }
    static func color(_ c: UIColor?, _ traits: UITraitCollection) -> Any {
        guard let c else { return NSNull() }
        let resolved = c.resolvedColor(with: traits)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        let supported = resolved.getRed(&r, green: &g, blue: &b, alpha: &a)
        return [
            "supported": supported, "rgba": [r, g, b, a].map(Double.init),
            "components": resolved.cgColor.components?.map(Double.init) as Any? ?? NSNull(),
            "space": resolved.cgColor.colorSpace?.name.map { $0 as String } as Any? ?? NSNull(),
        ] as [String: Any]
    }
    static func image(_ value: UIImage?) -> Any {
        guard let value else { return NSNull() }
        var result: [String: Any] = [
            "size": [Double(value.size.width), Double(value.size.height)], "scale": Double(value.scale),
            "orientation": value.imageOrientation.rawValue, "renderingMode": value.renderingMode.rawValue,
            "capInsets": [
                value.capInsets.top, value.capInsets.left, value.capInsets.bottom, value.capInsets.right,
            ].map(Double.init),
        ]
        if let cg = value.cgImage, let bytes = cg.dataProvider?.data as Data? {
            let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            result["bitmap"] = [
                "width": cg.width, "height": cg.height, "bitsPerComponent": cg.bitsPerComponent,
                "bitsPerPixel": cg.bitsPerPixel, "bytesPerRow": cg.bytesPerRow,
                "alphaInfo": cg.alphaInfo.rawValue, "bitmapInfo": cg.bitmapInfo.rawValue,
                "colorSpace": cg.colorSpace?.name.map { $0 as String } as Any? ?? NSNull(),
                "byteCount": bytes.count, "sha256": hash,
            ]
            if let output = ProcessInfo.processInfo.environment["SENKO_TOOL_CHROME_OUTPUT"] {
                let directory = URL(fileURLWithPath: output + ".pixels", isDirectory: true)
                try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let path = directory.appendingPathComponent(hash + ".bin")
                if !FileManager.default.fileExists(atPath: path.path) { try! bytes.write(to: path) }
            }
        } else {
            result["bitmap"] = NSNull()
        }
        return result
    }
    static func view(_ v: UIView, _ traits: UITraitCollection) -> [String: Any] {
        var result: [String: Any] = [
            "frame": rect(v.frame), "bounds": rect(v.bounds), "alpha": Double(v.alpha), "opaque": v.isOpaque,
            "hidden": v.isHidden, "interactive": v.isUserInteractionEnabled, "clips": v.clipsToBounds,
            "contentMode": v.contentMode.rawValue, "autoresizing": v.autoresizingMask.rawValue,
            "translatesConstraints": v.translatesAutoresizingMaskIntoConstraints,
            "background": color(v.backgroundColor, traits), "tint": color(v.tintColor, traits),
            "cornerRadius": Double(v.layer.cornerRadius), "borderWidth": Double(v.layer.borderWidth),
            "constraints": v.constraints.count, "accessibilityElement": v.isAccessibilityElement,
            "accessibilityTraits": v.accessibilityTraits.rawValue,
            "accessibilityLabel": v.accessibilityLabel as Any? ?? NSNull(),
            "subviews": v.subviews.map { view($0, traits) },
        ]
        if let v = v as? UIImageView {
            result["image"] = image(v.image)
            result["highlightedImage"] = image(v.highlightedImage)
            result["highlighted"] = v.isHighlighted
        }
        if let v = v as? UILabel {
            result["label"] = [
                "text": v.text as Any? ?? NSNull(), "font": v.font.fontName,
                "fontSize": Double(v.font.pointSize), "color": color(v.textColor, traits),
                "alignment": v.textAlignment.rawValue, "lines": v.numberOfLines,
                "lineBreak": v.lineBreakMode.rawValue,
            ]
        }
        if let v = v as? UIScrollView {
            result["scroll"] = [
                "contentSize": [Double(v.contentSize.width), Double(v.contentSize.height)],
                "offset": [Double(v.contentOffset.x), Double(v.contentOffset.y)],
                "scrollEnabled": v.isScrollEnabled, "horizontalIndicator": v.showsHorizontalScrollIndicator,
                "verticalIndicator": v.showsVerticalScrollIndicator, "bounces": v.bounces,
            ]
        }
        return result
    }
    static func counters() -> [Int] {
        [MathAttachment.beginCount, MathAttachment.syncRenderHits, MathAttachment.offMainSkips]
    }
    static func state(_ a: MathAttachment, _ callbacks: [Bool]) -> [String: Any] {
        [
            "latex": a.latex, "block": a.isBlock, "themeFont": Double(a.theme.baseFontSize),
            "image": image(a.renderedImage), "attachmentImage": image(a.image),
            "renderedSize": [Double(a.renderedSize.width), Double(a.renderedSize.height)],
            "baseline": Double(a.renderedBaselineFromBottom), "failed": a.renderFailed,
            "inlineDrawable": a.inlineDrawable, "needsViewRebuild": a.needsViewRebuild,
            "attachmentBounds": rect(a.bounds), "contentsNil": a.contents == nil,
            "fileType": a.fileType as Any? ?? NSNull(), "fileWrapperNil": a.fileWrapper == nil,
            "callbacksOnMain": callbacks, "counters": counters(),
        ]
    }
    static func drain() async {
        for _ in 0..<8 {
            await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() }
            }
        }
    }
    static func observe(_ row: [String: Any]) async -> [String: Any] {
        let saved = counters()
        MathAttachment.beginCount = 0
        MathAttachment.syncRenderHits = 0
        MathAttachment.offMainSkips = 0
        defer {
            MathAttachment.beginCount = saved[0]
            MathAttachment.syncRenderHits = saved[1]
            MathAttachment.offMainSkips = saved[2]
            precondition(counters() == saved)
        }
        let font = CGFloat((row["font"] as! NSNumber).doubleValue)
        let width = CGFloat((row["width"] as! NSNumber).doubleValue)
        var style: UIUserInterfaceStyle = row["style"] as! String == "dark" ? .dark : .light
        let appearanceKey = AppAppearance.defaultsKey
        let previousAppearance = UserDefaults.standard.object(forKey: appearanceKey)
        UserDefaults.standard.set(style.rawValue, forKey: appearanceKey)
        AppAppearance.applyToAllWindows()
        precondition(AppAppearance.style == style)
        defer {
            if let previousAppearance {
                UserDefaults.standard.set(previousAppearance, forKey: appearanceKey)
            } else {
                UserDefaults.standard.removeObject(forKey: appearanceKey)
            }
            AppAppearance.applyToAllWindows()
            let restored = UserDefaults.standard.object(forKey: appearanceKey)
            precondition(
                (restored == nil && previousAppearance == nil)
                    || (restored as? NSObject)?.isEqual(previousAppearance) == true)
        }
        var traits = UITraitCollection(traitsFrom: [
            UITraitCollection(userInterfaceStyle: style), UITraitCollection(displayScale: 2),
        ])
        let a = MathAttachment(
            latex: row["latex"] as! String, isBlock: row["block"] as! Bool,
            theme: SelectableMarkdownTheme(baseFontSize: font))
        a.inlineDrawable = row["inline"] as? Bool ?? false
        var callbacks: [Bool] = []
        a.onLoad = { callbacks.append(Thread.isMainThread) }
        let previousKeyWindow = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }.first { $0.isKeyWindow }
        let previousStyle = previousKeyWindow?.overrideUserInterfaceStyle
        previousKeyWindow?.overrideUserInterfaceStyle = style
        let window =
            previousKeyWindow?.windowScene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: .zero)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.overrideUserInterfaceStyle = style
        let host = UIViewController()
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            a.onLoad = nil
            if let previousStyle { previousKeyWindow?.overrideUserInterfaceStyle = previousStyle }
            previousKeyWindow?.makeKey()
            precondition(previousKeyWindow == nil || previousKeyWindow!.isKeyWindow)
        }
        var result: [String: Any] = ["initial": state(a, callbacks), "requestedStyle": style.rawValue]
        var records: [[String: Any]] = []
        if row["op"] as! String == "bounds" {
            if row["preRender"] as? Bool == true { traits.performAsCurrent { a.performRender() } }
            let kind = row["container"] as! String
            let container: NSTextContainer? =
                kind == "nil"
                ? nil : NSTextContainer(size: kind == "zero" ? .zero : CGSize(width: 100, height: 20))
            container?.lineFragmentPadding = 17
            traits.performAsCurrent {
                for _ in 0..<2 {
                    let value = a.attachmentBounds(
                        for: container, proposedLineFragment: CGRect(x: 17, y: -4, width: width, height: 50),
                        glyphPosition: CGPoint(x: 23, y: 19), characterIndex: 42)
                    records.append([
                        "bounds": rect(value), "state": state(a, callbacks),
                        "rendererStyle": SwiftMathRenderer.interfaceStyle.rawValue,
                    ])
                }
            }
            await drain()
            result["afterDrain"] = state(a, callbacks)
        } else {
            var priorView: UIView?
            for op in row["sequence"] as! [String] {
                var record: [String: Any] = [
                    "op": op, "activeStyle": style.rawValue,
                    "windowStyle": window.traitCollection.userInterfaceStyle.rawValue,
                    "windowKey": window.isKeyWindow,
                    "rendererStyleBefore": SwiftMathRenderer.interfaceStyle.rawValue,
                ]
                if op == "drain" {
                    await drain()
                } else if op == "toggleStyle" {
                    style = style == .light ? .dark : .light
                    UserDefaults.standard.set(style.rawValue, forKey: appearanceKey)
                    AppAppearance.applyToAllWindows()
                    window.overrideUserInterfaceStyle = style
                    previousKeyWindow?.overrideUserInterfaceStyle = style
                    traits = UITraitCollection(traitsFrom: [
                        UITraitCollection(userInterfaceStyle: style), UITraitCollection(displayScale: 2),
                    ])
                    precondition(AppAppearance.style == style)
                    record["rendererStyleAfterToggle"] = SwiftMathRenderer.interfaceStyle.rawValue
                } else {
                    traits.performAsCurrent {
                        switch op {
                        case "begin": a.beginRenderingIfNeeded()
                        case "perform": a.performRender()
                        case "invalidate": a.invalidateRenderForInterfaceStyleChange()
                        case "backgroundBegin":
                            let transfer = OwnedMathAttachmentTransfer(a)
                            let done = DispatchSemaphore(value: 0)
                            Thread.detachNewThread {
                                transfer.threadIsMain = Thread.isMainThread
                                transfer.value.beginRenderingIfNeeded()
                                done.signal()
                            }
                            done.wait()
                            record["workerWasMain"] = transfer.threadIsMain
                        case "backgroundBounds":
                            let transfer = OwnedMathAttachmentTransfer(a)
                            let done = DispatchSemaphore(value: 0)
                            Thread.detachNewThread {
                                transfer.threadIsMain = Thread.isMainThread
                                transfer.bounds = transfer.value.attachmentBounds(
                                    for: nil,
                                    proposedLineFragment: CGRect(x: 0, y: 0, width: 220, height: 50),
                                    glyphPosition: .zero, characterIndex: 0)
                                done.signal()
                            }
                            done.wait()
                            record["workerWasMain"] = transfer.threadIsMain
                            record["bounds"] = rect(transfer.bounds!)
                        case "bounds":
                            record["bounds"] = rect(
                                a.attachmentBounds(
                                    for: nil,
                                    proposedLineFragment: CGRect(x: 0, y: 0, width: width, height: 50),
                                    glyphPosition: .zero, characterIndex: 0))
                        case "inlineOn": a.inlineDrawable = true
                        case "rebuildOn": a.needsViewRebuild = true
                        case "rebuildOff": a.needsViewRebuild = false
                        case "view", "viewNarrow", "viewWide":
                            let requested = op == "viewNarrow" ? 12.0 : op == "viewWide" ? 600.0 : width
                            let value = a.makeView(width: requested)
                            record["freshView"] = priorView == nil || priorView !== value
                            priorView?.removeFromSuperview()
                            priorView = value
                            record["beforeHosting"] = view(value, traits)
                            host.view.addSubview(value)
                            value.layoutIfNeeded()
                            record["hosted"] = view(value, traits)
                            if value.bounds.width > 0 && value.bounds.height > 0 && value.bounds.width < 2000
                                && value.bounds.height < 2000
                            {
                                let format = UIGraphicsImageRendererFormat()
                                format.scale = 2
                                format.opaque = false
                                record["pixels"] = image(
                                    UIGraphicsImageRenderer(size: value.bounds.size, format: format).image {
                                        value.layer.render(in: $0.cgContext)
                                    })
                            } else {
                                record["pixels"] = NSNull()
                            }
                        default: preconditionFailure("Unknown owned observation operation")
                        }
                        record["rendererStyle"] = SwiftMathRenderer.interfaceStyle.rawValue
                    }
                }
                record["state"] = state(a, callbacks)
                if let priorView { record["existingView"] = view(priorView, traits) }
                records.append(record)
            }
            await drain()
            result["afterDrain"] = state(a, callbacks)
        }
        result["steps"] = records
        if row["controls"] as? Bool == true {
            let theme = a.theme
            var metrics: [String: Any] = [:]
            for (name, font) in [
                ("base", theme.baseFont),
                ("mono", UIFont.monospacedSystemFont(ofSize: theme.baseFontSize, weight: .regular)),
                (
                    "smallMono",
                    UIFont.monospacedSystemFont(ofSize: theme.baseFontSize * 0.85, weight: .regular)
                ), ("system", UIFont.systemFont(ofSize: theme.baseFontSize)),
            ] {
                let size = (a.latex as NSString).size(withAttributes: [.font: font])
                metrics[name] = [
                    "name": font.fontName, "pointSize": Double(font.pointSize),
                    "lineHeight": Double(font.lineHeight), "descender": Double(font.descender),
                    "textSize": [Double(size.width), Double(size.height)],
                ]
            }
            result["fontControls"] = metrics
        }
        return result
    }
}

/// Replays exact original math attachment observations with the frozen owned adapter.
@MainActor final class MathAttachmentContractTests: XCTestCase {
    /// UIKit fills a label's and an image view's accessibility properties only once the accessibility runtime is
    /// loaded in the process, which depends on the simulator and on how the tests were started, not on the
    /// attachment. The recording was made without it; a run with it differed in 76 of the 598 cases in these three
    /// keys alone. They are left out of the comparison so the replay judges the attachment.
    private static let hostDependentKeys: Set<String> = ["accessibilityElement", "accessibilityLabel", "accessibilityTraits"]

    private static func portable(_ value: Any) -> Any {
        if let dictionary = value as? [String: Any] {
            return dictionary.filter { !hostDependentKeys.contains($0.key) }.mapValues(portable)
        }
        if let array = value as? [Any] { return array.map(portable) }
        return value
    }

    func testFrozenMathAttachmentContracts() async throws {
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "MathAttachmentContracts", withExtension: "json"))
        let bytes = try Data(contentsOf: url)
        XCTAssertEqual(
            SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(),
            "08e1d7a0641b0c4caddfb0ad4c1c5044ff4280c31c9047e4d87c4ec556133c16")
        let corpus = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        let rows = try XCTUnwrap(corpus["cases"] as? [[String: Any]])
        let expected = try XCTUnwrap(corpus["expected"] as? [String: [String: Any]])
        let preferred = Locale.preferredLanguages.first ?? ""
        let language: String
        if preferred == "en" || preferred.hasPrefix("en-") {
            language = "en"
        } else if preferred == "zh-Hans" || preferred.hasPrefix("zh-Hans-") {
            language = "zh"
        } else {
            XCTFail("Unsupported corpus locale: \(preferred)")
            return
        }
        XCTAssertEqual(rows.count, 598)
        try await Task.sleep(nanoseconds: 2_000_000_000)
        var actualRows: [String: Any] = [:]
        print("OWNED_MATH_ATTACHMENT_REPLAY locale=\(language) cases=\(rows.count) preferred=\(preferred)")
        for row in rows {
            let name = try XCTUnwrap(row["name"] as? String)
            let frozen = try XCTUnwrap(expected[language]?[name])
            let actual = await OwnedMathAttachmentObservations.observe(row)
            actualRows[name] = actual
            XCTAssertEqual(
                try JSONSerialization.data(withJSONObject: Self.portable(actual), options: [.sortedKeys]),
                try JSONSerialization.data(withJSONObject: Self.portable(frozen), options: [.sortedKeys]), name)
        }
        let diagnostic = try JSONSerialization.data(withJSONObject: actualRows, options: [.sortedKeys])
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(
            "SenkoMathAttachmentReplay-\(language).json")
        try diagnostic.write(to: output, options: .atomic)
        print(
            "OWNED_MATH_ATTACHMENT_RESULT path=\(output.path) sha256=\(SHA256.hash(data: diagnostic).map { String(format: "%02x", $0) }.joined())"
        )
    }
}
