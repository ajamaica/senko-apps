/// Expected transcripts for the message-list characterisation tests, recorded
/// from the code before the chat-core PR 7 rewrite (host app active; see
/// MessageListTestSupport for how to re-record).
// swiftlint:disable file_length
enum MLGoldens {
    /// `MLListHost.fingerprint` where these were recorded (iPhone 18 Pro
    /// simulator, default text size). Hosted goldens compare in full only here.
    static let hostedFingerprint =
        "scale=3.00 window=390.00x700.00 safe=62.00/0.00 insetTop=62.00 category=UICTContentSizeCategoryL msg16=16.00 bubble=208.00 rendered=209.00 text=152.33"

    static let layoutResolution = #"""
    0 y=0.0 h=200.0 w=390.0
    1 y=208.0 h=50.0 w=390.0
    2 y=266.0 h=80.0 w=390.0
    3 y=354.0 h=120.0 w=390.0
    4 y=482.0 h=0.0 w=390.0
    5 y=482.0 h=4.0 w=390.0
    6 y=494.0 h=36.0 w=390.0
    7 y=538.0 h=10.0 w=390.0
    total=548.0
    0 cache=- pre=-
    1 cache=- pre=-
    2 cache=- pre=80.0
    3 cache=120.0 pre=90.0
    4 cache=- pre=-
    5 cache=- pre=-
    6 cache=- pre=-
    7 cache=- pre=-
    """#

    static let layoutFooterHug = #"""
    0 y=0.0 h=20.0 w=390.0
    1 y=28.0 h=20.0 w=390.0
    2 y=48.0 h=20.0 w=390.0
    3 y=76.0 h=20.0 w=390.0
    4 y=104.0 h=20.0 w=390.0
    5 y=132.0 h=20.0 w=390.0
    6 y=152.0 h=20.0 w=390.0
    7 y=180.0 h=20.0 w=390.0
    8 y=208.0 h=20.0 w=390.0
    total=228.0
    --- no streaming
    0 y=0.0 h=20.0 w=390.0
    1 y=28.0 h=20.0 w=390.0
    2 y=48.0 h=20.0 w=390.0
    3 y=76.0 h=20.0 w=390.0
    4 y=104.0 h=20.0 w=390.0
    5 y=132.0 h=20.0 w=390.0
    6 y=152.0 h=20.0 w=390.0
    7 y=180.0 h=20.0 w=390.0
    8 y=200.0 h=20.0 w=390.0
    total=220.0
    """#

    static let layoutSeedRemap = #"""
    0 cache=111.0 pre=-
    1 cache=- pre=44.0
    2 cache=- pre=-
    3 cache=66.0 pre=-
    --- remapped
    0 cache=- pre=-
    1 cache=111.0 pre=-
    2 cache=- pre=-
    3 cache=66.0 pre=-
    4 cache=- pre=-
    0 y=0.0 h=200.0 w=390.0
    1 y=208.0 h=111.0 w=390.0
    2 y=327.0 h=55.0 w=390.0
    3 y=390.0 h=66.0 w=390.0
    4 y=464.0 h=200.0 w=390.0
    total=664.0
    --- invalidated 2
    0 cache=- pre=-
    1 cache=111.0 pre=-
    2 cache=- pre=-
    3 cache=66.0 pre=-
    4 cache=- pre=-
    --- cleared
    0 cache=- pre=-
    1 cache=- pre=-
    2 cache=- pre=-
    3 cache=- pre=-
    4 cache=- pre=-
    0 y=0.0 h=200.0 w=390.0
    1 y=208.0 h=200.0 w=390.0
    2 y=416.0 h=200.0 w=390.0
    3 y=624.0 h=200.0 w=390.0
    4 y=832.0 h=200.0 w=390.0
    total=1032.0
    counts cached=0 precalc=0
    """#

    static let layoutGate = #"""
    defer=false cached=false 100.0→100.4 = false deferred=0
    defer=false cached=false 100.0→100.6 = true deferred=0
    defer=false cached=false 100.0→101.5 = true deferred=0
    defer=false cached=false 100.0→102.5 = true deferred=0
    defer=false cached=false 100.0→99.6 = false deferred=0
    defer=false cached=false 100.0→99.0 = true deferred=0
    defer=false cached=false 100.0→97.0 = true deferred=0
    defer=false cached=false 100.0→250.0 = true deferred=0
    defer=false cached=false 100.0→0.0 = true deferred=0
      after apply: deferred=0 cache0=-
    defer=false cached=true 100.0→100.4 = false deferred=0
    defer=false cached=true 100.0→100.6 = false deferred=0
    defer=false cached=true 100.0→101.5 = false deferred=0
    defer=false cached=true 100.0→102.5 = true deferred=0
    defer=false cached=true 100.0→99.6 = false deferred=0
    defer=false cached=true 100.0→99.0 = false deferred=0
    defer=false cached=true 100.0→97.0 = true deferred=0
    defer=false cached=true 100.0→250.0 = true deferred=0
    defer=false cached=true 100.0→0.0 = true deferred=0
      after apply: deferred=0 cache0=100.0
    defer=true cached=false 100.0→100.4 = false deferred=0
    defer=true cached=false 100.0→100.6 = true deferred=0
    defer=true cached=false 100.0→101.5 = true deferred=0
    defer=true cached=false 100.0→102.5 = true deferred=0
    defer=true cached=false 100.0→99.6 = false deferred=0
    defer=true cached=false 100.0→99.0 = true deferred=0
    defer=true cached=false 100.0→97.0 = true deferred=0
    defer=true cached=false 100.0→250.0 = true deferred=0
    defer=true cached=false 100.0→0.0 = true deferred=0
      after apply: deferred=0 cache0=-
    defer=true cached=true 100.0→100.4 = false deferred=0
    defer=true cached=true 100.0→100.6 = false deferred=0
    defer=true cached=true 100.0→101.5 = false deferred=0
    defer=true cached=true 100.0→102.5 = true deferred=0
    defer=true cached=true 100.0→99.6 = false deferred=0
    defer=true cached=true 100.0→99.0 = false deferred=1
    defer=true cached=true 100.0→97.0 = false deferred=1
    defer=true cached=true 100.0→250.0 = true deferred=1
    defer=true cached=true 100.0→0.0 = false deferred=1
      after apply: deferred=0 cache0=0.0
    """#

    static let layoutDeferred = #"""
    deferred=1
    0 y=0.0 h=100.0 w=390.0
    1 y=108.0 h=100.0 w=390.0
    2 y=216.0 h=100.0 w=390.0
    3 y=324.0 h=100.0 w=390.0
    total=424.0
    --- thawed
    0 y=0.0 h=100.0 w=390.0
    1 y=108.0 h=80.0 w=390.0
    2 y=196.0 h=100.0 w=390.0
    3 y=304.0 h=100.0 w=390.0
    total=404.0
    0 cache=100.0 pre=-
    1 cache=80.0 pre=-
    2 cache=100.0 pre=-
    3 cache=100.0 pre=-
    """#

    static let layoutOffsetAdjustment = #"""
    above-grow idx=3 adj=60.0
    above-shrink idx=3 adj=-50.0
    inside-grow idx=5 adj=60.0
    inside-shrink idx=5 adj=-50.0
    below idx=9 adj=0.0
    top-straddle idx=4 adj=0.0
    streaming-inside pin=false grow adj=0.0
    earlier-streaming-above pin=false grow adj=60.0
    tail-streaming-below pin=false grow adj=0.0
    streaming-inside pin=false shrink adj=0.0
    earlier-streaming-above pin=false shrink adj=-50.0
    tail-streaming-below pin=false shrink adj=0.0
    streaming-inside pin=true grow adj=60.0
    earlier-streaming-above pin=true grow adj=60.0
    tail-streaming-below pin=true grow adj=60.0
    streaming-inside pin=true shrink adj=0.0
    earlier-streaming-above pin=true shrink adj=-50.0
    tail-streaming-below pin=true shrink adj=0.0
    suppressed above adj=0.0
    suppressed inside adj=0.0
    cache after suppressed: 260.0 260.0
    """#

    static let layoutStreaming = #"""
    [] → 000000000000 index=nil active=false
    [Range(4..<6)] → 000011111111 index=4 active=true
    [Range(2..<4), Range(7..<9)] → 001100011111 index=7 active=true
    [Range(1..<2), Range(3..<5), Range(8..<9)] → 010110001111 index=8 active=true
    """#

    static let layoutMemo = #"""
    b:1@390.0 → 120.0
    b:1@390.9 → 120.0
    b:1@391.0 → nil
    b:1@389.2 → 120.0
    w:2@390.0 → nil
    w:3@1.0 → nil
    f:4@390.0 → nil
    h:5@390.0 → 28.0
    zz@390.0 → nil
    after invalidateHeight(0): b:1 → nil
    after invalidateMemo(h:5): nil
    overwrite b:9 @390 → nil @600 → 75.0
    after clear: b:9 → nil
    """#

    static let layoutVisibleRect = #"""
    0.0+600.0: 0,1,2,3,4,5,6,7,8,9
    300.0+200.0: 2,3,4,5,6
    1200.0+600.0: 10,11,12,13,14,15,16,17,18,19
    5000.0+100.0: 
    -200.0+100.0: 
    item 25 → nil
    empty → nil
    """#

    static let layoutWidthPurge = #"""
    scroll-only bounds change → false
    width 390→600 (view now 500) → true
    purge skipped while width differs:
    0 cache=100.0 pre=-
    1 cache=- pre=70.0
    2 cache=- pre=-
    3 cache=- pre=-
    width →500 matches view → false
    after settle:
    0 cache=100.0 pre=-
    1 cache=- pre=70.0
    2 cache=- pre=-
    3 cache=- pre=-
    0 y=0.0 h=100.0 w=500.0
    1 y=108.0 h=70.0 w=500.0
    2 y=186.0 h=60.0 w=500.0
    3 y=254.0 h=200.0 w=500.0
    total=454.0
    memo b:k@390 → 99.0
    bounce 500→390:
    0 cache=100.0 pre=-
    1 cache=- pre=70.0
    2 cache=- pre=-
    3 cache=- pre=-
    zero width → false
    """#

    static let layoutZeroWidth = #"""
    0 y=0.0 h=40.0 w=390.0
    1 y=48.0 h=200.0 w=390.0
    2 y=256.0 h=200.0 w=390.0
    total=456.0
    --- zero width
    0 y=0.0 h=40.0 w=390.0
    1 y=48.0 h=200.0 w=390.0
    2 y=256.0 h=200.0 w=390.0
    total=456.0
    """#

    static let estimatorMarkdown = #"""
    empty: 0.0 0.0 0.0 0.0
    short: 30.4 30.4 30.4 30.4
    line: 75.2 75.2 52.8 30.4
    paras: 120.0 120.0 97.6 97.6
    blank-lines: 86.4 86.4 86.4 86.4
    code: 162.8 162.8 162.8 162.8
    code-unclosed: 100.0 100.0 100.0 100.0
    code-empty: 82.0 82.0 82.0 82.0
    table: 154.4 154.4 154.4 154.4
    table-one: 60.0 60.0 60.0 60.0
    rules: 123.2 123.2 123.2 123.2
    image: 230.4 230.4 230.4 230.4
    image-bad: 208.0 208.0 208.0 208.0
    math: 132.8 132.8 132.8 132.8
    math-open: 88.0 88.0 88.0 88.0
    cjk: 142.4 120.0 75.2 52.8
    indent: 52.8 52.8 52.8 52.8
    long: 2248.0 1755.2 836.8 500.8
    scale20: 148.0
    """#

    static let estimatorItems = #"""
    W(m0): 48.0 48.0
    W(m1): 267.0 128.0
    W(m2): 140.0 70.0
    W(m3): 48.0 48.0
    W(m4): 48.0 48.0
    W(m5): 44.0 44.0
    W(m6): 36.0 36.0
    W(m7): 200.0 200.0
    H(m7): 28.0 28.0
    B(m7,b0): 0.0 0.0
    B(m7,b1): 30.4 30.4
    B(m7,b2): 240.0 126.0
    B(m7,b3): 40.0 40.0
    B(m7,b4): 262.0 177.2
    B(m7,b5): 40.0 40.0
    B(m7,b6): 36.0 36.0
    B(m7,b7): 68.0 68.0
    B(m7,b8): 36.0 36.0
    B(m7,b9): 36.0 36.0
    F(m7): 4.0 4.0
    B(m7,b10): 44.0 44.0
    W(m8): 44.0 44.0
    """#

    static let estimatorUserBubble = #"""
    short: 48.0 48.0 48.0
    wrap: 307.0 227.0 108.0
    newlines: 128.0 128.0 128.0
    queued: 426.0 307.0 128.0
    cjk: 227.0 188.0 108.0
    tagOnly: nil nil nil
    tagUnclosed: 48.0 48.0 48.0
    empty: nil nil nil
    files: 188.0 188.0 118.0
    filesOnly: 70.0 70.0 70.0
    """#

    static let estimatorAttributed = #"""
    short len=6: 28.0 28.0 28.0
    wrap len=630: 581.0 295.0 161.0
    huge len=10800: 7665.0 7665.0 7665.0
    """#

    static let estimatorKeys = #"""
    live assistant-last processing=false: 
    live assistant-last processing=true: m1,m2,m4
    live user-last processing=false: 
    live user-last processing=true: m1,m2
    live empty processing=false: 
    live empty processing=true: 
    W(m0) key=w|m0:5:1 owner=m0 inEarly=false
    H(m1) key=h|m1 owner=m1 inEarly=false
    B(m1,b0) key=b|m1:b0:5 owner=m1 inEarly=true
    B(m1,b1) key=b|m1:b1:2 owner=m1 inEarly=true
    F(m1) key=f|m1 owner=m1 inEarly=true
    B(m4,u0) key=b|m4:u0:0 owner=m4 inEarly=false
    W(u1) key=w|u1:0:0 owner=u1 inEarly=false
    """#

    static let hostedLoad = #"""
    [loaded]
    items: W(m0) H(m1) B(m1,b0) W(m2) H(m3) B(m3,b1) W(m4) H(m5) B(m5,b2) W(m6) H(m7) B(m7,b3) W(m8) H(m9) B(m9,b4) W(m10) H(m11) B(m11,b5) W(m12) H(m13) B(m13,b6) W(m14) H(m15) B(m15,b7) W(m16) H(m17) B(m17,b8) W(m18) H(m19) B(m19,b9) W(m20) H(m21) B(m21,b10) W(m22) H(m23) B(m23,b11) W(m24) H(m25) B(m25,b12) W(m26) H(m27) B(m27,b13) W(m28) H(m29) B(m29,b14) W(m30) H(m31) B(m31,b15) W(m32) H(m33) B(m33,b16) W(m34) H(m35) B(m35,b17) W(m36) H(m37) B(m37,b18) W(m38) H(m39) B(m39,b19) W(m40) H(m41) B(m41,b20) W(m42) H(m43) B(m43,b21) W(m44) H(m45) B(m45,b22) W(m46) H(m47) B(m47,b23) W(m48) H(m49) B(m49,b24) W(m50) H(m51) B(m51,b25) W(m52) H(m53) B(m53,b26) W(m54) H(m55) B(m55,b27) W(m56) H(m57) B(m57,b28) W(m58) H(m59) B(m59,b29) F(m59)
    ranges=[] mode=auto atBottom=true nearBottom=true atFirstTurn=false defer=false pin=true
    loaded: mode=auto nearBottom=true atBottom=true
    warmed: offset=12530.0 content=13112.0 maxOff=12530.0 insetB=118.0 visible=[86,87,88,89,90] mode=auto nearBottom=true atBottom=true
    top=B(m57,b28)
    ids: messageCell.assistantBlock(m57, b28) assistantTextBlock messageCell.wholeMessage(m58) messageCell.assistantHeader(m59) messageCell.assistantBlock(m59, b29) messageCell.assistantFooter(m59)
    settled: offset=12530.0 content=13112.0 maxOff=12530.0 insetB=118.0 visible=[86,87,88,89,90] mode=auto nearBottom=true atBottom=true

    """#

    static let hostedStreaming = #"""
    loaded: offset=1159.3 content=1741.3 maxOff=1159.3 insetB=118.0 visible=[8,9,10,11,12] mode=auto nearBottom=true atBottom=true
    awaiting: offset=1297.7 content=1879.7 maxOff=1297.7 insetB=118.0 visible=[8,9,10,11,12,13,14] mode=auto nearBottom=true atBottom=true
    [awaiting]
    items: W(m0) H(m1) B(m1,b0) W(m2) H(m3) B(m3,b1) W(m4) H(m5) B(m5,b2) W(m6) H(m7) B(m7,b3) W(m8) H(m9) F(m9)
    ranges=[13..<15] mode=auto atBottom=true nearBottom=true atFirstTurn=false defer=false pin=true
    empty-text: offset=1275.7 content=1857.7 maxOff=1275.7 insetB=118.0 visible=[8,9,10,11,12,13,14,15] mode=auto nearBottom=true atBottom=true
    grow0: mode=auto nearBottom=true atBottom=true
    grow1: offset=1496.3 content=2078.3 maxOff=1496.3 insetB=118.0 visible=[11,12,13,14,15] mode=auto nearBottom=true atBottom=true
    grow2: offset=1604.7 content=2186.7 maxOff=1604.7 insetB=118.0 visible=[11,12,13,14,15] mode=auto nearBottom=true atBottom=true
    grow3: offset=1712.7 content=2294.7 maxOff=1712.7 insetB=118.0 visible=[11,12,13,14,15] mode=auto nearBottom=true atBottom=true
    grow4: offset=1820.7 content=2402.7 maxOff=1820.7 insetB=118.0 visible=[13,14,15] mode=auto nearBottom=true atBottom=true
    grow5: offset=1929.3 content=2511.3 maxOff=1929.3 insetB=118.0 visible=[14,15] mode=auto nearBottom=true atBottom=true
    tool-inserted: offset=1973.3 content=2555.3 maxOff=1973.3 insetB=118.0 visible=[14,15,16] mode=auto nearBottom=true atBottom=true
    [tool-inserted]
    items: W(m0) H(m1) B(m1,b0) W(m2) H(m3) B(m3,b1) W(m4) H(m5) B(m5,b2) W(m6) H(m7) B(m7,b3) W(m8) H(m9) B(m9,b4) B(m9,b5) F(m9)
    ranges=[13..<17] mode=auto atBottom=true nearBottom=true atFirstTurn=false defer=false pin=true
    second-tool: offset=2017.3 content=2599.3 maxOff=2017.3 insetB=118.0 visible=[14,15,16,17] mode=auto nearBottom=true atBottom=true
    after-tools-text: offset=2017.3 content=2599.3 maxOff=2017.3 insetB=118.0 visible=[14,15,16,17,18] mode=auto nearBottom=true atBottom=true
    after-grow0: mode=auto nearBottom=true atBottom=true
    after-grow1: offset=2202.0 content=2784.0 maxOff=2202.0 insetB=118.0 visible=[14,15,16,17,18] mode=auto nearBottom=true atBottom=true
    after-grow2: offset=2274.0 content=2856.0 maxOff=2274.0 insetB=118.0 visible=[14,15,16,17,18] mode=auto nearBottom=true atBottom=true
    done: offset=2274.0 content=2856.0 maxOff=2274.0 insetB=118.0 visible=[14,15,16,17,18] mode=auto nearBottom=true atBottom=true
    [done]
    items: W(m0) H(m1) B(m1,b0) W(m2) H(m3) B(m3,b1) W(m4) H(m5) B(m5,b2) W(m6) H(m7) B(m7,b3) W(m8) H(m9) B(m9,b4) B(m9,b5) B(m9,b6) B(m9,b7) F(m9)
    ranges=[13..<19] mode=auto atBottom=true nearBottom=true atFirstTurn=false defer=false pin=true
    ids: messageCell.assistantBlock(m9, b4) assistantTextBlock messageCell.assistantBlock(m9, b5) messageCell.assistantBlock(m9, b6) messageCell.assistantBlock(m9, b7) messageCell.assistantFooter(m9)

    """#

    static let hostedBrowse = #"""
    reply-added: offset=2130.3 content=2712.3 maxOff=2130.3 insetB=118.0 visible=[14,15,16,17,18,19,20,21] mode=auto nearBottom=true atBottom=true
    first-text: mode=auto nearBottom=true atBottom=true
    second-text: offset=2315.0 content=2897.0 maxOff=2315.0 insetB=118.0 visible=[17,18,19,20,21] mode=auto nearBottom=true atBottom=true
    browsing: offset=300.0 content=2897.0 maxOff=2315.0 insetB=118.0 visible=[2,3,4,5,6,7,8] mode=browse nearBottom=false atBottom=false
    suspended=false
    browse-grow0: offset=300.0 content=2897.0 maxOff=2315.0 insetB=118.0 visible=[2,3,4,5,6,7,8] mode=browse nearBottom=false atBottom=false
    browse-grow1: offset=300.0 content=2897.0 maxOff=2315.0 insetB=118.0 visible=[2,3,4,5,6,7,8] mode=browse nearBottom=false atBottom=false
    browse-grow2: offset=300.0 content=2897.0 maxOff=2315.0 insetB=118.0 visible=[2,3,4,5,6,7,8] mode=browse nearBottom=false atBottom=false
    browse-grow3: offset=300.0 content=2897.0 maxOff=2315.0 insetB=118.0 visible=[2,3,4,5,6,7,8] mode=browse nearBottom=false atBottom=false
    browse-tool: offset=300.0 content=2941.0 maxOff=2359.0 insetB=118.0 visible=[2,3,4,5,6,7,8] mode=browse nearBottom=false atBottom=false
    [browse-tool]
    items: W(m0) H(m1) B(m1,b0) W(m2) H(m3) B(m3,b1) W(m4) H(m5) B(m5,b2) W(m6) H(m7) B(m7,b3) W(m8) H(m9) B(m9,b4) W(m10) H(m11) B(m11,b5) W(m12) H(m13) B(m13,b6) B(m13,b7) F(m13)
    ranges=[19..<23] mode=browse atBottom=false nearBottom=false atFirstTurn=false defer=false pin=false
    back-at-bottom: offset=2794.3 content=3376.3 maxOff=2794.3 insetB=118.0 visible=[20,21,22] mode=auto nearBottom=true atBottom=true
    nudged-up: offset=2784.3 content=3376.3 maxOff=2794.3 insetB=118.0 visible=[20,21,22] mode=browse nearBottom=true atBottom=false
    force-bottom: offset=2794.3 content=3376.3 maxOff=2794.3 insetB=118.0 visible=[20,21,22] mode=auto nearBottom=true atBottom=true

    """#

    static let hostedJumps = #"""
    loaded: mode=auto nearBottom=true atBottom=true
    clamped-up: mode=auto nearBottom=true atBottom=false
    warmed: offset=2034.0 content=2616.0 maxOff=2034.0 insetB=118.0 visible=[14,15,16,17,18] mode=auto nearBottom=true atBottom=true
    auto-up: mode=auto nearBottom=true atBottom=false
    browsing: offset=1734.0 content=2616.0 maxOff=2034.0 insetB=118.0 visible=[11,12,13,14,15,16,17] mode=browse nearBottom=false atBottom=false
    up0: offset=1250.0 content=2616.0 maxOff=2034.0 insetB=118.0 visible=[8,9,10,11,12,13,14] mode=browse nearBottom=false atBottom=false
      top=W(m6) atFirstTurn=false
    up1: offset=812.7 content=2616.0 maxOff=2034.0 insetB=118.0 visible=[5,6,7,8,9,10,11] mode=browse nearBottom=false atBottom=false
      top=W(m4) atFirstTurn=false
    up2: offset=375.3 content=2616.0 maxOff=2034.0 insetB=118.0 visible=[2,3,4,5,6,7,8] mode=browse nearBottom=false atBottom=false
      top=W(m2) atFirstTurn=false
    up3: offset=-62.0 content=2616.0 maxOff=2034.0 insetB=118.0 visible=[0,1,2,3,4,5] mode=browse nearBottom=false atBottom=false
      top=W(m0) atFirstTurn=true
    up4: offset=-62.0 content=2616.0 maxOff=2034.0 insetB=118.0 visible=[0,1,2,3,4,5] mode=browse nearBottom=false atBottom=false
      top=W(m0) atFirstTurn=true
    up5: offset=-62.0 content=2616.0 maxOff=2034.0 insetB=118.0 visible=[0,1,2,3,4,5] mode=browse nearBottom=false atBottom=false
      top=W(m0) atFirstTurn=true
    up6: offset=-62.0 content=2616.0 maxOff=2034.0 insetB=118.0 visible=[0,1,2,3,4,5] mode=browse nearBottom=false atBottom=false
      top=W(m0) atFirstTurn=true
    down: offset=2034.0 content=2616.0 maxOff=2034.0 insetB=118.0 visible=[14,15,16,17,18] mode=auto nearBottom=true atBottom=true
    up-after-down: mode=auto nearBottom=true atBottom=false

    """#

    static let hostedPrepend = #"""
    browsing: offset=400.0 content=2178.7 maxOff=1596.7 insetB=118.0 visible=[2,3,4,5,6,7,8] mode=browse nearBottom=false atBottom=false
    anchor screenY=37.3 top=W(m2)
    prepended: offset=392.7 content=3170.3 maxOff=2588.3 insetB=118.0 visible=[3,4,5,6,7,8,9,10] mode=browse nearBottom=false atBottom=false
    anchor screenY=1036.3 top=B(m13,b6)
    [prepended]
    items: W(m10) H(m11) B(m11,b5) W(m12) H(m13) B(m13,b6) W(m14) H(m15) B(m15,b7) W(m0) H(m1) B(m1,b0) W(m2) H(m3) B(m3,b1) W(m4) H(m5) B(m5,b2) W(m6) H(m7) B(m7,b3) W(m8) H(m9) B(m9,b4) F(m9)
    ranges=[] mode=browse atBottom=false nearBottom=false atFirstTurn=false defer=false pin=false

    """#

    static let hostedWidth = #"""
    narrow: offset=2034.0 content=2616.0 maxOff=2034.0 insetB=118.0 visible=[14,15,16,17,18] mode=auto nearBottom=true atBottom=true
    wide: offset=1936.7 content=2484.7 maxOff=1936.7 insetB=118.0 visible=[11,12,13,14,15,16,17,18] mode=auto nearBottom=true atBottom=true
    narrow-again: offset=2901.7 content=3483.7 maxOff=2901.7 insetB=118.0 visible=[14,15,16,17,18] mode=auto nearBottom=true atBottom=true
    browsing: offset=16.7 content=3110.3 maxOff=2528.3 insetB=118.0 visible=[0,1,2,3,4,5] mode=browse nearBottom=false atBottom=false
    browsing-wide: offset=-62.0 content=3378.0 maxOff=2830.0 insetB=118.0 visible=[0,1,2,3,4,5] mode=browse nearBottom=false atBottom=false

    """#

    static let hostedFooters = #"""
    [idle]
    items: W(m0) H(m1) B(m1,b0) F(m1) W(m2) H(m3) B(m3,b1) F(m3) W(m4) H(m5) B(m5,b2) F(m5) W(m6) W(m7) W(m9)
    ranges=[] mode=auto atBottom=true nearBottom=true atFirstTurn=false defer=false pin=true
    idle: offset=1.7 content=583.7 maxOff=1.7 insetB=118.0 visible=[0,1,2,3,4,5,6,7,8,9,10,11,12,13,14] mode=auto nearBottom=true atBottom=true
    canResume: offset=64.0 content=646.0 maxOff=64.0 insetB=118.0 visible=[1,2,3,4,5,6,7,8,9,10,11,12,13,14,15] mode=auto nearBottom=true atBottom=true
    [canResume]
    items: W(m0) H(m1) B(m1,b0) F(m1) W(m2) H(m3) B(m3,b1) F(m3) W(m4) H(m5) B(m5,b2) F(m5) W(m6) W(m7) W(m9) F(m9)
    ranges=[] mode=auto atBottom=true nearBottom=true atFirstTurn=false defer=false pin=true
    resumed: offset=1.7 content=583.7 maxOff=1.7 insetB=118.0 visible=[0,1,2,3,4,5,6,7,8,9,10,11,12,13,14] mode=auto nearBottom=true atBottom=true
    [resumed]
    items: W(m0) H(m1) B(m1,b0) F(m1) W(m2) H(m3) B(m3,b1) F(m3) W(m4) H(m5) B(m5,b2) F(m5) W(m6) W(m7) W(m9)
    ranges=[] mode=auto atBottom=true nearBottom=true atFirstTurn=false defer=false pin=true
    resnapshot: offset=1.7 content=583.7 maxOff=1.7 insetB=118.0 visible=[0,1,2,3,4,5,6,7,8,9,10,11,12,13,14] mode=auto nearBottom=true atBottom=true
    processing: offset=72.0 content=654.0 maxOff=72.0 insetB=118.0 visible=[1,2,3,4,5,6,7,8,9,10,11,12,13,14,15] mode=auto nearBottom=true atBottom=true
    [processing]
    items: W(m0) H(m1) B(m1,b0) F(m1) W(m2) H(m3) B(m3,b1) F(m3) W(m4) H(m5) B(m5,b2) W(m6) W(m7) W(m9) H(m10) F(m10)
    ranges=[14..<16] mode=auto atBottom=true nearBottom=true atFirstTurn=false defer=false pin=true

    """#

    static let hostedShort = #"""
    short: offset=-62.0 content=120.3 maxOff=-461.7 insetB=118.0 visible=[0,1,2,3] mode=auto nearBottom=true atBottom=true
    reply-added: offset=-62.0 content=216.7 maxOff=-365.3 insetB=118.0 visible=[0,1,2,3,4,5,6] mode=auto nearBottom=true atBottom=true
    grow0: mode=auto nearBottom=true atBottom=true
    grow1: offset=-62.0 content=437.3 maxOff=-144.7 insetB=118.0 visible=[0,1,2,3,4,5,6] mode=auto nearBottom=true atBottom=true
    grow2: offset=-36.3 content=545.7 maxOff=-36.3 insetB=118.0 visible=[0,1,2,3,4,5,6] mode=auto nearBottom=true atBottom=true
    grow3: offset=71.7 content=653.7 maxOff=71.7 insetB=118.0 visible=[1,2,3,4,5,6] mode=auto nearBottom=true atBottom=true
    grow4: offset=179.7 content=761.7 maxOff=179.7 insetB=118.0 visible=[4,5,6] mode=auto nearBottom=true atBottom=true
    grow5: offset=288.3 content=870.3 maxOff=288.3 insetB=118.0 visible=[5,6] mode=auto nearBottom=true atBottom=true
    done: offset=288.3 content=870.3 maxOff=288.3 insetB=118.0 visible=[5,6] mode=auto nearBottom=true atBottom=true
    shrunk: offset=-62.0 content=120.3 maxOff=-461.7 insetB=118.0 visible=[0,1,2,3] mode=auto nearBottom=true atBottom=true
    [shrunk]
    items: W(m0) H(m1) B(m1,b0) F(m1)
    ranges=[] mode=auto atBottom=true nearBottom=true atFirstTurn=true defer=false pin=true

    """#

    static let hostedComposer = #"""
    loaded: offset=1596.7 content=2178.7 maxOff=1596.7 insetB=118.0 visible=[11,12,13,14,15] mode=auto nearBottom=true atBottom=true
    composer-taller: offset=1674.7 content=2178.7 maxOff=1674.7 insetB=196.0 visible=[11,12,13,14,15] mode=auto nearBottom=true atBottom=true
    composer-back: offset=1596.7 content=2178.7 maxOff=1596.7 insetB=118.0 visible=[11,12,13,14,15] mode=auto nearBottom=true atBottom=true
    focused: offset=1596.7 content=2178.7 maxOff=1596.7 insetB=118.0 visible=[11,12,13,14,15] mode=auto nearBottom=true atBottom=true
    unfocused: offset=1596.7 content=2178.7 maxOff=1596.7 insetB=118.0 visible=[11,12,13,14,15] mode=auto nearBottom=true atBottom=true
    browsing: offset=100.0 content=2178.7 maxOff=1596.7 insetB=118.0 visible=[1,2,3,4,5] mode=browse nearBottom=false atBottom=false
    browsing-composer-taller: offset=100.0 content=2178.7 maxOff=1674.7 insetB=196.0 visible=[1,2,3,4,5] mode=browse nearBottom=false atBottom=false
    browsing-composer-back: offset=100.0 content=2178.7 maxOff=1596.7 insetB=118.0 visible=[1,2,3,4,5] mode=browse nearBottom=false atBottom=false

    """#

    static let hostedDynamicType = #"""
    default: offset=1596.7 content=2178.7 maxOff=1596.7 insetB=118.0 visible=[11,12,13,14,15] mode=auto nearBottom=true atBottom=true
    large: offset=2456.7 content=3038.7 maxOff=2456.7 insetB=118.0 visible=[11,12,13,14,15] mode=auto nearBottom=true atBottom=true
    browsing: offset=-62.0 content=2668.7 maxOff=2086.7 insetB=118.0 visible=[0,1,2,3,4] mode=browse nearBottom=false atBottom=false
    restored: offset=73.3 content=2946.7 maxOff=2364.7 insetB=118.0 visible=[1,2,3,4,5] mode=browse nearBottom=false atBottom=false

    """#

    static let hostedSignals = #"""
    loaded: offset=1159.3 content=1741.3 maxOff=1159.3 insetB=118.0 visible=[8,9,10,11,12] mode=auto nearBottom=true atBottom=true
    thinking-toggled: offset=1159.3 content=1741.3 maxOff=1159.3 insetB=118.0 visible=[8,9,10,11,12] mode=auto nearBottom=true atBottom=true
    attachment-size: offset=1170.3 content=1752.3 maxOff=1170.3 insetB=118.0 visible=[8,9,10,11,12] mode=auto nearBottom=true atBottom=true
    attachments-mounted: offset=1170.3 content=1752.3 maxOff=1170.3 insetB=118.0 visible=[8,9,10,11,12] mode=auto nearBottom=true atBottom=true
    font-changed: offset=1653.7 content=2235.7 maxOff=1653.7 insetB=118.0 visible=[8,9,10,11,12] mode=auto nearBottom=true atBottom=true
    foreground: offset=1653.7 content=2235.7 maxOff=1653.7 insetB=118.0 visible=[8,9,10,11,12] mode=auto nearBottom=true atBottom=true
    retry-reload-grow: offset=1189.0 content=1770.9 maxOff=1188.9 insetB=118.0 visible=[8,9,10,11,12,13] mode=auto nearBottom=true atBottom=true
    [retry-reload-grow]
    items: W(m0) H(m1) B(m1,b0) W(m2) H(m3) B(m3,b1) W(m4) H(m5) B(m5,b2) W(m6) H(m7) B(m7,b3) B(m7,b4) F(m7)
    ranges=[] mode=auto atBottom=true nearBottom=true atFirstTurn=false defer=false pin=true
    retry-reload-cut: offset=1145.0 content=1726.9 maxOff=1144.9 insetB=118.0 visible=[8,9,10,11,12] mode=auto nearBottom=true atBottom=true
    [retry-reload-cut]
    items: W(m0) H(m1) B(m1,b0) W(m2) H(m3) B(m3,b1) W(m4) H(m5) B(m5,b2) W(m6) H(m7) B(m7,b3) F(m7)
    ranges=[] mode=auto atBottom=true nearBottom=true atFirstTurn=false defer=false pin=true
    compact-ended: offset=1169.0 content=1750.9 maxOff=1168.9 insetB=118.0 visible=[8,9,10,11,12] mode=auto nearBottom=true atBottom=true
    scrolled-to-top-callback: offset=1169.0 content=1750.9 maxOff=1168.9 insetB=118.0 visible=[8,9,10,11,12] mode=browse nearBottom=true atBottom=true

    """#

    static let hostedSuspend = #"""
    streaming: offset=802.3 content=1384.3 maxOff=802.3 insetB=118.0 visible=[5,6,7,8,9,10,11] mode=auto nearBottom=true atBottom=true
    [suspended]
    items: W(m0) H(m1) B(m1,b0) W(m2) H(m3) B(m3,b1) W(m4) H(m5) B(m5,b2) H(m6) B(m6,b3) B(m6,b4) B(m6,b5) B(m6,b6) F(m6)
    ranges=[9..<15] mode=auto atBottom=true nearBottom=true atFirstTurn=false defer=false pin=true
    resumed: offset=935.3 content=1517.3 maxOff=935.3 insetB=118.0 visible=[6,7,8,9,10,11,12,13,14] mode=auto nearBottom=true atBottom=true
    [resumed]
    items: W(m0) H(m1) B(m1,b0) W(m2) H(m3) B(m3,b1) W(m4) H(m5) B(m5,b2) H(m6) B(m6,b3) B(m6,b4) B(m6,b5) B(m6,b6) F(m6)
    ranges=[9..<15] mode=auto atBottom=true nearBottom=true atFirstTurn=false defer=false pin=true
    [ended-while-suspended]
    items: W(m0) H(m1) B(m1,b0) W(m2) H(m3) B(m3,b1) W(m4) H(m5) B(m5,b2) H(m6) B(m6,b3) B(m6,b4) B(m6,b5) B(m6,b6) B(m6,b7) F(m6)
    ranges=[] mode=auto atBottom=true nearBottom=true atFirstTurn=false defer=false pin=true
    resumed-after-end: offset=968.3 content=1550.3 maxOff=968.3 insetB=118.0 visible=[7,8,9,10,11,12,13,14,15] mode=auto nearBottom=true atBottom=true
    [resumed-after-end]
    items: W(m0) H(m1) B(m1,b0) W(m2) H(m3) B(m3,b1) W(m4) H(m5) B(m5,b2) H(m6) B(m6,b3) B(m6,b4) B(m6,b5) B(m6,b6) B(m6,b7) F(m6)
    ranges=[] mode=auto atBottom=true nearBottom=true atFirstTurn=false defer=false pin=true

    """#
}
