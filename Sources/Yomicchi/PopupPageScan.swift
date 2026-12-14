import WebKit
import YomiCore

/// The text under a point in a popup page, for a child popup. Counts are in Characters, as Swift counts them.
struct PageHit: Decodable {
    /// From the character under the point to the end of its block, at most `scanLength` characters, as a lookup reads.
    var text: String
    /// The character's block without furigana, and the character's index in it. The note's sentence comes from it.
    var line: String
    var index: Int
    /// Each character's box in `text`, in page coordinates.
    var rects: [CGRect]
}

/// Finds the character at (x, y), skipping the headword, chips, buttons and furigana as Yomitan does.
/// Returns JSON, or null when no character is there.
private let pageHitJS = """
const skip = '.head, .meta, .infl, rt, rp';
const ok = (n) => n.parentElement && !n.parentElement.closest(skip);
const range = document.caretRangeFromPoint(x, y);
if (!range || range.startContainer.nodeType !== Node.TEXT_NODE || !ok(range.startContainer)) return null;
const node = range.startContainer;
// Grapheme clusters, the same characters Swift counts.
const segmenter = new Intl.Segmenter();
const characters = (n) => [...segmenter.segment(n.data)];
const box = (n, c) => {
    const r = document.createRange();
    r.setStart(n, c.index);
    r.setEnd(n, c.index + c.segment.length);
    return r;
};
const under = (c) => c !== undefined && [...box(node, c).getClientRects()].some((b) => x >= b.left && x <= b.right && y >= b.top && y <= b.bottom);
const own = characters(node);
let hit = own.findIndex((c) => c.index + c.segment.length > range.startOffset);
if (hit < 0) hit = own.length;
if (!under(own[hit])) {
    if (!under(own[hit - 1])) return null;
    hit -= 1;
}
// A line is the text of one layout block.
const blockOf = (n) => {
    let e = n.parentElement;
    while (e !== document.body && /^(inline|ruby|contents)/.test(getComputedStyle(e).display)) e = e.parentElement;
    return e;
};
const block = blockOf(node);
const walker = document.createTreeWalker(block, NodeFilter.SHOW_TEXT,
    {acceptNode: (n) => ok(n) && blockOf(n) === block ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_SKIP});
let line = '', count = 0, index = -1, text = '';
const rects = [];
for (let n = walker.nextNode(); n; n = walker.nextNode()) {
    const chars = n === node ? own : characters(n);
    if (n === node) index = count + hit;
    if (index >= 0) {
        for (const c of chars.slice(n === node ? hit : 0)) {
            if (rects.length >= max) break;
            const b = box(n, c).getBoundingClientRect();
            rects.push([[b.left, b.top], [b.width, b.height]]);
            text += c.segment;
        }
    }
    line += n.data;
    count += chars.length;
}
return JSON.stringify({text, line, index, rects});
"""

/// Runs as the app's script, so the page's own JavaScript stays off. `point` is in page coordinates.
@MainActor
func readPageHit(_ web: WKWebView, at point: CGPoint) async -> PageHit? {
    guard let json = try? await web.callAsyncJavaScript(pageHitJS, arguments: ["x": point.x, "y": point.y, "max": scanLength],
                                                        in: nil, contentWorld: .defaultClient) as? String,
          let hit = try? JSONDecoder().decode(PageHit.self, from: Data(json.utf8)), !hit.text.isEmpty else { return nil }
    return hit
}

/// `--page-selftest`: hits a grid over a page off-screen. Each hit's `index` must point at its first character in `line`,
/// and the headword and furigana must give no hit.
@MainActor
func pageHitSelfTest() async {
    let html = """
    <body style="font-size:28px"><div class="head">見出し</div><p>か\u{3099}きく👨‍👩‍👧け葛\u{E0100}飾り<ruby>文<rt>ぶん</rt></ruby>だ</p></body>
    """
    let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 420, height: 200))
    let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 420, height: 200), styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = web
    web.loadHTMLString(html, baseURL: nil)
    let deadline = Date(timeIntervalSinceNow: 10)
    while web.isLoading || web.url == nil {
        precondition(Date() < deadline, "the page did not load")
        try? await Task.sleep(for: .milliseconds(50))
    }
    var hits = 0
    for y in stride(from: 2.0, to: 200, by: 4) {
        for x in stride(from: 2.0, to: 420, by: 4) {
            guard let hit = await readPageHit(web, at: CGPoint(x: x, y: y)) else { continue }
            hits += 1
            let line = Array(hit.line)
            precondition(!hit.line.contains("見") && !hit.line.contains("ぶ"), "the headword or furigana was read: \(hit.line)")
            precondition(line.indices.contains(hit.index) && String(line[hit.index...]).hasPrefix(hit.text) && hit.rects.count == hit.text.count,
                         "index \(hit.index) does not point at \(hit.text) in \(hit.line)")
        }
    }
    precondition(hits > 0, "no character was hit")
    print("page selftest ok (\(hits) hits)")
}
