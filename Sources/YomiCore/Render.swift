import Foundation

private func parseGlossary(_ json: String) -> [Any] {
    (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [Any] ?? []
}

// HTML port of ext/js/display/structured-content-generator.js. Dictionary content is untrusted: tags and
// style properties are whitelisted, every text node and attribute is escaped, and the CSP blocks all loads.
extension Renderer {
    private static let css = """
    :root{color-scheme:light dark;--fg:#1d1d1f;--muted:#6e6e73;--bg:#fff;--line:rgba(0,0,0,.1);--chip:rgba(0,0,0,.06);--accent:#0a64d6;--accent-bg:rgba(10,100,214,.1)}
    @media (prefers-color-scheme:dark){:root{--fg:#f2f2f7;--muted:#98989d;--bg:#1c1c1e;--line:rgba(255,255,255,.12);--chip:rgba(255,255,255,.1);--accent:#64a8ff;--accent-bg:rgba(100,168,255,.16)}}
    html,body{margin:0;background:var(--bg);color:var(--fg);font:13px/1.45 -apple-system,BlinkMacSystemFont,"Hiragino Sans",sans-serif}
    .entry{padding:8px 12px 10px;border-bottom:1px solid var(--line)}
    .entry:last-child{border-bottom:0}
    .head{display:flex;flex-wrap:wrap;align-items:baseline;gap:2px 6px}
    .term{font-size:22px;line-height:1.3;margin-right:4px}
    .term rt{font-size:11px;color:var(--muted)}
    .freq{font-size:11px;padding:0 6px;border-radius:8px;background:var(--accent-bg);color:var(--accent)}
    .freq b{font-weight:600}
    .infl{font-size:11px;color:var(--muted);margin-top:2px}
    .chip,.tag,.dict{display:inline-block;padding:0 5px;border-radius:4px;background:var(--chip);font-size:10.5px;line-height:1.6}
    .dict{background:var(--accent-bg);color:var(--accent)}
    .tag{color:var(--muted)}
    .defs{margin:5px 0 0;padding-left:1.5em}
    .defs.single{list-style:none;padding-left:0}
    .defs>li{margin:4px 0}
    .meta{display:flex;flex-wrap:wrap;gap:3px}
    .gloss{margin:1px 0 0;padding-left:1.2em}
    .gloss.single{list-style:none;padding-left:0}
    .gloss>li{white-space:pre-line}
    .gloss ul,.gloss ol{margin:0;padding-left:1.2em}
    .gloss table{border-collapse:collapse;font-size:12px}
    .gloss td,.gloss th{border:1px solid var(--line);padding:1px 4px}
    .img{color:var(--muted)}
    a{color:var(--accent);text-decoration:none}
    .msg{display:flex;align-items:center;justify-content:center;min-height:64px;padding:12px;color:var(--muted);text-align:center}
    """

    static func page(_ body: String) -> String {
        """
        <!doctype html><html lang="ja"><head><meta charset="utf-8">\
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">\
        <style>\(css)</style></head><body>\(body)</body></html>
        """
    }

    static func escape(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.utf8.count)
        for c in s.unicodeScalars {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&#39;"
            default: out.unicodeScalars.append(c)
            }
        }
        return out
    }

    static func resultPage(_ result: LookupResult) -> String {
        if result.entries.isEmpty { return page("<div class=\"msg\">No results</div>") }
        return page(result.entries.map(entryHTML).joined())
    }

    private static func entryHTML(_ e: TermEntry) -> String {
        let term = e.reading == e.term
            ? escape(e.term)
            : "<ruby>\(escape(e.term))<rt>\(escape(e.reading))</rt></ruby>"
        var out = "<div class=\"entry\"><div class=\"head\"><span class=\"term\">\(term)</span>"
        for f in e.frequencies {
            out += "<span class=\"freq\"><b>\(escape(f.dictionary))</b> \(escape(f.display))</span>"
        }
        out += "</div>"
        for chain in e.inflections where !chain.isEmpty {
            out += "<div class=\"infl\">" + chain.map { "<span class=\"chip\">\(escape($0))</span>" }.joined(separator: " « ") + "</div>"
        }
        out += "<ol class=\"defs\(e.definitions.count == 1 ? " single" : "")\">"
        for d in e.definitions {
            out += "<li><div class=\"meta\"><span class=\"dict\">\(escape(d.dictionary))</span>"
            out += d.tags.map { "<span class=\"tag\">\(escape($0))</span>" }.joined()
            out += "</div>" + glossaryHTML(d.glossaryJSON) + "</li>"
        }
        return out + "</ol></div>"
    }

    private static func glossaryHTML(_ json: String) -> String {
        let items = parseGlossary(json)
        var out = "<ul class=\"gloss\(items.count == 1 ? " single" : "")\">"
        for item in items {
            out += "<li>"
            if let s = item as? String {
                out += escape(s)
            } else if let d = item as? [String: Any] {
                switch d["type"] as? String {
                case "text": out += escape(d["text"] as? String ?? "")
                case "structured-content": appendHTML(d["content"], &out)
                case "image": out += "<span class=\"img\">" + escape(["[image]", d["alt"] as? String].compactMap { $0 }.joined(separator: " ")) + "</span>"
                default: break
                }
            }
            out += "</li>"
        }
        return out + "</ul>"
    }

    private static let plainContainerTags: Set<String> = ["ruby", "rt", "rp", "table", "thead", "tbody", "tfoot", "tr"]
    private static let styledContainerTags: Set<String> = ["td", "th", "span", "div", "ol", "ul", "li", "details", "summary"]
    private static let styleProperties: Set<String> = [
        "fontStyle", "fontWeight", "fontSize", "color", "background", "backgroundColor", "textDecorationLine",
        "textDecorationStyle", "textDecorationColor", "borderColor", "borderStyle", "borderRadius", "borderWidth",
        "clipPath", "verticalAlign", "textAlign", "textEmphasis", "textShadow", "margin", "marginTop", "marginLeft",
        "marginRight", "marginBottom", "padding", "paddingTop", "paddingLeft", "paddingRight", "paddingBottom",
        "wordBreak", "whiteSpace", "cursor", "listStyleType",
    ]

    private static func appendHTML(_ content: Any?, _ out: inout String) {
        if let s = content as? String { out += escape(s); return }
        if let items = content as? [Any] { for item in items { appendHTML(item, &out) }; return }
        guard let d = content as? [String: Any], let tag = d["tag"] as? String else { return }
        let lang = (d["lang"] as? String).map { " lang=\"\(escape($0))\"" } ?? ""
        switch tag {
        case "br":
            out += "<br>"
        case "img":
            out += escape(d["alt"] as? String ?? "")
        case "a":
            if let q = internalQuery(d["href"] as? String ?? "") {
                out += "<a href=\"yomiscan://lookup?q=\(q)\"\(lang)>"
                appendHTML(d["content"], &out)
                out += "</a>"
            } else {
                out += "<span\(lang)>"
                appendHTML(d["content"], &out)
                out += "</span>"
            }
        case _ where plainContainerTags.contains(tag) || styledContainerTags.contains(tag):
            out += "<\(tag)\(dataAttributes(d["data"]))\(lang)"
            if styledContainerTags.contains(tag) {
                if let style = d["style"] as? [String: Any] {
                    let css = inlineStyle(style)
                    if !css.isEmpty { out += " style=\"\(escape(css))\"" }
                }
                if let title = d["title"] as? String { out += " title=\"\(escape(title))\"" }
                if tag == "details", d["open"] as? Bool == true { out += " open" }
            }
            if tag == "td" || tag == "th" {
                for (key, attribute) in [("colSpan", "colspan"), ("rowSpan", "rowspan")] {
                    if let n = d[key] as? Int, (1...1000).contains(n) { out += " \(attribute)=\"\(n)\"" }
                }
            }
            out += ">"
            appendHTML(d["content"], &out)
            out += "</\(tag)>"
        default:
            break // not in the schema: dropped with its content, as Yomitan does
        }
    }

    private static func kebab(_ camel: String) -> String {
        camel.unicodeScalars.reduce(into: "") { out, c in
            if CharacterSet.uppercaseLetters.contains(c) { out += "-" + String(c).lowercased() } else { out.unicodeScalars.append(c) }
        }
    }

    /// `data` keys become data-sc-<key> attributes, as Yomitan's dataset `sc` prefix does.
    private static func dataAttributes(_ data: Any?) -> String {
        guard let data = data as? [String: Any] else { return "" }
        let nameCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        return data.sorted { $0.key < $1.key }.reduce(into: "") { out, pair in
            guard let value = pair.value as? String, !pair.key.isEmpty,
                  pair.key.unicodeScalars.allSatisfy(nameCharacters.contains) else { return }
            out += " data-sc-\(kebab(pair.key))=\"\(escape(value))\""
        }
    }

    /// Whitelisted properties only. A value that could load a resource or break out of its declaration is dropped.
    static func inlineStyle(_ style: [String: Any]) -> String {
        var declarations: [String] = []
        for (key, value) in style.sorted(by: { $0.key < $1.key }) where styleProperties.contains(key) {
            let css: String
            if let s = value as? String {
                css = s
            } else if key == "textDecorationLine", let lines = value as? [String] {
                css = lines.joined(separator: " ")
            } else if key.hasPrefix("margin"), key != "margin", let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
                css = "\(n)em"
            } else {
                continue
            }
            let lower = css.lowercased()
            if lower.contains("url(") || lower.contains("expression") || lower.contains(";") || lower.contains("\\") { continue }
            declarations.append("\(kebab(key)):\(css)")
        }
        return declarations.joined(separator: ";")
    }

    private static let unreserved = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")

    /// The percent-encoded `query` parameter of an internal "?query=…" link, or nil for any other href.
    static func internalQuery(_ href: String) -> String? {
        guard href.hasPrefix("?") else { return nil }
        for pair in href.dropFirst().split(separator: "&") where pair.hasPrefix("query=") {
            let raw = pair.dropFirst(6).replacingOccurrences(of: "+", with: " ")
            return (raw.removingPercentEncoding ?? raw).addingPercentEncoding(withAllowedCharacters: unreserved)
        }
        return nil
    }

    /// Glossary as plain text lines: one or more per glossary item, ruby text dropped.
    public static func plainText(_ definition: Definition) -> [String] {
        var out = ""
        for item in parseGlossary(definition.glossaryJSON) {
            out += "\n"
            if let s = item as? String { out += s; continue }
            guard let d = item as? [String: Any] else { continue }
            switch d["type"] as? String {
            case "text": out += d["text"] as? String ?? ""
            case "structured-content": appendPlain(d["content"], &out)
            case "image": out += ["[image]", d["alt"] as? String].compactMap { $0 }.joined(separator: " ")
            default: break
            }
        }
        return out.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private static let plainBlockTags: Set<String> = ["div", "li", "tr", "ul", "ol", "table", "thead", "tbody", "tfoot", "details", "summary"]

    private static func appendPlain(_ content: Any?, _ out: inout String) {
        if let s = content as? String { out += s; return }
        if let items = content as? [Any] { for item in items { appendPlain(item, &out) }; return }
        guard let d = content as? [String: Any], let tag = d["tag"] as? String else { return }
        switch tag {
        case "br": out += "\n"
        case "rt", "rp": break
        case "img": out += d["alt"] as? String ?? ""
        case "td", "th": out += " "; appendPlain(d["content"], &out)
        default:
            let block = plainBlockTags.contains(tag)
            if block { out += "\n" }
            appendPlain(d["content"], &out)
            if block { out += "\n" }
        }
    }
}

extension SelfTest {
    /// Renders a hostile glossary and returns what the sanitizer let through or dropped wrongly.
    public static func renderer() -> [String] {
        let glossary = #"""
        ["<script>alert(1)</script>",
         {"type":"text","text":"\"><img src=x onerror=alert(1)>"},
         {"type":"structured-content","content":[
           {"tag":"script","content":"alert(1)"},
           {"tag":"span","style":{"color":"red","background":"url(http://x/y.png)","fontSize":"1em;position:fixed",
             "borderColor":"u\\72l(x)","listStyleType":"'➡️ '","marginTop":0.5},
            "data":{"content":"glossary","bad key\"":"x"},"content":"ok"},
           {"tag":"a","href":"javascript:alert(1)","content":"js"},
           {"tag":"a","href":"?query=食べる&wildcards=off","content":"internal"},
           {"tag":"img","path":"x.png","alt":"<alt>"},
           {"tag":"div","onclick":"x","content":"d"}]},
         {"type":"image","path":"a.png","alt":"pic"}]
        """#
        let entry = TermEntry(term: "<b>", reading: "x", matchedText: "x", inflections: [["-た"]],
                              definitions: [Definition(dictionary: "D", tags: ["t"], glossaryJSON: glossary)], frequencies: [])
        let html = Renderer.html(LookupResult(entries: [entry], matchLength: 1))
        let lower = html.lowercased()
        var failures = ["<script", "<img", "javascript:", "url(", "position:fixed", "onclick", "bad key", "\\72", "<b>"]
            .filter { lower.contains($0) }.map { "let through \($0)" }
        failures += [
            "href=\"yomiscan://lookup?q=%E9%A3%9F%E3%81%B9%E3%82%8B\"",
            "style=\"color:red;list-style-type:&#39;➡️ &#39;;margin-top:0.5em\"",
            "data-sc-content=\"glossary\"", "&lt;alt&gt;", "[image] pic", "<span>js</span>", "&lt;b&gt;",
        ].filter { !html.contains($0) }.map { "missing \($0)" }
        return failures
    }
}
