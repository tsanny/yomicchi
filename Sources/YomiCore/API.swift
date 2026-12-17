import Foundation

// Public contract of YomiCore. The Yomicchi app and the yomi CLI use only these names.
// Signatures change only by agreement.

/// One imported dictionary.
public struct DictionaryInfo: Sendable, Equatable {
    public var title: String
    public var revision: String
    public var termCount: Int
    /// Imported by a Yomicchi that did not keep styles.css. Importing it again gets its styles, if it has any.
    public var importedWithoutStyles = false
}

/// A glossary entry from one dictionary for one headword.
public struct Definition: Sendable {
    public var dictionary: String
    /// Sorted like Yomitan: by the dictionary's tag order, then by name.
    public var tags: [String]
    /// Raw Yomitan glossary array (JSON text): strings, {type:"text"}, {type:"structured-content"}, {type:"image"}.
    public var glossaryJSON: String
    /// Part-of-speech tags that repeat the previous definition's from the same dictionary (Yomitan's `redundant`).
    public var redundantTags: Set<String> = []
    /// The dictionary's styles.css, unchanged. Empty when it has none.
    public var styles: String = ""
}

public struct Frequency: Sendable {
    public var dictionary: String
    public var display: String
    /// The numeric value, for the harmonic and average frequency markers.
    public var value: Double = 0
    /// The dictionary's frequencyMode: "rank-based", "occurrence-based" or nil.
    public var mode: String? = nil
}

/// One headword (term + reading) found for the scanned text, with definitions merged across dictionaries.
public struct TermEntry: Sendable {
    public var term: String
    public var reading: String
    /// The prefix of the scanned text this entry matched, before any normalisation.
    public var matchedText: String
    /// Candidate inflection chains, each innermost transform first, as user-facing names.
    public var inflections: [[String]]
    public var definitions: [Definition]
    public var frequencies: [Frequency]
    /// Headword tags (such as ★ for common words), sorted like `Definition.tags`.
    public var termTags: [String] = []
}

public struct LookupResult: Sendable {
    public var entries: [TermEntry]
    /// Number of Characters of the scanned text consumed by the best entry (0 when nothing matched).
    public var matchLength: Int
}

/// SQLite-backed store of imported Yomitan dictionaries.
public final class DictionaryStore: @unchecked Sendable {
    /// ~/Library/Application Support/Yomicchi/dictionaries.sqlite
    public static var defaultURL: URL {
        URL.applicationSupportDirectory.appendingPathComponent("Yomicchi/dictionaries.sqlite")
    }

    let url: URL
    private let db: SQLiteDB
    private let lock = NSLock()

    public init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        self.url = url
        db = try SQLiteDB(path: url.path)
        try db.exec(storeSchema)
        try migrateSortOrder(db)
        try migrateStyles(db)
    }

    /// Runs `body` with the shared connection, one caller at a time.
    func withDB<T>(_ body: (SQLiteDB) throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body(db)
    }

    /// In the user's order, which lookups rank by.
    public func dictionaries() throws -> [DictionaryInfo] {
        try withDB { db in
            let st = try db.prepare("SELECT title, revision, term_count, styles IS NULL AND term_count > 0 FROM dictionaries ORDER BY sort_order, id")
            var out: [DictionaryInfo] = []
            while try st.step() {
                out.append(DictionaryInfo(title: st.text(0), revision: st.text(1), termCount: Int(st.int(2)),
                                          importedWithoutStyles: st.int(3) == 1))
            }
            return out
        }
    }

    /// Imports a Yomitan dictionary zip. A new title goes last; re-importing a title replaces it in place. `progress` gets 0...1.
    @discardableResult
    public func importDictionary(zip: URL, progress: (Double) -> Void = { _ in }) throws -> DictionaryInfo {
        try performImport(zip: zip, progress: progress)
    }

    /// Records that a dictionary has no styles, which ends `importedWithoutStyles`.
    public func markHasNoStyles(title: String) throws {
        try withDB { db in
            let st = try db.prepare("UPDATE dictionaries SET styles = '' WHERE title = ? AND styles IS NULL")
            st.bind(1, title)
            try st.run()
        }
    }

    /// Deletes a dictionary and all of its rows.
    public func deleteDictionary(title: String) throws { try performDelete(title: title) }

    /// Moves a dictionary to `position` in the order (0 is first).
    public func moveDictionary(title: String, to position: Int) throws { try performMove(title: title, to: position) }

    /// Downloads a recommended dictionary and imports it. `progress` gets "Downloading" or "Importing" and 0...1,
    /// on any thread.
    @discardableResult
    public func download(_ dictionary: RecommendedDictionary, progress: @escaping (String, Double) -> Void = { _, _ in }) throws -> DictionaryInfo {
        try performDownload(dictionary, progress: progress)
    }
}

/// A dictionary that the Dictionaries window offers to download.
public struct RecommendedDictionary: Sendable, Identifiable {
    /// The title in its index.json, without the " [date]" that some titles end with.
    public let name: String
    public let label: String
    public let summary: String
    public let url: URL
    public var id: String { name }

    public static let all = recommendedDictionaries

    /// The title of the installed copy among `titles`, if there is one.
    public func installedTitle(in titles: [String]) -> String? {
        titles.first { $0 == name || $0.hasPrefix(name + " [") }
    }
}

/// Yomitan-style term lookup: substrings longest first, text variants, deinflection, part-of-speech filter, sort, group.
public final class Translator: @unchecked Sendable {
    let store: DictionaryStore
    let transformer: LanguageTransformer

    public init(store: DictionaryStore) throws {
        self.store = store
        transformer = try LanguageTransformer.japanese.get()
    }

    /// `text` is the scanned text starting at the character under the cursor.
    public func lookup(_ text: String) throws -> LookupResult { try performLookup(text) }
}

/// The Anki button of one popup entry: add, then adding, then added or error.
public enum AnkiButtonState: Sendable, Equatable {
    case add
    /// A write to Anki is running. The button shows a spinner and takes no clicks.
    case adding
    /// `duplicate` sets the button beside ✓: none for prevent, ＋ for new, ↻ for overwrite.
    case added(noteIDs: [Int], duplicate: DuplicateBehavior = .prevent, screenshot: ScreenshotState = .ready)
    case error(String)
}

/// The camera button of a note in Anki.
public enum ScreenshotState: Sendable, Equatable {
    case ready
    case saving
    /// `fields` names the note fields that got the image.
    case saved(fields: String)
    case failed(String)
}

/// Turns lookup results into a self-contained HTML page for the popup. No JavaScript.
public enum Renderer {
    public static func html(_ result: LookupResult) -> String { resultPage(result) }
    /// With `anki`, each entry gets a ＋ (yomicchi://anki/write?entry=N), ✓ (yomicchi://anki/view?entry=N),
    /// spinner or error button. Beside ✓ is the camera (yomicchi://anki/screenshot?entry=N). nil shows no buttons.
    /// Every entry has 🔊 (yomicchi://audio?entry=N), or 🔇 when it is in `noAudio`.
    public static func html(_ result: LookupResult, anki: [AnkiButtonState]?, noAudio: Set<Int> = []) -> String {
        resultPage(result, anki: anki, noAudio: noAudio)
    }
    /// The Anki button that `html(_:anki:noAudio:)` puts in the page, with id="anki-N", so the popup can swap one in place.
    public static func ankiButton(_ state: AnkiButtonState, entry: Int) -> String { buttonHTML(state, entry: entry) }
    public static func html(message: String) -> String { page("<div class=\"msg\">\(escape(message))</div>") }
}
