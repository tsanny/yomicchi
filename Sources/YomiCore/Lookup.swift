import Foundation

// Port of the term path of Yomitan's Translator.findTerms (ext/js/language/translator.js) in 'group' mode,
// for exact matches with every dictionary enabled and the part-of-speech filter on.
// ponytail: no frequency-dictionary sort, primary-reading match, text replacements, or dictionary
// (form-of) deinflections; add them with the settings that drive them.

/// Yomitan's DatabaseDeinflection: one deinflected candidate of one text variant of one substring.
private struct Candidate {
    let originalText: String
    let transformedText: String
    let deinflectedText: String
    let conditions: UInt32
    let textChain: Int
    let inflection: [Int] // transform indices, innermost first
}

private struct TermRow {
    let id: Int64
    let dict: Int64
    let term: String
    let reading: String
    let defTags: String
    let rules: String
    let score: Int64
    let glossary: String
}

/// One row matched to the scanned text, before grouping by headword.
private struct RowEntry {
    let row: TermRow
    let originalText: String
    let transformedText: String
    let deinflectedText: String
    var textChain: Int
    var inflections: [[Int]]

    init(_ row: TermRow, _ c: Candidate) {
        self.row = row
        originalText = c.originalText
        transformedText = c.transformedText
        deinflectedText = c.deinflectedText
        textChain = c.textChain
        inflections = [c.inflection]
    }
}

/// Yomitan's _areArraysEqualIgnoreOrder, used to dedupe inflection chains.
private func addUniqueChains(_ chains: inout [[Int]], _ new: [[Int]]) {
    for chain in new where !chains.contains(where: { $0.count == chain.count && $0.sorted() == chain.sorted() }) {
        chains.append(chain)
    }
}

let scanLength = 16
let maxResults = 32

extension Translator {
    func performLookup(_ text: String) throws -> LookupResult {
        let scanned = String(Japanese.japanesePrefix(text).prefix(scanLength))

        // Deinflect every text variant of every prefix, longest first ('letter' search resolution).
        var candidates: [Candidate] = []
        var source = scanned
        while !source.isEmpty {
            for (variant, chain) in Japanese.variants(source) {
                for d in transformer.transform(variant) {
                    candidates.append(Candidate(
                        originalText: source, transformedText: variant, deinflectedText: d.text,
                        conditions: d.conditions, textChain: chain, inflection: d.frames.map(\.transform)))
                }
            }
            source.removeLast()
        }
        if candidates.isEmpty { return LookupResult(entries: [], matchLength: 0) }

        var texts: [String] = []
        var candidatesByText: [String: [Int]] = [:]
        for (i, c) in candidates.enumerated() {
            if candidatesByText[c.deinflectedText] == nil { texts.append(c.deinflectedText) }
            candidatesByText[c.deinflectedText, default: []].append(i)
        }

        let (rows, titles) = try store.withDB { db in (try fetchTerms(db, texts), try fetchTitles(db)) }

        // findTermsBulk: per text, term matches then reading matches, each row only for the first text that
        // finds it. Then _matchEntriesToDeinflections applies the part-of-speech filter.
        let textSet = Set(texts)
        var byTerm: [String: [TermRow]] = [:], byReading: [String: [TermRow]] = [:]
        for row in rows {
            if textSet.contains(row.term) { byTerm[row.term, default: []].append(row) }
            if textSet.contains(row.reading) { byReading[row.reading, default: []].append(row) }
        }
        var matched = [[TermRow]](repeating: [], count: candidates.count)
        var visited = Set<Int64>()
        for text in texts {
            for row in byTerm[text, default: []] + byReading[text, default: []] where visited.insert(row.id).inserted {
                let flags = transformer.flags(partsOfSpeech: row.rules)
                for i in candidatesByText[text]! where LanguageTransformer.conditionsMatch(candidates[i].conditions, flags) {
                    matched[i].append(row)
                }
            }
        }

        // _getDictionaryEntries: one entry per row; a repeat keeps the longest transformed text.
        var entries: [RowEntry] = []
        var entryIndex: [Int64: Int] = [:]
        for (i, c) in candidates.enumerated() {
            for row in matched[i] {
                guard let index = entryIndex[row.id] else {
                    entryIndex[row.id] = entries.count
                    entries.append(RowEntry(row, c))
                    continue
                }
                let existing = entries[index]
                let existingLength = existing.transformedText.count, length = c.transformedText.count
                if length > existingLength {
                    if c.originalText != existing.transformedText { entries[index] = RowEntry(row, c) }
                } else if length == existingLength {
                    addUniqueChains(&entries[index].inflections, [c.inflection])
                    entries[index].textChain = min(existing.textChain, c.textChain)
                }
            }
        }

        // Group by headword in first-seen order, then sort like _sortTermDictionaryEntries.
        var groups: [[RowEntry]] = []
        var groupIndex: [String: Int] = [:]
        for entry in entries {
            let key = entry.row.term + "\u{0}" + entry.row.reading
            if let g = groupIndex[key] { groups[g].append(entry) } else {
                groupIndex[key] = groups.count
                groups.append([entry])
            }
        }
        let grouped = groups.enumerated().map { GroupedEntry($0.element, order: $0.offset) }
            .sorted(by: GroupedEntry.ranksBefore)
            .prefix(maxResults)

        let frequencies = try store.withDB { db in try fetchFrequencies(db, Array(Set(grouped.map(\.term))), titles) }
        let result = grouped.map { g in
            var inflections: [[String]] = []
            for chain in g.inflections {
                let names = chain.map { transformer.transforms[$0].name }
                if !inflections.contains(names) { inflections.append(names) }
            }
            return TermEntry(
                term: g.term, reading: g.reading, matchedText: g.matchedText, inflections: inflections,
                definitions: g.rows.map {
                    Definition(dictionary: titles[$0.dict] ?? "", tags: $0.defTags.split(separator: " ").map(String.init), glossaryJSON: $0.glossary)
                },
                frequencies: frequencies[g.term, default: []].filter { $0.reading == nil || $0.reading == g.reading }.map(\.frequency))
        }
        return LookupResult(entries: result, matchLength: result.first?.matchedText.count ?? 0)
    }
}

/// Yomitan's grouped TermDictionaryEntry, reduced to the fields the sort and the result use.
private struct GroupedEntry {
    let term: String
    let reading: String
    let matchedText: String
    let maxOriginalTextLength: Int
    let textChain: Int
    let inflections: [[Int]]
    let exactMatch: Int
    let dictionaryIndex: Int64
    let score: Int64
    let rows: [TermRow]
    let order: Int

    init(_ entries: [RowEntry], order: Int) {
        let first = entries[0].row
        term = first.term
        reading = first.reading
        let longest = entries.max { $0.originalText.count < $1.originalText.count }!
        matchedText = longest.originalText
        maxOriginalTextLength = longest.originalText.count
        textChain = entries.map(\.textChain).min()!
        var chains: [[Int]] = []
        for e in entries { addUniqueChains(&chains, e.inflections) }
        inflections = chains
        exactMatch = entries.contains { $0.deinflectedText == $0.row.term } ? 1 : 0
        dictionaryIndex = entries.map(\.row.dict).min()!
        score = entries.map(\.row.score).max()!
        // _sortTermDictionaryEntryDefinitions: dictionary order, then score, then original order.
        rows = entries.map(\.row).enumerated().sorted {
            ($0.element.dict, -$0.element.score, $0.offset) < ($1.element.dict, -$1.element.score, $1.offset)
        }.map(\.element)
        self.order = order
    }

    var shortestInflection: Int { inflections.map(\.count).min() ?? 0 }

    static func ranksBefore(_ a: GroupedEntry, _ b: GroupedEntry) -> Bool {
        if a.maxOriginalTextLength != b.maxOriginalTextLength { return a.maxOriginalTextLength > b.maxOriginalTextLength }
        if a.textChain != b.textChain { return a.textChain < b.textChain }
        if a.shortestInflection != b.shortestInflection { return a.shortestInflection < b.shortestInflection }
        if a.exactMatch != b.exactMatch { return a.exactMatch > b.exactMatch }
        if a.dictionaryIndex != b.dictionaryIndex { return a.dictionaryIndex < b.dictionaryIndex }
        if a.score != b.score { return a.score > b.score }
        if a.term.count != b.term.count { return a.term.count > b.term.count }
        if a.rows.count != b.rows.count { return a.rows.count > b.rows.count }
        return a.order < b.order
    }
}

private func jsonArray(_ strings: [String]) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: strings), as: UTF8.self)
}

private func fetchTerms(_ db: SQLiteDB, _ texts: [String]) throws -> [TermRow] {
    let st = try db.prepare("""
        SELECT id, dict, term, reading, def_tags, rules, score, glossary FROM terms
        WHERE term IN (SELECT value FROM json_each(?1)) OR reading IN (SELECT value FROM json_each(?1))
        ORDER BY id
        """)
    st.bind(1, try jsonArray(texts))
    var rows: [TermRow] = []
    while try st.step() {
        rows.append(TermRow(id: st.int(0), dict: st.int(1), term: st.text(2), reading: st.text(3),
                            defTags: st.text(4), rules: st.text(5), score: st.int(6), glossary: st.text(7)))
    }
    return rows
}

private func fetchTitles(_ db: SQLiteDB) throws -> [Int64: String] {
    let st = try db.prepare("SELECT id, title FROM dictionaries")
    var titles: [Int64: String] = [:]
    while try st.step() { titles[st.int(0)] = st.text(1) }
    return titles
}

/// Frequency rows by term, in dictionary order. `reading` is nil when the row applies to every reading.
private func fetchFrequencies(_ db: SQLiteDB, _ terms: [String], _ titles: [Int64: String]) throws -> [String: [(reading: String?, frequency: Frequency)]] {
    let st = try db.prepare("""
        SELECT dict, term, data FROM term_meta
        WHERE mode = 'freq' AND term IN (SELECT value FROM json_each(?1))
        ORDER BY dict, rowid
        """)
    st.bind(1, try jsonArray(terms))
    var out: [String: [(reading: String?, frequency: Frequency)]] = [:]
    while try st.step() {
        guard let data = try? JSONSerialization.jsonObject(with: Data(st.text(2).utf8), options: .fragmentsAllowed) else { continue }
        let object = data as? [String: Any]
        let reading = object?["reading"] as? String
        guard let display = frequencyDisplay(reading == nil ? data : object?["frequency"] as Any) else { continue }
        out[st.text(1), default: []].append((reading, Frequency(dictionary: titles[st.int(0)] ?? "", display: display)))
    }
    return out
}

/// displayValue ?? value, for a number, a string, or {value, displayValue}.
private func frequencyDisplay(_ value: Any) -> String? {
    if let s = value as? String { return s }
    if let d = value as? [String: Any] {
        if let s = d["displayValue"] as? String { return s }
        return d["value"].flatMap(frequencyDisplay)
    }
    guard let n = value as? NSNumber else { return nil }
    let v = n.doubleValue
    return v == v.rounded() && abs(v) < 1e15 ? String(Int64(v)) : String(v)
}
