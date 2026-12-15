import CryptoKit
import Foundation
import UIKit
import XCTest

@testable import Senko

private func rect(_ r: CGRect) -> [Double] { [r.origin.x, r.origin.y, r.width, r.height].map(Double.init) }
private func rgba(_ color: UIColor?, _ traits: UITraitCollection) -> Any {
    guard let color else { return NSNull() }
    var r: CGFloat = 0
    var g: CGFloat = 0
    var b: CGFloat = 0
    var a: CGFloat = 0
    guard color.resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a) else {
        return "non-rgb"
    }
    return [r, g, b, a].map(Double.init)
}
@MainActor private func viewRecord(_ view: UIView, _ traits: UITraitCollection) -> [String: Any] {
    [
        "frame": rect(view.frame), "bounds": rect(view.bounds), "alpha": Double(view.alpha),
        "opaque": view.isOpaque, "hidden": view.isHidden, "interactive": view.isUserInteractionEnabled,
        "clips": view.clipsToBounds, "autoresizing": view.autoresizingMask.rawValue,
        "translatesConstraints": view.translatesAutoresizingMaskIntoConstraints,
        "background": rgba(view.backgroundColor, traits), "tint": rgba(view.tintColor, traits),
        "cornerRadius": Double(view.layer.cornerRadius), "borderWidth": Double(view.layer.borderWidth),
        "constraints": view.constraints.count, "accessibilityElement": view.isAccessibilityElement,
        "accessibilityTraits": view.accessibilityTraits.rawValue,
        "accessibilityLabel": view.accessibilityLabel as Any? ?? NSNull(),
        "subviews": view.subviews.map { viewRecord($0, traits) },
    ]
}
@MainActor private func observeOwnedSeparator(_ test: [String: Any]) -> [String: Any] {
    let font = (test["font"] as? NSNumber).map { CGFloat($0.doubleValue) }
    let theme = SelectableMarkdownTheme(baseFontSize: font)
    let a = ThematicBreakAttachment(theme: theme)
    let width = CGFloat((test["width"] as! NSNumber).doubleValue)
    var out: [String: Any] = [
        "margin": Double(ThematicBreakAttachment.verticalMargin), "themeFont": Double(a.theme.baseFontSize),
        "themeFontPreserved": a.theme.baseFontSize == theme.baseFontSize, "attachmentBounds": rect(a.bounds),
        "imageNil": a.image == nil, "contentsNil": a.contents == nil,
        "fileType": a.fileType as Any? ?? NSNull(), "fileWrapperNil": a.fileWrapper == nil,
    ]
    func imageRecord(_ image: UIImage?) -> Any {
        guard let image else { return NSNull() }
        var record: [String: Any] = [
            "size": [Double(image.size.width), Double(image.size.height)], "scale": Double(image.scale),
            "orientation": image.imageOrientation.rawValue, "renderingMode": image.renderingMode.rawValue,
            "capInsets": [
                Double(image.capInsets.top), Double(image.capInsets.left), Double(image.capInsets.bottom),
                Double(image.capInsets.right),
            ], "animated": image.images != nil,
        ]
        if let cg = image.cgImage, let bytes = cg.dataProvider?.data {
            record["cg"] = [
                "width": cg.width, "height": cg.height, "bitsPerPixel": cg.bitsPerPixel,
                "bytesPerRow": cg.bytesPerRow,
                "sha256": SHA256.hash(data: bytes as Data).map { String(format: "%02x", $0) }.joined(),
            ]
        } else {
            record["cg"] = NSNull()
        }
        return record
    }
    out["imageSharedAcrossAttachments"] = a.image === ThematicBreakAttachment(theme: theme).image
    out["imageSharedAcrossThemes"] =
        a.image === ThematicBreakAttachment(theme: SelectableMarkdownTheme(baseFontSize: 23)).image
    out["image"] = imageRecord(a.image)
    out["plainAttachmentImageControl"] = imageRecord(NSTextAttachment(data: nil, ofType: nil).image)
    out["emptyImageControl"] = imageRecord(UIImage())
    if let file = a.fileWrapper {
        out["fileWrapper"] = [
            "regular": file.isRegularFile, "directory": file.isDirectory, "symbolicLink": file.isSymbolicLink,
            "preferredFilename": file.preferredFilename as Any? ?? NSNull(),
            "filename": file.filename as Any? ?? NSNull(),
            "byteCount": file.regularFileContents?.count as Any? ?? NSNull(),
            "sha256": file.regularFileContents.map {
                SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined()
            } as Any? ?? NSNull(),
        ]
    }
    if test["operation"] as! String == "bounds" {
        let kind = test["container"] as! String
        let container: NSTextContainer? =
            kind == "nil"
            ? nil
            : NSTextContainer(
                size: kind == "zero"
                    ? .zero
                    : kind == "small" ? CGSize(width: 100, height: 20) : CGSize(width: 900, height: 2000))
        container?.lineFragmentPadding = 17
        let origin = test["origin"] as! [Double]
        let position = test["position"] as! [Double]
        let proposed = CGRect(
            x: origin[0], y: origin[1], width: Double(width), height: test["height"] as! Double)
        out["result"] = rect(
            a.attachmentBounds(
                for: container, proposedLineFragment: proposed,
                glyphPosition: CGPoint(x: position[0], y: position[1]), characterIndex: test["index"] as! Int)
        )
        return out
    }
    let scale = test["scale"] as! Double
    let traits = UITraitCollection(traitsFrom: [
        UITraitCollection(userInterfaceStyle: test["style"] as! String == "dark" ? .dark : .light),
        UITraitCollection(displayScale: scale),
        UITraitCollection(accessibilityContrast: test["contrast"] as! String == "high" ? .high : .normal),
    ])
    traits.performAsCurrent {
        let view = a.makeView(width: width)
        let another = a.makeView(width: width)
        out["freshView"] = view !== another
        out["initial"] = viewRecord(view, traits)
        view.layoutIfNeeded()
        out["layout"] = viewRecord(view, traits)
        view.frame = CGRect(x: 13, y: -7, width: 240, height: 9)
        view.setNeedsLayout()
        view.layoutIfNeeded()
        out["resized"] = viewRecord(view, traits)
        view.frame = CGRect(x: 0, y: 0, width: width, height: 1)
        view.setNeedsLayout()
        view.layoutIfNeeded()
        out["colorControls"] = [
            "separator": rgba(.separator, traits), "opaqueSeparator": rgba(.opaqueSeparator, traits),
            "label": rgba(theme.labelColor, traits),
            "secondaryLabel": rgba(theme.secondaryLabelColor, traits),
            "tableBorder": rgba(theme.tableBorderColor, traits),
        ]
        if view.bounds.width > 0 && view.bounds.height > 0 && view.bounds.width < 2000
            && view.bounds.height < 2000
        {
            let format = UIGraphicsImageRendererFormat()
            format.scale = scale
            format.opaque = false
            let image = UIGraphicsImageRenderer(size: view.bounds.size, format: format).image { context in
                view.layer.render(in: context.cgContext)
            }.cgImage!
            out["pixels"] = [
                "width": image.width, "height": image.height, "bytesPerRow": image.bytesPerRow,
                "bitsPerPixel": image.bitsPerPixel,
                "sha256": SHA256.hash(data: image.dataProvider!.data! as Data).map {
                    String(format: "%02x", $0)
                }.joined(),
            ]
        } else {
            out["pixels"] = NSNull()
        }
    }
    return out
}

/// Replays exact merged separator observations with the frozen owned adapter.
@MainActor final class ThematicBreakContractTests: XCTestCase {
    func testFrozenSeparatorContracts() async throws {
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "ThematicBreakContracts", withExtension: "json"))
        let bytes = try Data(contentsOf: url)
        XCTAssertEqual(
            SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(),
            "f7b3cd914110c4bda1e7e4dfc9f05c5de0665547124be19d9da597a990799e60")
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
        XCTAssertEqual(rows.count, 504)
        try await Task.sleep(nanoseconds: 2_000_000_000)
        var actualRows: [String: Any] = [:]
        print("OWNED_THEMATIC_REPLAY locale=\(language) cases=\(rows.count) preferred=\(preferred)")
        for row in rows {
            let name = try XCTUnwrap(row["name"] as? String)
            let frozen = try XCTUnwrap(expected[language]?[name])
            let actual = observeOwnedSeparator(row)
            actualRows[name] = actual
            XCTAssertEqual(
                try JSONSerialization.data(withJSONObject: actual, options: [.sortedKeys]),
                try JSONSerialization.data(withJSONObject: frozen, options: [.sortedKeys]), name)
        }
        let diagnostic = try JSONSerialization.data(withJSONObject: actualRows, options: [.sortedKeys])
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(
            "SenkoThematicReplay-\(language).json")
        try diagnostic.write(to: output, options: .atomic)
        print(
            "OWNED_THEMATIC_RESULT path=\(output.path) sha256=\(SHA256.hash(data: diagnostic).map { String(format: "%02x", $0) }.joined())"
        )
    }
}
