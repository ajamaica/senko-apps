import Foundation

/// `senko-browser-use`: the in-app browser_use tool (WKWebView automation) as
/// a shell command, with the same actions and parameters. Mirrors Android's
/// BrowserUseOffloadHandler.
enum BrowserUseTool {
    static let name = "senko-browser-use"

    /// The action's own time: navigation alone allows up to 30 s; screenshot + snapshot can add more.
    static let actionSeconds: TimeInterval = 90
    /// How long the command waits for the bridge: the action, plus the tab's serial-gate wait behind another Senko
    /// action (one whose card is up, `BrowserTabPool.serialWaitSeconds`), plus the time a confirmation card may wait in
    /// the queue behind another (`BrowserActionGuard.queueSeconds`), plus the card's own time to answer once it shows
    /// (`answerSeconds`). Android: BrowserUseOffloadHandler.SHELL_WAIT_MS. Shorter, the shell job would end while the
    /// card is up, the bridge watcher would cancel it, and the model would hear "timed out" instead of "The user
    /// didn't answer".
    static let waitSeconds: TimeInterval = actionSeconds + BrowserTabPool.serialWaitSeconds
        + BrowserActionGuard.queueSeconds + BrowserActionGuard.answerSeconds

    static let help = """
        senko-browser-use - Run one action in Senko's in-app browser

        USAGE:
          senko-browser-use <action> [options]
          senko-browser-use --json '<json>'
          senko-browser-use --help

          Write the action first, then its options. With no arguments at all, this help
          is printed. The --json form takes the whole input as one JSON object,
          {"action": "...", ...}, with the field names of the app's browser_use tool. It
          wins over every other argument except --with-base64, --compact and -q/--quiet.
          A field is named like its option with underscores (--max-depth is max_depth),
          except --width (viewport_width), --height (viewport_height) and --user-agent
          (user_agent).

        ACTIONS:
          navigate --url <url>
              Load an address (required). Only http, https and senko addresses are
              opened; an address without "://" gets "https://" in front.
          screenshot [--full-page]
              Picture of the viewport. With --full-page, the whole scrollable page, cut
              off at 32768 pixels of height.
          click --selector <css>
          click --coordinate-x <n> --coordinate-y <n>
              Click an element or a point. One of the two forms is required.
          type --selector <css> --text <text>
              Replace the element's value with the text. Both options are required.
              Text that ends with a line break also presses Enter.
          get_text [--selector <css>]
              Text of the matching element; without --selector, the page's text. At
              most 10000 characters.
          scroll [--selector <css>] [--direction up|down] [--amount <px>]
              Scroll the page, or the element named by --selector. Default: down, by
              500 pixels.
          get_page_info
              Address, title, scroll position and viewport size of the page.
          execute_js --script <js>
              Run JavaScript in the page (required). The script is the body of an async
              function: hand the value back with return; await works. The user's
              "Website scripts" permission decides whether it runs (see CONSENT).
          find_elements --selector <css>
              List the elements that match the selector (required).
          hover --selector <css>
              Send mouse-over events to an element (required).
          get_readable
              The page's readable text. At most 10000 characters.
          set_user_agent --user-agent mobile_safari|desktop_safari|custom
              Change the browser's identity (required). custom uses the string saved
              in Browser settings, or the mobile Safari string when none is saved.
          set_viewport --width <n> --height <n>
          set_viewport --reset
              Page size for this chat's browser only. It takes precedence over the
              default from Browser settings until --reset, and survives an app restart.
              Both sides must be positive; a side above 8192 counts as 8192.
          get_backbone [--max-depth <n>]
              An outline of the page's structure. Default depth: 5.
          fetch --url <url>
              Fetch an address (required) from inside the current page and save what
              comes back as a file under /var/senko/browser/. A response larger than
              50 MB is refused.
          new_tab [--url <url>]
              Open a tab, at the address when one is given. At most 3 tabs can be open.
          close_tab [--tab-id <n>]
              Close a tab. Default: the current tab.
          list_tabs
              List the open tabs.
          get_cookies [--keywords <list>] [--fuzzy]
              Cookies of the current page's site; a page must be loaded. --keywords
              keeps a cookie whose name contains every word, ignoring case; separate
              the words with commas or spaces. The values are written to a shell file
              under /var/senko/offloads/; the output gives its path and the variable
              names, not the values.
          set_cookies --cookies '<json-array>'
          set_cookies --cookies-file <path>
              Store cookies; a page must be loaded. See COOKIES below.
          scroll_and_collect [--item-selector <css>] [--scroll-count <n>] [--amount <px>]
                             [--direction up|down] [--selector <css>]
              Scroll in steps and collect the text of the items passed on the way.
              --selector is the container to scroll, --item-selector the repeated
              item (found automatically without it). Default: 10 passes (20 at most)
              of 500 pixels, going down.
          wait_for_dom_stable [--timeout <seconds>]
              Wait until the page stops changing. Default: 10 seconds; the timeout is
              held between 1 and 240.

        CONSENT:
          execute_js follows the user's "Website scripts" permission (Settings >
          Permissions): it runs unasked, asks once for the chat, or is refused. A click,
          or a type that presses Enter, shows a confirmation the user must accept when
          it would submit a form, touches a form with a password or payment field, or
          when the page does not answer the check for that (it is then treated as a
          submit). The card waits up to 120 seconds for the answer once it shows, and
          may first queue up to 120 seconds more behind another card. Declined or
          unanswered, the action fails. Reading actions never ask.

        COOKIES (set_cookies):
          --cookies takes a JSON array of cookie objects; --cookies-file takes a file
          with the same content. One object with every field:
            [{"name": "sid", "value": "abc123", "domain": ".example.com", "path": "/",
              "secure": true, "http_only": true, "expires": 1893456000}]
          "name" and "value" are required, the others optional. "domain" defaults to the
          current page's host and "path" to "/"; "expires" is in Unix seconds. The
          aliases httpOnly, expirationDate and sameSite are accepted.
          --cookies-file also takes a Netscape cookies.txt (tab-separated, as curl, wget
          and browsers export it). The file form is the safer one: the shell does not
          touch the JSON's quotes and braces.

        OPTIONS FOR EVERY ACTION:
          --tab-id <n>      Tab to act on (default: the current tab). An id that is not
                            open acts on the current tab; only close_tab reports an
                            unknown id. It means nothing to new_tab and list_tabs
          --json '<json>'   The whole input as one JSON object (see USAGE)
          --with-base64     Also put the screenshot in the output as image_base64. Off by
                            default: screenshots are saved under /var/senko/browser/ and
                            referred to by path
          --help, -h        Print this help and exit with status 0; runs nothing else
          --compact         Print the JSON on one line, not indented with sorted keys
          -q, --quiet       Print only "data" ({} if none); on failure only "error"

        OUTPUT:
          A JSON envelope on standard output. Its "data" object holds:
            text               The result, as the agent would read it
            success            true (a failed action prints no "data")
            page_url           Address of the page, when there is one
            image_path         Saved JPEG's path in the guest, like
                               /var/senko/browser/screenshot_<ms>.jpg
            senko_url          senko://browser/<file name>, a stable reference to the
                               picture for other tools
            image_base64       The picture itself, with --with-base64 or when it could
                               not be saved
            fetched_file       fetch: the saved file's name
            fetched_bytes      fetch: its size in bytes
            fetched_path       fetch: its path under /var/senko/browser/
            fetched_senko_url  fetch: senko://browser/<file name>
          When an action fails, the envelope carries "error" with the action's message
          instead of "data", and the exit status is 1. A command line that could not be
          understood exits with 2.

        EXAMPLES:
          senko-browser-use navigate --url https://example.com
          senko-browser-use screenshot
          senko-browser-use screenshot --full-page
          senko-browser-use click --selector "button[type=submit]"
          senko-browser-use type --selector "input[name=q]" --text "weather tomorrow"
          senko-browser-use execute_js --script "return document.title"
          senko-browser-use get_cookies --keywords session
          senko-browser-use set_cookies --cookies-file /var/senko/workspace/cookies.json
          senko-browser-use --json '{"action":"scroll","direction":"down","amount":800}'

        """

    static func run(_ call: NativeToolCall) -> Int32 {
        // A bare invocation shows the full help so users discover the command.
        if call.argv.count <= 1 || call.wantsHelp { return call.help(help) }

        let input: [String: Any]
        switch buildInput(call) {
        case .failure(let message): return call.usage("execute", message.text)
        case .success(let built): input = built
        }
        guard JSONSerialization.isValidJSONObject(input),
              let json = try? JSONSerialization.data(withJSONObject: input),
              let text = String(data: json, encoding: .utf8) else {
            return call.fail("execute", .internalError, "failed to serialize input")
        }

        let reply = BrowserReply()
        let done = DispatchSemaphore(value: 0)
        BrowserUseOffloadBridge.execute(withJson: text, withBase64: call.has("--with-base64")) { data in
            reply.set(data)
            done.signal()
        }
        guard done.wait(timeout: .now() + waitSeconds) == .success, let result = reply.value else {
            return call.fail("execute", .internalError, "browser action timed out after \(Int(waitSeconds))s")
        }

        let action = input["action"] as? String ?? "execute"
        guard result.success else {
            return call.fail(action, .internalError, result.text)
        }
        return call.ok(action, result.jsonObject)
    }

    private struct Message: Error { let text: String }

    /// The browser_use input object from the options; `--json` wins over everything else.
    private static func buildInput(_ call: NativeToolCall) -> Result<[String: Any], Message> {
        if let json = call.value("--json") {
            do {
                guard let object = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
                    return .failure(Message(text: "--json is not a JSON object: unknown"))
                }
                return .success(object)
            } catch {
                return .failure(Message(text: "--json is not a JSON object: \(error.localizedDescription)"))
            }
        }
        guard let action = call.subcommand else { return .failure(Message(text: "missing <action>. Use --help for usage.")) }

        var input: [String: Any] = ["action": action]
        let strings = [("--url", "url"), ("--selector", "selector"), ("--text", "text"), ("--direction", "direction"),
                       ("--script", "script"), ("--item-selector", "item_selector")]
        for (option, key) in strings {
            if let value = call.value(option) { input[key] = value }
        }
        if let agent = call.value("--user-agent", "--ua") { input["user_agent"] = agent }

        // Integer options, with their underscore spellings.
        let integers: [(String, String?, String)] = [
            ("--coordinate-x", "--x", "coordinate_x"),
            ("--coordinate-y", "--y", "coordinate_y"),
            ("--amount", nil, "amount"),
            ("--max-depth", "--max_depth", "max_depth"),
            ("--tab-id", "--tab_id", "tab_id"),
            ("--scroll-count", "--scroll_count", "scroll_count"),
            ("--timeout", nil, "timeout"),
            ("--width", nil, "viewport_width"),
            ("--height", nil, "viewport_height"),
        ]
        for (primary, alternate, key) in integers {
            if let raw = call.value(primary) ?? alternate.flatMap({ call.value($0) }) { input[key] = (raw as NSString).integerValue }
        }

        // Comma- or whitespace-separated, for get_cookies / scroll_and_collect.
        if let raw = call.value("--keywords") {
            let tokens = raw.components(separatedBy: CharacterSet(charactersIn: ", \t\n"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !tokens.isEmpty { input["keywords"] = tokens }
        }

        // set_cookies: a JSON array inline, or from --cookies-file to dodge the
        // shell's mangling of the JSON's quotes and braces. A parse failure is an
        // explicit error: a dropped array used to read as a confusing "array is empty".
        let cookiesFile = call.value("--cookies-file")
        var cookies = call.value("--cookies")
        if let cookiesFile {
            guard let host = RustNativeInvocation.current != nil ? call.hostPath(cookiesFile) : cookiesFile else {
                return .failure(Message(text: "--cookies-file: guest file is unavailable"))
            }
            do {
                cookies = try String(contentsOfFile: host, encoding: .utf8)
            } catch {
                return .failure(Message(text: "--cookies-file: could not read '\(cookiesFile)': \(error.localizedDescription)"))
            }
        }
        if let cookies {
            if let array = (try? JSONSerialization.jsonObject(with: Data(cookies.utf8))) as? [Any] {
                input["cookies"] = array
            } else if let netscape = netscapeCookies(cookies) {
                input["cookies"] = netscape
            } else {
                return .failure(Message(text: cookiesHelp))
            }
        }

        if call.has("--fuzzy") { input["fuzzy"] = true }
        if call.has("--reset") { input["reset"] = true }
        if call.has("--full-page", "--full_page", "--fullpage") { input["full_page"] = true }
        return .success(input)
    }

    private static let cookiesHelp =
        "--cookies (or --cookies-file content) must be a JSON ARRAY of cookie "
        + "objects, or a Netscape cookies.txt file. JSON object fields: name + "
        + "value (required); optional domain (defaults to current page host), "
        + "path (defaults to \"/\"), secure (bool), http_only (bool, alias "
        + "httpOnly), expires (unix seconds, alias expirationDate), sameSite. "
        + "e.g. '[{\"name\":\"sid\",\"value\":\"abc\",\"domain\":\".x.com\",\"secure\":true}]'. "
        + "If the shell is mangling the quotes, write the JSON array to a file "
        + "and pass --cookies-file <path>."

    /// A Netscape cookies.txt (curl/wget/browser export) as the cookie objects
    /// set_cookies takes, or nil when it has no valid rows. One cookie per line,
    /// 7 TAB-separated fields: domain, includeSubdomains, path, secure, expires,
    /// name, value. `#` lines are comments, except curl's `#HttpOnly_<domain>`.
    private static func netscapeCookies(_ text: String) -> [[String: Any]]? {
        var cookies: [[String: Any]] = []
        for line in text.components(separatedBy: .newlines) {
            var row = line.trimmingCharacters(in: .whitespaces)
            if row.isEmpty { continue }
            var httpOnly = false
            if row.hasPrefix("#HttpOnly_") {
                httpOnly = true
                row = String(row.dropFirst("#HttpOnly_".count))
            } else if row.hasPrefix("#") {
                continue
            }
            let fields = row.components(separatedBy: "\t")
            guard fields.count >= 7, !fields[5].isEmpty else { continue }
            var cookie: [String: Any] = ["name": fields[5], "value": fields[6], "domain": fields[0], "path": fields[2]]
            if fields[3].uppercased() == "TRUE" { cookie["secure"] = true }
            if httpOnly { cookie["http_only"] = true }
            let expires = (fields[4] as NSString).longLongValue
            if expires > 0 { cookie["expires"] = expires }
            cookies.append(cookie)
        }
        return cookies.isEmpty ? nil : cookies
    }
}

/// The bridge's reply, handed from its completion to the waiting handler thread.
private final class BrowserReply: @unchecked Sendable {
    private let lock = NSLock()
    private var result: BrowserBridgeResult?
    var value: BrowserBridgeResult? { lock.lock(); defer { lock.unlock() }; return result }
    func set(_ data: BrowserBridgeResult) { lock.lock(); result = data; lock.unlock() }
}
