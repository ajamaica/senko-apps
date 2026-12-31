import UIKit
import WebKit

// `browser_use` actions on one tab (browser-automation spec §4). Every action
// captures the web view it started on, so a rebuild mid-action cannot mix two
// pages; a rebuilt-away web view just makes the rest of the action fail.

extension BrowserUseManager {

    /// Actions that get the post-action settle (§4.1).
    static let settlingActions: Set<BrowserAction> = [.navigate, .click, .type, .scroll, .scrollAndCollect, .hover]

    /// Runs one action. Navigation failures throw; everything else comes back
    /// as a result (failures with `success == false`).
    func execute(action input: BrowserActionInput) async throws -> BrowserActionResult {
        Task { await CookieBackupStore.shared.syncIfNeeded() }
        let view = webView
        var baseline = view.url?.absoluteString ?? currentURL
        var result: BrowserActionResult
        switch input.action {
        case .navigate:
            let (r, landed) = try await navigate(input.url, in: view)
            result = r
            baseline = landed
        case .screenshot:
            result = await screenshot(fullPage: input.fullPage == true, in: view)
        case .click:
            result = await click(input, in: view)
        case .type:
            result = await type(input, in: view)
        case .getText:
            result = await run(BrowserUseJS.getText(selector: nonEmpty(input.selector)), in: view,
                               deadline: Self.executeJSDeadline)
        case .getReadable:
            result = await run(BrowserUseJS.getReadable(), in: view, deadline: Self.executeJSDeadline)
        case .getBackbone:
            result = await run(BrowserUseJS.getBackbone(maxDepth: input.maxDepth ?? 5), in: view,
                               deadline: Self.executeJSDeadline)
        case .getPageInfo:
            result = await run(BrowserUseJS.getPageInfo(), in: view, deadline: Self.readDeadline)
        case .findElements:
            guard let selector = nonEmpty(input.selector) else { return .error("find_elements requires 'selector'") }
            result = await run(BrowserUseJS.findElements(selector: selector), in: view, deadline: Self.readDeadline)
        case .hover:
            guard let selector = nonEmpty(input.selector) else { return .error("hover requires 'selector'") }
            result = await run(BrowserUseJS.hover(selector: selector), in: view, deadline: Self.readDeadline)
        case .scroll:
            result = await run(BrowserUseJS.scroll(direction: input.direction ?? .down, amount: input.amount ?? 500,
                                                   selector: nonEmpty(input.selector)),
                               in: view, deadline: Self.executeJSDeadline, async: true)
        case .scrollAndCollect:
            result = await run(BrowserUseJS.scrollAndCollect(direction: input.direction ?? .down,
                                                             amount: input.amount ?? 500,
                                                             scrollCount: input.scrollCount ?? 10,
                                                             selector: nonEmpty(input.selector),
                                                             itemSelector: nonEmpty(input.itemSelector)),
                               in: view, deadline: Self.longActionDeadline, async: true)
        case .executeJS:
            result = await executeJS(input.script, in: view)
        case .waitForDomStable:
            result = await waitForDOMStable(timeout: input.timeout, in: view)
        case .fetch:
            result = await fetch(input.url, in: view)
        case .getCookies:
            result = await getCookies(keywords: input.keywords, fuzzy: input.fuzzy ?? true, in: view)
        case .setCookies:
            result = await setCookies(input.cookies, in: view)
        case .setUserAgent:
            guard let profile = input.userAgent else {
                return .error("set_user_agent requires 'user_agent' (mobile_safari, desktop_safari or custom)")
            }
            setUserAgent(profile: profile, customString: customUserAgent)
            result = BrowserActionResult(
                text: "Switched to \(profile.rawValue) (\(Int(viewportSize.width))x\(Int(viewportSize.height)))")
        case .setViewport, .newTab, .closeTab, .listTabs:
            return .error("\(input.action.rawValue) is handled by the tab pool; it cannot run on a single tab")
        }
        guard Self.settlingActions.contains(input.action), result.success else { return result }
        return await settle(result, baseline: baseline, in: view)
    }

    // MARK: - Script runners

    func nonEmpty(_ s: String?) -> String? {
        guard let s, !s.isEmpty else { return nil }
        return s
    }

    /// Runs a page script (expression, or async body when `async`) and
    /// formats its JSON result.
    func run(_ js: String, in view: WKWebView, deadline: TimeInterval, async: Bool = false) async -> BrowserActionResult {
        do {
            let value = async
                ? try await BrowserScript.callAsync(js, in: view, deadline: deadline)
                : try await BrowserScript.evaluate(js, in: view, deadline: deadline)
            return BrowserResultFormatter.result(fromScript: value)
        } catch {
            return scriptFailure(error)
        }
    }

    func scriptFailure(_ error: Error) -> BrowserActionResult {
        switch error as? BrowserScriptError {
        case .timedOut(let seconds)?:
            return .error("The page's JavaScript thread seems blocked: no reply within \(BrowserClock.wholeSeconds(seconds)) seconds. "
                          + "Wait a moment and retry, reload the page, or open a new tab.")
        case .exception(let message)?:
            return .error("JavaScript error: \(message)")
        case nil:
            return .error("JavaScript error: \(error.localizedDescription)")
        }
    }

    /// A value read with the read deadline; nil on any failure.
    func read(_ js: String, in view: WKWebView) async -> Any? {
        guard let value = try? await BrowserScript.evaluate(js, in: view, deadline: Self.readDeadline) else { return nil }
        return value
    }

    // MARK: - click / type (§4.4, §4.5)

    private func click(_ input: BrowserActionInput, in view: WKWebView) async -> BrowserActionResult {
        if let selector = nonEmpty(input.selector) {
            return await run(BrowserUseJS.click(selector: selector), in: view, deadline: Self.readDeadline)
        }
        guard let x = input.coordinateX, let y = input.coordinateY else {
            return .error("click requires 'selector' or 'coordinate_x'/'coordinate_y'")
        }
        return await run(BrowserUseJS.clickCoordinate(x: x, y: y), in: view, deadline: Self.readDeadline)
    }

    private func type(_ input: BrowserActionInput, in view: WKWebView) async -> BrowserActionResult {
        guard let selector = nonEmpty(input.selector), let text = input.text else {
            return .error("type requires 'selector' and 'text'")
        }
        let result = await run(BrowserUseJS.type(selector: selector, text: text), in: view,
                               deadline: Self.executeJSDeadline)
        if view === webView { releaseWebViewKeyboard() }
        return result
    }

    // MARK: - execute_js (§4.11)

    private func executeJS(_ script: String?, in view: WKWebView) async -> BrowserActionResult {
        guard let script, !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .error("execute_js requires 'script'")
        }
        noteAgentScript(in: view)
        // Again at its end: a page that commits as the script starts clears the mark, and may be the one it ran in.
        defer { noteAgentScript(in: view) }
        do {
            let value = try await BrowserScript.callAsync(BrowserJSReturn.wrap(script), in: view,
                                                          deadline: Self.executeJSDeadline)
            return BrowserActionResult(text: BrowserJSReturn.stringify(value))
        } catch BrowserScriptError.timedOut(let seconds) {
            return .error("execute_js did not finish within \(BrowserClock.wholeSeconds(seconds)) seconds. The script may be blocking the "
                          + "page's main thread or awaiting a promise that never settles; it may still be running in the page.")
        } catch {
            return scriptFailure(error)
        }
    }

    // MARK: - navigate (§4.2)

    /// Loads the URL and waits. Returns the result and the URL the page
    /// landed on (the baseline for the settle's URL-change check).
    private func navigate(_ raw: String?, in view: WKWebView) async throws -> (BrowserActionResult, String) {
        guard var address = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !address.isEmpty else {
            return (.error("navigate requires 'url'"), "")
        }
        if !address.contains("://") { address = "https://" + address }
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased() else {
            return (.error("Invalid URL: \(address)"), "")
        }
        guard ["http", "https", "senko"].contains(scheme) else {
            return (.error("Unsupported URL scheme '\(scheme)'. navigate opens http, https and senko URLs only."), "")
        }
        if scheme == "http" || scheme == "https" { CookieBackupStore.shared.noteVisit(url: url) }

        // A search engine this network does not carry (Google in mainland China) gets one try;
        // the same search then runs on the fallback engine, and later searches go there directly.
        var target = url
        var detour: String?
        var outcome: NavigationOutcome
        if let host = url.host, BrowserSearchFallback.isKnownUnreachable(host), let other = Self.searchFallback(url) {
            target = other
            detour = Self.detourNote(from: url, to: other)
            outcome = try await loadAndWait(other, in: view)
        } else {
            let first: Result<NavigationOutcome, Error>
            do { first = .success(try await loadAndWait(url, in: view)) } catch { first = .failure(error) }
            if Self.wasNotReached(first), let other = Self.searchFallback(url),
               let second = try? await loadAndWait(other, in: view), second != .noResponse {
                if let host = url.host { BrowserSearchFallback.noteUnreachable(host) }
                target = other
                detour = Self.detourNote(from: url, to: other)
                outcome = second
            } else {
                outcome = try first.get()
            }
        }
        if outcome == .noResponse {
            // Nothing arrived, so there is no page: stop the load and show the tab's error card.
            view.stopLoading()
            if view === webView {
                isLoading = false
                loadError = WebLoadError(error: URLError(.timedOut, userInfo: [NSURLErrorFailingURLErrorKey: target]), failedURL: target)
            }
            return (.error(Self.noResponseMessage(for: target)), "")
        }
        if view === webView {
            refreshPageState(from: view)
            isLoading = false
        }

        let landed = view.url?.absoluteString ?? target.absoluteString
        let meta = BrowserResultFormatter.dictionary(from: await read(BrowserUseJS.pageMetadata(), in: view))
        var lines = ["Navigated to \(landed)"]
        lines += metadataLines(meta, title: view.title)
        var text = lines.joined(separator: "\n")
        if outcome == .timedOut {
            text = "Navigation did not finish within \(BrowserClock.wholeSeconds(Self.navigationTimeout)) seconds. The page may still be "
                + "loading, so the content below may be partial or stale.\n\n" + text
        }
        if let detour { text = detour + "\n\n" + text }
        return (BrowserActionResult(text: text), landed)
    }

    /// Starts the load and waits for it to finish, fail, become a download, or run out of time.
    private func loadAndWait(_ url: URL, in view: WKWebView) async throws -> NavigationOutcome {
        failPendingNavigation(Self.navigationError(-3005, "Superseded by a newer navigation."))
        let box = BrowserOnce<NavigationOutcome>()
        pendingNavigation = box
        pendingNavigationFamily = []
        pendingNavigationAnswered = false
        defer { if pendingNavigation === box { pendingNavigation = nil; pendingNavigationFamily = [] } }
        return try await box.wait { box in
            if let navigation = load(url, in: view, movesSearch: false) { pendingNavigationFamily.insert(ObjectIdentifier(navigation)) }
            // A load WebKit is still waiting on with no page committed has had no answer.
            // (A jump within the page commits nothing either, but is not loading.)
            let unanswered: @MainActor () -> Bool = { [weak self, weak view] in
                guard let self, let view, self.pendingNavigation === box else { return false }
                return !self.pendingNavigationAnswered && view.isLoading
            }
            BrowserClock.after(Self.responseTimeout) { if unanswered() { box.finish(.success(.noResponse)) } }
            BrowserClock.after(Self.navigationTimeout) { box.finish(.success(unanswered() ? .noResponse : .timedOut)) }
        }
    }

    /// Whether the site was never reached: it sent nothing in time, or the connection itself failed.
    static func wasNotReached(_ result: Result<NavigationOutcome, Error>) -> Bool {
        switch result {
        case .success(let outcome): return outcome == .noResponse
        case .failure(let error): return (error as NSError).domain == NSURLErrorDomain
        }
    }

    static func noResponseMessage(for url: URL) -> String {
        "\(url.host ?? url.absoluteString) did not respond within \(BrowserClock.wholeSeconds(responseTimeout)) seconds, so no page was loaded. "
            + "The site may be blocked or unreachable on this network, and trying it again is unlikely to help. Use a different site."
    }

    static func detourNote(from url: URL, to other: URL) -> String {
        "\(url.host ?? "The search engine") cannot be reached on this network, so this search ran on \(other.host ?? "another engine") instead. "
            + "Use \(other.host ?? "it") for further searches."
    }

    /// Title, viewport, page size and scroll lines from the metadata script.
    private func metadataLines(_ meta: [String: Any]?, title: String?) -> [String] {
        var lines: [String] = []
        let t = (meta?["title"] as? String) ?? title ?? ""
        if !t.isEmpty { lines.append("Title: \(t)") }
        let vw = BrowserResultFormatter.int(meta?["viewportWidth"]) ?? Int(viewportSize.width)
        let vh = BrowserResultFormatter.int(meta?["viewportHeight"]) ?? Int(viewportSize.height)
        lines.append("Viewport: \(vw)x\(vh)")
        let pw = BrowserResultFormatter.int(meta?["pageWidth"]) ?? 0
        let ph = BrowserResultFormatter.int(meta?["pageHeight"]) ?? 0
        if pw != 0 || ph != 0 { lines.append("Page size: \(pw)x\(ph)") }
        if let meta {
            let sx = BrowserResultFormatter.int(meta["scrollX"]) ?? 0, sy = BrowserResultFormatter.int(meta["scrollY"]) ?? 0
            lines.append("Scroll position: (\(sx), \(sy))")
        }
        return lines
    }

    // MARK: - screenshot (§4.3)

    private func screenshot(fullPage: Bool, in view: WKWebView) async -> BrowserActionResult {
        let width = Int(viewportSize.width), viewHeight = Int(viewportSize.height)
        var height = viewHeight
        var originalHeight: Int?
        if fullPage, let h = BrowserResultFormatter.int(await read(BrowserUseJS.fullPageHeight(), in: view)) {
            let full = max(h, viewHeight)
            if full > Self.fullPageHeightCap {
                originalHeight = full
                height = Self.fullPageHeightCap
            } else {
                height = full
            }
        }
        let capture = await self.capture(view, size: CGSize(width: width, height: height), eagerImages: fullPage)
        let image: UIImage
        switch capture {
        case .failure(let error): return .error("Screenshot failed: \(error.localizedDescription)")
        case .success(let captured): image = captured
        }
        if view === webView { lastScreenshot = image }
        guard let jpeg = image.jpegData(compressionQuality: 0.8) else { return .error("Screenshot failed: could not encode JPEG") }
        let path = Self.writeTemporaryImage(jpeg, prefix: "screenshot")

        let meta = BrowserResultFormatter.dictionary(from: await read(BrowserUseJS.pageMetadata(), in: view))
        let pixelW = Int((image.size.width * image.scale).rounded()), pixelH = Int((image.size.height * image.scale).rounded())
        var lines = ["Screenshot captured", "URL: \(view.url?.absoluteString ?? currentURL)"]
        let title = (meta?["title"] as? String) ?? view.title ?? ""
        if !title.isEmpty { lines.append("Title: \(title)") }
        lines.append("Image: \(pixelW)x\(pixelH) (\(jpeg.count / 1024) KB)")
        lines.append("Viewport: \(width)x\(viewHeight)")
        if let meta {
            let pw = BrowserResultFormatter.int(meta["pageWidth"]) ?? 0, ph = BrowserResultFormatter.int(meta["pageHeight"]) ?? 0
            if pw != 0 || ph != 0 { lines.append("Page size: \(pw)x\(ph)") }
            let sx = BrowserResultFormatter.int(meta["scrollX"]) ?? 0, sy = BrowserResultFormatter.int(meta["scrollY"]) ?? 0
            lines.append("Scroll position: (\(sx), \(sy))")
        }
        if fullPage {
            lines.append("Full page: true")
            if let originalHeight {
                lines.append("Truncated: true (page height \(originalHeight) px exceeds the \(Self.fullPageHeightCap) px cap; captured the top \(Self.fullPageHeightCap) px)")
            }
        }
        return BrowserActionResult(text: lines.joined(separator: "\n"), base64Image: jpeg.base64EncodedString(),
                                   imageFilePath: path)
    }

    /// Snapshots the top `size` CSS px of the page at one image pixel per CSS
    /// px. The frame is resized for the capture when needed and always put
    /// back.
    func capture(_ view: WKWebView, size: CGSize, eagerImages: Bool) async -> Result<UIImage, Error> {
        let previous = view.frame
        let resized = abs(previous.width - size.width) > 0.5 || abs(previous.height - size.height) > 0.5
        if resized {
            view.frame = CGRect(origin: previous.origin, size: size)
            view.layoutIfNeeded()
            await BrowserClock.sleep(milliseconds: 120)
        }
        if eagerImages {
            _ = try? await BrowserScript.callAsync(BrowserUseJS.eagerLazyImages(), in: view, deadline: Self.readDeadline)
        }
        let config = WKSnapshotConfiguration()
        config.rect = CGRect(origin: .zero, size: size)
        let scale = max(view.window?.screen.scale ?? view.traitCollection.displayScale, 1)
        config.snapshotWidth = NSNumber(value: Double(size.width / scale))
        let box = BrowserOnce<UIImage>()
        let result: Result<UIImage, Error>
        do {
            let image = try await box.wait { box in
                view.takeSnapshot(with: config) { image, error in
                    if let image { box.finish(.success(image)) } else {
                        box.finish(.failure(error ?? Self.navigationError(-3010, "WebKit returned no image")))
                    }
                }
                BrowserClock.after(Self.readDeadline) {
                    box.finish(.failure(Self.navigationError(-3011, "the page did not render within \(BrowserClock.wholeSeconds(Self.readDeadline)) seconds")))
                }
            }
            result = .success(image)
        } catch {
            result = .failure(error)
        }
        if resized {
            view.frame = previous
            view.layoutIfNeeded()
        }
        return result
    }

    /// Writes a JPEG to `tmp/browser_screenshots/<prefix>_<ms>.jpg`; nil when
    /// the write fails.
    static func writeTemporaryImage(_ data: Data, prefix: String) -> String? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("browser_screenshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var ms = Int64((Date().timeIntervalSince1970 * 1000).rounded(.down))
        var file = folder.appendingPathComponent("\(prefix)_\(ms).jpg")
        while FileManager.default.fileExists(atPath: file.path) {
            ms += 1
            file = folder.appendingPathComponent("\(prefix)_\(ms).jpg")
        }
        do { try data.write(to: file, options: .atomic) } catch { return nil }
        return file.path
    }

    // MARK: - Post-action settle (§4.1)

    private func settle(_ result: BrowserActionResult, baseline: String, in view: WKWebView) async -> BrowserActionResult {
        let summary = await domChangeSummary(in: view)
        var snapshotPath: String?
        if case .success(let image) = await capture(view, size: viewportSize, eagerImages: false) {
            if view === webView { lastScreenshot = image }
            snapshotPath = image.jpegData(compressionQuality: 0.7).flatMap { Self.writeTemporaryImage($0, prefix: "snapshot") }
        }
        var text = result.text
        let line = BrowserResultFormatter.domChangeLine(summary)
        if !line.isEmpty { text += "\n" + line }
        let now = view.url?.absoluteString ?? ""
        if Self.urlChanged(from: baseline, to: now) {
            text += "\n[URL Changed] The page URL changed from \(baseline) to \(now). "
                + "Take a screenshot to see the new page before continuing."
        }
        return BrowserActionResult(text: text, success: result.success, imageFilePath: snapshotPath)
    }

    /// Both URLs known and different once their fragments are dropped.
    static func urlChanged(from old: String, to new: String) -> Bool {
        func strip(_ s: String) -> String { s.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? s }
        guard !old.isEmpty, !new.isEmpty else { return false }
        return strip(old) != strip(new)
    }

    /// Watches DOM mutations until they settle (3 polls whose change count
    /// does not grow, 5 s at most) and returns the recorder's summary; nil
    /// when the page could not be observed.
    private func domChangeSummary(in view: WKWebView) async -> [String: Any]? {
        guard await read(BrowserUseJS.domChangeInstall(), in: view) != nil else { return nil }
        let start = Date()
        var last = 0, previousDelta = Int.max, stableRuns = 0
        while Date().timeIntervalSince(start) < 5, !Task.isCancelled {
            await BrowserClock.sleep(milliseconds: Self.settlePollMilliseconds)
            guard let count = BrowserResultFormatter.int(await read(BrowserUseJS.domChangeCount(), in: view)),
                  count >= 0 else { break }
            let delta = count - last
            last = count
            stableRuns = delta <= previousDelta ? stableRuns + 1 : 0
            previousDelta = delta
            if stableRuns >= 3 { break }
        }
        return BrowserResultFormatter.dictionary(from: await read(BrowserUseJS.domChangeRead(), in: view))
    }

    // MARK: - wait_for_dom_stable (§4.19)

    private func waitForDOMStable(timeout: Int?, in view: WKWebView) async -> BrowserActionResult {
        // Capped below the pool's dead ceiling so a long wait cannot kill the tab.
        let limit = Double(min(max(timeout ?? 10, 1), Int(BrowserClock.wholeSeconds(Self.longActionDeadline))))
        do {
            _ = try await BrowserScript.evaluate(BrowserUseJS.domStableInstall(), in: view, deadline: Self.readDeadline)
        } catch {
            return scriptFailure(error)
        }
        func seconds(_ s: Double) -> String { String(format: "%.1f", s) }
        let start = Date()
        var previous = Int.max, runs = 0, quiet = 0, total = 0, samples = 0
        while true {
            await BrowserClock.sleep(milliseconds: 500)
            let elapsed = Date().timeIntervalSince(start)
            if elapsed >= limit || Task.isCancelled {
                _ = await read(BrowserUseJS.domStableDisconnect(), in: view)
                return BrowserActionResult(text: "DOM wait timed out after \(seconds(limit))s (still changing, "
                                           + "\(total) total mutations, \(samples) samples)")
            }
            let reading: Any?
            do {
                reading = try await BrowserScript.evaluate(BrowserUseJS.domStableRead(), in: view,
                                                           deadline: Self.readDeadline)
            } catch BrowserScriptError.timedOut(let s) {
                // No reply: the page is blocked, not settled. (No disconnect:
                // it would wait on the same blocked thread; the next install
                // resets the counter.)
                return scriptFailure(BrowserScriptError.timedOut(seconds: s))
            } catch {
                // The evaluation was torn down (navigation mid-read).
                reading = nil
            }
            // -1 (or no number): the counter is gone, so the page context changed.
            guard let count = BrowserResultFormatter.int(reading), count >= 0 else {
                return BrowserActionResult(text: "DOM considered stable after \(seconds(elapsed))s (page context changed)")
            }
            total += count
            samples += 1
            runs = count <= previous ? runs + 1 : 0
            quiet = count == 0 ? quiet + 1 : 0
            previous = count
            if quiet >= 3 || runs >= 3 {
                _ = await read(BrowserUseJS.domStableDisconnect(), in: view)
                let how = quiet >= 3 ? "fully quiet" : "gradient settled at \(count)/interval"
                return BrowserActionResult(text: "DOM stable after \(seconds(elapsed))s (\(how), \(total) total mutations, "
                                           + "\(samples) samples)")
            }
        }
    }
}

// MARK: - Submit intent

extension BrowserUseManager {
    /// Whether `input` would submit a form (`BrowserSubmitIntent`), read from the page before the action runs: nil for
    /// anything but a click (by selector or point) or a type that ends with Enter. A page that doesn't answer within
    /// `limits.scriptDeadlineSeconds` gets `.unknown`, so the caller asks.
    func submitIntent(for input: BrowserActionInput) async -> BrowserSubmitIntent? {
        // The same selector check as click(_:in:) and type(_:in:), so the intent reads the element the action will hit.
        let selector = nonEmpty(input.selector)
        let script: String
        switch input.action {
        case .click:
            if let selector {
                script = BrowserUseJS.submitIntentScript(selector: selector, x: nil, y: nil, pressesEnter: false)
            } else if let x = input.coordinateX, let y = input.coordinateY {
                script = BrowserUseJS.submitIntentScript(selector: nil, x: x, y: y, pressesEnter: false)
            } else {
                return nil
            }
        case .type:
            guard let selector, BrowserSubmitIntent.pressesEnter(input.text) else { return nil }
            script = BrowserUseJS.submitIntentScript(selector: selector, x: nil, y: nil, pressesEnter: true)
        default:
            return nil
        }
        let deadline = TimeInterval(BrowserAsk.Limits.scriptDeadlineSeconds)
        guard let value = try? await BrowserScript.evaluate(script, in: webView, deadline: deadline) as? String,
              let intent = try? JSONDecoder().decode(BrowserSubmitIntent.self, from: Data(value.utf8)) else { return .unknown }
        return intent
    }
}
