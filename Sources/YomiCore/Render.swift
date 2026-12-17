import Foundation

private func parseGlossary(_ json: String) -> [Any] {
    (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [Any] ?? []
}

// HTML port of ext/js/display/structured-content-generator.js. Dictionary content is untrusted: tags and
// style properties are whitelisted, every text node and attribute is escaped, and the CSP blocks all loads.
extension Renderer {
    fileprivate static let css = """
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
    .head{position:relative;padding-right:26px}
    .head.anki{padding-right:52px}
    .audio-btn,.anki-btn{position:absolute;right:0;top:4px;width:22px;height:22px;line-height:22px;text-align:center;border-radius:5px;font-size:15px;background:var(--chip)}
    .anki-btn{right:26px}
    .audio-btn.none{cursor:default}
    .anki-btn.added{color:#1f9d55}
    .anki-btn.again,.anki-btn.camera{right:52px}
    .head:has(.camera){padding-right:78px}
    .head:has(.again){padding-right:104px}
    .head:has(.again) .camera{right:78px}
    .anki-btn.error{color:#d93025;cursor:default}
    .anki-btn.busy::before{content:"";position:absolute;left:6px;top:6px;box-sizing:border-box;width:10px;height:10px;border:1.5px solid var(--muted);border-top-color:transparent;border-radius:50%;animation:spin .8s linear infinite}
    @keyframes spin{to{transform:rotate(360deg)}}
    .camera svg{display:block;width:14px;height:14px;margin:4px}
    .camera svg{fill:none;stroke:currentColor;stroke-width:1.3;stroke-linejoin:round}
    .anki-btn.saved{color:#1f9d55}
    .anki-btn.failed{color:#d93025}
    .toast{position:fixed;left:50%;bottom:10px;transform:translateX(-50%);pointer-events:none}
    .toast{box-sizing:border-box;width:max-content;max-width:calc(100% - 24px);padding:5px 12px;border-radius:8px}
    .toast{background:#1f7a45;color:#fff;font-size:12px;animation:toast 3s forwards}
    .toast.failed{background:#b3261e;animation-duration:10s}
    @keyframes toast{0%{opacity:0}6%,90%{opacity:1}to{opacity:0;visibility:hidden}}
    """

    /// `dictionaryCSS` comes after the popup's own CSS, so a dictionary's styles win, as in Yomitan.
    static func page(_ body: String, dictionaryCSS: String = "") -> String {
        """
        <!doctype html><html lang="ja"><head><meta charset="utf-8">\
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">\
        <style>\(css)</style>\(dictionaryCSS.isEmpty ? "" : "<style>\(dictionaryCSS)</style>")</head><body>\(body)</body></html>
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

    static func resultPage(_ result: LookupResult, anki: [AnkiButtonState]? = nil, noAudio: Set<Int> = []) -> String {
        if result.entries.isEmpty { return page("<div class=\"msg\">No results</div>") }
        // Each dictionary's styles.css, scoped to its definitions like Yomitan's popup.
        var seen: Set<String> = [], styles: [String] = []
        for d in result.entries.flatMap(\.definitions) where !d.styles.isEmpty && seen.insert(d.dictionary).inserted {
            styles.append(DictionaryCSS.scoped(d.styles, scope: DictionaryCSS.scope(d.dictionary)))
        }
        let dictionaryCSS = styles.joined(separator: "\n")
        return page(result.entries.enumerated().map { i, e in
            let audio = noAudio.contains(i)
                ? "<span class=\"audio-btn none\" title=\"No audio found\">🔇</span>"
                : "<a class=\"audio-btn\" href=\"yomicchi://audio?entry=\(i)\" title=\"Play audio\">🔊</a>"
            return entryHTML(e, audio: audio, button: anki.map { i < $0.count ? ankiButton($0[i], entry: i) : "" })
        }.joined(), dictionaryCSS: dictionaryCSS)
    }

    private static let cameraIcon = """
    <svg viewBox="0 0 14 14" aria-hidden="true">\
    <path d="M1.5 4.5h2.3l1-1.7h4.4l1 1.7h2.3v7h-11z"/><circle cx="7" cy="7.8" r="2"/></svg>
    """

    /// The popup swaps the whole span by its id when the state changes.
    static func buttonHTML(_ state: AnkiButtonState, entry: Int) -> String {
        func link(_ path: String, _ symbol: String, _ classes: String, _ title: String) -> String {
            "<a class=\"\(classes)\" href=\"yomicchi://anki/\(path)?entry=\(entry)\" title=\"\(title)\">\(symbol)</a>"
        }
        func beside(_ duplicate: DuplicateBehavior) -> String {
            switch duplicate {
            case .prevent: ""
            case .new: link("write", "＋", "anki-btn again", "Add to Anki again")
            case .overwrite: link("write", "↻", "anki-btn again", "Update the note in Anki")
            }
        }
        func camera(_ state: ScreenshotState) -> String {
            func button(_ classes: String, _ title: String) -> String {
                link("screenshot", cameraIcon, "anki-btn camera" + classes, escape(title))
            }
            func toast(_ classes: String, _ text: String) -> String {
                "<span class=\"toast\(classes)\" role=\"status\">\(escape(text))</span>"
            }
            switch state {
            case .ready: return button("", "Add a screenshot to this note")
            case .saving: return "<span class=\"anki-btn camera busy\" title=\"Saving the screenshot…\"></span>"
            case .saved(let fields):
                let text = "Screenshot saved to \(fields)"
                return button(" saved", text + ". Click to add another.") + toast("", text)
            case .failed(let message): return button(" failed", message) + toast(" failed", message)
            }
        }
        let button = switch state {
        case .add: link("write", "＋", "anki-btn", "Add to Anki")
        case .adding: "<span class=\"anki-btn busy\" title=\"Saving to Anki…\"></span>"
        case .added(_, let duplicate, let screenshot):
            camera(screenshot) + beside(duplicate)
                + link("view", "✓", "anki-btn added", "In Anki. Click to show it in the browser.")
        case .error(let message): "<span class=\"anki-btn error\" title=\"\(escape(message))\">!</span>"
        }
        return "<span id=\"anki-\(entry)\">\(button)</span>"
    }

    private static func entryHTML(_ e: TermEntry, audio: String, button: String?) -> String {
        let term = e.reading == e.term
            ? escape(e.term)
            : "<ruby>\(escape(e.term))<rt>\(escape(e.reading))</rt></ruby>"
        let head = button.map { $0.isEmpty ? "head" : "head anki" } ?? "head"
        var out = "<div class=\"entry\"><div class=\"\(head)\">\(audio)\(button ?? "")<span class=\"term\">\(term)</span>"
        for f in e.frequencies {
            out += "<span class=\"freq\"><b>\(escape(f.dictionary))</b> \(escape(f.display))</span>"
        }
        out += "</div>"
        for chain in e.inflections where !chain.isEmpty {
            out += "<div class=\"infl\">" + chain.map { "<span class=\"chip\">\(escape($0))</span>" }.joined(separator: " « ") + "</div>"
        }
        out += "<ol class=\"defs\(e.definitions.count == 1 ? " single" : "")\">"
        for d in e.definitions {
            out += "<li data-dictionary=\"\(escape(d.dictionary))\"><div class=\"meta\"><span class=\"dict\">\(escape(d.dictionary))</span>"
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
                case "structured-content": appendHTML(d["content"], anki: false, language: nil, &out)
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
    /// In the order Yomitan's _setStructuredContentElementStyle sets them, which is the order Anki fields show.
    private static let styleProperties = [
        "fontStyle", "fontWeight", "fontSize", "color", "background", "backgroundColor", "verticalAlign", "textAlign",
        "textEmphasis", "textShadow", "textDecorationLine", "textDecorationStyle", "textDecorationColor", "borderColor",
        "borderStyle", "borderRadius", "borderWidth", "clipPath", "margin", "marginTop", "marginLeft", "marginRight",
        "marginBottom", "padding", "paddingTop", "paddingLeft", "paddingRight", "paddingBottom", "wordBreak",
        "whiteSpace", "cursor", "listStyleType",
    ]
    /// Yomitan turns its gloss-sc-* classes into these inline styles (structured-content-style.json) for Anki.
    private static let ankiClassStyles = [
        "table": "table-layout:auto;border-collapse:collapse;",
        "thead": "font-weight:bold;", "tfoot": "font-weight:bold;",
        "th": "font-weight:bold;border-style:solid;padding:0.25em;vertical-align:top;border-width:1px;border-color:currentColor;",
        "td": "border-style:solid;padding:0.25em;vertical-align:top;border-width:1px;border-color:currentColor;",
    ]

    /// Text as the DOM serializes it, which is what Yomitan writes into Anki fields.
    static func ankiText(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\u{a0}", with: "&nbsp;")
    }

    static func ankiAttribute(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "\u{a0}", with: "&nbsp;")
    }

    /// Strings directly in `content` (not inside child elements) that contain Japanese.
    private static func hasJapaneseText(_ content: Any?) -> Bool {
        if let s = content as? String { return s.unicodeScalars.contains(where: Japanese.isJapanese) }
        return (content as? [Any])?.contains(where: hasJapaneseText) ?? false
    }

    /// `anki` writes the HTML Yomitan puts into Anki fields: its style text, class styles, links and lang marks.
    /// `language` is the nearest lang above, as Yomitan tracks it.
    private static func appendHTML(_ content: Any?, anki: Bool, language: String?, _ out: inout String) {
        if let s = content as? String {
            out += anki ? ankiText(s).replacingOccurrences(of: "\n", with: "<br>") : escape(s)
            return
        }
        if let items = content as? [Any] { for item in items { appendHTML(item, anki: anki, language: language, &out) }; return }
        guard let d = content as? [String: Any], let tag = d["tag"] as? String else { return }
        let attribute: (String) -> String = anki ? ankiAttribute : escape
        let ownLanguage = d["lang"] as? String
        let language = ownLanguage ?? language
        let lang = ownLanguage.map { " lang=\"\(attribute($0))\"" } ?? ""
        // Yomitan marks an element that holds Japanese text lang="ja" when nothing above it set a language.
        let autoLang = anki && language == nil && hasJapaneseText(d["content"]) ? " lang=\"ja\"" : ""
        let href = d["href"] as? String ?? ""
        let external = href.hasPrefix("https://") || href.hasPrefix("http://")
        switch tag {
        case "br":
            out += "<br>"
        case "img":
            out += anki ? ankiText(d["alt"] as? String ?? "") : escape(d["alt"] as? String ?? "")
        case "a" where anki && (external || href.hasPrefix("?")):
            // Internal links point at Yomitan's search page, which Anki cannot open, so Yomitan writes "#".
            out += "<a\(lang) href=\"\(external ? attribute(href) : "#")\"><span\(autoLang)>"
            appendHTML(d["content"], anki: anki, language: language, &out)
            out += "</span>" + (external ? "<span style=\"display:none;\"></span>" : "") + "</a>"
        case "a":
            if !anki, let q = internalQuery(href) {
                out += "<a href=\"yomicchi://lookup?q=\(q)\"\(lang)>"
                appendHTML(d["content"], anki: anki, language: language, &out)
                out += "</a>"
            } else {
                out += "<span\(lang)\(autoLang)>"
                appendHTML(d["content"], anki: anki, language: language, &out)
                out += "</span>"
            }
        case _ where plainContainerTags.contains(tag) || styledContainerTags.contains(tag):
            if anki && tag == "table" { out += "<div style=\"display:block;\">" }
            out += "<\(tag)\(dataAttributes(d["data"], attribute))\(lang)"
            if tag == "td" || tag == "th" {
                for (key, name) in [("colSpan", "colspan"), ("rowSpan", "rowspan")] {
                    if let n = d[key] as? Int, (1...1000).contains(n) { out += " \(name)=\"\(n)\"" }
                }
            }
            var css = anki ? ankiClassStyles[tag] ?? "" : ""
            if styledContainerTags.contains(tag), let style = d["style"] as? [String: Any] { css += inlineStyle(style, anki: anki) }
            if !css.isEmpty { out += " style=\"\(attribute(css))\"" }
            if styledContainerTags.contains(tag) {
                if let title = d["title"] as? String { out += " title=\"\(attribute(title))\"" }
                if tag == "details", d["open"] as? Bool == true { out += " open" }
            }
            out += autoLang + ">"
            appendHTML(d["content"], anki: anki, language: language, &out)
            out += "</\(tag)>"
            if anki && tag == "table" { out += "</div>" }
        default:
            break // not in the schema: dropped with its content, as Yomitan does
        }
    }

    /// One Yomitan glossary item as Yomitan's formatGlossary writes it into an Anki field.
    static func ankiGlossaryItems(_ json: String) -> [String] {
        parseGlossary(json).map { item in
            // Yomitan escapes only < and > in plain glosses.
            func plain(_ s: String) -> String {
                s.replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\n", with: "<br>")
            }
            if let s = item as? String { return plain(s) }
            guard let d = item as? [String: Any] else { return "" }
            switch d["type"] as? String {
            case "text": return plain(d["text"] as? String ?? "")
            case "structured-content":
                var out = hasJapaneseText(d["content"]) ? "<span lang=\"ja\">" : "<span>"
                appendHTML(d["content"], anki: true, language: nil, &out)
                return out + "</span>"
            case "image": return ankiText(d["alt"] as? String ?? "")
            default: return ""
            }
        }
    }

    private static func kebab(_ camel: String) -> String {
        camel.unicodeScalars.reduce(into: "") { out, c in
            if CharacterSet.uppercaseLetters.contains(c) { out += "-" + String(c).lowercased() } else { out.unicodeScalars.append(c) }
        }
    }

    /// `data` keys become data-sc-<key> attributes, as Yomitan's dataset `sc` prefix does.
    private static func dataAttributes(_ data: Any?, _ escape: (String) -> String) -> String {
        guard let data = data as? [String: Any] else { return "" }
        let nameCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        return data.sorted { $0.key < $1.key }.reduce(into: "") { out, pair in
            guard let value = pair.value as? String, !pair.key.isEmpty,
                  pair.key.unicodeScalars.allSatisfy(nameCharacters.contains),
                  // The DOM refuses a dataset name with "-" before a lowercase letter, and Yomitan skips it.
                  pair.key.range(of: "-[a-z]", options: .regularExpression) == nil
            else { return }
            out += " data-sc-\(kebab(pair.key))=\"\(escape(value))\""
        }
    }

    /// Whitelisted properties only. A value that could load a resource or break out of its declaration is dropped.
    /// `anki` uses the DOM's style text ("a: b; c: d;") and Yomitan's text-decoration shorthand.
    static func inlineStyle(_ style: [String: Any], anki: Bool = false) -> String {
        var declarations: [String] = []
        for key in styleProperties {
            guard let value = style[key] else { continue }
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
            let property = anki && key == "textDecorationLine" ? "text-decoration" : kebab(key)
            declarations.append(anki ? "\(property): \(css);" : "\(property):\(css)")
        }
        return declarations.joined(separator: anki ? " " : ";")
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
            "data":{"content":"glossary","bad key\"":"x","sentence-key":"x"},"content":"ok"},
           {"tag":"a","href":"javascript:alert(1)","content":"js"},
           {"tag":"a","href":"?query=食べる&wildcards=off","content":"internal"},
           {"tag":"img","path":"x.png","alt":"<alt>"},
           {"tag":"div","onclick":"x","content":"d"}]},
         {"type":"image","path":"a.png","alt":"pic"}]
        """#
        let entry = TermEntry(term: "<b>", reading: "x", matchedText: "x", inflections: [["-た"]],
                              definitions: [Definition(dictionary: "D", tags: ["t"], glossaryJSON: glossary)], frequencies: [])
        let html = Renderer.html(LookupResult(entries: [entry], matchLength: 1))
        // The popup's own CSS is constant. Everything else in the page may come from the dictionary.
        let lower = html.replacingOccurrences(of: Renderer.css, with: "").lowercased()
        var failures = ["<script", "<img", "javascript:", "url(", "position:fixed", "onclick", "bad key", "\\72", "<b>", "sentence-key"]
            .filter { lower.contains($0) }.map { "let through \($0)" }
        failures += [
            "href=\"yomicchi://lookup?q=%E9%A3%9F%E3%81%B9%E3%82%8B\"",
            "style=\"color:red;margin-top:0.5em;list-style-type:&#39;➡️ &#39;\"",
            "data-sc-content=\"glossary\"", "&lt;alt&gt;", "[image] pic", "<span>js</span>", "&lt;b&gt;",
        ].filter { !html.contains($0) }.map { "missing \($0)" }
        let muted = Renderer.html(LookupResult(entries: [entry, entry], matchLength: 1), anki: [.add, .add], noAudio: [0])
        failures += ["title=\"No audio found\">🔇</span><span id=\"anki-0\"><a class=\"anki-btn\" href=\"yomicchi://anki/write?entry=0\"",
                     "<a class=\"audio-btn\" href=\"yomicchi://audio?entry=1\""]
            .filter { !muted.contains($0) }.map { "missing \($0)" }
        if muted.contains("yomicchi://audio?entry=0") { failures.append("no-audio entry still links to audio") }
        var styled = entry
        styled.definitions[0].styles = #"b{content:"</style>"}"#
        let page = Renderer.html(LookupResult(entries: [styled, styled], matchLength: 1))
        failures += ["<li data-dictionary=\"D\">", #"<style>[data-dictionary="D"] b {content:"\3c /style>"}</style>"#]
            .filter { !page.contains($0) }.map { "missing \($0)" }
        if page.components(separatedBy: "[data-dictionary=").count != 2 { failures.append("dictionary styles not added once") }
        // The popup swaps one button by its id, so every state needs it and the page must hold the same markup.
        let states: [AnkiButtonState] = [.add, .adding, .added(noteIDs: [1]),
                                         .added(noteIDs: [1], duplicate: .new),
                                         .added(noteIDs: [1], duplicate: .overwrite), .error("e"),
                                         .added(noteIDs: [1], screenshot: .saving),
                                         .added(noteIDs: [1], screenshot: .saved(fields: "Picture")),
                                         .added(noteIDs: [1], screenshot: .failed("<closed>"))]
        let buttons = Renderer.html(LookupResult(entries: Array(repeating: entry, count: states.count), matchLength: 1), anki: states)
        for (i, state) in states.enumerated() {
            let button = Renderer.ankiButton(state, entry: i)
            let canCapture = switch state {
            case .added(_, _, .saving): false
            case .added: true
            default: false
            }
            if button.contains("yomicchi://anki/screenshot?entry=\(i)") != canCapture {
                failures.append("wrong screenshot action for \(state)")
            }
            if !button.contains("id=\"anki-\(i)\"") { failures.append("no id=\"anki-\(i)\" in \(button)") }
            if !buttons.contains(button) { failures.append("page lacks \(button)") }
        }
        failures += ["role=\"status\">Screenshot saved to Picture<", "role=\"status\">&lt;closed&gt;<"]
            .filter { !buttons.contains($0) }.map { "missing \($0)" }
        let again = Renderer.ankiButton(.added(noteIDs: [], duplicate: .new), entry: 3)
        if !Renderer.ankiButton(.added(noteIDs: [], duplicate: .overwrite), entry: 4).contains("href=\"yomicchi://anki/write?entry=4\" title=\"Update the note in Anki\">↻<") {
            failures.append("a duplicate to overwrite lacks ↻")
        }
        if !again.contains("href=\"yomicchi://anki/write?entry=3\"") || !again.contains("yomicchi://anki/view?entry=3") {
            failures.append("a duplicate that may be added again lacks ＋ or ✓: \(again)")
        }
        if Renderer.ankiButton(.added(noteIDs: []), entry: 2).contains("anki/write") { failures.append("prevented duplicate has ＋") }
        let busy = Renderer.ankiButton(.adding, entry: 1)
        if !busy.contains("class=\"anki-btn busy\"") { failures.append("adding button is not busy: \(busy)") }
        if busy.contains("yomicchi://anki/") || buttons.contains("yomicchi://anki/write?entry=1") { failures.append("adding button is clickable") }
        return failures
    }
}
