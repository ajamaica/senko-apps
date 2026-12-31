import Foundation

// Page scripts injected by `browser_use` (browser-automation spec §4).
//
// Two shapes:
// - "expression" scripts are evaluated with `evaluateJavaScript` and complete
//   with one JSON string;
// - "body" scripts (marked below) are async function bodies for
//   `callAsyncJavaScript`; they `return` one JSON string.
//
// Errors the agent should see come back as `{"error": "..."}`. Every value
// that comes from the agent is embedded as a JSON literal (`JSLiteral`), never
// spliced in as raw text.

enum BrowserUseJS {

    // MARK: - click / hover / type

    /// Clicks the first element matching `selector` (§4.4). Expression.
    static func click(selector: String) -> String {
        """
        (function () {
          var sel = \(JSLiteral.string(selector));
          \(Shared.query)
          var q = query(sel); if (q.error) return JSON.stringify({ error: q.error });
          return JSON.stringify(\(Shared.clickFunction)(q.el, null));
        })()
        """
    }

    /// Clicks the element at a viewport (client) CSS-pixel point (§4.4).
    /// Expression.
    static func clickCoordinate(x: Int, y: Int) -> String {
        let px = JSLiteral.coordinate(x), py = JSLiteral.coordinate(y)
        return """
        (function () {
          var x = \(px), y = \(py);
          var el = document.elementFromPoint(x, y);
          if (!el) return JSON.stringify({ error: 'No element at (' + x + ', ' + y + ')' });
          return JSON.stringify(\(Shared.clickFunction)(el, { x: x, y: y }));
        })()
        """
    }

    /// Dispatches bubbling `mouseenter` then `mouseover` (§4.13). Expression.
    static func hover(selector: String) -> String {
        """
        (function () {
          var sel = \(JSLiteral.string(selector));
          \(Shared.query)
          var q = query(sel); if (q.error) return JSON.stringify({ error: q.error });
          var el = q.el, r = el.getBoundingClientRect();
          var init = { bubbles: true, cancelable: true, view: window,
                       clientX: r.left + r.width / 2, clientY: r.top + r.height / 2 };
          el.dispatchEvent(new MouseEvent('mouseenter', init));
          el.dispatchEvent(new MouseEvent('mouseover', init));
          return JSON.stringify({ hovered: true, tag: el.tagName,
                                  text: String(el.innerText || el.textContent || '').trim().slice(0, 100) });
        })()
        """
    }

    /// Characters that get their own keydown/keypress/input/keyup. The rest of
    /// a longer text arrives as one `input` event, so pasting megabytes does
    /// not fire four events per character until the action ceiling.
    static let typeKeyEventLimit = 2_000

    /// Replaces the element's value with `text`, with per-character key and
    /// input events (the first `typeKeyEventLimit` characters), then
    /// `change`, framework nudges and blur (§4.5). Expression.
    ///
    /// Text ending with a line break presses Enter: the break is dropped, the rest is typed, then Enter's keydown,
    /// keypress and keyup fire, and an `<input>` in a form whose keydown wasn't cancelled submits it (`Shared.enterRules`).
    static func type(selector: String, text: String) -> String {
        let enter = BrowserSubmitIntent.pressesEnter(text)
        let typed = enter ? String(text.dropLast()) : text
        return """
        (function () {
          var sel = \(JSLiteral.string(selector)), value = \(JSLiteral.string(typed));
          \(Shared.query)
          var q = query(sel); if (q.error) return JSON.stringify({ error: q.error });
          var el = q.el, tag = el.tagName;
          try { el.focus(); } catch (e) {}
          if (tag === 'INPUT' || tag === 'TEXTAREA') {
            var proto = tag === 'INPUT' ? HTMLInputElement.prototype : HTMLTextAreaElement.prototype;
            var desc = Object.getOwnPropertyDescriptor(proto, 'value');
            if (desc && typeof desc.set === 'function') { desc.set.call(el, value); } else { el.value = value; }
          } else {
            el.innerText = value;
          }
          var chars = Array.from(value);
          var keyed = Math.min(chars.length, \(typeKeyEventLimit));
          for (var i = 0; i < keyed; i++) {
            var ch = chars[i];
            el.dispatchEvent(new KeyboardEvent('keydown', { key: ch, bubbles: true, cancelable: true }));
            el.dispatchEvent(new KeyboardEvent('keypress', { key: ch, bubbles: true, cancelable: true }));
            el.dispatchEvent(new InputEvent('input', { data: ch, inputType: 'insertText', bubbles: true }));
            el.dispatchEvent(new KeyboardEvent('keyup', { key: ch, bubbles: true, cancelable: true }));
          }
          if (keyed < chars.length) {
            el.dispatchEvent(new InputEvent('input', { data: chars.slice(keyed).join(''), inputType: 'insertText',
                                                       bubbles: true }));
          }
          el.dispatchEvent(new Event('change', { bubbles: true }));
          try {
            if (window.angular && window.angular.element) {
              var scope = window.angular.element(el).scope();
              if (scope && scope.$apply) scope.$apply();
            }
          } catch (e) {}
          try { if (el.__vue__ && el.__vue__.$forceUpdate) el.__vue__.$forceUpdate(); } catch (e) {}
          try {
            if (el.__vueParentComponent || el._vei || document.querySelector('[data-v-app]')) {
              el.dispatchEvent(new Event('input', { bubbles: true }));
            }
          } catch (e) {}
          \(enter ? "\(Shared.enterRules)\n  var submitted = pressEnter(el);" : "")
          if (tag === 'INPUT' || tag === 'TEXTAREA' || el.isContentEditable) {
            el.dispatchEvent(new FocusEvent('blur', { bubbles: true, relatedTarget: null }));
            el.dispatchEvent(new FocusEvent('focusout', { bubbles: true, relatedTarget: null }));
          }
          return JSON.stringify({ typed: true, selector: sel, length: chars.length\(enter ? ", pressedEnter: true, submitted: submitted" : "") });
        })()
        """
    }

    // MARK: - Text

    /// Inner text of the first match, or of the body, cut to 10,000
    /// characters (§4.6). Expression.
    static func getText(selector: String?) -> String {
        """
        (function () {
          var sel = \(JSLiteral.string(selector));
          var el;
          if (sel) {
            \(Shared.query)
            var q = query(sel); if (q.error) return JSON.stringify({ error: q.error });
            el = q.el;
          } else {
            el = document.body || document.documentElement;
          }
          var text = el ? String(el.innerText || '').slice(0, 10000) : '';
          return JSON.stringify({ text: text, length: text.length });
        })()
        """
    }

    /// The main readable block, whitespace collapsed, cut to 15,000
    /// characters (§4.7). Expression.
    static func getReadable() -> String {
        """
        (function () {
          var picks = ['article', '[role="main"]', 'main', '.post-content', '.article-body', '.entry-content',
                       '#content', '.content'];
          var chosen = null;
          for (var i = 0; i < picks.length && !chosen; i++) {
            var el = document.querySelector(picks[i]);
            if (!el) continue;
            var cs = window.getComputedStyle(el);
            if (cs.display === 'none') continue;
            if (String(el.innerText || '').trim().length === 0) continue;
            chosen = el;
          }
          if (!chosen) chosen = document.body || document.documentElement;
          var text = chosen ? String(chosen.innerText || '').replace(/\\s+/g, ' ').trim().slice(0, 15000) : '';
          var cls = chosen && chosen.classList && chosen.classList.length ? '.' + chosen.classList[0] : '';
          return JSON.stringify({ title: document.title || '', text: text, length: text.length,
                                  source: chosen ? chosen.tagName.toLowerCase() + cls : '' });
        })()
        """
    }

    // MARK: - Scrolling

    /// Scrolls the selector's element, else the window, else the largest
    /// scrollable pane, else the document element (§4.8). Async body.
    static func scroll(direction: BrowserActionInput.ScrollDirection, amount: Int, selector: String?) -> String {
        """
        var dir = \(JSLiteral.string(direction.rawValue)), amount = \(JSLiteral.amount(amount));
        var sel = \(JSLiteral.string(selector));
        var delta = dir === 'up' ? -amount : amount;
        \(Shared.query)
        \(Shared.scrollables)
        var waited = 0;
        while (!document.body) {
          if (waited >= 5000) return JSON.stringify({ error: 'Page body did not appear within 5 seconds' });
          await new Promise(function (r) { setTimeout(r, 100); });
          waited += 100;
        }
        function scrollEl(el) { el.scrollTo({ top: el.scrollTop + delta, behavior: 'instant' }); }
        function elementResult(el, extra) {
          var out = { scrolled: true, direction: dir, amount: amount, element: describe(el),
                      scrollTop: Math.round(el.scrollTop), scrollHeight: el.scrollHeight, clientHeight: el.clientHeight };
          if (extra) { for (var k in extra) out[k] = extra[k]; }
          return JSON.stringify(out);
        }
        if (sel) {
          var q = query(sel); if (q.error) return JSON.stringify({ error: q.error });
          scrollEl(q.el);
          return elementResult(q.el);
        }
        var before = window.scrollY;
        window.scrollTo({ top: before + delta, behavior: 'instant' });
        if (window.scrollY !== before) {
          return JSON.stringify({ scrolled: true, direction: dir, amount: amount, scrollY: Math.round(window.scrollY),
                                  scrollHeight: document.documentElement.scrollHeight, viewportHeight: window.innerHeight });
        }
        var panes = scrollables(document.body);
        if (panes.length) {
          var target = panes[0];
          scrollEl(target);
          var others = panes.slice(1, 6).map(describe);
          return elementResult(target, others.length ? {
            otherScrollable: others,
            hint: 'Other scrollable areas exist; pass a selector to scroll one of them.'
          } : null);
        }
        var root = document.scrollingElement || document.documentElement;
        root.scrollTop = root.scrollTop + delta;
        return JSON.stringify({ scrolled: true, direction: dir, amount: amount, forced: true,
                                scrollY: Math.round(window.scrollY), scrollHeight: root.scrollHeight,
                                viewportHeight: window.innerHeight });
        """
    }

    /// Scrolls step by step and collects the text of repeated items
    /// (§4.9). Async body.
    static func scrollAndCollect(direction: BrowserActionInput.ScrollDirection, amount: Int, scrollCount: Int,
                                 selector: String?, itemSelector: String?) -> String {
        let steps = min(max(scrollCount, 1), 20)
        return """
        var dir = \(JSLiteral.string(direction.rawValue)), amount = \(JSLiteral.amount(amount));
        var steps = \(steps);
        var sel = \(JSLiteral.string(selector)), itemSel = \(JSLiteral.string(itemSelector));
        var delta = dir === 'up' ? -amount : amount;
        var MAX_TOTAL = 30000, MAX_ITEM = 500;
        \(Shared.query)
        \(Shared.scrollables)
        function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }
        if (!document.body) return JSON.stringify({ error: 'Page has no body' });
        var target = null, useWindow = false;
        if (sel) {
          var q = query(sel); if (q.error) return JSON.stringify({ error: q.error });
          target = q.el;
        } else {
          var y0 = window.scrollY;
          window.scrollTo({ top: y0 + (delta || 1), behavior: 'instant' });
          var moved = window.scrollY !== y0;
          window.scrollTo({ top: y0, behavior: 'instant' });
          if (moved) { useWindow = true; }
          else { target = scrollables(document.body)[0] || document.scrollingElement || document.documentElement; }
        }
        var root = useWindow ? document.body : target;
        function count(s) { try { return root.querySelectorAll(s).length; } catch (e) { return -1; } }
        if (itemSel) {
          if (count(itemSel) < 0) return JSON.stringify({ error: 'Invalid item_selector: ' + itemSel });
        } else {
          var cands = ['article', '[role="article"]', '[data-testid]', 'li'];
          for (var i = 0; i < cands.length && !itemSel; i++) { if (count(cands[i]) >= 3) itemSel = cands[i]; }
          if (!itemSel) {
            var tally = {}, best = null;
            for (var c = root.firstElementChild; c; c = c.nextElementSibling) {
              var t = c.tagName.toLowerCase();
              tally[t] = (tally[t] || 0) + 1;
              if (!best || tally[t] > tally[best]) best = t;
            }
            itemSel = best && tally[best] >= 3 ? ':scope > ' + best : ':scope > *';
          }
        }
        var seenKeys = new Set(), items = [], stored = 0, totalSeen = 0;
        function extract() {
          var added = 0, list;
          try { list = root.querySelectorAll(itemSel); } catch (e) { return 0; }
          for (var i = 0; i < list.length; i++) {
            var text = String(list[i].innerText || '').trim();
            if (!text) continue;
            totalSeen++;
            var key = text.slice(0, 80);
            if (seenKeys.has(key)) continue;
            seenKeys.add(key);
            var kept = text.slice(0, MAX_ITEM);
            items.push(kept); stored += kept.length; added++;
          }
          return added;
        }
        function position() { return Math.round(useWindow ? window.scrollY : target.scrollTop); }
        extract();
        var done = 0;
        for (var step = 0; step < steps; step++) {
          var mutations = 0;
          var obs = new MutationObserver(function (list) { mutations += list.length; });
          obs.observe(root, { childList: true, subtree: true });
          if (useWindow) { window.scrollTo({ top: window.scrollY + delta, behavior: 'instant' }); }
          else { target.scrollTo({ top: target.scrollTop + delta, behavior: 'instant' }); }
          var waited = 0;
          while (mutations === 0 && waited < 2000) { await sleep(50); waited += 50; }
          if (mutations > 0) {
            var settle = 0;
            while (settle < 1000) {
              var mark = mutations;
              await sleep(300); settle += 300;
              if (mutations === mark) break;
            }
          }
          obs.disconnect();
          await sleep(100);
          var added = extract();
          done++;
          if (added === 0 || stored >= MAX_TOTAL) break;
        }
        var out = [], used = 0;
        for (var j = 0; j < items.length; j++) {
          if (used + items[j].length > MAX_TOTAL) { out.push(items[j].slice(0, MAX_TOTAL - used)); break; }
          out.push(items[j]); used += items[j].length;
        }
        return JSON.stringify({ itemsCollected: out.length, totalItemsSeen: totalSeen, scrollSteps: done,
                                scrollPosition: position(), itemSelector: itemSel, items: out });
        """
    }

    // MARK: - Page facts

    /// URL, title, scroll and viewport facts, and form/link/image counts
    /// (§4.10). Expression.
    static func getPageInfo() -> String {
        """
        (function () {
          return JSON.stringify({
            url: location.href, title: document.title || '', scrollY: Math.round(window.scrollY),
            scrollHeight: document.body ? document.body.scrollHeight : 0,
            viewportWidth: window.innerWidth, viewportHeight: window.innerHeight, readyState: document.readyState,
            forms: document.forms.length, links: document.links.length, images: document.images.length
          });
        })()
        """
    }

    /// Up to 20 matches with tag, id, class, text, href and rect (§4.12).
    /// Expression.
    static func findElements(selector: String) -> String {
        """
        (function () {
          var sel = \(JSLiteral.string(selector));
          var all;
          try { all = document.querySelectorAll(sel); }
          catch (e) { return JSON.stringify({ error: 'Invalid selector: ' + sel }); }
          var out = [], vh = window.innerHeight;
          for (var i = 0; i < all.length && i < 20; i++) {
            var el = all[i], r = el.getBoundingClientRect();
            var cls = typeof el.className === 'string' && el.className ? el.className : null;
            out.push({
              index: i, tag: el.tagName, id: el.id || null, className: cls,
              text: String(el.innerText || el.textContent || '').trim().slice(0, 80),
              href: typeof el.href === 'string' && el.href ? el.href : null,
              rect: { x: Math.round(r.left), y: Math.round(r.top), width: Math.round(r.width),
                      height: Math.round(r.height), pageX: Math.round(r.left + window.scrollX),
                      pageY: Math.round(r.top + window.scrollY),
                      visible: r.width > 0 && r.height > 0 && r.bottom > 0 && r.top < vh }
            });
          }
          return JSON.stringify({ count: all.length, shown: out.length, elements: out });
        })()
        """
    }

    // MARK: - senko_browser (Ask Senko in the Browser)

    /// How often `text` appears in the page's visible text, ignoring case: `{"count":n}`. Expression.
    static func findCount(text: String) -> String {
        """
        (function () {
          var needle = String(\(JSLiteral.string(text))).toLowerCase();
          var hay = String(document.body ? (document.body.innerText || '') : '').toLowerCase();
          var count = 0;
          if (needle) {
            var at = hay.indexOf(needle);
            while (at !== -1) { count++; at = hay.indexOf(needle, at + needle.length); }
          }
          return JSON.stringify({ count: count });
        })()
        """
    }

    /// Whether the page has a `<form>` that isn't a lone search: `{"form":true|false}` (agent-prompts.json
    /// contextNote `_formRule`, the same rule as submit intent's lone search, `Shared.formRules`). Expression.
    static func hasForm() -> String {
        """
        (function () {
          \(Shared.formRules)
          for (var i = 0; i < document.forms.length; i++) {
            if (!formFacts(document.forms[i]).loneSearch) return JSON.stringify({ form: true });
          }
          return JSON.stringify({ form: false });
        })()
        """
    }

    /// Fills each field (agent-prompts.json results `_fillFormRule`; src/shared/browser/fixtures/fill-form-cases.json):
    /// `{"results":[{"field","result","value"?}]}`, one per field in order. A field is found by CSS selector, then
    /// `<label>` text, then `aria-label`, then placeholder, then `name` (text compared ignoring case and extra
    /// whitespace); a password or payment field is refused, anything else gets its value through the native setter, then
    /// `input` and `change`, and a brief copper outline. Never submits. Expression.
    static func fillFormScript(fields: [BrowserFillField]) -> String {
        let list = fields.map { "{ field: \(JSLiteral.string($0.field)), value: \(JSLiteral.string($0.value)) }" }
        return """
        (function () {
          var fields = [\(list.joined(separator: ", "))];
          \(Shared.formRules)
          \(Shared.fieldRules)
          \(Shared.fillRules)
          return JSON.stringify({ results: fields.map(fillOne) });
        })()
        """
    }

    /// Whether the click (on `selector`, or at the viewport point `x`,`y`) or the Enter in the `selector` field would
    /// submit a form: `{"submits","sensitive","label"}` (src/shared/browser/fixtures/submit-intent-cases.json `_rule`).
    /// Reads the page only. Expression.
    static func submitIntentScript(selector: String?, x: Int?, y: Int?, pressesEnter: Bool) -> String {
        let px = x.map(JSLiteral.coordinate) ?? "null", py = y.map(JSLiteral.coordinate) ?? "null"
        return """
        (function () {
          var sel = \(JSLiteral.string(selector)), px = \(px), py = \(py), enter = \(pressesEnter ? "true" : "false");
          \(Shared.formRules)
          \(Shared.submitRules)
          return JSON.stringify(submitIntent(sel, px, py, enter));
        })()
        """
    }

    /// Simplified layout tree of the visible page (§4.14). A card or password field shows `val=(hidden)`, never its value.
    /// Expression.
    static func getBackbone(maxDepth: Int) -> String {
        let depth = min(max(maxDepth, 1), 64)
        return """
        (function () {
          var MAX_DEPTH = \(depth), MAX_SCAN = 30000, MAX_NODES = 3000;
          var SKIP = { SCRIPT: 1, STYLE: 1, NOSCRIPT: 1, BR: 1, HR: 1, META: 1, LINK: 1, TEMPLATE: 1 };
          var SEMANTIC = { IMG: 1, SVG: 1, VIDEO: 1, CANVAS: 1, INPUT: 1, TEXTAREA: 1, BUTTON: 1, A: 1, SELECT: 1, IFRAME: 1 };
          var CONTROL = { INPUT: 1, TEXTAREA: 1, SELECT: 1, BUTTON: 1 };
          var FIELD = { INPUT: 1, TEXTAREA: 1, SELECT: 1 };
          \(Shared.formRules)
          \(Shared.fieldRules)
          var body = document.body, html = document.documentElement;
          if (!body) return JSON.stringify({ backbone: [], nodeCount: 0, depth: 0, merged: 0 });
          var rects = new Map(), vis = new Map();
          function tagOf(el) { return String(el.tagName || '').toUpperCase(); }
          function rect(el) { var r = rects.get(el); if (!r) { r = el.getBoundingClientRect(); rects.set(el, r); } return r; }
          function visible(el) {
            if (vis.has(el)) return vis.get(el);
            var v = false, cs = window.getComputedStyle(el);
            if (cs.display !== 'none' && cs.visibility !== 'hidden' && cs.opacity !== '0') {
              var r = rect(el); v = r.width >= 8 && r.height >= 8;
            }
            vis.set(el, v); return v;
          }
          function textOf(el) {
            return String(el.innerText || el.textContent || '').replace(/\\s+/g, ' ').trim().slice(0, 120);
          }
          function isLeaf(el, tag) {
            if (SKIP[tag]) return false;
            if (SEMANTIC[tag]) return true;
            for (var c = el.firstElementChild; c; c = c.nextElementSibling) {
              if (!SKIP[tagOf(c)] && visible(c)) return false;
            }
            return true;
          }
          function meaningful(el, tag) {
            var r = rect(el);
            if (r.width < 12 || r.height < 12) return false;
            if (textOf(el).length > 1) return true;
            if (CONTROL[tag]) return true;
            if (tag === 'IMG') return r.width >= 24 && r.height >= 24;
            if (tag === 'VIDEO' || tag === 'CANVAS' || tag === 'IFRAME') return true;
            if (tag === 'A') { var h = el.getAttribute('href'); return !!h && !/^\\s*javascript:/i.test(h); }
            return false;
          }
          var leaves = [], all = body.getElementsByTagName('*');
          for (var i = 0; i < all.length && i < MAX_SCAN && leaves.length < MAX_NODES; i++) {
            var el = all[i], tag = tagOf(el);
            if (SKIP[tag] || !visible(el) || !isLeaf(el, tag)) continue;
            if (meaningful(el, tag)) leaves.push(el);
          }
          function near(a, b) {
            return Math.abs(a.left - b.left) <= 10 && Math.abs(a.top - b.top) <= 10 &&
                   Math.abs(a.right - b.right) <= 10 && Math.abs(a.bottom - b.bottom) <= 10;
          }
          var reps = [], repSet = new Set(), merged = 0;
          leaves.forEach(function (leaf) {
            var rep = leaf, p = leaf.parentElement;
            while (p && p !== body && p !== html && visible(p) && near(rect(p), rect(rep))) {
              rep = p; merged++; p = p.parentElement;
            }
            if (!repSet.has(rep)) { repSet.add(rep); reps.push(rep); }
          });
          var cover = new Map();
          reps.forEach(function (r) {
            var p = r.parentElement;
            for (var k = 0; p && p !== body && p !== html && k < 6; k++) {
              cover.set(p, (cover.get(p) || 0) + 1); p = p.parentElement;
            }
          });
          var groups = [];
          cover.forEach(function (n, el) { if (n >= 2 && !repSet.has(el) && visible(el)) groups.push(el); });
          function esc(id) { return window.CSS && CSS.escape ? CSS.escape(id) : id; }
          function shortSel(el) {
            if (el.id) return '#' + esc(el.id);
            var segs = [], anchor = null, cur = el;
            while (cur && cur !== body && cur !== html) {
              if (cur !== el && cur.id) { anchor = '#' + esc(cur.id); break; }
              var seg = String(cur.tagName).toLowerCase(), parent = cur.parentElement;
              if (parent) {
                var same = 0, index = 0;
                for (var s = parent.firstElementChild; s; s = s.nextElementSibling) {
                  if (s.tagName === cur.tagName) { same++; if (s === cur) index = same; }
                }
                if (same > 1) seg += ':nth-of-type(' + index + ')';
              }
              segs.unshift(seg); cur = parent;
            }
            var tail = segs.slice(-2);
            if (anchor) tail.unshift(anchor);
            return tail.join(' > ');
          }
          function info(el, group) {
            var tag = tagOf(el), r = rect(el);
            var n = { el: el, tag: tag, group: group, x: Math.round(r.left), y: Math.round(r.top),
                      w: Math.round(r.width), h: Math.round(r.height), area: r.width * r.height,
                      id: el.id || null, sel: shortSel(el), role: el.getAttribute('role') || null, children: [] };
            var cl = el.classList ? Array.prototype.slice.call(el.classList, 0, 2) : [];
            n.cls = cl.length ? cl.join(' ') : null;
            if (!group) n.text = textOf(el) || null;
            if (tag === 'IMG') {
              n.img = (el.naturalWidth || 0) + 'x' + (el.naturalHeight || 0) + ' ' +
                      String(el.currentSrc || el.src || el.getAttribute('src') || '').slice(0, 120);
            }
            if (tag === 'A') {
              var raw = el.getAttribute('href');
              if (raw && !/^\\s*javascript:/i.test(raw)) {
                try { var u = new URL(raw, location.href); n.href = u.pathname + u.search.slice(0, 41); }
                catch (e) { n.href = raw.slice(0, 80); }
              }
            }
            if (FIELD[tag]) {
              var type = String(el.type || tag.toLowerCase());
              var val = readableValue(el);
              var ph = String(el.getAttribute('placeholder') || '').slice(0, 60);
              n.input = type + (val ? ' val=' + val : '') + (ph ? ' ph=' + ph : '');
            }
            return n;
          }
          var nodes = reps.map(function (r) { return info(r, false); })
            .concat(groups.map(function (g) { return info(g, true); }));
          nodes.sort(function (a, b) { return b.area - a.area; });
          var roots = [];
          for (var a = 0; a < nodes.length; a++) {
            var node = nodes[a], best = null;
            for (var b = 0; b < a; b++) {
              var c = nodes[b];
              if (c.el !== node.el && c.el.contains(node.el) && (!best || c.area < best.area)) best = c;
            }
            (best ? best.children : roots).push(node);
          }
          function prune(list) {
            var out = [];
            list.forEach(function (n) {
              n.children = prune(n.children);
              if (n.group && n.children.length === 1 && !n.text) {
                var only = n.children[0];
                n.children = only.children; n.text = only.text; n.href = only.href; n.img = only.img;
                n.input = only.input; n.id = only.id; n.tag = only.tag; n.sel = only.sel; n.group = false;
              }
              if (n.group && n.children.length === 0 && !n.text) return;
              out.push(n);
            });
            return out;
          }
          roots = prune(roots);
          var depthSeen = 0, count = 0;
          function ser(n, d) {
            count++; if (d > depthSeen) depthSeen = d;
            var o = { tag: n.tag };
            if (n.id) o.id = n.id;
            if (n.cls) o.cls = n.cls;
            o.sel = n.sel;
            if (n.role) o.role = n.role;
            if (n.text) o.text = n.text;
            if (n.href) o.href = n.href;
            if (n.img) o.img = n.img;
            if (n.input) o.input = n.input;
            o.rect = n.x + ',' + n.y + ' ' + n.w + 'x' + n.h;
            o.pageXY = (n.x + Math.round(window.scrollX)) + ',' + (n.y + Math.round(window.scrollY));
            if (d < MAX_DEPTH && n.children.length) o.children = n.children.map(function (c) { return ser(c, d + 1); });
            return o;
          }
          var tree = roots.map(function (r) { return ser(r, 1); });
          return JSON.stringify({ backbone: tree, nodeCount: count, depth: depthSeen, merged: merged });
        })()
        """
    }

    // MARK: - Shared fragments

    private enum Shared {
        // formRules, fieldRules, fillRules and submitRules: the same JavaScript as Android's BrowserUseJS (browser/BrowserScripts.kt),
        // recorded in docs/cleanroom/android/browser-scripts-contract.md. Change both together.

        /// `formFacts(root)` → `{text, sensitive, loneSearch}` for a form (or the document): contextNote `_formRule`.
        /// Also `acTokens(el)`.
        static let formRules = """
        var FORM_TEXT_TYPES = ['', 'text', 'search', 'email', 'url', 'tel', 'number'];
          function acTokens(el) { return String(el.getAttribute('autocomplete') || '').toLowerCase().split(/\\s+/); }
          function formFacts(root) {
            var fields = root.querySelectorAll('input, textarea'), text = 0, sensitive = false;
            for (var j = 0; j < fields.length; j++) {
              var el = fields[j];
              if (acTokens(el).some(function (t) { return t.indexOf('cc-') === 0; })) sensitive = true;
              if (el.tagName === 'TEXTAREA') { text++; continue; }
              var type = String(el.getAttribute('type') || '').toLowerCase();
              if (type === 'password') sensitive = true;
              else if (FORM_TEXT_TYPES.indexOf(type) !== -1) text++;
            }
            var search = !!root.getAttribute && String(root.getAttribute('role') || '').toLowerCase() === 'search';
            return { text: text, sensitive: sensitive, loneSearch: !sensitive && (search || text === 1) };
          }
        """

        /// The one rule for password and payment fields: `isPassword(el)` and `isPayment(el)`, which fill_form refuses,
        /// and `readableValue(el)`, a field's value as a page read may report it: `(hidden)` for those fields, else its
        /// first 60 characters, or '' when empty. The page wrote the value of a button, radio button or checkbox, so
        /// that is never hidden. A password that the page shows as text is known only by its `autocomplete`, name or
        /// id. `CAMEL_CC` splits `txtCcNum` before `Cc`, so `cc` counts there but not in `accNumber`. A bare expiry
        /// name (`expiry`, `exp_date`) is the card's only when the document has a card number field, looked up once per
        /// script: elsewhere it can be a passport's. Needs `formRules`.
        static let fieldRules = """
        var UNTYPED_TYPES = ['submit', 'button', 'reset', 'image', 'radio', 'checkbox'];
          var PASSWORD_TOKENS = ['current-password', 'new-password', 'one-time-code'];
          var PASSWORD_NAMES = /passw(?:or)?d|pwd/i;
          var CARD_NUMBER_NAMES = /card|(?:^|[^a-z])cc[-_ ]?num/i;
          var CARD_DETAIL_NAMES = /(?:^|[^a-z])cc[-_ ]?(?:exp|month|mm|year|yy)|cvc|cvv|csc|security[-_ ]?code|verification[-_ ]?value/i;
          var CAMEL_CC = /([a-z])(C[Cc])/g;
          var EXPIRY_NAMES = /expir|exp[-_ ]?(?:month|mm|year(?!s)|yy|date)/i;
          function inputType(el) { return el.tagName === 'INPUT' ? String(el.type || '').toLowerCase() : ''; }
          function typedInto(el) { return UNTYPED_TYPES.indexOf(inputType(el)) === -1; }
          function named(el, pattern) {
            return [el.getAttribute('name'), el.id].some(function (s) {
              return pattern.test(String(s || '').replace(CAMEL_CC, '$1_$2'));
            });
          }
          function isCardNumber(el) {
            return typedInto(el) && (acTokens(el).indexOf('cc-number') !== -1 || named(el, CARD_NUMBER_NAMES));
          }
          var hasCardNumber = Array.prototype.some.call(document.querySelectorAll('input, textarea, select'), isCardNumber);
          function isPassword(el) {
            var type = inputType(el);
            return type === 'password' || acTokens(el).some(function (t) { return PASSWORD_TOKENS.indexOf(t) !== -1; })
              || (type === 'text' && named(el, PASSWORD_NAMES));
          }
          function isPayment(el) {
            return acTokens(el).some(function (t) { return t.indexOf('cc-') === 0; }) || named(el, CARD_NUMBER_NAMES)
              || named(el, CARD_DETAIL_NAMES) || (hasCardNumber && named(el, EXPIRY_NAMES));
          }
          function readableValue(el) {
            var value = String(el.value || '');
            if (value && typedInto(el) && (isPassword(el) || isPayment(el))) return '(hidden)';
            return value.slice(0, 60);
          }
        """

        /// `fillOne({field, value})` → `{field, result, value?}` (needs `formRules` and `fieldRules`).
        static let fillRules = """
        var SKIP_TYPES = ['hidden', 'submit', 'button', 'image', 'reset', 'file', 'checkbox', 'radio'];
          function norm(s) { return String(s == null ? '' : s).replace(/\\s+/g, ' ').trim().toLowerCase(); }
          function normField(s) {
            var t = norm(s), p;
            do { p = t; t = t.replace(/([(]required[)]|[(]optional[)]|[\\s:：*])+$/, '').trim(); } while (t !== p);
            return t;
          }
          function labelText(label) {
            var copy = label.cloneNode(true), nested = copy.querySelectorAll('input, select, textarea, button, option');
            for (var n = 0; n < nested.length; n++) { if (nested[n].parentNode) nested[n].parentNode.removeChild(nested[n]); }
            return copy.textContent;
          }
          function fillable(el) {
            if (!el || !el.tagName) return false;
            if (el.tagName === 'TEXTAREA' || el.tagName === 'SELECT') return true;
            if (el.tagName === 'INPUT') return SKIP_TYPES.indexOf(String(el.type || '').toLowerCase()) === -1;
            return el.isContentEditable === true;
          }
          function resolve(name) {
            var el = null;
            try { el = document.querySelector(name); } catch (e) { el = null; }
            if (el && !fillable(el) && el.control) el = el.control;
            if (fillable(el)) return el;
            var key = normField(name);
            if (!key) return null;
            var labels = document.querySelectorAll('label');
            for (var i = 0; i < labels.length; i++) {
              if (normField(labelText(labels[i])) !== key) continue;
              var c = labels[i].control || labels[i].querySelector('input, textarea, select');
              if (fillable(c)) return c;
            }
            var all = Array.prototype.filter.call(document.querySelectorAll('input, textarea, select, [contenteditable]'), fillable);
            var attrs = ['aria-label', 'placeholder', 'name'];
            for (var a = 0; a < attrs.length; a++) {
              for (var j = 0; j < all.length; j++) { if (normField(all[j].getAttribute(attrs[a])) === key) return all[j]; }
            }
            return null;
          }
          function setValue(el, value) {
            var tag = el.tagName;
            if (tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT') {
              if (tag === 'SELECT') {
                for (var k = 0; k < el.options.length; k++) {
                  var o = el.options[k];
                  if (o.value !== value && norm(o.text) === norm(value)) { value = o.value; break; }
                }
              }
              var proto = tag === 'INPUT' ? HTMLInputElement.prototype
                : tag === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLSelectElement.prototype;
              var desc = Object.getOwnPropertyDescriptor(proto, 'value');
              if (desc && typeof desc.set === 'function') desc.set.call(el, value); else el.value = value;
            } else {
              el.textContent = value;
            }
            el.dispatchEvent(new Event('input', { bubbles: true }));
            el.dispatchEvent(new Event('change', { bubbles: true }));
            return tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT' ? String(el.value) : String(el.textContent);
          }
          function outline(el) {
            try {
              var s = el.style, before = [s.outline, s.outlineOffset];
              s.outline = '2px solid #AA421D'; s.outlineOffset = '2px';
              setTimeout(function () { s.outline = before[0]; s.outlineOffset = before[1]; }, 1200);
            } catch (e) {}
          }
          function fillOne(f) {
            var name = String(f.field == null ? '' : f.field), el = resolve(name);
            if (!el) return { field: name, result: 'notFound' };
            if (isPassword(el)) return { field: name, result: 'passwordField' };
            if (isPayment(el)) return { field: name, result: 'paymentField' };
            var value = setValue(el, String(f.value == null ? '' : f.value));
            outline(el);
            return { field: name, result: 'filled', value: value };
          }
        """

        /// `pressEnter(el)` → whether a submit fired: Enter's keydown, keypress and keyup (key and code `Enter`, keyCode
        /// 13), then, for an `<input>` in a form whose keydown wasn't cancelled, `requestSubmit()` (or `submit()`). A
        /// one-shot capture `submit` listener on the form tells whether the submit happened (validation can stop it).
        static let enterRules = """
        function pressEnter(el) {
            function key(type) {
              var e = new KeyboardEvent(type, { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true, cancelable: true });
              if (e.keyCode !== 13) {
                try {
                  Object.defineProperty(e, 'keyCode', { get: function () { return 13; } });
                  Object.defineProperty(e, 'which', { get: function () { return 13; } });
                } catch (x) {}
              }
              return el.dispatchEvent(e);
            }
            var allowed = key('keydown');
            key('keypress');
            key('keyup');
            var form = el.tagName === 'INPUT' ? el.form : null;
            if (!allowed || !form) return false;
            var fired = false;
            function seen() { fired = true; }
            form.addEventListener('submit', seen, { capture: true, once: true });
            if (typeof form.requestSubmit === 'function') form.requestSubmit(); else { form.submit(); fired = true; }
            form.removeEventListener('submit', seen, true);
            return fired;
          }
        """

        /// `submitIntent(sel, px, py, enter)` → `{submits, sensitive, label}` (needs `formRules`).
        static let submitRules = """
        function labelOf(el) {
            if (!el) return null;
            var s = el.getAttribute('aria-label') || (el.tagName === 'INPUT' ? el.value : (el.innerText || el.textContent))
              || el.getAttribute('title') || '';
            s = String(s).replace(/\\s+/g, ' ').trim();
            return s ? s.slice(0, 100) : null;
          }
          function formOf(el) { return el.form || (el.closest ? el.closest('form') : null); }
          function sensitiveForm(form) { return !!form && formFacts(form).sensitive; }
          function enterSearch(form, field) {
            var facts = formFacts(form);
            if (facts.sensitive || !field.getAttribute) return false;
            var type = String(field.getAttribute('type') || '').toLowerCase();
            var textField = field.tagName === 'TEXTAREA' || (field.tagName === 'INPUT' && FORM_TEXT_TYPES.indexOf(type) !== -1);
            if (!textField || type === 'email' || type === 'tel' || type === 'password') return false;
            if (String(form.getAttribute('role') || '').toLowerCase() === 'search') return true;
            if (facts.text !== 1) return false;
            if (type === 'search') return true;
            if (String(field.getAttribute('role') || '').toLowerCase() === 'search') return true;
            var re = /\\bsearch\\b|\\bquery\\b|^q$/i, keys = ['name', 'id', 'aria-label', 'placeholder'];
            for (var i = 0; i < keys.length; i++) { if (re.test(String(field.getAttribute(keys[i]) || ''))) return true; }
            return false;
          }
          function intent(submits, sensitive, label) {
            return { submits: submits, sensitive: sensitive, label: submits || sensitive ? label : null };
          }
          function submitIntent(sel, px, py, enter) {
            var el = null;
            if (sel !== null) { try { el = document.querySelector(sel); } catch (e) { el = null; } }
            else if (px !== null && py !== null) el = document.elementFromPoint(px, py);
            if (!el) return intent(false, false, null);
            if (enter) {
              var form = formOf(el);
              if (form && enterSearch(form, el)) return intent(false, false, null);
              var first = form ? form.querySelector('button:not([type]), button[type=submit], input[type=submit], input[type=image]') : null;
              return intent(true, sensitiveForm(form), labelOf(first));
            }
            if (el.tagName === 'LABEL' && el.control) el = el.control;
            var control = el.closest ? el.closest('button, input, [role=button]') : null;
            var owner = control ? formOf(control) : formOf(el);
            var sensitive = sensitiveForm(owner);
            if (!control || !owner || control.disabled === true) return intent(false, sensitive, labelOf(control || el));
            var tag = control.tagName, type = String(control.type || '').toLowerCase(), submits;
            if (tag === 'BUTTON') submits = type === 'submit';
            else if (tag === 'INPUT') submits = type === 'submit' || type === 'image';
            else submits = String(control.getAttribute('role') || '').toLowerCase() === 'button';
            return intent(submits, sensitive, labelOf(control));
          }
        """

        /// `query(sel)` → `{el}` or `{error}`; a malformed selector is an
        /// error, not an exception.
        static let query = """
        function query(s) {
            var found;
            try { found = document.querySelector(s); }
            catch (e) { return { error: 'Invalid selector: ' + s }; }
            return found ? { el: found } : { error: 'Element not found: ' + s };
          }
        """

        /// `scrollables(root)`: scrollable descendants (overflow-y auto or
        /// scroll, more than 5 px of overflow), at most 10 levels below
        /// `root`, largest client area first. Also `describe(el)`.
        static let scrollables = """
        function describe(el) {
          var d = el.tagName.toLowerCase();
          if (el.id) d += '#' + el.id;
          else if (el.classList && el.classList.length) d += '.' + el.classList[0];
          var tid = el.getAttribute && el.getAttribute('data-testid');
          if (tid) d += '[data-testid=' + tid + ']';
          return d;
        }
        function scrollables(root) {
          var found = [];
          (function walk(node, depth) {
            if (depth > 10) return;
            for (var c = node.firstElementChild; c; c = c.nextElementSibling) {
              var cs = window.getComputedStyle(c);
              if ((cs.overflowY === 'auto' || cs.overflowY === 'scroll') && c.scrollHeight - c.clientHeight > 5) found.push(c);
              walk(c, depth + 1);
            }
          })(root, 1);
          found.sort(function (a, b) { return b.clientWidth * b.clientHeight - a.clientWidth * a.clientHeight; });
          return found;
        }
        """

        /// `(el, point|null) → result`: the full synthetic pointer sequence
        /// and a native click.
        static let clickFunction = """
        (function (el, point) {
            if (el.disabled === true) return { error: 'Element is disabled', tag: el.tagName };
            var r = el.getBoundingClientRect();
            var cx = point ? point.x : r.left + r.width / 2, cy = point ? point.y : r.top + r.height / 2;
            function fire(type, bubbles) {
              el.dispatchEvent(new MouseEvent(type, { bubbles: bubbles, cancelable: true, view: window,
                                                      clientX: cx, clientY: cy, button: 0 }));
            }
            fire('mouseover', true); fire('mouseenter', false); fire('mousemove', true);
            fire('mousedown', true); fire('mouseup', true);
            el.click();
            fire('mouseleave', false); fire('mouseout', true);
            var out = { clicked: true, tag: el.tagName,
                        text: String(el.innerText || el.textContent || '').trim().slice(0, 100) };
            if (point) { out.x = point.x; out.y = point.y; }
            return out;
          })
        """
    }
}

// MARK: - Literals

/// Safe embedding of agent-supplied values in page scripts.
enum JSLiteral {
    /// A double-quoted JavaScript string literal (valid JSON too), or `null`.
    /// Escapes quotes, backslashes, control characters and U+2028/U+2029, so
    /// no input can end the literal early.
    static func string(_ value: String?) -> String {
        guard let value else { return "null" }
        var out = "\""
        out.reserveCapacity(value.utf8.count + 2)
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{2028}": out += "\\u2028"
            case "\u{2029}": out += "\\u2029"
            default:
                if scalar.value < 0x20 || scalar.value == 0x7F {
                    out += String(format: "\\u%04X", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        out += "\""
        return out
    }

    /// Scroll distances: magnitude capped at 1,000,000 CSS px.
    static func amount(_ value: Int) -> String { String(min(max(value, -1_000_000), 1_000_000)) }

    /// Viewport coordinates: capped at ±1,000,000 CSS px.
    static func coordinate(_ value: Int) -> String { String(min(max(value, -1_000_000), 1_000_000)) }
}
