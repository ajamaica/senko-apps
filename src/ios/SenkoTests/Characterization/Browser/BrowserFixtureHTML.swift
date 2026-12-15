import Foundation

/// Local HTML fixtures for the page-script suites. Fixed sizes and no external
/// resources, so layout (and therefore every rect in the output) is the same
/// on every run of the same simulator.
enum BrowserFixtureHTML {
    static let reset = "<meta name=viewport content='width=device-width,initial-scale=1'>"
        + "<style>*{box-sizing:border-box}body{margin:0;font:16px/20px -apple-system,sans-serif}</style>"

    /// Records every event type dispatched on `#target` into `window.__log`.
    static let events = reset + """
    <body>
    <button id=target style='display:block;width:200px;height:40px'>Press me</button>
    <button id=off disabled style='width:100px;height:40px'>Off</button>
    <input id=field style='width:200px;height:30px'>
    <script>
    window.__log = [];
    var t = document.getElementById('target');
    ['mouseover','mouseenter','mousemove','mousedown','mouseup','click','mouseleave','mouseout',
     'focus','blur','focusout','keydown','keypress','input','keyup','change'].forEach(function (n) {
      t.addEventListener(n, function (e) { window.__log.push(e.type + (e.bubbles ? '' : '*')); });
    });
    var f = document.getElementById('field');
    window.__flog = [];
    ['focus','keydown','keypress','input','keyup','change','blur','focusout'].forEach(function (n) {
      f.addEventListener(n, function (e) { window.__flog.push(e.type + (e.data ? ':' + e.data : '')); });
    });
    // A framework-style input whose instance value setter is intercepted.
    Object.defineProperty(f, 'value', { set: function (v) { window.__flog.push('instance-setter'); },
                                         get: function () { return 'intercepted'; } });
    </script>
    </body>
    """

    static let typedPrefill = "seed"

    /// 25 matching links; one far below the fold.
    static var elements: String {
        var rows = ""
        for i in 0..<24 { rows += "<a class='it row' href='/p/\(i)?q=1' style='display:block;height:20px'>Item \(i)</a>" }
        rows += "<div style='height:3000px'></div><a id=last class=it href='https://x.test/' style='display:block;height:20px'>Last</a>"
        return reset + "<body><h1 id=h style='height:40px;margin:0'>Heading</h1>\(rows)</body>"
    }

    /// `main` and `.content` both present, a hidden `article` first.
    static var readable: String {
        reset + """
        <body><article style='display:none'>Hidden article</article>
        <div class=content>Content   div
        text</div><main class='m one'>Main   body
        text</main></body>
        """
    }

    static var longReadable: String {
        reset + "<body><main>" + String(repeating: "abcdefghij", count: 2000) + "</main></body>"
    }

    /// Body does not scroll; two nested panes do, the second is larger.
    static let panes = reset + """
    <style>html,body{height:400px;overflow:hidden}</style><body>
    <div id=small data-testid=s style='height:100px;width:100px;overflow-y:auto'><div style='height:1000px'>s</div></div>
    <div id=big class='pane x' style='height:250px;width:300px;overflow-y:scroll'><div style='height:2000px'>b</div></div>
    </body>
    """

    static let tall = reset + "<body><div style='height:5000px'>top</div></body>"

    /// Appends 10 `<article>` items per scroll, up to 50.
    static let virtualList = reset + """
    <body><div id=list></div><div style='height:1200px'></div>
    <script>
    var n = 0;
    function more() { if (n >= 50) return; for (var i = 0; i < 10; i++) { var a = document.createElement('article');
      a.style.height = '40px'; a.textContent = 'Post number ' + (n++); document.getElementById('list').appendChild(a); }
      document.body.lastChild.style.height = (1200 + n * 40) + 'px'; }
    more();
    window.addEventListener('scroll', function () { if (n < 50) setTimeout(more, 50); });
    </script></body>
    """

    static var duplicates: String {
        let same = String(repeating: "x", count: 80)
        var items = ""
        for i in 0..<5 { items += "<li>\(same) tail \(i)</li>" }
        return reset + "<body><ul>\(items)</ul><div style='height:3000px'></div></body>"
    }

    static var huge: String {
        var items = ""
        for i in 0..<70 { items += "<article>\(i) " + String(repeating: "y", count: 600) + "</article>" }
        return reset + "<body>\(items)</body>"
    }

    /// For `get_backbone`: nav, article, a 3-card grid, a form, a lazy image,
    /// a 6×6 icon and a `javascript:` link.
    static let backbone = reset + """
    <body>
    <nav id=nav style='height:50px;width:390px'><a href='/home' style='display:inline-block;width:80px;height:30px'>Home</a><a href='javascript:void(0)' style='display:inline-block;width:80px;height:30px'></a></nav>
    <div style='padding:2px'><article class='post main extra' role=article style='height:100px'><p style='margin:0;height:60px'>Article body text</p></article></div>
    <section id=grid style='display:flex;gap:10px;height:120px'>
      <div class=card style='width:110px;height:100px'>Card one</div>
      <div class=card style='width:110px;height:100px'>Card two</div>
      <div class=card style='width:110px;height:100px'>Card three</div>
    </section>
    <form style='height:80px'><input type=text placeholder='Your name' value='Ann' style='width:200px;height:30px'><button style='width:80px;height:30px'>Send</button></form>
    <img loading=lazy alt=lazy src='data:image/gif;base64,R0lGODlhAQABAAAAACw=' style='width:50px;height:50px'>
    <span style='display:inline-block;width:6px;height:6px'>i</span>
    </body>
    """

    /// Mutates every 100 ms for 2 s, then stops.
    static let settling = reset + """
    <body><div id=b></div><script>
    var k = 0; var h = setInterval(function () { document.getElementById('b').textContent = 'tick ' + (k++);
      if (k > 20) clearInterval(h); }, 100);
    </script></body>
    """

    /// Mutates forever at a falling but never-zero rate (every 50 ms, 200,
    /// 196, 192 ... down to 1 element per tick). Steep enough that timer
    /// jitter can't make one 0.5 s reading exceed the previous one.
    static let slowing = reset + """
    <body><div id=b></div><script>
    var k = 0; setInterval(function () { var b = document.getElementById('b'); var n = Math.max(1, 200 - 4 * (k++));
      for (var i = 0; i < n; i++) { b.appendChild(document.createElement('i')); } }, 50);
    </script></body>
    """

    /// Mutates forever, more each tick, so the rate never settles.
    static let restless = reset + """
    <body><div id=b></div><script>
    var k = 0; setInterval(function () { k++; var b = document.getElementById('b');
      for (var i = 0; i < k; i++) { b.appendChild(document.createElement('i')); } }, 100);
    </script></body>
    """

    static let info = reset + """
    <title>Info Page</title><body><form></form><form></form><a href='/a'>a</a><img alt=x style='width:1px;height:1px'
    src='data:image/gif;base64,R0lGODlhAQABAAAAACw='><div style='height:2000px'></div></body>
    """
}
