import Foundation

/// A dictionary's styles.css, scoped to its own definitions as Yomitan does, for the popup and Anki cards.
enum DictionaryCSS {
    /// The selector for one dictionary's definitions: [data-dictionary="<title>"].
    static func scope(_ title: String) -> String {
        "[data-dictionary=\"" + title.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"]"
    }

    /// Yomitan's addScopeToCssLegacy: prefixes each rule's selectors with `scope` and drops at-rules and comments.
    /// Reads code points and ends a string at a line break, as the browser does, so no rule escapes the scope.
    /// Like inline styles, a rule that could load a file (`url(`, `image-set(`) or that has an escape in its body is dropped.
    /// Escapes `<` so the CSS cannot close its <style>.
    static func scoped(_ css: String, scope: String) -> String {
        var rules: [String] = []
        var prelude = String.UnicodeScalarView(), body = String.UnicodeScalarView()
        var depth = 0
        var escaped = false
        var chars = css.unicodeScalars.drop { $0 == "\u{FEFF}" }.makeIterator()
        var quote: Unicode.Scalar?
        func add(_ c: Unicode.Scalar) { if depth == 0 { prelude.append(c) } else { body.append(c) } }
        while let c = chars.next() {
            if let q = quote {
                add(c)
                if c == "\\", let next = chars.next() { add(next) } else if c == q || "\n\r\u{0C}".unicodeScalars.contains(c) { quote = nil }
                continue
            }
            switch c {
            case "\\":
                add(c)
                if depth > 0 { escaped = true }
                if let next = chars.next() { add(next) }
            case "\"", "'":
                quote = c
                add(c)
            case "/":
                var peek = chars
                if peek.next() == "*" {
                    chars = peek
                    var last: Unicode.Scalar = " "
                    while let x = chars.next(), !(last == "*" && x == "/") { last = x }
                } else {
                    add(c)
                }
            case "{":
                if depth > 0 { body.append(c) }
                depth += 1
            case "}" where depth > 0:
                depth -= 1
                if depth > 0 {
                    body.append(c)
                } else {
                    let selectors = String(prelude).trimmingCharacters(in: .whitespacesAndNewlines)
                    let text = String(body), lower = text.lowercased()
                    let loads = ["url(", "image-set(", "image(", "cross-fade(", "element("].contains { lower.contains($0) }
                    if !selectors.hasPrefix("@"), !loads, !escaped {
                        let scoped = selectors.split(separator: ",").map { scope + " " + $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        rules.append(scoped.joined(separator: ", ") + " {" + text + "}")
                    }
                    prelude = .init()
                    body = .init()
                    escaped = false
                }
            case ";" where depth == 0:
                prelude = .init() // @import, @charset
            default:
                add(c)
            }
        }
        return rules.joined(separator: "\n").replacingOccurrences(of: "<", with: "\\3c ")
    }
}

extension SelfTest {
    /// The scoper: rules stay inside their scope wherever the browser would read them differently.
    public static func dictionaryCSS() -> [String] {
        var failures: [String] = []
        func check(_ name: String, _ actual: String, _ expected: String) {
            if actual != expected { failures.append("\(name): got \(actual), want \(expected)") }
        }
        let css = #"""
        /* note */ @import "x.css";
        span[title], li > b { color: red; & ul { content: "}</style>"; } }
        @media (min-width: 1px) { b { color: blue; } }
        """#
        check("scoped css", DictionaryCSS.scoped(css, scope: ".g"),
              #".g span[title], .g li > b { color: red; & ul { content: "}\3c /style>"; } }"#)
        // Each must stay inside the scope: the browser ends a string at a line break, and reads code points.
        check("string ends at a line break", DictionaryCSS.scoped("a{content:\"x\n}body{color:red}", scope: ".g"), ".g a {content:\"x\n}\n.g body {color:red}")
        check("brace after a combining mark", DictionaryCSS.scoped("a{content:x}\u{301}b{c:d}", scope: ".g"), ".g a {content:x}\n.g \u{301}b {c:d}")
        check("rules that load or escape are dropped", DictionaryCSS.scoped(#"i{x:y}a{background:URL(x)}b{c:\75rl(x)}"#, scope: ".g"), ".g i {x:y}")
        check("a quote in url( leaves nothing outside", DictionaryCSS.scoped(#"a{b:url(x"y)}body{c:d}"}"#, scope: ".g"), "")
        check("byte order mark", DictionaryCSS.scoped("\u{FEFF}b{x:y}", scope: ".g"), ".g b {x:y}")
        check("scope escapes the title", DictionaryCSS.scope(#"a"b\c<"#), #"[data-dictionary="a\"b\\c<"]"#)
        return failures
    }
}
