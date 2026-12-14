import Foundation

// Yomitan dictionary import (ext/js/dictionary/dictionary-importer.js, ext/data/schemas/dictionary-*-schema.json).
// Archives are untrusted: every row is shape-checked and malformed rows are skipped.
// ponytail: kanji_bank and kanji_meta_bank files are skipped; add them when kanji lookup exists.

let storeSchema = """
PRAGMA journal_mode=WAL;
PRAGMA synchronous=NORMAL;
CREATE TABLE IF NOT EXISTS dictionaries(id INTEGER PRIMARY KEY, title TEXT UNIQUE, revision TEXT, frequency_mode TEXT, term_count INTEGER, sort_order INTEGER, styles TEXT);
CREATE TABLE IF NOT EXISTS terms(id INTEGER PRIMARY KEY, dict INTEGER, term TEXT, reading TEXT, def_tags TEXT, rules TEXT, score INTEGER, glossary TEXT, sequence INTEGER, term_tags TEXT);
CREATE INDEX IF NOT EXISTS terms_term ON terms(term);
CREATE INDEX IF NOT EXISTS terms_reading ON terms(reading);
CREATE TABLE IF NOT EXISTS term_meta(dict INTEGER, term TEXT, mode TEXT, data TEXT);
CREATE INDEX IF NOT EXISTS term_meta_term ON term_meta(term);
CREATE TABLE IF NOT EXISTS tags(dict INTEGER, name TEXT, category TEXT, sort_order INTEGER, notes TEXT, score INTEGER);
"""

/// The tables that hold a dictionary's rows, keyed by `dict`.
let contentTables = ["terms", "term_meta", "tags"]

/// A JSON number that is not a boolean, as an integer.
private func integer(_ value: Any?) -> Int64? {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
    let d = n.doubleValue
    guard d.isFinite, abs(d) < 9e18 else { return nil }
    return Int64(d)
}

/// number | string | {value: number, displayValue?: string}
private func isGenericFrequency(_ value: Any?) -> Bool {
    if integer(value) != nil || value is String { return true }
    guard let d = value as? [String: Any] else { return false }
    return d["value"] is NSNumber && (d["displayValue"] == nil || d["displayValue"] is String)
}

/// Generic frequency, or {reading: string, frequency: generic frequency}.
private func isFrequency(_ value: Any) -> Bool {
    if let d = value as? [String: Any], d["reading"] != nil {
        return d["reading"] is String && isGenericFrequency(d["frequency"])
    }
    return isGenericFrequency(value)
}

/// Called once per row; the pool frees each row's temporaries instead of holding a whole bank's.
private func json(_ value: Any) throws -> String {
    try autoreleasepool {
        String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes]), as: UTF8.self)
    }
}

private func readJSON(_ url: URL) throws -> Any {
    try JSONSerialization.jsonObject(with: Data(contentsOf: url))
}

extension DictionaryStore {
    func performImport(zip: URL, progress: (Double) -> Void) throws -> DictionaryInfo {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("yomicchi-import-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: dir) }
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", zip.path, dir.path] // ditto keeps "../" and absolute entries inside dir
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw YomiError("cannot unzip \(zip.lastPathComponent)") }

        guard let index = try? readJSON(dir.appendingPathComponent("index.json")) as? [String: Any],
              let title = index["title"] as? String, !title.isEmpty
        else { throw YomiError("\(zip.lastPathComponent): index.json missing or has no title") }
        let revision = index["revision"] as? String ?? ""
        let format = integer(index["format"] ?? index["version"])
        guard format == 2 || format == 3 else { throw YomiError("\(title): unsupported dictionary format \(format.map(String.init) ?? "?")") }
        let frequencyMode = index["frequencyMode"] as? String
        // Lossy like Yomitan: a stray bad byte must not read as "no styles".
        let styles = (try? Data(contentsOf: dir.appendingPathComponent("styles.css"))).map { String(decoding: $0, as: UTF8.self) } ?? ""

        let files = try fm.contentsOfDirectory(atPath: dir.path)
        func banks(_ prefix: String) -> [URL] {
            files.compactMap { name -> (Int, URL)? in
                guard name.hasPrefix(prefix + "_"), name.hasSuffix(".json"),
                      let n = Int(name.dropFirst(prefix.count + 1).dropLast(5)) else { return nil }
                return (n, dir.appendingPathComponent(name))
            }.sorted { $0.0 < $1.0 }.map(\.1)
        }
        let termBanks = banks("term_bank"), metaBanks = banks("term_meta_bank"), tagBanks = banks("tag_bank")
        let total = Double(max(1, termBanks.count + metaBanks.count + tagBanks.count))
        var done = 0.0

        // A separate connection, so lookups on the shared one keep reading the old snapshot meanwhile.
        let db = try SQLiteDB(path: url.path)
        return try db.transaction {
            let find = try db.prepare("SELECT id FROM dictionaries WHERE title = ?")
            find.bind(1, title)
            let dict: Int64
            if try find.step() {
                dict = find.int(0)
                find.reset()
                for table in contentTables { try db.exec("DELETE FROM \(table) WHERE dict = \(dict)") }
            } else {
                find.reset()
                let insert = try db.prepare("INSERT INTO dictionaries(title, sort_order) VALUES (?, (SELECT COALESCE(MAX(sort_order), 0) + 1 FROM dictionaries))")
                insert.bind(1, title)
                try insert.run()
                dict = db.lastInsertRowID
            }

            let insertTerm = try db.prepare("INSERT INTO terms(dict, term, reading, def_tags, rules, score, glossary, sequence, term_tags) VALUES (?,?,?,?,?,?,?,?,?)")
            var termCount: Int64 = 0
            for bank in termBanks {
                try autoreleasepool {
                    for case let row as [Any] in (try readJSON(bank) as? [Any]) ?? [] {
                        guard row.count >= 8,
                              let term = row[0] as? String, !term.isEmpty,
                              let reading = row[1] as? String,
                              row[2] is String || row[2] is NSNull,
                              let rules = row[3] as? String,
                              let score = integer(row[4]),
                              let glossary = row[5] as? [Any],
                              let sequence = integer(row[6]),
                              let termTags = row[7] as? String
                        else { continue }
                        // Array items are deinflection form-of entries, which Yomitan filters out of definitions.
                        let content = glossary.filter { item in
                            if item is String { return true }
                            guard let type = (item as? [String: Any])?["type"] as? String else { return false }
                            return type == "text" || type == "structured-content" || type == "image"
                        }
                        if content.isEmpty { continue }
                        insertTerm.bind(1, dict)
                        insertTerm.bind(2, term)
                        insertTerm.bind(3, reading.isEmpty ? term : reading) // as Yomitan stores it
                        insertTerm.bind(4, row[2] as? String ?? "")
                        insertTerm.bind(5, rules)
                        insertTerm.bind(6, score)
                        insertTerm.bind(7, try json(content))
                        insertTerm.bind(8, sequence)
                        insertTerm.bind(9, termTags)
                        try insertTerm.run()
                        termCount += 1
                    }
                }
                done += 1
                progress(done / total)
            }

            let insertMeta = try db.prepare("INSERT INTO term_meta(dict, term, mode, data) VALUES (?,?,?,?)")
            for bank in metaBanks {
                try autoreleasepool {
                    for case let row as [Any] in (try readJSON(bank) as? [Any]) ?? [] {
                        guard row.count >= 3, let term = row[0] as? String, let mode = row[1] as? String else { continue }
                        switch mode {
                        case "freq": guard isFrequency(row[2]) else { continue }
                        case "pitch", "ipa": guard row[2] is [String: Any] else { continue } // stored, not used yet
                        default: continue
                        }
                        insertMeta.bind(1, dict)
                        insertMeta.bind(2, term)
                        insertMeta.bind(3, mode)
                        insertMeta.bind(4, try json(row[2]))
                        try insertMeta.run()
                    }
                }
                done += 1
                progress(done / total)
            }

            let insertTag = try db.prepare("INSERT INTO tags(dict, name, category, sort_order, notes, score) VALUES (?,?,?,?,?,?)")
            for bank in tagBanks {
                for case let row as [Any] in (try readJSON(bank) as? [Any]) ?? [] {
                    guard row.count >= 5, let name = row[0] as? String, let category = row[1] as? String,
                          let order = integer(row[2]), let notes = row[3] as? String, let score = integer(row[4])
                    else { continue }
                    insertTag.bind(1, dict)
                    insertTag.bind(2, name)
                    insertTag.bind(3, category)
                    insertTag.bind(4, order)
                    insertTag.bind(5, notes)
                    insertTag.bind(6, score)
                    try insertTag.run()
                }
                done += 1
                progress(done / total)
            }

            let update = try db.prepare("UPDATE dictionaries SET revision = ?, frequency_mode = ?, term_count = ?, styles = ? WHERE id = ?")
            update.bind(1, revision)
            update.bind(2, frequencyMode)
            update.bind(3, termCount)
            update.bind(4, styles)
            update.bind(5, dict)
            try update.run()
            progress(1)
            return DictionaryInfo(title: title, revision: revision, termCount: Int(termCount))
        }
    }
}
