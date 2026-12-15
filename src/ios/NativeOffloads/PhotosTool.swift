import CoreLocation
import Photos
import UIKit

/// `apple-photos`: query the photo library, export and import media, and
/// manage albums, favorites and deletions.
enum PhotosTool {
    static let name = "apple-photos"

    static let help = """
        apple-photos - Query and manage the iOS photo library

        USAGE:
          apple-photos <command> [options]

        COMMANDS:
          list          List recent photos/videos
          near          Find photos near a location
          albums        List all albums
          album         List assets in an album
          stats         Photo library statistics
          export        Export a photo/video to /var/senko/offloads/
          import        Import an image/video file into the photo library (alias: save)
          create-album  Create a new album
          add-to-album  Add assets to an album
          favorite      Toggle favorite on an asset
          delete        Delete assets

        OPTIONS FOR EVERY COMMAND:
          --help, -h           Print this help and exit with status 0; runs nothing else
          --compact            Print the JSON on one line, not indented with sorted keys
          -q, --quiet          Print only "data" ({} if none); on failure only "error"

        LIST OPTIONS:
          --limit <N>          Maximum results (default 100)
          --type <type>        photo, video, or all (default all)
          --start <datetime>   Filter by creation date start
          --end <datetime>     Filter by creation date end
          --days <N>           Last N days

        NEAR OPTIONS:
          --lat <degrees>      Latitude (required)
          --lon <degrees>      Longitude (required)
          --radius <km>        Search radius in km (default 1)
          --limit <N>          Maximum results (default 100)

        ALBUMS OPTIONS:
          --type <type>        user, smart, or all (default all)

        ALBUM OPTIONS:
          --id <identifier>    Album local identifier
          --name <name>        Album title (searched case-insensitive)
          --limit <N>          Maximum results (default 100)

        EXPORT OPTIONS:
          --id <identifier>    Asset local identifier (required)
          --size <size>        thumb, medium, or original (default original)

        IMPORT OPTIONS (alias: save):
          --path <file>        File to import. Image or video. The flag is
                               optional: `import <file>` works the same.
                               Accepts guest paths (/var/senko/attachments/a.jpg),
                               relative paths (attachments/a.jpg), or host-absolute
                               paths.
          --album <id>         Add to album by local identifier (optional)
          --album-name <name>  Add to album by name; created if missing (optional)
                               If neither --album nor --album-name is given, the
                               asset is saved to the default Recents album only.

        CREATE-ALBUM OPTIONS:
          --name <name>        Album name (required)

        ADD-TO-ALBUM OPTIONS:
          --album <id>         Target album by local identifier
          --album-name <name>  Target album by name; created if missing
                               (one of --album or --album-name is required)
          --assets <ids>       Comma-separated existing asset IDs
          --paths <files>      Comma-separated file paths to import and add.
                               Accepts guest paths (/var/senko/...), paths relative
                               to the current directory (attachments/foo.jpg), or
                               host-absolute paths. At least one of --assets or
                               --paths is required.

        FAVORITE OPTIONS:
          --id <identifier>    Asset local identifier (required)

        DELETE OPTIONS:
          --ids <ids>          Comma-separated asset IDs (required)
          --confirm            Required flag to confirm deletion

        EXAMPLES:
          apple-photos list --limit 10 --type photo
          apple-photos near --lat 37.7749 --lon -122.4194 --radius 5
          apple-photos albums
          apple-photos album --name "Vacation"
          apple-photos stats
          apple-photos export --id ABC123
          apple-photos export --id ABC123 --size medium
          apple-photos import /var/senko/offloads/pic.jpg
          apple-photos import --path /var/senko/offloads/pic.jpg
          apple-photos import --path /var/senko/offloads/pic.jpg --album-name "My Album"
          apple-photos save --path /var/senko/offloads/clip.mov --album <album-id>
          apple-photos add-to-album --album-name "Trip" --paths attachments/a.jpg,attachments/b.jpg
          apple-photos create-album --name "My Album"
          apple-photos favorite --id ABC123
          apple-photos delete --ids ABC123,DEF456 --confirm

        """

    static func run(_ call: NativeToolCall) -> Int32 {
        if call.wantsHelp { return call.help(help) }
        if let refused = call.refuseInBackgroundCheck() { return refused }
        guard let command = call.subcommand else {
            _ = call.help(help)
            return call.usage("unknown", "No command specified. Use --help for usage.")
        }
        let handler: ((NativeToolCall) -> Int32)? = switch command {
        case "list": list
        case "near": near
        case "albums": albums
        case "album": album
        case "stats": stats
        case "export": export
        case "import", "save": { importFile($0, action: command) }
        case "create-album": createAlbum
        case "add-to-album": addToAlbum
        case "favorite": favorite
        case "delete": delete
        default: nil
        }
        guard let handler else {
            _ = call.help(help)
            return call.usage(command, "Unknown command '\(command)'. Valid commands: list, albums, album, export, import, save, favorite, delete, near, stats, create-album, add-to-album. Use --help for details.")
        }
        // Every command needs library access first.
        guard requestAccess() else {
            return call.fail(command, .authorizationDenied,
                             "Photo library access not granted. To grant access, open Settings > Privacy & Security > Photos and enable Senko.",
                             exit: NativeTool.Exit.authDenied)
        }
        return handler(call)
    }

    // MARK: - Helpers

    /// Serializes authorization requests so only one prompt is ever shown.
    private static let authQueue = DispatchQueue(label: "com.usesenko.photos.auth")

    private static func requestAccess() -> Bool {
        let status = Box(PHAuthorizationStatus.notDetermined)
        authQueue.sync {
            let done = DispatchSemaphore(value: 0)
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { result in
                status.value = result
                done.signal()
            }
            _ = done.wait(timeout: .now() + 30)
        }
        return status.value == .authorized || status.value == .limited
    }

    /// `[NSString integerValue]` / `doubleValue`: garbage reads as 0.
    private static func integerValue(_ text: String) -> Int { (text as NSString).integerValue }
    private static func doubleValue(_ text: String) -> Double { (text as NSString).doubleValue }

    private static func assetDict(_ asset: PHAsset) -> [String: Any] {
        let isVideo = asset.mediaType == .video
        var subtypes: [String] = []
        let sub = asset.mediaSubtypes
        if sub.contains(.photoScreenshot) { subtypes.append("screenshot") }
        if sub.contains(.photoHDR) { subtypes.append("hdr") }
        if sub.contains(.photoPanorama) { subtypes.append("panorama") }
        if sub.contains(.photoLive) { subtypes.append("live") }
        if sub.contains(.photoDepthEffect) { subtypes.append("depth") }
        if sub.contains(.videoHighFrameRate) { subtypes.append("slo-mo") }
        if sub.contains(.videoTimelapse) { subtypes.append("timelapse") }
        return [
            "id": asset.localIdentifier,
            "date": asset.creationDate.map(NativeTool.format) ?? NSNull(),
            "type": isVideo ? "video" : "photo",
            "width": asset.pixelWidth,
            "height": asset.pixelHeight,
            // A Double for videos, the integer 0 for photos.
            "duration": isVideo ? asset.duration as Any : 0,
            "favorite": asset.isFavorite,
            "location": asset.location.map { ["lat": $0.coordinate.latitude, "lon": $0.coordinate.longitude] } ?? NSNull(),
            "media_subtypes": subtypes,
        ]
    }

    private static func assets(_ result: PHFetchResult<PHAsset>) -> [PHAsset] {
        var assets: [PHAsset] = []
        result.enumerateObjects { asset, _, _ in assets.append(asset) }
        return assets
    }

    private static func collections(_ result: PHFetchResult<PHAssetCollection>) -> [PHAssetCollection] {
        var collections: [PHAssetCollection] = []
        result.enumerateObjects { collection, _, _ in collections.append(collection) }
        return collections
    }

    private static func newestFirst(limit: Int? = nil) -> PHFetchOptions {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        if let limit { options.fetchLimit = limit }
        return options
    }

    private static func mediaTypePredicate(_ type: PHAssetMediaType) -> NSPredicate {
        NSPredicate(format: "mediaType == %ld", type.rawValue)
    }

    private static func albumInfo(_ album: PHAssetCollection?) -> [String: Any] {
        ["id": album?.localIdentifier ?? "", "title": album?.localizedTitle ?? ""]
    }

    /// Runs a library change and waits up to `seconds`; returns the error when
    /// it failed or didn't finish in time.
    private static func performChanges(seconds: TimeInterval, _ changes: @escaping () -> Void) -> Error? {
        let failure = Box<Error?>(nil)
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) let changes = changes
        PHPhotoLibrary.shared().performChanges({ changes() }) { success, error in
            if !success {
                failure.value = error ?? NSError(domain: "NativeOffload", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "The photo library change failed",
                ])
            }
            done.signal()
        }
        guard done.wait(timeout: .now() + seconds) == .success else { return timeoutError(seconds) }
        return failure.value
    }

    /// "timed out after Ns", reported as `internal_error`.
    private static func timeoutError(_ seconds: TimeInterval) -> NSError {
        NSError(domain: "NativeOffload", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "timed out after \(Int(seconds))s",
        ])
    }

    // MARK: - list / near

    private static func list(_ call: NativeToolCall) -> Int32 {
        let limit = call.value("--limit").map(integerValue) ?? 100
        let options = newestFirst(limit: limit)

        var predicates: [NSPredicate] = []
        switch call.value("--type") {
        case "photo": predicates.append(mediaTypePredicate(.image))
        case "video": predicates.append(mediaTypePredicate(.video))
        default: break // "all" or anything else: no filter
        }

        var start: Date?, end: Date?
        if let daysText = call.value("--days") {
            var days = integerValue(daysText)
            if days <= 0 { days = 7 }
            start = Calendar.current.startOfDay(for: Date(timeIntervalSinceNow: TimeInterval(-days &* 86_400)))
            end = Date()
        } else {
            start = call.value("--start").flatMap(NativeTool.parseDate)
            end = call.value("--end").flatMap(NativeTool.parseDate)
        }
        switch (start, end) {
        case let (start?, end?):
            predicates.append(NSPredicate(format: "creationDate >= %@ AND creationDate <= %@", start as NSDate, end as NSDate))
        case let (start?, nil):
            predicates.append(NSPredicate(format: "creationDate >= %@", start as NSDate))
        case let (nil, end?):
            predicates.append(NSPredicate(format: "creationDate <= %@", end as NSDate))
        default:
            break
        }
        if !predicates.isEmpty { options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates) }

        let found = assets(PHAsset.fetchAssets(with: options)).map(assetDict)
        return call.ok("list", ["assets": found, "count": found.count])
    }

    private static func near(_ call: NativeToolCall) -> Int32 {
        guard let latText = call.value("--lat"), let lonText = call.value("--lon") else {
            _ = call.help(help)
            return call.usage("near", "Required: --lat and --lon")
        }
        let lat = doubleValue(latText), lon = doubleValue(lonText)
        let radiusKm = call.value("--radius").map(doubleValue) ?? 1.0
        let radiusMeters = radiusKm * 1000.0
        // Negative counts as 0 rather than trapping in removeSubrange.
        let limit = max(call.value("--limit").map(integerValue) ?? 100, 0)
        let target = CLLocation(latitude: lat, longitude: lon)

        // Location isn't indexable, so every asset is fetched and filtered here.
        var matches: [(distance: CLLocationDistance, dict: [String: Any])] = []
        for asset in assets(PHAsset.fetchAssets(with: newestFirst())) {
            guard let location = asset.location else { continue }
            let distance = location.distance(from: target)
            guard distance <= radiusMeters else { continue }
            var dict = assetDict(asset)
            dict["distance_m"] = distance
            matches.append((distance, dict))
        }
        matches.sort { $0.distance < $1.distance }
        if matches.count > limit { matches.removeSubrange(limit..<matches.count) }

        return call.ok("near", [
            "assets": matches.map(\.dict),
            "count": matches.count,
            "center": ["lat": lat, "lon": lon],
            "radius_km": radiusKm,
        ])
    }

    // MARK: - albums / album / stats

    private static func albums(_ call: NativeToolCall) -> Int32 {
        let type = call.value("--type")
        var items: [[String: Any]] = []
        for (kind, collectionType) in [("user", PHAssetCollectionType.album), ("smart", .smartAlbum)]
        where type == nil || type == "all" || type == kind {
            let found = PHAssetCollection.fetchAssetCollections(with: collectionType, subtype: .albumRegular, options: nil)
            for collection in collections(found) {
                items.append([
                    "id": collection.localIdentifier,
                    "title": collection.localizedTitle ?? "",
                    "type": kind,
                    "count": PHAsset.fetchAssets(in: collection, options: nil).count,
                ])
            }
        }
        return call.ok("albums", ["albums": items, "count": items.count])
    }

    private static func album(_ call: NativeToolCall) -> Int32 {
        let id = call.value("--id"), name = call.value("--name")
        if id == nil, name == nil {
            _ = call.help(help)
            return call.usage("album", "Required: --id or --name")
        }
        let limit = call.value("--limit").map(integerValue) ?? 100

        let collection: PHAssetCollection?
        if let id {
            collection = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject
        } else {
            // By name: user albums first, then smart albums.
            let options = PHFetchOptions()
            options.predicate = NSPredicate(format: "localizedTitle CONTAINS[cd] %@", name!)
            var result = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: options)
            if result.count == 0 {
                result = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .any, options: options)
            }
            collection = result.firstObject
        }
        guard let collection else { return call.fail("album", .noData, "Album not found") }

        let found = assets(PHAsset.fetchAssets(in: collection, options: newestFirst(limit: limit))).map(assetDict)
        return call.ok("album", ["album": albumInfo(collection), "assets": found, "count": found.count])
    }

    private static func stats(_ call: NativeToolCall) -> Int32 {
        func count(_ type: PHAssetMediaType) -> Int {
            let options = PHFetchOptions()
            options.predicate = mediaTypePredicate(type)
            return PHAsset.fetchAssets(with: options).count
        }
        func count(_ subtype: PHAssetCollectionSubtype) -> Int {
            guard let album = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: subtype, options: nil).firstObject
            else { return 0 }
            return PHAsset.fetchAssets(in: album, options: nil).count
        }
        return call.ok("stats", [
            "total_photos": count(.image),
            "total_videos": count(.video),
            "screenshots": count(.smartAlbumScreenshots),
            "selfies": count(.smartAlbumSelfPortraits),
            "panoramas": count(.smartAlbumPanoramas),
            "live_photos": count(.smartAlbumLivePhotos),
            "bursts": count(.smartAlbumBursts),
        ])
    }

    // MARK: - export

    private static func export(_ call: NativeToolCall) -> Int32 {
        guard let id = call.value("--id") else {
            _ = call.help(help)
            return call.usage("export", "Required: --id")
        }
        var size = call.value("--size") ?? "original"
        if size == "full" { size = "original" } // older alias

        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else {
            return call.fail("export", .noData, "Asset not found")
        }
        let isVideo = asset.mediaType == .video
        // Local identifiers contain "/" and other characters unfit for a file name.
        let safeID = id.components(separatedBy: CharacterSet.alphanumerics.inverted).joined(separator: "_")

        let guestDir = "/var/senko/offloads"
        guard let hostDir = call.hostPathForWriting(guestDir) else {
            return call.fail("export", .invalidArgs, "Export directory is unavailable or read-only")
        }
        let files = FileManager.default
        if !files.fileExists(atPath: hostDir) {
            try? files.createDirectory(atPath: hostDir, withIntermediateDirectories: true)
        }

        if size == "original" {
            let resources = PHAssetResource.assetResources(for: asset)
            let wanted: PHAssetResourceType = isVideo ? .video : .photo
            guard let primary = resources.first(where: { $0.type == wanted }) ?? resources.first else {
                return call.fail("export", .internalError, "No exportable resource found for asset")
            }
            var ext = (primary.originalFilename as NSString).pathExtension
            if ext.isEmpty { ext = isVideo ? "mov" : "heic" }

            let guestPath = "\(guestDir)/\(safeID).\(ext.lowercased())"
            guard let hostPath = call.hostPathForWriting(guestPath) else {
                return call.usage("export", "Export path \(guestPath) is unavailable or read-only")
            }
            // writeData(for:toFile:) fails when the file exists.
            try? files.removeItem(atPath: hostPath)

            let options = PHAssetResourceRequestOptions()
            options.isNetworkAccessAllowed = true
            let failure = Box<Error?>(nil)
            let done = DispatchSemaphore(value: 0)
            PHAssetResourceManager.default().writeData(for: primary, toFile: URL(fileURLWithPath: hostPath), options: options) { error in
                failure.value = error
                done.signal()
            }
            guard done.wait(timeout: .now() + 60) == .success else {
                return call.fail("export", .internalError, timeoutError(60).localizedDescription)
            }
            if let error = failure.value { return call.fail("export", .internalError, error.localizedDescription) }

            let fileSize = (try? files.attributesOfItem(atPath: hostPath) as NSDictionary)?.fileSize() ?? 0
            var data: [String: Any] = [
                "path": guestPath,
                "size_bytes": fileSize,
                "width": asset.pixelWidth,
                "height": asset.pixelHeight,
                "media_type": isVideo ? "video" : "photo",
                "format": "original",
            ]
            if isVideo { data["duration"] = asset.duration }
            return call.ok("export", data)
        }

        // thumb / medium (anything else counts as medium): a JPEG re-encode.
        let targetSize = size == "thumb" ? CGSize(width: 200, height: 200) : CGSize(width: 1024, height: 1024)
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        // Synchronous request: the handler has run when this returns.
        let requested = Box<UIImage?>(nil)
        PHImageManager.default().requestImage(for: asset, targetSize: targetSize, contentMode: .aspectFit, options: options) { result, _ in
            requested.value = result
        }
        guard let image = requested.value else {
            return call.fail("export", .internalError, isVideo ? "Failed to export video poster frame" : "Failed to export image")
        }
        guard let jpeg = image.jpegData(compressionQuality: 0.85) else {
            return call.fail("export", .internalError, "Failed to encode JPEG")
        }

        let guestPath = "\(guestDir)/\(safeID).jpg"
        guard let hostPath = call.hostPathForWriting(guestPath) else {
            return call.usage("export", "Export path \(guestPath) is unavailable or read-only")
        }
        do {
            try jpeg.write(to: URL(fileURLWithPath: hostPath), options: .atomic)
        } catch {
            return call.fail("export", .internalError, error.localizedDescription)
        }

        var data: [String: Any] = [
            "path": guestPath,
            "size_bytes": jpeg.count,
            "width": Int(image.size.width),
            "height": Int(image.size.height),
            "media_type": isVideo ? "video" : "photo",
            "format": size,
        ]
        if isVideo { data["duration"] = asset.duration }
        return call.ok("export", data)
    }

    // MARK: - import

    /// Host path of an existing input file. Under the runtime the invocation
    /// resolves it (guest-absolute or relative to the guest cwd). Without one:
    /// host-absolute if that file exists, else guest-absolute mapped to the
    /// host, or relative to the current directory. Nil when nothing exists.
    private static func inputFile(_ call: NativeToolCall, _ path: String) -> String? {
        if path.isEmpty { return nil }
        if RustNativeInvocation.current != nil { return call.hostPath(path) }
        func isFile(_ candidate: String) -> Bool {
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: candidate, isDirectory: &isDirectory) && !isDirectory.boolValue
        }
        if path.hasPrefix("/") {
            if isFile(path) { return path }
            if let mapped = call.hostPath(path), isFile(mapped) { return mapped }
            return nil
        }
        let joined = (FileManager.default.currentDirectoryPath as NSString).appendingPathComponent(path)
        return isFile(joined) ? joined : nil
    }

    private static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "gif", "bmp", "tiff", "tif", "webp"]
    private static let videoExtensions: Set<String> = ["mov", "mp4", "m4v", "3gp", "avi"]

    /// `.photo` or `.video` by file extension; nil when unsupported.
    private static func resourceType(_ path: String) -> PHAssetResourceType? {
        let ext = (path as NSString).pathExtension.lowercased()
        if imageExtensions.contains(ext) { return .photo }
        if videoExtensions.contains(ext) { return .video }
        return nil
    }

    /// The user album with exactly this title.
    private static func userAlbum(named name: String) -> PHAssetCollection? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "localizedTitle == %@", name)
        return PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: options).firstObject
    }

    /// Creates a user album; its local identifier, or the error message.
    private static func createUserAlbum(_ name: String, seconds: TimeInterval = 10) -> Result<String?, Error> {
        let created = Box<String?>(nil)
        if let error = performChanges(seconds: seconds, {
            created.value = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: name)
                .placeholderForCreatedAssetCollection.localIdentifier
        }) {
            return .failure(error)
        }
        return .success(created.value)
    }

    /// `--album <id>` or `--album-name <name>` (created when missing). On
    /// failure, the exit code after printing the error.
    private static func targetAlbum(_ call: NativeToolCall, _ action: String, id: String?, name: String?)
        -> Result<PHAssetCollection?, ExitCode> {
        if let id {
            guard let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject else {
                return .failure(ExitCode(call.fail(action, .noData, "Album not found: \(id)")))
            }
            return .success(album)
        }
        guard let name else { return .success(nil) }
        if let album = userAlbum(named: name) { return .success(album) }
        let created = createUserAlbum(name)
        guard case .success(let newID?) = created else {
            let message: String
            if case .failure(let error) = created { message = error.localizedDescription } else { message = "Failed to create album" }
            return .failure(ExitCode(call.fail(action, .internalError, message)))
        }
        return .success(PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [newID], options: nil).firstObject)
    }

    private struct ExitCode: Error {
        let code: Int32
        init(_ code: Int32) { self.code = code }
    }

    private static func creationRequest(_ hostPath: String, video: Bool) -> PHObjectPlaceholder? {
        let fileURL = URL(fileURLWithPath: hostPath)
        let request = PHAssetCreationRequest.forAsset()
        let options = PHAssetResourceCreationOptions()
        options.originalFilename = fileURL.lastPathComponent
        request.addResource(with: video ? .video : .photo, fileURL: fileURL, options: options)
        return request.placeholderForCreatedAsset
    }

    private static func importFile(_ call: NativeToolCall, action: String) -> Int32 {
        // `import <path>` without --path works too: the path is the command's
        // only natural argument.
        guard let inputPath = call.value("--path") ?? call.positionals.first else {
            _ = call.help(help)
            return call.usage(action, "Required: a file path (positional or --path <file>)")
        }
        guard let hostPath = inputFile(call, inputPath) else {
            return call.fail(action, .noData, "File not found: \(inputPath)")
        }
        guard let type = resourceType(inputPath) else {
            return call.usage(action, "Unsupported file extension. Use an image (jpg/png/heic/gif/...) or video (mov/mp4/...).")
        }
        let isVideo = type == .video

        // --album (id) wins over --album-name.
        let album: PHAssetCollection?
        switch targetAlbum(call, action, id: call.value("--album"), name: call.value("--album-name")) {
        case .success(let found): album = found
        case .failure(let exit): return exit.code
        }

        let newID = Box<String?>(nil)
        if let error = performChanges(seconds: 60, {
            let placeholder = creationRequest(hostPath, video: isVideo)
            newID.value = placeholder?.localIdentifier
            if let album, let placeholder {
                PHAssetCollectionChangeRequest(for: album)?.addAssets([placeholder] as NSArray)
            }
        }) {
            return call.fail(action, .internalError, error.localizedDescription)
        }

        let id: String = newID.value ?? ""
        let data: [String: Any] = [
            "id": id,
            "path": inputPath,
            "media_type": isVideo ? "video" : "photo",
            "album": album.map(albumInfo) ?? NSNull(),
        ]
        return call.ok(action, data)
    }

    // MARK: - create-album / add-to-album

    private static func createAlbum(_ call: NativeToolCall) -> Int32 {
        guard let name = call.value("--name") else {
            _ = call.help(help)
            return call.usage("create-album", "Required: --name")
        }
        switch createUserAlbum(name) {
        case .success(let id): return call.ok("create-album", ["id": id ?? "", "name": name])
        case .failure(let error): return call.fail("create-album", .internalError, error.localizedDescription)
        }
    }

    private static func addToAlbum(_ call: NativeToolCall) -> Int32 {
        let albumID = call.value("--album"), albumName = call.value("--album-name")
        let assetsText = call.value("--assets"), pathsText = call.value("--paths")
        if albumID == nil, albumName == nil {
            _ = call.help(help)
            return call.usage("add-to-album", "Required: --album or --album-name")
        }
        if assetsText == nil, pathsText == nil {
            _ = call.help(help)
            return call.usage("add-to-album", "Required: --assets or --paths (or both)")
        }

        let album: PHAssetCollection?
        switch targetAlbum(call, "add-to-album", id: albumID, name: albumName) {
        case .success(let found): album = found
        case .failure(let exit): return exit.code
        }

        // Validate every file before changing anything.
        var files: [(host: String, video: Bool)] = []
        for raw in pathsText?.components(separatedBy: ",") ?? [] {
            let path = raw.trimmingCharacters(in: .whitespaces)
            if path.isEmpty { continue }
            guard let host = inputFile(call, path) else {
                return call.fail("add-to-album", .noData, "File not found: \(path)")
            }
            guard let type = resourceType(path) else {
                return call.usage("add-to-album", "Unsupported file extension: \(path)")
            }
            files.append((host, type == .video))
        }

        let assetIDs = assetsText?.components(separatedBy: ",") ?? []
        let existing = assetsText != nil ? PHAsset.fetchAssets(withLocalIdentifiers: assetIDs, options: nil) : nil

        // One change: import the files and add everything to the album.
        let importedIDs = Box<[String]>([])
        if let error = performChanges(seconds: 60, {
            var toAdd: [Any] = []
            for file in files {
                if let placeholder = creationRequest(file.host, video: file.video) {
                    toAdd.append(placeholder)
                    importedIDs.value.append(placeholder.localIdentifier)
                }
            }
            existing?.enumerateObjects { asset, _, _ in toAdd.append(asset) }
            if !toAdd.isEmpty, let album {
                PHAssetCollectionChangeRequest(for: album)?.addAssets(toAdd as NSArray)
            }
        }) {
            return call.fail("add-to-album", .internalError, error.localizedDescription)
        }

        return call.ok("add-to-album", [
            "album": albumInfo(album),
            "added_count": importedIDs.value.count + (existing?.count ?? 0),
            "imported_ids": importedIDs.value,
            "existing_ids": assetIDs,
        ])
    }

    // MARK: - favorite / delete

    private static func favorite(_ call: NativeToolCall) -> Int32 {
        guard let id = call.value("--id") else {
            _ = call.help(help)
            return call.usage("favorite", "Required: --id")
        }
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else {
            return call.fail("favorite", .noData, "Asset not found")
        }
        let favorite = !asset.isFavorite
        if let error = performChanges(seconds: 10, { PHAssetChangeRequest(for: asset).isFavorite = favorite }) {
            return call.fail("favorite", .internalError, error.localizedDescription)
        }
        return call.ok("favorite", ["id": id, "favorite": favorite])
    }

    private static func delete(_ call: NativeToolCall) -> Int32 {
        guard let ids = call.value("--ids") else {
            _ = call.help(help)
            return call.usage("delete", "Required: --ids")
        }
        guard call.has("--confirm") else {
            _ = call.help(help)
            return call.usage("delete", "--confirm flag is required to delete assets")
        }
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids.components(separatedBy: ","), options: nil)
        guard assets.count > 0 else { return call.fail("delete", .noData, "No matching assets found") }
        if let error = performChanges(seconds: 10, { PHAssetChangeRequest.deleteAssets(assets) }) {
            return call.fail("delete", .internalError, error.localizedDescription)
        }
        return call.ok("delete", ["deleted_count": assets.count])
    }
}

/// Mutable slot shared with a Photos callback.
private final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}
