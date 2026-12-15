import Foundation

// Page scripts the manager runs around actions: post-action settle,
// navigation metadata, full-page screenshot prep, `wait_for_dom_stable`,
// in-page `fetch`, keyboard release and the viewport meta override
// (browser-automation spec §3.3, §3.10, §4.1–§4.3, §4.15, §4.19).
// Same conventions as `BrowserUseJS`.

extension BrowserUseJS {

    // MARK: - Post-action settle (§4.1)

    /// Installs (or replaces) the change recorder on the document element.
    /// Expression; completes with `true`.
    static func domChangeInstall() -> String {
        """
        (function () {
          var old = window.__senkoChanges;
          if (old && old.observer) { try { old.observer.disconnect(); } catch (e) {} }
          var s = { mutations: 0, added: {}, removed: 0, attributes: 0, texts: 0, newTexts: [],
                    startURL: location.href, startTitle: document.title || '' };
          s.observer = new MutationObserver(function (list) {
            for (var i = 0; i < list.length; i++) {
              var m = list[i];
              s.mutations++;
              if (m.type === 'attributes') { s.attributes++; continue; }
              if (m.type === 'characterData') { s.texts++; continue; }
              s.removed += m.removedNodes.length;
              for (var j = 0; j < m.addedNodes.length; j++) {
                var n = m.addedNodes[j];
                if (n.nodeType !== 1) continue;
                s.added[n.tagName] = (s.added[n.tagName] || 0) + 1;
                if (s.newTexts.length < 5) {
                  var t = String(n.innerText || n.textContent || '').trim();
                  if (t.length > 5 && t.length < 200) s.newTexts.push(t.slice(0, 100));
                }
              }
            }
          });
          if (document.documentElement) {
            s.observer.observe(document.documentElement,
                               { childList: true, subtree: true, attributes: true, characterData: true });
          }
          window.__senkoChanges = s;
          return true;
        })()
        """
    }

    /// The running mutation count, or -1 when the recorder is gone (the page
    /// changed). Expression.
    static func domChangeCount() -> String {
        "(window.__senkoChanges ? window.__senkoChanges.mutations : -1)"
    }

    /// The summary as JSON, and disconnects the recorder. Completes with
    /// `null` when there is no recorder. Expression.
    static func domChangeRead() -> String {
        """
        (function () {
          var s = window.__senkoChanges;
          if (!s) return null;
          try { s.observer.disconnect(); } catch (e) {}
          delete window.__senkoChanges;
          return JSON.stringify({ mutations: s.mutations, added: s.added, removed: s.removed,
                                  attributes: s.attributes, texts: s.texts, newTexts: s.newTexts,
                                  startURL: s.startURL, url: location.href, title: document.title || '' });
        })()
        """
    }

    // MARK: - Navigation / screenshot facts (§4.2, §4.3)

    /// URL, title, viewport, page size and scroll offsets. Expression.
    static func pageMetadata() -> String {
        """
        (function () {
          var de = document.documentElement, b = document.body;
          return JSON.stringify({
            url: location.href, title: document.title || '',
            viewportWidth: window.innerWidth, viewportHeight: window.innerHeight,
            pageWidth: Math.max(de ? de.scrollWidth : 0, b ? b.scrollWidth : 0),
            pageHeight: Math.max(de ? de.scrollHeight : 0, b ? b.scrollHeight : 0),
            scrollX: Math.round(window.scrollX), scrollY: Math.round(window.scrollY)
          });
        })()
        """
    }

    /// The larger of the document element's and the body's scroll height.
    /// Expression; completes with a number.
    static func fullPageHeight() -> String {
        "Math.max(document.documentElement ? document.documentElement.scrollHeight : 0, "
            + "document.body ? document.body.scrollHeight : 0)"
    }

    /// Flips lazy images to eager, then waits two animation frames and
    /// 250 ms. Async body; returns the number of images flipped.
    static func eagerLazyImages() -> String {
        """
        var imgs = document.querySelectorAll('img[loading="lazy"]');
        for (var i = 0; i < imgs.length; i++) imgs[i].loading = 'eager';
        await new Promise(function (r) { requestAnimationFrame(function () { requestAnimationFrame(r); }); });
        await new Promise(function (r) { setTimeout(r, 250); });
        return imgs.length;
        """
    }

    // MARK: - wait_for_dom_stable (§4.19)

    /// Installs the counter once per page and resets it. Expression;
    /// completes with `true`.
    static func domStableInstall() -> String {
        """
        (function () {
          var s = window.__senkoStable;
          if (!s) {
            s = { count: 0 };
            s.observer = new MutationObserver(function (list) {
              for (var i = 0; i < list.length; i++) {
                var m = list[i];
                if (m.type === 'childList') s.count += m.addedNodes.length + m.removedNodes.length;
                else s.count += 1;
              }
            });
            if (document.documentElement) {
              s.observer.observe(document.documentElement,
                                 { childList: true, subtree: true, attributes: true, characterData: true });
            }
            window.__senkoStable = s;
          }
          s.count = 0;
          return true;
        })()
        """
    }

    /// Reads and resets the counter. Completes with a number, or -1 when the
    /// counter is gone (page context changed). Expression.
    static func domStableRead() -> String {
        "(function () { var s = window.__senkoStable; if (!s) return -1; var c = s.count; s.count = 0; return c; })()"
    }

    /// Disconnects and removes the counter. Expression.
    static func domStableDisconnect() -> String {
        """
        (function () {
          var s = window.__senkoStable;
          if (s) { try { s.observer.disconnect(); } catch (e) {} delete window.__senkoStable; }
          return true;
        })()
        """
    }

    // MARK: - fetch (§4.15)

    /// Runs `fetch(url)` in the page (its cookies and CORS rules apply) and
    /// returns the body as base64. Bodies over `maxBytes` are refused rather
    /// than held in memory several times over (R6). Async body.
    static func fetch(url: String, maxBytes: Int = 50 * 1024 * 1024) -> String {
        """
        var target = \(JSLiteral.string(url)), maxBytes = \(max(1, maxBytes));
        try {
          var resp = await fetch(target, { credentials: 'include' });
          var declared = parseInt(resp.headers.get('content-length') || '', 10);
          if (isFinite(declared) && declared > maxBytes) {
            return JSON.stringify({ error: 'Response too large (' + declared + ' bytes; limit ' + maxBytes + ')' });
          }
          var buf = new Uint8Array(await resp.arrayBuffer());
          if (buf.length > maxBytes) {
            return JSON.stringify({ error: 'Response too large (' + buf.length + ' bytes; limit ' + maxBytes + ')' });
          }
          var parts = [], CHUNK = 0x8000;
          for (var i = 0; i < buf.length; i += CHUNK) {
            parts.push(String.fromCharCode.apply(null, buf.subarray(i, i + CHUNK)));
          }
          return JSON.stringify({ base64: btoa(parts.join('')), contentType: resp.headers.get('content-type') || '',
                                  contentDisposition: resp.headers.get('content-disposition') || '',
                                  status: resp.status, url: resp.url || target, size: buf.length });
        } catch (e) {
          return JSON.stringify({ error: 'Fetch failed: ' + (e && e.message ? e.message : String(e)) });
        }
        """
    }

    // MARK: - Keyboard / viewport (§3.3, §3.10)

    /// Blurs the page's active element. Expression.
    static func releaseKeyboard() -> String {
        "(function () { var a = document.activeElement; if (a && a !== document.body && a.blur) a.blur(); return true; })()"
    }

    /// Dispatches a `resize` event. Expression.
    static func dispatchResize() -> String {
        "(function () { window.dispatchEvent(new Event('resize')); return true; })()"
    }

    /// User-script source that pins `meta[name=viewport]` to `width`, at
    /// document start and again on DOMContentLoaded.
    static func viewportMetaUserScript(width: Int) -> String {
        let w = min(max(width, 1), 100_000)
        return """
        (function () {
          function pin() {
            var head = document.head || document.documentElement;
            if (!head) return;
            var old = document.querySelectorAll('meta[name="viewport"]');
            for (var i = 0; i < old.length; i++) old[i].parentNode.removeChild(old[i]);
            var m = document.createElement('meta');
            m.name = 'viewport';
            m.content = 'width=\(w), initial-scale=1, user-scalable=yes';
            head.appendChild(m);
          }
          try { pin(); } catch (e) {}
          document.addEventListener('DOMContentLoaded', function () { try { pin(); } catch (e) {} });
        })();
        """
    }
}
