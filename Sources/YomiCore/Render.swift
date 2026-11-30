import Foundation

private func parseGlossary(_ json: String) -> [Any] {
    (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [Any] ?? []
}

extension Renderer {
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
