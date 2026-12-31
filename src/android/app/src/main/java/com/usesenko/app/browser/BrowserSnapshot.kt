package com.usesenko.app.browser

/**
 * A page-world layout summary, independent of native browser lifecycle. A card or password field shows `val=(hidden)`,
 * never its value (`BrowserUseJS.FIELD_RULES`).
 */
internal object BrowserSnapshot {
    fun script(maxDepth: Int): String = """
        (function() {
            var limit = ${maxDepth.coerceAtLeast(1)};
            var excluded = ['SCRIPT','STYLE','NOSCRIPT','BR','HR','META','LINK','TEMPLATE'];
            var controls = ['INPUT','TEXTAREA','BUTTON','SELECT'];
            var media = ['VIDEO','CANVAS','IFRAME'];
            var semantic = controls.concat(media, ['IMG','SVG','A']);
            ${BrowserUseJS.FORM_RULES}
            ${BrowserUseJS.FIELD_RULES}
            function visible(element) {
                var style = getComputedStyle(element), box = element.getBoundingClientRect();
                return style.display !== 'none' && style.visibility !== 'hidden' && style.opacity !== '0' && box.width >= 8 && box.height >= 8;
            }
            function words(element) { return (element.innerText || element.textContent || '').trim().slice(0, 120); }
            function leaf(element) {
                if (excluded.indexOf(element.tagName) >= 0) return false;
                if (semantic.indexOf(element.tagName) >= 0) return true;
                return !Array.prototype.some.call(element.children, function(child) {
                    return excluded.indexOf(child.tagName) < 0 && visible(child);
                });
            }
            function useful(element) {
                var box = element.getBoundingClientRect(), tag = element.tagName;
                if (box.width < 12 || box.height < 12) return false;
                return words(element).length > 1 || controls.indexOf(tag) >= 0 || media.indexOf(tag) >= 0 ||
                    (tag === 'IMG' && box.width >= 24 && box.height >= 24) ||
                    (tag === 'A' && element.href && element.href.indexOf('javascript:') !== 0);
            }
            function shortSelector(element) {
                if (element.id) return '#' + element.id;
                var parts = [], cursor = element;
                while (cursor && cursor !== document.body) {
                    if (cursor.id) { parts.unshift('#' + cursor.id); break; }
                    var segment = cursor.tagName.toLowerCase();
                    var siblings = cursor.parentElement ? Array.prototype.filter.call(cursor.parentElement.children, function(sibling) {
                        return sibling.tagName === cursor.tagName;
                    }) : [];
                    if (siblings.length > 1) segment += ':nth-of-type(' + (siblings.indexOf(cursor) + 1) + ')';
                    parts.unshift(segment); cursor = cursor.parentElement;
                }
                if (parts.length > 3 && parts[0].charAt(0) === '#') return [parts[0]].concat(parts.slice(-2)).join(' > ');
                return parts.slice(-2).join(' > ');
            }
            var representatives = [], merged = 0;
            Array.prototype.forEach.call(document.body.querySelectorAll('*'), function(element) {
                if (!visible(element) || !leaf(element) || !useful(element)) return;
                var representative = element, parent = element.parentElement;
                while (parent && parent !== document.body && visible(parent)) {
                    var a = representative.getBoundingClientRect(), b = parent.getBoundingClientRect();
                    if (Math.abs(a.left-b.left) > 10 || Math.abs(a.right-b.right) > 10 || Math.abs(a.top-b.top) > 10 || Math.abs(a.bottom-b.bottom) > 10) break;
                    representative = parent; parent = parent.parentElement; merged++;
                }
                if (representatives.indexOf(representative) < 0) representatives.push(representative);
            });
            var ancestors = [], counts = [];
            representatives.forEach(function(element) {
                var parent = element.parentElement;
                for (var depth = 0; depth < 6 && parent && parent !== document.body; depth++, parent = parent.parentElement) {
                    var index = ancestors.indexOf(parent);
                    if (index < 0) { ancestors.push(parent); counts.push(1); }
                    else counts[index]++;
                }
            });
            var nodes = representatives.map(function(element) { return {element: element, group: false, children: []}; });
            ancestors.forEach(function(element, index) {
                if (counts[index] >= 2 && representatives.indexOf(element) < 0 && visible(element)) nodes.push({element: element, group: true, children: []});
            });
            nodes.forEach(function(node) { node.box = node.element.getBoundingClientRect(); });
            nodes.sort(function(a, b) { return b.box.width*b.box.height - a.box.width*a.box.height; });
            var roots = [];
            nodes.forEach(function(node, index) {
                var parent = null;
                for (var before = 0; before < index; before++) {
                    var candidate = nodes[before];
                    if (candidate.element.contains(node.element) && (!parent || candidate.box.width*candidate.box.height < parent.box.width*parent.box.height)) parent = candidate;
                }
                (parent ? parent.children : roots).push(node);
            });
            function prune(list) {
                return list.map(function(node) {
                    node.children = prune(node.children);
                    if (node.group && node.children.length === 1) {
                        var child = node.children[0];
                        node.content = child.content || child.element;
                        node.contentText = child.contentText !== undefined ? child.contentText : (child.group ? '' : words(child.element));
                        node.inheritedId = node.element.id || child.inheritedId || child.element.id;
                        node.children = child.children;
                        node.group = false;
                    }
                    return node;
                }).filter(function(node) { return !node.group || node.children.length; });
            }
            roots = prune(roots);
            var count = 0, deepest = 0;
            function encode(node, depth) {
                count++; deepest = Math.max(deepest, depth);
                var element = node.element, content = node.content || element, box = node.box, result = {tag: content.tagName};
                var id = node.inheritedId || element.id; if (id) result.id = id;
                var classes = typeof element.className === 'string' ? element.className.trim().split(/\s+/).filter(Boolean).slice(0, 2).join(' ') : '';
                if (classes) result.cls = classes;
                result.sel = shortSelector(content);
                var role = element.getAttribute('role'); if (role) result.role = role;
                var text = node.contentText !== undefined ? node.contentText : (node.group ? '' : words(element)); if (text) result.text = text;
                if (content.tagName === 'A' && content.href && content.href.indexOf('javascript:') !== 0) {
                    try { var url = new URL(content.href); result.href = url.pathname + url.search.slice(0, 40); }
                    catch (ignored) { result.href = content.href.slice(0, 80); }
                }
                if (content.tagName === 'IMG') result.img = content.naturalWidth + 'x' + content.naturalHeight + ' ' + content.src.slice(0, 120);
                if (['INPUT','TEXTAREA','SELECT'].indexOf(element.tagName) >= 0) {
                    result.input = element.type || element.tagName.toLowerCase();
                    var value = readableValue(element);
                    if (value) result.input += ' val=' + value;
                    if (element.placeholder) result.input += ' ph=' + element.placeholder.slice(0, 60);
                }
                result.rect = Math.round(box.x) + ',' + Math.round(box.y) + ' ' + Math.round(box.width) + 'x' + Math.round(box.height);
                result.pageXY = Math.round(box.x + window.scrollX) + ',' + Math.round(box.y + window.scrollY);
                if (depth < limit && node.children.length) result.children = node.children.map(function(child) { return encode(child, depth + 1); });
                return result;
            }
            var backbone = roots.map(function(node) { return encode(node, 1); });
            return JSON.stringify({backbone: backbone, nodeCount: count, depth: deepest, merged: merged});
        })()
    """.trimIndent()
}
