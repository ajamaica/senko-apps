package com.usesenko.app.browser

import org.json.JSONArray
import org.json.JSONObject

/** Page-world automation programs. Contract: docs/cleanroom/android/browser-scripts-contract.md. */
object BrowserUseJS {
    fun jsQuote(s: String): String = buildString {
        s.forEach { character ->
            append(when (character) {
                '\\' -> "\\\\"
                '\'' -> "\\'"
                '"' -> "\\\""
                '\n' -> "\\n"
                '\r' -> "\\r"
                '\t' -> "\\t"
                else -> character.toString()
            })
        }
    }

    private fun literal(value: String) = "'${jsQuote(value)}'"
    private fun program(body: String) = "(function(){\n$body\n})()"
    private fun select(selector: String) = """
        var selector = ${literal(selector)};
        var target = document.querySelector(selector);
        if (!target) return JSON.stringify({error: 'Element not found: ' + selector});
    """.trimIndent()

    private fun clickProgram(lookup: String, coordinates: String = "") = program("""
        $lookup
        if (target.disabled) return JSON.stringify({error: 'Element is disabled', tag: target.tagName${if (coordinates.isEmpty()) "" else ", " + coordinates.removeSuffix(",")}});
        ['mouseover', 'mouseenter', 'mousemove', 'mousedown', 'mouseup', 'click', 'mouseleave', 'mouseout'].forEach(function(name) {
            if (name === 'click') target.click();
            else target.dispatchEvent(new MouseEvent(name, {
                bubbles: name !== 'mouseenter' && name !== 'mouseleave', cancelable: true, view: window
            }));
        });
        return JSON.stringify({clicked: true, tag: target.tagName, $coordinates text: (target.innerText || '').slice(0, 100)});
    """.trimIndent())

    fun click(selector: String): String = clickProgram(select(selector))
    fun clickCoordinate(x: Int, y: Int): String = clickProgram("""
        var target = document.elementFromPoint($x, $y);
        if (!target) return JSON.stringify({error: 'No element at ($x, $y)'});
    """.trimIndent(), "x: $x, y: $y,")

    /**
     * Text ending with a line break presses Enter: the break is dropped, the rest is typed, then Enter's keydown, keypress
     * and keyup fire, and an `<input>` in a form whose keydown wasn't cancelled submits it ([ENTER_RULES]).
     */
    fun type(selector: String, text: String): String {
        val enter = BrowserSubmitIntent.pressesEnter(text)
        val typed = if (!enter) text else if (text.endsWith("\r\n")) text.dropLast(2) else text.dropLast(1)
        return typeProgram(selector, typed, enter)
    }

    private fun typeProgram(selector: String, text: String, enter: Boolean): String = program("""
        ${select(selector)}
        var value = ${literal(text)};
        target.focus();
        var input = target.tagName === 'INPUT', area = target.tagName === 'TEXTAREA';
        if (input || area) {
            var descriptor = Object.getOwnPropertyDescriptor(input ? HTMLInputElement.prototype : HTMLTextAreaElement.prototype, 'value');
            if (descriptor && descriptor.set) descriptor.set.call(target, value);
            else target.value = value;
        } else target.innerText = value;
        for (var position = 0; position < value.length; position++) {
            var character = value.charAt(position);
            target.dispatchEvent(new KeyboardEvent('keydown', {key: character, bubbles: true}));
            target.dispatchEvent(new KeyboardEvent('keypress', {key: character, bubbles: true}));
            target.dispatchEvent(new InputEvent('input', {data: character, inputType: 'insertText', bubbles: true}));
            target.dispatchEvent(new KeyboardEvent('keyup', {key: character, bubbles: true}));
        }
        target.dispatchEvent(new Event('change', {bubbles: true}));
        try {
            if (window.angular) {
                var scope = window.angular.element(target).scope();
                if (scope) scope.${'$'}apply();
            }
        } catch (ignored) {}
        try { if (target.__vue__) target.__vue__.${'$'}forceUpdate(); } catch (ignored) {}
        try { if (target.__vueParentComponent) target.dispatchEvent(new Event('input', {bubbles: true})); } catch (ignored) {}
        ${if (enter) "$ENTER_RULES\nvar submitted = pressEnter(target);" else ""}
        if (input || area || target.isContentEditable) {
            target.dispatchEvent(new FocusEvent('blur', {bubbles: true, relatedTarget: null}));
            target.dispatchEvent(new FocusEvent('focusout', {bubbles: true, relatedTarget: null}));
        }
        return JSON.stringify({typed: true, selector: selector, length: value.length${if (enter) ", pressedEnter: true, submitted: submitted" else ""}});
    """.trimIndent())

    fun hover(selector: String): String = program("""
        ${select(selector)}
        ['mouseenter', 'mouseover'].forEach(function(name) {
            target.dispatchEvent(new MouseEvent(name, {bubbles: true}));
        });
        return JSON.stringify({hovered: true, tag: target.tagName, text: (target.innerText || '').slice(0, 100)});
    """.trimIndent())

    fun getText(selector: String?): String = program(if (selector == null) """
        var text = document.body.innerText.slice(0, 10000);
        return JSON.stringify({text: text, length: text.length, url: location.href, title: document.title});
    """.trimIndent() else """
        ${select(selector)}
        var text = (target.innerText || '').slice(0, 10000);
        return JSON.stringify({text: text, length: text.length});
    """.trimIndent())

    fun getReadable(): String = program("""
        var choices = ['article', '[role="main"]', 'main', '.post-content', '.article-body', '.entry-content', '#content', '.content'];
        var content = document.body, source = 'document.body (fallback)';
        for (var index = 0; index < choices.length; index++) {
            var candidate = document.querySelector(choices[index]);
            if (!candidate) continue;
            var style = getComputedStyle(candidate);
            if (style.display !== 'none' && style.visibility !== 'hidden' && (candidate.innerText || '').trim()) {
                content = candidate; source = choices[index]; break;
            }
        }
        var text = content.innerText.replace(/\s+/g, ' ').trim().slice(0, 15000);
        return JSON.stringify({title: document.title, text: text, length: text.length, source: source});
    """.trimIndent())

    fun scroll(direction: ScrollDirection, amount: Int, selector: String?): String = program("""
        var direction = ${literal(direction.value)}, amount = $amount;
        var delta = direction === 'up' ? -amount : amount;
        var selector = ${selector?.let(::literal) ?: "null"};
        function elementResult(element, label) {
            element.scrollTop += delta;
            return JSON.stringify({scrolled: true, element: label, direction: direction, amount: amount,
                scrollTop: element.scrollTop, scrollHeight: element.scrollHeight, clientHeight: element.clientHeight});
        }
        if (selector) {
            var chosen = document.querySelector(selector);
            if (!chosen) return JSON.stringify({error: 'Element not found: ' + selector});
            return elementResult(chosen, 'window');
        }
        var before = window.scrollY;
        window.scrollBy(0, delta);
        if (window.scrollY !== before) return JSON.stringify({scrolled: true, element: 'window', direction: direction,
            amount: amount, scrollY: window.scrollY, scrollHeight: document.documentElement.scrollHeight, viewportHeight: window.innerHeight});
        var candidates = [];
        function visit(parent, depth) {
            if (depth > 10) return;
            Array.prototype.forEach.call(parent.children, function(child) {
                var overflow = getComputedStyle(child).overflowY;
                if ((overflow === 'auto' || overflow === 'scroll') && child.scrollHeight > child.clientHeight + 5) candidates.push(child);
                visit(child, depth + 1);
            });
        }
        visit(document.body, 0);
        candidates.sort(function(a, b) { return b.clientWidth * b.clientHeight - a.clientWidth * a.clientHeight; });
        if (candidates.length) return elementResult(candidates[0], candidates[0].tagName.toLowerCase());
        document.documentElement.scrollTop += delta;
        return JSON.stringify({scrolled: true, element: 'document.documentElement', direction: direction, amount: amount, scrollY: window.scrollY});
    """.trimIndent())

    fun findElements(selector: String): String = program("""
        var matches = document.querySelectorAll(${literal(selector)}), elements = [];
        for (var index = 0; index < Math.min(20, matches.length); index++) {
            var element = matches[index], rect = element.getBoundingClientRect();
            elements.push({index: index, tag: element.tagName, id: element.id || null, className: element.className || null,
                text: (element.innerText || '').slice(0, 80), href: element.href || null,
                rect: {x: Math.round(rect.x), y: Math.round(rect.y), width: Math.round(rect.width), height: Math.round(rect.height),
                    pageX: Math.round(rect.x + window.scrollX), pageY: Math.round(rect.y + window.scrollY),
                    visible: rect.width > 0 && rect.height > 0 && rect.bottom > 0 && rect.top < window.innerHeight}});
        }
        return JSON.stringify({count: matches.length, shown: elements.length, elements: elements});
    """.trimIndent())

    fun getPageInfo(): String = program("""
        return JSON.stringify({url: location.href, title: document.title, scrollY: window.scrollY,
            scrollHeight: document.body.scrollHeight, viewportWidth: window.innerWidth, viewportHeight: window.innerHeight,
            readyState: document.readyState, forms: document.forms.length, links: document.links.length, images: document.images.length});
    """.trimIndent())

    fun getBackbone(maxDepth: Int): String = BrowserSnapshot.script(maxDepth)

    fun fetch(url: String): String = program("""
        return window.fetch(${literal(url)}).then(function(response) {
            return response.arrayBuffer().then(function(buffer) {
                var bytes = new Uint8Array(buffer), binary = '';
                for (var index = 0; index < bytes.length; index++) binary += String.fromCharCode(bytes[index]);
                return JSON.stringify({base64: btoa(binary), contentType: response.headers.get('Content-Type') || '',
                    contentDisposition: response.headers.get('Content-Disposition') || '', status: response.status,
                    url: response.url, size: bytes.length});
            });
        }).catch(function(error) { return JSON.stringify({error: error.message || String(error)}); });
    """.trimIndent())

    // senko_browser (Ask Senko in the Browser): the same logic as iOS's BrowserUseJS.findCount / hasForm.

    /** How often [text] appears in the page's visible text, ignoring case: `{"count":n}`. */
    fun findCount(text: String): String = program("""
        var needle = String(${literal(text)}).toLowerCase();
        var hay = String(document.body ? (document.body.innerText || '') : '').toLowerCase();
        var count = 0;
        if (needle) {
          var at = hay.indexOf(needle);
          while (at !== -1) { count++; at = hay.indexOf(needle, at + needle.length); }
        }
        return JSON.stringify({ count: count });
    """.trimIndent())

    // formRules, fieldRules, fillRules and submitRules: the same JavaScript as iOS's BrowserUseJS.Shared (SenkoBrowser/BrowserPageScripts.swift),
    // recorded in docs/cleanroom/android/browser-scripts-contract.md. Change both together.

    /** `formFacts(root)` → `{text, sensitive, loneSearch}` for a form (or the document): contextNote `_formRule`. Also `acTokens(el)`. */
    internal const val FORM_RULES = """
var FORM_TEXT_TYPES = ['', 'text', 'search', 'email', 'url', 'tel', 'number'];
  function acTokens(el) { return String(el.getAttribute('autocomplete') || '').toLowerCase().split(/\s+/); }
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

    /**
     * The one rule for password and payment fields: `isPassword(el)` and `isPayment(el)`, which fill_form refuses, and
     * `readableValue(el)`, a field's value as a page read may report it: `(hidden)` for those fields, else its first 60
     * characters, or '' when empty. The page wrote the value of a button, radio button or checkbox, so that is never
     * hidden. A password that the page shows as text is known only by its `autocomplete`, name or id. `CAMEL_CC` splits
     * `txtCcNum` before `Cc`, so `cc` counts there but not in `accNumber`. A bare expiry name (`expiry`, `exp_date`) is
     * the card's only when the document has a card number field, looked up once per script: elsewhere it can be a
     * passport's. Needs FORM_RULES.
     */
    internal const val FIELD_RULES = """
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

    /** `fillOne({field, value})` → `{field, result, value?}` (needs FORM_RULES and FIELD_RULES). */
    internal const val FILL_RULES = """
var SKIP_TYPES = ['hidden', 'submit', 'button', 'image', 'reset', 'file', 'checkbox', 'radio'];
  function norm(s) { return String(s == null ? '' : s).replace(/\s+/g, ' ').trim().toLowerCase(); }
  function normField(s) {
    var t = norm(s), p;
    do { p = t; t = t.replace(/([(]required[)]|[(]optional[)]|[\s:：*])+$/, '').trim(); } while (t !== p);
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

    /**
     * `pressEnter(el)` → whether a submit fired: Enter's keydown, keypress and keyup (key and code `Enter`, keyCode 13), then,
     * for an `<input>` in a form whose keydown wasn't cancelled, `requestSubmit()` (or `submit()`). A one-shot capture
     * `submit` listener on the form tells whether the submit happened (validation can stop it).
     */
    internal const val ENTER_RULES = """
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

    /** `submitIntent(sel, px, py, enter)` → `{submits, sensitive, label}` (needs FORM_RULES). */
    internal const val SUBMIT_RULES = """
function labelOf(el) {
    if (!el) return null;
    var s = el.getAttribute('aria-label') || (el.tagName === 'INPUT' ? el.value : (el.innerText || el.textContent))
      || el.getAttribute('title') || '';
    s = String(s).replace(/\s+/g, ' ').trim();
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
    var re = /\bsearch\b|\bquery\b|^q$/i, keys = ['name', 'id', 'aria-label', 'placeholder'];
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

    /**
     * Whether the page has a `<form>` that isn't a lone search: `{"form":true|false}` (agent-prompts.json contextNote
     * `_formRule`, the same rule as submit intent's lone search, [FORM_RULES]).
     */
    fun hasForm(): String = program("""
$FORM_RULES
for (var i = 0; i < document.forms.length; i++) {
  if (!formFacts(document.forms[i]).loneSearch) return JSON.stringify({ form: true });
}
return JSON.stringify({ form: false });
""")

    /**
     * Fills each field (agent-prompts.json results `_fillFormRule`; src/shared/browser/fixtures/fill-form-cases.json):
     * `{"results":[{"field","result","value"?}]}`, one per field in order. A field is found by CSS selector, then
     * `<label>` text, then `aria-label`, then placeholder, then `name` (text compared ignoring case and extra whitespace);
     * a password or payment field is refused, anything else gets its value through the native setter, then `input` and
     * `change`, and a brief copper outline. Never submits.
     */
    fun fillFormScript(fields: List<BrowserFillField>): String {
        val list = JSONArray(fields.map { JSONObject().put("field", it.field).put("value", it.value) })
        return program("""
var fields = $list;
$FORM_RULES
$FIELD_RULES
$FILL_RULES
return JSON.stringify({ results: fields.map(fillOne) });
""")
    }

    /**
     * Whether the click (on [selector], or at the viewport point [x],[y]) or the Enter in the [selector] field would
     * submit a form: `{"submits","sensitive","label"}` (src/shared/browser/fixtures/submit-intent-cases.json `_rule`).
     * Reads the page only.
     */
    fun submitIntentScript(selector: String?, x: Int?, y: Int?, pressesEnter: Boolean): String {
        fun coordinate(v: Int?) = v?.coerceIn(-1_000_000, 1_000_000)?.toString() ?: "null"
        return program("""
var sel = ${selector?.let(::literal) ?: "null"}, px = ${coordinate(x)}, py = ${coordinate(y)}, enter = $pressesEnter;
$FORM_RULES
$SUBMIT_RULES
return JSON.stringify(submitIntent(sel, px, py, enter));
""")
    }

    /** The text the user selected on the page (empty when none): `{"text":"…"}`. For the panel's `BrowserHostUi` (Task 10). */
    fun pageSelection(): String = program("""
        var selection = window.getSelection ? window.getSelection() : null;
        return JSON.stringify({ text: selection ? String(selection.toString()) : '' });
    """.trimIndent())
}
