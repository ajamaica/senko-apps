import CoreMedia
#if canImport(MediaIntelligence)
import MediaIntelligence
#endif
import UIKit
import Vision

/// `apple-vision`: OCR, barcodes, classification, rectangles, faces, and
/// multi-image similarity/overlap with the Vision framework.
enum VisionTool {
    static let name = "apple-vision"

    static let help = """
        apple-vision - Image analysis using the Vision framework

        USAGE:
          apple-vision <command> <image-path> [options]

        COMMANDS:
          ocr        Recognize text in image
          barcode    Detect barcodes and QR codes
          classify   Classify image contents
          detect     Detect rectangles/objects
          faces      Detect faces
          analyze          Combined analysis (ocr + classify + barcode)
          similarity       Compare two or more images for similarity
          overlap          Detect overlapping regions between consecutive image pairs
          face-groups      Group recurring faces across one or more images (MediaIntelligence)
          video-highlights Find highlight segments in a video (MediaIntelligence)
          video-keyframes  Find the representative keyframe timestamp in a video (MediaIntelligence)

        OPTIONS:
          --help, -h          Print this help and exit with status 0; runs nothing else
          --compact           Print the JSON on one line, not indented with sorted keys
          -q, --quiet         Print only "data" ({} if none); on failure only "error"
          --lang <codes>      OCR languages (comma-separated, e.g. zh-Hans,en)
          --level <level>     OCR level: fast or accurate (default: accurate)
          --limit <N>         Max results for classify/detect
          --threshold <F>     Pixel match threshold 0.0-1.0 (default: 0.9 for both similarity and overlap)
          --skip-top <px>     Rows to skip from top (status bar/nav bar) for overlap detection
          --skip-bottom <px>  Rows to skip from bottom (tab bar/toolbar) for overlap detection

        NOTES:
          <image-path> is a path inside the Linux environment.
          Supports images in /var/senko/attachments/ and other accessible paths.

        EXAMPLES:
          apple-vision ocr /var/senko/attachments/photo.jpg
          apple-vision ocr /var/senko/attachments/doc.png --lang zh-Hans,en --level fast
          apple-vision barcode /var/senko/attachments/qr.png --compact -q
          apple-vision classify /var/senko/attachments/photo.jpg --limit 5
          apple-vision analyze /var/senko/attachments/photo.jpg
          apple-vision similarity img1.png img2.png img3.png
          apple-vision similarity img1.png img2.png --threshold 0.8
          apple-vision overlap top.png bottom.png
          apple-vision overlap s1.png s2.png s3.png

        """

    static func run(_ call: NativeToolCall) -> Int32 {
        if call.wantsHelp { return call.help(help) }
        guard let command = call.subcommand else {
            _ = call.help(help)
            return call.usage("unknown", "No command specified. Use --help for usage.")
        }

        // Under the Linux runtime the paths are guest paths; outside one they
        // are used as given.
        var paths = call.positionals
        if RustNativeInvocation.current != nil {
            var resolved: [String] = []
            for path in paths {
                guard let host = call.hostPath(path) else {
                    return call.usage(command, "Image path is unavailable")
                }
                resolved.append(host)
            }
            paths = resolved
        }

        switch command {
        case "similarity":
            guard paths.count >= 2 else {
                return call.usage(command, "At least 2 image paths are required for similarity comparison.")
            }
            let threshold = call.value("--threshold").map(floatValue) ?? 0.9
            return finish(call, command, similarity(paths, threshold: threshold))
        case "overlap":
            guard paths.count >= 2 else {
                return call.usage(command, "At least 2 image paths are required for overlap detection.")
            }
            let threshold = call.value("--threshold").map(floatValue) ?? 0.90
            // Negative counts as 0: it would index rows outside the pixel buffers.
            let skipTop = max(call.value("--skip-top").map(integerValue) ?? 0, 0)
            let skipBottom = max(call.value("--skip-bottom").map(integerValue) ?? 0, 0)
            return finish(call, command, overlap(paths, threshold: threshold, skipTop: skipTop, skipBottom: skipBottom))
        case "face-groups":
            guard !paths.isEmpty else {
                return call.usage(command, "At least 1 image path is required for face-groups.")
            }
            return finish(call, command, faceGroups(paths))
        case "video-highlights":
            guard let videoPath = paths.first else {
                return call.usage(command, "No video path specified.")
            }
            return finish(call, command, videoHighlights(videoPath))
        case "video-keyframes":
            guard let videoPath = paths.first else {
                return call.usage(command, "No video path specified.")
            }
            return finish(call, command, videoKeyFrame(videoPath))
        default:
            break
        }

        guard let imagePath = paths.first else {
            _ = call.help(help)
            return call.usage(command, "No image path specified.")
        }
        guard let image = loadImage(imagePath) else {
            _ = call.help(help)
            return call.usage(command, "Cannot load image: \(imagePath)")
        }
        let limit = call.value("--limit").map(integerValue) ?? 10

        var data: [String: Any]
        switch command {
        case "ocr": data = ocr(image.cg, call)
        case "barcode": data = barcodes(image.cg)
        case "classify": data = classify(image.cg, limit: limit)
        case "detect": data = rectangles(image.cg, limit: limit)
        case "faces": data = faces(image.cg)
        case "analyze": data = analyze(image.cg, call)
        default:
            _ = call.help(help)
            return call.usage(command, "Unknown command '\(command)'. Valid commands: ocr, classify, detect, faces, barcode, analyze, similarity, overlap, face-groups, video-highlights, video-keyframes. Use --help for details.")
        }
        data["image"] = ["width": image.width, "height": image.height, "path": imagePath]
        return call.ok(command, data)
    }

    /// Multi-image results carry `error` instead of throwing.
    private static func finish(_ call: NativeToolCall, _ command: String, _ data: [String: Any]) -> Int32 {
        if let error = data["error"] as? String { return call.fail(command, .internalError, error) }
        return call.ok(command, data)
    }

    // `[NSString floatValue]` / `integerValue`: garbage reads as 0, a numeric prefix is kept.
    private static func floatValue(_ text: String) -> Float { (text as NSString).floatValue }
    private static func integerValue(_ text: String) -> Int { (text as NSString).integerValue }

    // MARK: - Images and requests

    private struct LoadedImage {
        let cg: CGImage
        let width: Int
        let height: Int
    }

    /// Size is the UIImage's point size, as reported.
    private static func loadImage(_ path: String) -> LoadedImage? {
        guard let image = UIImage(contentsOfFile: path), let cg = image.cgImage else { return nil }
        return LoadedImage(cg: cg, width: Int(image.size.width), height: Int(image.size.height))
    }

    /// Vision's normalized rect, bottom-left origin: `[x, y, w, h]`.
    private static func bbox(_ r: CGRect) -> [CGFloat] {
        [r.origin.x, r.origin.y, r.size.width, r.size.height]
    }

    /// The request's results, or nil when it failed.
    private static func perform<R: VNRequest>(_ request: R, on image: CGImage) -> R? {
        do {
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
            return request
        } catch {
            NSLog("Vision request error: \(error)")
            return nil
        }
    }

    // MARK: - Single-image commands

    private static func ocr(_ image: CGImage, _ call: NativeToolCall) -> [String: Any] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = call.value("--level") == "fast" ? .fast : .accurate
        let languages = call.value("--lang")
        request.recognitionLanguages = languages?.components(separatedBy: ",") ?? ["en", "zh-Hans", "zh-Hant"]
        request.usesLanguageCorrection = true

        guard let results = perform(request, on: image)?.results else { return ["text": "", "blocks": []] }
        var lines: [String] = []
        var blocks: [[String: Any]] = []
        for observation in results {
            guard let top = observation.topCandidates(1).first else { continue }
            lines.append(top.string)
            blocks.append(["text": top.string, "confidence": top.confidence, "bbox": bbox(observation.boundingBox)])
        }
        return [
            "text": lines.joined(separator: "\n"),
            "blocks": blocks,
            "languages": languages?.components(separatedBy: ",") ?? [],
        ]
    }

    private static func barcodes(_ image: CGImage) -> [String: Any] {
        let results = perform(VNDetectBarcodesRequest(), on: image)?.results ?? []
        let barcodes: [[String: Any]] = results.map {
            ["payload": $0.payloadStringValue ?? "", "symbology": $0.symbology.rawValue, "bbox": bbox($0.boundingBox)]
        }
        return ["barcodes": barcodes, "count": barcodes.count]
    }

    private static func classify(_ image: CGImage, limit: Int) -> [String: Any] {
        let results = perform(VNClassifyImageRequest(), on: image)?.results ?? []
        var classifications: [[String: Any]] = []
        for observation in results.sorted(by: { $0.confidence > $1.confidence }) {
            if classifications.count >= limit || observation.confidence < 0.1 { break }
            classifications.append(["label": observation.identifier, "confidence": observation.confidence])
        }
        return ["classifications": classifications, "count": classifications.count]
    }

    private static func rectangles(_ image: CGImage, limit: Int) -> [String: Any] {
        let request = VNDetectRectanglesRequest()
        request.maximumObservations = limit
        request.minimumConfidence = 0.3
        let results = perform(request, on: image)?.results ?? []
        let rectangles: [[String: Any]] = results.map {
            [
                "confidence": $0.confidence,
                "bbox": bbox($0.boundingBox),
                "top_left": [$0.topLeft.x, $0.topLeft.y],
                "top_right": [$0.topRight.x, $0.topRight.y],
                "bottom_left": [$0.bottomLeft.x, $0.bottomLeft.y],
                "bottom_right": [$0.bottomRight.x, $0.bottomRight.y],
            ]
        }
        return ["rectangles": rectangles, "count": rectangles.count]
    }

    private static func faces(_ image: CGImage) -> [String: Any] {
        let results = perform(VNDetectFaceRectanglesRequest(), on: image)?.results ?? []
        let faces: [[String: Any]] = results.map {
            var face: [String: Any] = ["confidence": $0.confidence, "bbox": bbox($0.boundingBox)]
            if let yaw = $0.yaw { face["yaw"] = yaw }
            if let roll = $0.roll { face["roll"] = roll }
            return face
        }
        return ["faces": faces, "count": faces.count]
    }

    private static func analyze(_ image: CGImage, _ call: NativeToolCall) -> [String: Any] {
        let text = ocr(image, call)
        return [
            "ocr": ["text": text["text"] ?? "", "block_count": (text["blocks"] as? [Any])?.count ?? 0],
            "classification": classify(image, limit: 5)["classifications"] ?? [],
            "barcodes": barcodes(image)["barcodes"] ?? [],
            "faces": ["count": faces(image)["count"] ?? 0],
        ]
    }

    // MARK: - Similarity

    private static func featurePrint(_ image: CGImage) -> VNFeaturePrintObservation? {
        perform(VNGenerateImageFeaturePrintRequest(), on: image)?.results?.first
    }

    /// Feature-print distances run roughly 0-70+, under 10 being very similar;
    /// this maps them onto a 0-1 score.
    private static func similarity(_ a: VNFeaturePrintObservation, _ b: VNFeaturePrintObservation) -> (distance: Float, similarity: Float)? {
        var distance: Float = 0
        guard (try? a.computeDistance(&distance, to: b)) != nil else { return nil }
        return (distance, max(0, 1 - distance / 40))
    }

    private static func similarity(_ paths: [String], threshold: Float) -> [String: Any] {
        var prints: [VNFeaturePrintObservation] = []
        var images: [[String: Any]] = []
        for path in paths {
            guard let image = loadImage(path) else { return ["error": "Cannot load image: \(path)"] }
            guard let print = featurePrint(image.cg) else { return ["error": "Cannot compute feature print: \(path)"] }
            prints.append(print)
            images.append(["path": path, "width": image.width, "height": image.height])
        }

        var pairs: [[String: Any]] = []
        // Duplicate groups: each image's group label; merging relabels B's group as A's.
        var group = Array(prints.indices)
        for i in prints.indices {
            for j in (i + 1)..<prints.count {
                guard let score = similarity(prints[i], prints[j]) else { continue }
                let isDuplicate = score.similarity >= threshold
                pairs.append([
                    "image_a": i, "image_b": j,
                    "path_a": paths[i], "path_b": paths[j],
                    "distance": score.distance,
                    "similarity": score.similarity,
                    "is_duplicate": isDuplicate,
                ])
                if isDuplicate, group[i] != group[j] {
                    let merged = group[j]
                    for k in group.indices where group[k] == merged { group[k] = group[i] }
                }
            }
        }

        var seen = Set<Int>()
        var duplicateGroups: [[String]] = []
        for i in prints.indices where !seen.contains(group[i]) {
            let members = group.indices.filter { group[$0] == group[i] }
            guard members.count > 1 else { continue }
            seen.insert(group[i])
            duplicateGroups.append(members.map { paths[$0] })
        }

        return [
            "images": images,
            "pairs": pairs,
            "duplicate_groups": duplicateGroups,
            "threshold": threshold,
            "total_images": paths.count,
            "duplicate_group_count": duplicateGroups.count,
        ]
    }

    // MARK: - Overlap

    private static func overlap(_ paths: [String], threshold: Float, skipTop: Int, skipBottom: Int) -> [String: Any] {
        if paths.count < 2 { return ["error": "At least 2 images are required for overlap detection"] }
        var loaded: [LoadedImage] = []
        var images: [[String: Any]] = []
        for path in paths {
            guard let image = loadImage(path) else { return ["error": "Cannot load image: \(path)"] }
            images.append(["index": images.count, "path": path, "width": image.width, "height": image.height])
            loaded.append(image)
        }

        var pairs: [[String: Any]] = (0..<(paths.count - 1)).map { i in
            var pair = overlapInfo(loaded[i], loaded[i + 1], threshold: threshold, skipTop: skipTop, skipBottom: skipBottom)
            pair["image_a"] = ["index": i, "path": paths[i]]
            pair["image_b"] = ["index": i + 1, "path": paths[i + 1]]
            return pair
        }

        // Whole-image feature-print similarity for each pair as well.
        let prints = loaded.map { featurePrint($0.cg) }
        for i in pairs.indices {
            guard let a = prints[i], let b = prints[i + 1], let score = similarity(a, b) else { continue }
            pairs[i]["feature_similarity"] = ["distance": score.distance, "similarity": score.similarity]
        }

        return ["images": images, "pairs": pairs, "pair_count": pairs.count]
    }

    /// Fraction of pixels in a row of A that match the row of B within
    /// `tolerance` per R/G/B channel (allows for anti-aliasing differences).
    private static func rowMatch(_ a: UnsafePointer<UInt8>, _ offsetA: Int, _ b: UnsafePointer<UInt8>, _ offsetB: Int,
                                 pixels: Int, tolerance: Int) -> Float {
        var matched = 0
        for x in stride(from: 0, to: pixels * 4, by: 4) {
            let dr = abs(Int(a[offsetA + x]) - Int(b[offsetB + x]))
            let dg = abs(Int(a[offsetA + x + 1]) - Int(b[offsetB + x + 1]))
            let db = abs(Int(a[offsetA + x + 2]) - Int(b[offsetB + x + 2]))
            if dr <= tolerance, dg <= tolerance, db <= tolerance { matched += 1 }
        }
        return pixels > 0 ? Float(matched) / Float(pixels) : 0
    }

    /// Vertical overlap between the bottom of A and the top of B.
    ///
    /// Vision's translational registration gives a coarse estimate. Then a pixel
    /// search: a few anchor rows from the bottom quarter of A's content area are
    /// matched against every content row of B, and each candidate is verified on
    /// ~30 rows around it; the best verified ratio wins. `skipTop`/`skipBottom`
    /// exclude fixed UI (status bar, tab bar) so identical non-scrolling rows
    /// don't create false matches.
    private static func overlapInfo(_ imageA: LoadedImage, _ imageB: LoadedImage, threshold: Float,
                                    skipTop: Int, skipBottom: Int) -> [String: Any] {
        let (widthA, heightA, widthB, heightB) = (imageA.width, imageA.height, imageB.width, imageB.height)

        let registration = VNTranslationalImageRegistrationRequest(targetedCGImage: imageB.cg, options: [:])
        var visionTx: CGFloat = 0, visionTy: CGFloat = 0, visionEstimate: CGFloat = 0
        if (try? VNImageRequestHandler(cgImage: imageA.cg, options: [:]).perform([registration])) != nil,
           let observation = registration.results?.first {
            let t = observation.alignmentTransform
            visionTx = t.tx
            visionTy = t.ty
            visionEstimate = abs(t.ty) * CGFloat(heightA)
        }
        let visionOnly: [String: Any] = ["overlap_px": Int(visionEstimate), "confidence": 0.3, "method": "vision_only"]

        // Rasterize both into RGBA. CGBitmapContext rows are stored bottom-up:
        // image row y (from the top) is memory row height - 1 - y.
        let sampleWidth = min(widthA, widthB)
        let bytesPerRowA = widthA * 4, bytesPerRowB = widthB * 4
        guard let pixelsA = calloc(heightA * bytesPerRowA, 1)?.assumingMemoryBound(to: UInt8.self) else { return visionOnly }
        defer { free(pixelsA) }
        guard let pixelsB = calloc(heightB * bytesPerRowB, 1)?.assumingMemoryBound(to: UInt8.self) else { return visionOnly }
        defer { free(pixelsB) }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let alpha = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let contextA = CGContext(data: pixelsA, width: widthA, height: heightA, bitsPerComponent: 8,
                                       bytesPerRow: bytesPerRowA, space: colorSpace, bitmapInfo: alpha),
              let contextB = CGContext(data: pixelsB, width: widthB, height: heightB, bitsPerComponent: 8,
                                       bytesPerRow: bytesPerRowB, space: colorSpace, bitmapInfo: alpha)
        else { return visionOnly }
        contextA.draw(imageA.cg, in: CGRect(x: 0, y: 0, width: widthA, height: heightA))
        contextB.draw(imageB.cg, in: CGRect(x: 0, y: 0, width: widthB, height: heightB))

        // Scrollable content bounds (image rows, 0 = top; bottom exclusive).
        let contentTopA = skipTop, contentBottomA = heightA - skipBottom
        let contentTopB = skipTop, contentBottomB = heightB - skipBottom
        if contentBottomA <= contentTopA || contentBottomB <= contentTopB {
            return ["overlap_px": 0, "confidence": 0, "method": "none",
                    "error": "skip-top + skip-bottom exceeds image height"]
        }
        let contentHeightA = contentBottomA - contentTopA

        // A lower threshold means the caller wants leniency, so loosen the tolerance too.
        let tolerance = threshold >= 0.98 ? 1 : (threshold >= 0.90 ? 3 : 8)

        // Several anchors, since one row may be uniform (all white) and match everywhere.
        let anchorStart = contentBottomA - contentHeightA / 4
        let anchorEnd = contentBottomA - 1
        let anchorStep = max(1, (anchorEnd - anchorStart) / 5)
        let verifyRows = 30

        var bestOverlap = 0
        var bestScore: Float = -1
        for anchorY in stride(from: anchorStart, through: anchorEnd, by: anchorStep) {
            let anchorOffset = (heightA - 1 - anchorY) * bytesPerRowA
            for bY in contentTopB..<contentBottomB {
                let bOffset = (heightB - 1 - bY) * bytesPerRowB
                guard rowMatch(pixelsA, anchorOffset, pixelsB, bOffset, pixels: sampleWidth, tolerance: tolerance) >= threshold
                else { continue }

                // A row anchorY == B row bY means the bottom N rows of A are the
                // top N rows of B with N = heightA - anchorY + bY.
                let candidate = heightA - anchorY + bY
                if candidate < 10 || candidate > min(heightA, heightB) { continue }

                var verified = 0, checked = 0
                for k in -verifyRows / 2...verifyRows / 2 {
                    let aY = anchorY + k, bRow = bY + k
                    if aY < contentTopA || aY >= contentBottomA { continue }
                    if bRow < contentTopB || bRow >= contentBottomB { continue }
                    let score = rowMatch(pixelsA, (heightA - 1 - aY) * bytesPerRowA,
                                         pixelsB, (heightB - 1 - bRow) * bytesPerRowB,
                                         pixels: sampleWidth, tolerance: tolerance)
                    if score >= threshold { verified += 1 }
                    checked += 1
                }
                let verifyScore: Float = checked > 0 ? Float(verified) / Float(checked) : 0
                if verifyScore > bestScore {
                    bestScore = verifyScore
                    bestOverlap = candidate
                }
                if verifyScore > 0.95 { break }
            }
        }

        let method: String
        let confidence: Float
        if bestScore >= threshold {
            method = bestScore > 0.98 ? "pixel_exact" : "pixel_match"
            confidence = bestScore
        } else if visionEstimate > 0 {
            method = "vision_estimate"
            bestOverlap = Int(visionEstimate)
            confidence = 0.5
        } else {
            method = "none"
            bestOverlap = 0
            confidence = 0
        }

        return [
            "overlap_px": bestOverlap,
            "confidence": confidence,
            "threshold": threshold,
            "method": method,
            "skip_top": skipTop,
            "skip_bottom": skipBottom,
            "pixel_tolerance": tolerance,
            "vision_estimate": ["tx": visionTx, "ty": visionTy, "overlap_px": Int(visionEstimate)],
            "region_a": ["y": heightA - bestOverlap, "height": bestOverlap, "description": "bottom of image A"],
            "region_b": ["y": 0, "height": bestOverlap, "description": "top of image B"],
        ]
    }

    // MARK: - MediaIntelligence (iOS 27)

    #if canImport(MediaIntelligence)
    private static func runAsyncMedia(_ work: @escaping @Sendable () async -> [String: Any]) -> [String: Any] {
        final class Box: @unchecked Sendable { var value: [String: Any] = [:] }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            box.value = await work()
            done.signal()
        }
        done.wait()
        return box.value
    }

    private static func timeRangeDict(_ range: CMTimeRange) -> [String: Any] {
        let start = CMTimeGetSeconds(range.start)
        let duration = CMTimeGetSeconds(range.duration)
        return [
            "start": start.isFinite ? start : 0,
            "duration": duration.isFinite ? duration : 0,
            "end": (start + duration).isFinite ? (start + duration) : 0,
        ]
    }

    private static func videoHighlights(_ videoPath: String) -> [String: Any] {
        guard FileManager.default.fileExists(atPath: videoPath) else {
            return ["error": "Video file not found: \(videoPath)"]
        }
        let url = URL(fileURLWithPath: videoPath)
        return runAsyncMedia {
            do {
                let asset = MediaIntelligenceVideoAsset(id: .init(videoPath), kind: .url(url))
                let result = try await VideoAnalyzer.shared.analyze(asset, for: HighlightAnalysisRequest())
                let output = try result.get()
                let highlights = output.highlights.map(timeRangeDict)
                let levels = output.levels.map { entry -> [String: Any] in
                    var dict = timeRangeDict(entry.timeRange)
                    dict["level"] = entry.level
                    return dict
                }
                return [
                    "path": videoPath,
                    "highlights": highlights,
                    "levels": levels,
                    "count": highlights.count,
                ]
            } catch {
                return ["error": "Video highlight analysis failed: \(error.localizedDescription)"]
            }
        }
    }

    private static func videoKeyFrame(_ videoPath: String) -> [String: Any] {
        guard FileManager.default.fileExists(atPath: videoPath) else {
            return ["error": "Video file not found: \(videoPath)"]
        }
        let url = URL(fileURLWithPath: videoPath)
        return runAsyncMedia {
            do {
                let asset = MediaIntelligenceVideoAsset(id: .init(videoPath), kind: .url(url))
                let result = try await VideoAnalyzer.shared.analyze(asset, for: KeyFrameAnalysisRequest())
                let output = try result.get()
                let seconds = CMTimeGetSeconds(output.timestamp)
                return [
                    "path": videoPath,
                    "timestamp": seconds.isFinite ? seconds : 0,
                ]
            } catch {
                return ["error": "Video keyframe analysis failed: \(error.localizedDescription)"]
            }
        }
    }

    private static func faceGroups(_ imagePaths: [String]) -> [String: Any] {
        for path in imagePaths where !FileManager.default.fileExists(atPath: path) {
            return ["error": "Image file not found: \(path)"]
        }
        let assets = imagePaths.enumerated().map { index, path in
            MediaIntelligenceImageAsset(id: .init("img-\(index)"), kind: .url(URL(fileURLWithPath: path)))
        }
        let pathByID = Dictionary(uniqueKeysWithValues: imagePaths.enumerated().map { ("img-\($0.offset)", $0.element) })
        return runAsyncMedia {
            let workDir = FileManager.default.temporaryDirectory.appendingPathComponent("senko-facegroups-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: workDir) }
            do {
                try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
                let analyzer = try FaceGroupAnalyzer(workingDirectory: workDir)
                try await analyzer.insertOrUpdateAssets(assets)
                try await analyzer.update()
                var grouped: [String: [[String: Any]]] = [:]
                var ungrouped: [[String: Any]] = []
                for try await face in analyzer.allFaces {
                    let entry: [String: Any] = [
                        "face_id": face.id.rawValue,
                        "asset_id": face.assetID.rawValue,
                        "path": pathByID[face.assetID.rawValue] ?? "",
                        "bounds": [
                            "x": face.bounds.origin.x,
                            "y": face.bounds.origin.y,
                            "width": face.bounds.size.width,
                            "height": face.bounds.size.height,
                        ],
                    ]
                    if let entityID = face.entityID {
                        grouped[entityID.rawValue, default: []].append(entry)
                    } else {
                        ungrouped.append(entry)
                    }
                }
                let groups = grouped.keys.sorted().map { key -> [String: Any] in
                    ["entity_id": key, "faces": grouped[key] ?? [], "count": (grouped[key] ?? []).count]
                }
                return [
                    "groups": groups,
                    "ungrouped": ungrouped,
                    "group_count": groups.count,
                    "image_count": imagePaths.count,
                ]
            } catch {
                return ["error": "Face grouping failed: \(error.localizedDescription)"]
            }
        }
    }
    #else
    private static func videoHighlights(_ videoPath: String) -> [String: Any] {
        ["error": "MediaIntelligence is not available on Mac."]
    }

    private static func videoKeyFrame(_ videoPath: String) -> [String: Any] {
        ["error": "MediaIntelligence is not available on Mac."]
    }

    private static func faceGroups(_ imagePaths: [String]) -> [String: Any] {
        ["error": "MediaIntelligence is not available on Mac."]
    }
    #endif
}
