import Foundation

// Managing the imported dictionaries: their order, deleting one, and downloading the recommended ones.
// The order is Yomitan's dictionary order: lookups rank entries, definitions and frequencies by it.

/// Verified 2026-12-03. The JMdict links follow the latest release; the frequency lists are Yomitan's
/// (ext/data/recommended-dictionaries.json).
let recommendedDictionaries = [
    RecommendedDictionary(name: "JMdict", label: "JMdict (English)", summary: "Japanese–English dictionary. Start with this one.",
                          url: URL(string: "https://github.com/yomidevs/jmdict-yomitan/releases/latest/download/JMdict_english.zip")!),
    RecommendedDictionary(name: "JMnedict", label: "JMnedict", summary: "Names of people, places and companies.",
                          url: URL(string: "https://github.com/yomidevs/jmdict-yomitan/releases/latest/download/JMnedict.zip")!),
    RecommendedDictionary(name: "JPDBv2㋕", label: "JPDB frequency", summary: "How common a word is, from the jpdb.io corpus.",
                          url: URL(string: "https://github.com/Kuuuube/yomitan-dictionaries/releases/download/yomitan-permalink/JPDB_v2.2_Frequency_Kana.zip")!),
    RecommendedDictionary(name: "BCCWJ", label: "BCCWJ frequency", summary: "How common a word is in books, newspapers and blogs.",
                          url: URL(string: "https://github.com/Kuuuube/yomitan-dictionaries/releases/download/yomitan-permalink/BCCWJ_SUW_LUW_combined.zip")!),
]

/// Databases from before sort_order get the column, and rows an older build added get their id, so the order
/// starts as the import order. Writes only when something is missing, so opening a store never waits on an import.
func migrateSortOrder(_ db: SQLiteDB) throws {
    func hasColumn() throws -> Bool {
        try db.prepare("SELECT 1 FROM pragma_table_info('dictionaries') WHERE name = 'sort_order'").step()
    }
    if try hasColumn(), try !db.prepare("SELECT 1 FROM dictionaries WHERE sort_order IS NULL").step() { return }
    try db.transaction {
        if try !hasColumn() { try db.exec("ALTER TABLE dictionaries ADD COLUMN sort_order INTEGER") }
        try db.exec("UPDATE dictionaries SET sort_order = id WHERE sort_order IS NULL")
    }
}

/// Databases from before styles get the column. `styles` is the dictionary's styles.css, '' when it has none,
/// and NULL when it was imported before Yomicchi kept styles.
func migrateStyles(_ db: SQLiteDB) throws {
    if try db.prepare("SELECT 1 FROM pragma_table_info('dictionaries') WHERE name = 'styles'").step() { return }
    try db.exec("ALTER TABLE dictionaries ADD COLUMN styles TEXT")
}

extension DictionaryStore {
    func performDelete(title: String) throws {
        // A separate connection, so lookups on the shared one keep reading the old snapshot meanwhile.
        let db = try SQLiteDB(path: url.path)
        try db.transaction {
            let find = try db.prepare("SELECT id FROM dictionaries WHERE title = ?")
            find.bind(1, title)
            guard try find.step() else { throw YomiError("no dictionary named \(title)") }
            let dict = find.int(0)
            find.reset()
            for table in contentTables { try db.exec("DELETE FROM \(table) WHERE dict = \(dict)") }
            try db.exec("DELETE FROM dictionaries WHERE id = \(dict)")
        }
    }

    func performMove(title: String, to position: Int) throws {
        try withDB { db in
            try db.transaction {
                let st = try db.prepare("SELECT title FROM dictionaries ORDER BY sort_order, id")
                var titles: [String] = []
                while try st.step() { titles.append(st.text(0)) }
                guard let from = titles.firstIndex(of: title) else { throw YomiError("no dictionary named \(title)") }
                let moved = titles.remove(at: from)
                titles.insert(moved, at: min(max(position, 0), titles.count))
                let update = try db.prepare("UPDATE dictionaries SET sort_order = ? WHERE title = ?")
                for (i, title) in titles.enumerated() {
                    update.bind(1, Int64(i))
                    update.bind(2, title)
                    try update.run()
                }
            }
        }
    }

    func performDownload(_ dictionary: RecommendedDictionary, progress: @escaping (String, Double) -> Void) throws -> DictionaryInfo {
        let zip = try downloadFile(dictionary.url) { progress("Downloading", $0) }
        defer { try? FileManager.default.removeItem(at: zip) }
        return try performImport(zip: zip) { progress("Importing", $0) }
    }
}

/// Downloads `url` to a temporary file and waits for it. `progress` gets 0...1 on any thread.
private func downloadFile(_ url: URL, progress: @escaping (Double) -> Void) throws -> URL {
    final class Outcome: @unchecked Sendable { var result: Result<URL, Error>? }
    let outcome = Outcome()
    let done = DispatchSemaphore(value: 0)
    let task = URLSession.shared.downloadTask(with: url) { file, response, error in
        defer { done.signal() }
        outcome.result = Result {
            if let error { throw error }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard let file, status == 200 else { throw YomiError("cannot download \(url.lastPathComponent) (HTTP \(status))") }
            // URLSession deletes `file` when this handler returns.
            let kept = FileManager.default.temporaryDirectory.appendingPathComponent("yomicchi-download-\(UUID().uuidString).zip")
            try FileManager.default.moveItem(at: file, to: kept)
            return kept
        }
    }
    let observation = task.progress.observe(\.fractionCompleted) { p, _ in progress(p.fractionCompleted) }
    task.resume()
    done.wait()
    observation.invalidate()
    return try outcome.result!.get()
}

extension SelfTest {
    /// Order, move, re-import, delete and the sort_order migration, on three tiny dictionaries in a temporary folder.
    public static func dictionaryStore() -> [String] {
        var failures: [String] = []
        func check(_ name: String, _ actual: String, _ expected: String) {
            if actual != expected { failures.append("\(name): got \(actual), want \(expected)") }
        }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("yomicchi-selftest-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: dir) }
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            /// 猫 [ねこ] in every dictionary, 猫 [<title>] only in its own, a frequency and a tag.
            func zip(_ title: String) throws -> URL {
                let src = dir.appendingPathComponent(title)
                try fm.createDirectory(at: src, withIntermediateDirectories: true)
                let files: [String: Any] = [
                    "index.json": ["title": title, "format": 3, "revision": "1"],
                    "term_bank_1.json": [["猫", "ねこ", "", "", 0, ["\(title) cat"], 1, ""], ["猫", title, "", "", 0, ["\(title) only"], 2, ""]],
                    "term_meta_bank_1.json": [["猫", "freq", 1]],
                    "tag_bank_1.json": [["n", "partOfSpeech", 0, "noun", 0]],
                ]
                for (name, value) in files { try JSONSerialization.data(withJSONObject: value).write(to: src.appendingPathComponent(name)) }
                if title == "A" { try Data("b{x:y}".utf8).write(to: src.appendingPathComponent("styles.css")) }
                let out = dir.appendingPathComponent("\(title).zip")
                let ditto = try Process.run(URL(fileURLWithPath: "/usr/bin/ditto"), arguments: ["-c", "-k", src.path, out.path])
                ditto.waitUntilExit()
                return out
            }
            let store = try DictionaryStore(url: dir.appendingPathComponent("store.sqlite"))
            let translator = try Translator(store: store)
            /// Dictionaries | entry readings | definitions and frequencies of the first entry.
            func state() throws -> String {
                let entries = try translator.lookup("猫").entries
                return [try store.dictionaries().map(\.title), entries.map(\.reading),
                        entries.first?.definitions.map(\.dictionary) ?? [], entries.first?.frequencies.map(\.dictionary) ?? []]
                    .map { $0.joined(separator: ",") }.joined(separator: " | ")
            }
            let a = try zip("A"), b = try zip("B"), c = try zip("C")
            for z in [a, b, c] { try store.importDictionary(zip: z) }
            check("import order", try state(), "A,B,C | ねこ,A,B,C | A,B,C | A,B,C")
            check("styles from the zip", try translator.lookup("猫").entries[0].definitions.map(\.styles).joined(separator: ","), "b{x:y},,")
            try store.moveDictionary(title: "C", to: 0)
            check("move first", try state(), "C,A,B | ねこ,C,A,B | C,A,B | C,A,B")
            try store.moveDictionary(title: "C", to: 99)
            try store.moveDictionary(title: "B", to: 0)
            check("move last, then first", try state(), "B,A,C | ねこ,B,A,C | B,A,C | B,A,C")
            try store.importDictionary(zip: a)
            check("re-import keeps the position", try state(), "B,A,C | ねこ,B,A,C | B,A,C | B,A,C")
            try store.deleteDictionary(title: "A")
            check("delete", try state(), "B,C | ねこ,B,C | B,C | B,C")
            let orphans = try store.withDB { db in
                try contentTables.map { table in
                    let st = try db.prepare("SELECT COUNT(*) FROM \(table) WHERE dict NOT IN (SELECT id FROM dictionaries)")
                    _ = try st.step()
                    return "\(table)=\(st.int(0))"
                }
            }
            check("rows left after delete", orphans.joined(separator: " "), "terms=0 term_meta=0 tags=0")

            // A database from before sort_order keeps the import order, and a new import goes last.
            let old = dir.appendingPathComponent("old.sqlite")
            try SQLiteDB(path: old.path).exec("""
                CREATE TABLE dictionaries(id INTEGER PRIMARY KEY, title TEXT UNIQUE, revision TEXT, frequency_mode TEXT, term_count INTEGER);
                INSERT INTO dictionaries(title, term_count) VALUES ('Y', 5), ('X', 0);
                """)
            let migrated = try DictionaryStore(url: old)
            try migrated.importDictionary(zip: a)
            check("migration", try migrated.dictionaries().map(\.title).joined(separator: ","), "Y,X,A")
            // Only Y needs importing again: X has no terms, and A was imported with this build.
            check("imported without styles", try migrated.dictionaries().filter(\.importedWithoutStyles).map(\.title).joined(separator: ","), "Y")
            try migrated.markHasNoStyles(title: "Y")
            check("hint hidden", try migrated.dictionaries().filter(\.importedWithoutStyles).map(\.title).joined(separator: ","), "")
        } catch {
            failures.append("dictionary store: \(error)")
        }
        return failures
    }
}
