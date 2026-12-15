import Foundation

/// `execute_js` plumbing (browser-automation spec §4.11): the async wrapper
/// that runs the agent's script and normalises its result inside the page,
/// and the native stringifier that turns the bridged value into text.
enum BrowserJSReturn {

    /// Depth at which the in-page normaliser stops (marker `[max depth]`).
    static let pageDepthLimit = 32
    /// Items taken from a non-array iterable.
    static let iterableLimit = 1000
    /// Values the normaliser visits before it starts writing `[truncated]`.
    /// Keeps `return window` and similar from walking the whole heap.
    static let valueBudget = 50_000
    /// Native nesting cap for the stringifier.
    static let nativeDepthLimit = 64
    static let nativeDepthMarker = "[truncated: nesting deeper than 64 levels]"

    /// A `callAsyncJavaScript` body that runs `script` as the body of an async
    /// function (so `await` and `return` work), awaits it, and returns a
    /// JSON-compatible version of the result. DOM objects, rects, errors,
    /// cycles and the like are normalised in the page, because WebKit crashes
    /// or drops data when it bridges them itself.
    static func wrap(_ script: String) -> String {
        """
        const __senkoValue = await (async function () {
        \(script)
        \n}).call(globalThis);
        \(normaliser)
        try { return __senkoNormalise(__senkoValue); } catch (e) { return __senkoValue; }
        """
    }

    /// In-page normaliser (see the table in spec §4.11).
    static let normaliser = """
    function __senkoNormalise(root) {
      var OMIT = {}, path = [], budget = \(valueBudget);
      function isNode(v) { return typeof Node !== 'undefined' && v instanceof Node; }
      function norm(v, depth) {
        if (v === null || v === undefined) return null;
        var t = typeof v;
        if (t === 'number') return isFinite(v) ? v : String(v);
        if (t === 'string' || t === 'boolean') return v;
        if (t === 'bigint') return v.toString();
        if (t === 'function' || t === 'symbol') return OMIT;
        if (--budget < 0) return '[truncated]';
        if (depth >= \(pageDepthLimit)) return '[max depth]';
        if (path.indexOf(v) >= 0) return '[circular]';
        path.push(v);
        try {
          if (typeof v.toJSON === 'function') {
            var j = v.toJSON();
            if (j !== v) return norm(j, depth);
          }
          if (v instanceof Error) {
            return { name: String(v.name), message: String(v.message), stack: v.stack == null ? null : String(v.stack) };
          }
          if (isNode(v)) {
            return { nodeName: v.nodeName, id: v.id ? String(v.id) : null,
                     text: String(v.textContent || '').slice(0, 200) };
          }
          var out, x;
          if (Array.isArray(v)) {
            out = [];
            for (var i = 0; i < v.length; i++) { x = norm(v[i], depth + 1); out.push(x === OMIT ? null : x); }
            return out;
          }
          if (typeof v[Symbol.iterator] === 'function' && !(v instanceof String)) {
            out = [];
            for (var item of v) {
              if (out.length >= \(iterableLimit)) break;
              x = norm(item, depth + 1); out.push(x === OMIT ? null : x);
            }
            return out;
          }
          out = {};
          for (var k in v) {
            try { x = norm(v[k], depth + 1); } catch (e) { continue; }
            if (x !== OMIT) out[k] = x;
          }
          return out;
        } finally {
          path.pop();
        }
      }
      var r = norm(root, 0);
      return r === OMIT ? null : r;
    }
    """

    /// Text for a bridged `execute_js` value: strings verbatim, everything
    /// else compact JSON (fragments allowed) after replacing non-finite
    /// numbers with null and capping nesting; a plain description when even
    /// that cannot be serialised. Never throws or traps.
    static func stringify(_ value: Any?) -> String {
        switch value {
        case nil, is NSNull: return "null"
        case let s as String: return s
        default: break
        }
        let clean = sanitise(value as Any, depth: 0)
        let probe: Any = [clean]
        guard JSONSerialization.isValidJSONObject(probe),
              let data = try? JSONSerialization.data(withJSONObject: clean,
                                                     options: [.fragmentsAllowed, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else {
            return String(describing: value as Any)
        }
        return text
    }

    /// JSON-safe copy: non-finite numbers → null, dates → ISO 8601, deeper
    /// containers than the cap → marker, unknown objects → their description.
    static func sanitise(_ value: Any, depth: Int) -> Any {
        switch value {
        case is NSNull, is String:
            return value
        case let n as NSNumber:
            if BrowserInputField.isBoolean(n) { return n }
            return n.doubleValue.isFinite ? n : NSNull()
        case let d as Date:
            return ISO8601DateFormatter().string(from: d)
        case let a as [Any]:
            guard depth <= nativeDepthLimit else { return nativeDepthMarker }
            return a.map { sanitise($0, depth: depth + 1) }
        case let o as [String: Any]:
            guard depth <= nativeDepthLimit else { return nativeDepthMarker }
            return o.mapValues { sanitise($0, depth: depth + 1) }
        case let o as NSDictionary:
            guard depth <= nativeDepthLimit else { return nativeDepthMarker }
            var out: [String: Any] = [:]
            for (k, v) in o { out[String(describing: k)] = sanitise(v, depth: depth + 1) }
            return out
        default:
            return String(describing: value)
        }
    }
}
