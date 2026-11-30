import Foundation

// Public contract of YomiCore. The Yomiscan app and the yomi CLI use only these names.
// Bodies are stubs until the core is implemented; signatures change only by agreement.

/// One imported dictionary.
public struct DictionaryInfo: Sendable, Equatable {
    public var title: String
    public var revision: String
    public var termCount: Int
}

/// A glossary entry from one dictionary for one headword.
public struct Definition: Sendable {
    public var dictionary: String
    public var tags: [String]
    /// Raw Yomitan glossary array (JSON text): strings, {type:"text"}, {type:"structured-content"}, {type:"image"}.
    public var glossaryJSON: String
}

public struct Frequency: Sendable {
    public var dictionary: String
    public var display: String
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
}

public struct LookupResult: Sendable {
    public var entries: [TermEntry]
    /// Number of Characters of the scanned text consumed by the best entry (0 when nothing matched).
    public var matchLength: Int
}

/// SQLite-backed store of imported Yomitan dictionaries.
public final class DictionaryStore: @unchecked Sendable {
    /// ~/Library/Application Support/Yomiscan/dictionaries.sqlite
    public static var defaultURL: URL { fatalError("unimplemented") }

    public init(url: URL) throws { fatalError("unimplemented") }

    public func dictionaries() throws -> [DictionaryInfo] { fatalError("unimplemented") }

    /// Imports a Yomitan dictionary zip. Re-importing the same title replaces it. `progress` gets 0...1.
    @discardableResult
    public func importDictionary(zip: URL, progress: (Double) -> Void = { _ in }) throws -> DictionaryInfo { fatalError("unimplemented") }
}

/// Yomitan-style term lookup: substrings longest first, text variants, deinflection, part-of-speech filter, sort, group.
public final class Translator: @unchecked Sendable {
    public init(store: DictionaryStore) throws { fatalError("unimplemented") }

    /// `text` is the scanned text starting at the character under the cursor.
    public func lookup(_ text: String) throws -> LookupResult { fatalError("unimplemented") }
}

/// Turns lookup results into a self-contained HTML page for the popup. No JavaScript.
public enum Renderer {
    public static func html(_ result: LookupResult) -> String { fatalError("unimplemented") }
    public static func html(message: String) -> String { fatalError("unimplemented") }
}
