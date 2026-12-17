import Foundation

/// The sentence around the scanned word, split for the cloze markers.
public struct Cloze: Sendable, Equatable {
    public var prefix: String
    public var body: String
    public var suffix: String

    public init(prefix: String, body: String, suffix: String) {
        self.prefix = prefix
        self.body = body
        self.suffix = suffix
    }

    /// `length` Characters of `text` from `offset` form the body. Out-of-range values are clamped.
    public init(text: String, offset: Int, length: Int) {
        let chars = Array(text)
        let start = min(max(offset, 0), chars.count)
        let end = min(start + max(length, 0), chars.count)
        self.init(prefix: String(chars[..<start]), body: String(chars[start..<end]), suffix: String(chars[end...]))
    }

    public var sentence: String { prefix + body + suffix }

    private static let terminators: Set<Character> = ["。", "！", "？", "!", "?"]

    /// The sentence of `line` around `length` Characters at `index`: from after the last 。！？ before the match
    /// to the first one after it, which is kept.
    /// ponytail: OCR gives one line at a time, so a sentence that wraps onto the next line is cut at the line end.
    public init(line: String, index: Int, length: Int) {
        let chars = Array(line)
        let index = min(max(index, 0), chars.count)
        var start = index
        while start > 0 && !Cloze.terminators.contains(chars[start - 1]) { start -= 1 }
        var end = min(index + max(length, 0), chars.count)
        while end < chars.count && !Cloze.terminators.contains(chars[end]) { end += 1 }
        if end < chars.count { end += 1 }
        self.init(text: String(chars[start..<end]), offset: index - start, length: length)
    }
}

/// Everything one note is rendered from.
public struct NoteContext {
    public var entry: TermEntry
    public var cloze: Cloze
    public var documentTitle: String
    /// The scanned text, from the character under the cursor.
    public var searchQuery: String
    /// Media file names as stored in Anki's media folder.
    public var screenshotFile: String?
    public var audioFile: String?
    public var compactTags: Bool
    /// Segments the sentence for {sentence-furigana}. Without it those markers render the plain sentence, as Yomitan does.
    public var translator: Translator?

    public init(entry: TermEntry, cloze: Cloze, documentTitle: String = "", searchQuery: String = "",
                screenshotFile: String? = nil, audioFile: String? = nil, compactTags: Bool = false, translator: Translator? = nil) {
        self.entry = entry
        self.cloze = cloze
        self.documentTitle = documentTitle
        self.searchQuery = searchQuery
        self.screenshotFile = screenshotFile
        self.audioFile = audioFile
        self.compactTags = compactTags
        self.translator = translator
    }
}

/// Yomitan's Anki {marker}s. Each renders what Yomitan's default-anki-field-templates.handlebars renders
/// for a 'group' result, so a note matches one Yomitan adds.
public enum AnkiMarkers {
    public typealias Marker = (NoteContext) -> String

    public static let table: [String: Marker] = [
        "expression": { hbs($0.entry.term) },
        "reading": { hbs($0.entry.reading) },
        "furigana": { rubyHTML(Furigana.distribute($0.entry.term, $0.entry.reading)) },
        "furigana-plain": { hbs(bracketFurigana(Furigana.distribute($0.entry.term, $0.entry.reading))) },
        "glossary": { glossary($0) },
        "glossary-brief": { glossary($0, brief: true) },
        "glossary-no-dictionary": { glossary($0, noDictionary: true) },
        "glossary-first": { glossary($0, firstOnly: true) },
        "glossary-first-brief": { glossary($0, firstOnly: true, brief: true) },
        "glossary-first-no-dictionary": { glossary($0, firstOnly: true, noDictionary: true) },
        // ponytail: sentence text is escaped where Yomitan inserts it raw. Screen text is untrusted and Anki
        // runs card HTML; for text without & < > the output is the same.
        "sentence": { Renderer.ankiText($0.cloze.sentence) },
        "cloze-prefix": { Renderer.ankiText($0.cloze.prefix) },
        "cloze-body": { Renderer.ankiText($0.cloze.body) },
        "cloze-suffix": { Renderer.ankiText($0.cloze.suffix) },
        "cloze-body-kana": { c in
            Renderer.ankiText(Furigana.distributeInflected(c.entry.term, c.entry.reading, c.cloze.body)
                .map { $0.reading.isEmpty ? $0.text : $0.reading }.joined())
        },
        "sentence-furigana": { c in sentenceFurigana(c, html: true) },
        "sentence-furigana-plain": { c in sentenceFurigana(c, html: false) },
        "frequencies": { frequencies($0.entry) },
        "frequency-harmonic-rank": { frequencyNumber($0.entry, mode: "rank-based", harmonic: true) },
        "frequency-harmonic-occurrence": { frequencyNumber($0.entry, mode: "occurrence-based", harmonic: true) },
        "frequency-average-rank": { frequencyNumber($0.entry, mode: "rank-based", harmonic: false) },
        "frequency-average-occurrence": { frequencyNumber($0.entry, mode: "occurrence-based", harmonic: false) },
        "tags": { c in
            var seen = Set<String>()
            return (c.entry.termTags + c.entry.definitions.flatMap(\.tags)).filter { seen.insert($0).inserted }.map(hbs).joined(separator: ", ")
        },
        "conjugation": { conjugation($0.entry) },
        "dictionary": { hbs($0.entry.definitions.first?.dictionary ?? "") },
        "dictionary-alias": { hbs($0.entry.definitions.first?.dictionary ?? "") },
        "document-title": { hbs($0.documentTitle) },
        "search-query": { hbs($0.searchQuery).replacingOccurrences(of: "\n", with: "<br>") },
        "popup-selection-text": { _ in "" },
        "screenshot": { $0.screenshotFile.map(screenshotHTML) ?? "" },
        "audio": { c in c.audioFile.map { "[sound:\(hbs($0))]" } ?? "" },
    ]

    public static func screenshotHTML(_ filename: String) -> String {
        "<img src=\"\(hbs(filename))\" />"
    }

    private static let singleGlossaryPrefix = "single-glossary-"

    /// The table entry, or the dynamic single-glossary-<dictionary>[-brief|-no-dictionary].
    static func marker(_ name: String) -> Marker? {
        if let marker = table[name] { return marker }
        guard name.hasPrefix(singleGlossaryPrefix) else { return nil }
        var dictionary = String(name.dropFirst(singleGlossaryPrefix.count))
        var brief = false, noDictionary = false
        if dictionary.hasSuffix("-brief") {
            brief = true
            dictionary.removeLast("-brief".count)
        } else if dictionary.hasSuffix("-no-dictionary") {
            noDictionary = true
            dictionary.removeLast("-no-dictionary".count)
        }
        return { glossary($0, brief: brief, noDictionary: noDictionary, dictionary: dictionary) }
    }

    private static let markerPattern = #/\{([\p{L}\p{N}_-]+)\}/#

    /// Replaces each {marker}. A marker with no renderer becomes "".
    public static func render(_ template: String, _ context: NoteContext) -> String {
        template.replacing(markerPattern) { match in marker(String(match.1)).map { $0(context) } ?? "" }
    }

    public static func markers(in template: String) -> [String] {
        template.matches(of: markerPattern).map { String($0.1) }
    }

    /// Markers in `template` that render nothing here: unknown, Yomitan-only (pitch accent, clipboard, …),
    /// or a single-glossary-<dictionary> for a dictionary not in `dictionaries`.
    public static func unsupportedMarkers(in template: String, dictionaries: [String]) -> [String] {
        let kebabs = Set(dictionaries.map(kebab))
        return markers(in: template).filter { name in
            if table[name] != nil { return false }
            guard name.hasPrefix(singleGlossaryPrefix) else { return true }
            let rest = name.dropFirst(singleGlossaryPrefix.count)
            return ![rest, rest.dropLast("-brief".count), rest.dropLast("-no-dictionary".count)].contains { kebabs.contains(String($0)) }
        }
    }

    /// Yomitan's getKebabCase, which names single-glossary-<dictionary> markers.
    public static func kebab(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for c in s.unicodeScalars {
            if c.properties.isWhitespace || c == "_" || c == "\u{3000}" {
                out.append("-")
            } else if c == "-" || isLetterOrNumber(c) {
                out.append(c)
            }
        }
        var result = String(out)
        while result.contains("--") { result = result.replacingOccurrences(of: "--", with: "-") }
        if result.hasPrefix("-") { result.removeFirst() }
        if result.hasSuffix("-") { result.removeLast() }
        return result.lowercased()
    }

    private static func isLetterOrNumber(_ c: Unicode.Scalar) -> Bool {
        switch c.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber: true
        default: false
        }
    }

    // MARK: Rendering helpers

    /// Handlebars' escapeExpression, applied to every {{value}} in Yomitan's templates.
    static func hbs(_ s: String) -> String {
        var out = ""
        for c in s {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&#x27;"
            case "`": out += "&#x60;"
            case "=": out += "&#x3D;"
            default: out.append(c)
            }
        }
        return out
    }

    private static func rubyHTML(_ segments: [FuriganaSegment]) -> String {
        segments.map { $0.reading.isEmpty ? hbs($0.text) : "<ruby>\(hbs($0.text))<rt>\(hbs($0.reading))</rt></ruby>" }.joined()
    }

    /// Anki's 漢字[かんじ] form, a space before each reading group after the first.
    private static func bracketFurigana(_ segments: [FuriganaSegment]) -> String {
        var out = ""
        for s in segments {
            if s.reading.isEmpty {
                out += s.text
            } else {
                if !out.isEmpty { out += " " }
                out += "\(s.text)[\(s.reading)]"
            }
        }
        return out
    }

    /// The glossary inline of the default templates for a 'termGrouped' definition list.
    static func glossary(_ c: NoteContext, firstOnly: Bool = false, brief: Bool = false, noDictionary: Bool = false,
                         dictionary: String? = nil) -> String {
        var previousDictionary: String?
        func single(_ d: Definition) -> String {
            var out = ""
            if !brief {
                var parts = d.tags.filter { !c.compactTags || !d.redundantTags.contains($0) }.map(hbs)
                if !noDictionary && (!c.compactTags || d.dictionary != previousDictionary) { parts.append(hbs(d.dictionary)) }
                if !parts.isEmpty { out += "<i>(\(parts.joined(separator: ", ")))</i> " }
            }
            let items = Renderer.ankiGlossaryItems(d.glossaryJSON)
            out += items.count <= 1 ? items.joined() : "<ul>" + items.map { "<li>\($0)</li>" }.joined() + "</ul>"
            previousDictionary = d.dictionary
            return out
        }
        func style(_ d: Definition, scope: String) -> String {
            d.styles.isEmpty ? "" : "<style>" + DictionaryCSS.scoped(d.styles, scope: scope) + "</style>"
        }
        var out = "<div style=\"text-align: left;\" class=\"yomitan-glossary\">"
        if firstOnly {
            if let d = c.entry.definitions.first { out += single(d) + style(d, scope: ".yomitan-glossary") }
        } else {
            out += "<ol>"
            for d in c.entry.definitions where dictionary == nil || kebab(d.dictionary) == dictionary {
                out += "<li data-dictionary=\"\(hbs(d.dictionary))\">" + single(d) + "</li>"
                    + style(d, scope: ".yomitan-glossary " + DictionaryCSS.scope(d.dictionary))
            }
            out += "</ol>"
        }
        return out + "</div>"
    }

    private static func frequencies(_ e: TermEntry) -> String {
        guard !e.frequencies.isEmpty else { return "" }
        return "<ul style=\"text-align: left;\">" + e.frequencies.map { "<li>\(hbs($0.dictionary)): \(hbs($0.display))</li>" }.joined() + "</ul>"
    }

    /// Yomitan's getFrequencyHarmonic and getFrequencyAverage: the first value per dictionary run, skipping other
    /// frequency modes. 9999999 (rank) or 0 (occurrence) when there is none.
    private static func frequencyNumber(_ e: TermEntry, mode: String, harmonic: Bool) -> String {
        var previous: String?
        var values: [Double] = []
        for f in e.frequencies {
            if f.dictionary == previous || (f.mode != nil && f.mode != mode) { continue }
            previous = f.dictionary
            if let n = Double(String(f.display.prefix(while: { $0.isASCII && $0.isNumber }))), n > 0 {
                values.append(n)
            } else if f.value > 0 {
                values.append(f.value)
            }
        }
        guard !values.isEmpty else { return mode == "rank-based" ? "9999999" : "0" }
        let value = harmonic ? Double(values.count) / values.reduce(0) { $0 + 1 / $1 } : values.reduce(0, +) / Double(values.count)
        return String(Int(value.rounded(.down)))
    }

    private static func conjugation(_ e: TermEntry) -> String {
        let multiple = e.inflections.count > 1
        let items = e.inflections.filter { !$0.isEmpty }.map { $0.map(hbs).joined(separator: " « ") }
        return multiple ? "<ul>" + items.map { "<li>\($0)</li>" }.joined() + "</ul>" : items.joined()
    }

    /// One piece of a parsed sentence: a dictionary match with its headword, or a run nothing matched.
    struct SentenceToken {
        var text: String
        var headword: (term: String, reading: String)?
    }

    /// Yomitan's scanning parser: at each position the longest dictionary match; characters nothing matches
    /// are grouped into runs.
    static func sentenceTokens(_ text: String, translator: Translator) -> [SentenceToken] {
        let chars = Array(text)
        var tokens: [SentenceToken] = []
        var i = 0
        while i < chars.count {
            if let result = try? translator.lookup(String(chars[i...])), result.matchLength > 0, let top = result.entries.first {
                let length = min(result.matchLength, chars.count - i)
                tokens.append(SentenceToken(text: String(chars[i..<i + length]), headword: (top.term, top.reading)))
                i += length
            } else {
                if let last = tokens.last, last.headword == nil {
                    tokens[tokens.count - 1].text.append(chars[i])
                } else {
                    tokens.append(SentenceToken(text: String(chars[i]), headword: nil))
                }
                i += 1
            }
        }
        return tokens
    }

    private static func sentenceFurigana(_ c: NoteContext, html: Bool) -> String {
        guard let translator = c.translator else { return Renderer.ankiText(c.cloze.sentence) }
        // The note's own reading wins for a segment that is exactly its term (Yomitan's readingOverride).
        func reading(_ s: FuriganaSegment) -> String { s.text == c.entry.term && !c.entry.reading.isEmpty ? c.entry.reading : s.reading }
        let groups = sentenceTokens(c.cloze.sentence, translator: translator).map { token in
            token.headword.map { Furigana.distributeInflected($0.term, $0.reading, token.text) } ?? [FuriganaSegment(text: token.text, reading: "")]
        }
        if html {
            return groups.map { group in
                "<span class=\"term\">" + group.map { s in
                    s.reading.isEmpty ? Renderer.ankiText(s.text) : "<ruby>\(Renderer.ankiText(s.text))<rt>\(Renderer.ankiText(reading(s)))</rt></ruby>"
                }.joined() + "</span>"
            }.joined()
        }
        var out = ""
        for s in groups.joined() {
            out += s.reading.isEmpty ? Renderer.ankiText(s.text) : " \(Renderer.ankiText(s.text))[\(Renderer.ankiText(reading(s)))]"
        }
        return String(out.drop(while: \.isWhitespace))
    }
}

// MARK: Default field mapping

extension AnkiMarkers {
    private static let cloze = "{cloze-prefix}<b>{cloze-body}</b>{cloze-suffix}"

    /// Lapis fields in note type order, with the values the operator's Yomitan profile uses.
    /// SentenceFurigana stays empty: the AJT Japanese add-on fills it from Sentence when the note is added.
    /// "{main}" stands for the first dictionary's single-glossary marker.
    private static let lapisFields: [(name: String, template: String)] = [
        ("Expression", "{expression}"), ("ExpressionFurigana", "{furigana-plain}"), ("ExpressionReading", "{reading}"),
        ("ExpressionAudio", "{audio}"), ("SelectionText", "{popup-selection-text}"), ("MainDefinition", "{main}"),
        ("DefinitionPicture", ""), ("Sentence", cloze), ("SentenceFurigana", ""), ("SentenceAudio", ""), ("Picture", ""),
        ("Glossary", "{glossary}"), ("Hint", ""), ("IsWordAndSentenceCard", ""), ("IsClickCard", "T"),
        ("IsSentenceCard", ""), ("IsAudioCard", ""), ("PitchPosition", ""), ("PitchCategories", ""),
        ("Frequency", "{frequencies}"), ("FreqSort", "{frequency-harmonic-rank}"), ("MiscInfo", "{document-title}"),
    ]

    private static func genericTemplate(_ name: String) -> String {
        let n = name.lowercased()
        let rules: [([String], String)] = [
            (["sentence"], cloze),
            (["reading"], "{reading}"),
            (["word", "term", "vocab", "expression"], "{expression}"),
            (["meaning", "definition", "glossary"], "{glossary}"),
            (["freq"], "{frequencies}"),
        ]
        return rules.first { $0.0.contains(where: n.contains) }?.1 ?? ""
    }

    /// Templates for a note type's fields: Lapis names get Lapis values, others a guess by name, and the first
    /// field gets {expression} when nothing matched. `dictionaries` are the term dictionaries, first is primary.
    public static func defaultFields(for fieldNames: [String], dictionaries: [String]) -> [AnkiSettings.Field] {
        let main = dictionaries.first.map { "{\(singleGlossaryPrefix)\(kebab($0))}" } ?? "{glossary-first}"
        let lapis = Dictionary(lapisFields, uniquingKeysWith: { a, _ in a })
        var fields = fieldNames.map { name in
            AnkiSettings.Field(name: name, template: (lapis[name] ?? genericTemplate(name)).replacingOccurrences(of: "{main}", with: main))
        }
        if !fields.isEmpty && fields.allSatisfy({ $0.template.isEmpty }) { fields[0].template = "{expression}" }
        return fields
    }

    /// Lapis field order first, then the rest by name. JSON objects lose their key order when parsed.
    static func orderedLikeLapis(_ fields: [AnkiSettings.Field]) -> [AnkiSettings.Field] {
        let rank = Dictionary(lapisFields.enumerated().map { ($0.element.name, $0.offset) }, uniquingKeysWith: { a, _ in a })
        return fields.sorted { a, b in
            let (ra, rb) = (rank[a.name] ?? .max, rank[b.name] ?? .max)
            return ra != rb ? ra < rb : a.name < b.name
        }
    }
}
