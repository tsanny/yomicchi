import Foundation

/// Which notes count as duplicates: Yomitan's anki.duplicateScope.
public enum DuplicateScope: String, Codable, CaseIterable, Sendable {
    case collection, deck
    case deckRoot = "deck-root"
}

/// The Anki options. Saved as anki.json next to the dictionary database.
public struct AnkiSettings: Codable, Equatable, Sendable {
    public struct Field: Codable, Equatable, Sendable {
        public var name: String
        /// Text with Yomitan {marker}s.
        public var template: String

        public init(name: String, template: String) {
            self.name = name
            self.template = template
        }
    }

    public var server = "http://127.0.0.1:8765"
    public var apiKey = ""
    public var deck = ""
    public var model = ""
    /// In the note type's field order.
    public var fields: [Field] = []
    public var tags = ["yomiscan"]
    public var duplicateScope = DuplicateScope.collection
    /// Yomitan custom-json audio source URLs with {term} and {reading}.
    public var audioSources: [String] = []
    /// Yomitan's general.compactTags: glossaries drop repeated part-of-speech tags and dictionary names.
    public var compactTags = false

    public init() {}

    /// Keys missing from the file keep their defaults.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AnkiSettings()
        server = try c.decodeIfPresent(String.self, forKey: .server) ?? d.server
        apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? d.apiKey
        deck = try c.decodeIfPresent(String.self, forKey: .deck) ?? d.deck
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? d.model
        fields = try c.decodeIfPresent([Field].self, forKey: .fields) ?? d.fields
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? d.tags
        duplicateScope = try c.decodeIfPresent(DuplicateScope.self, forKey: .duplicateScope) ?? d.duplicateScope
        audioSources = try c.decodeIfPresent([String].self, forKey: .audioSources) ?? d.audioSources
        compactTags = try c.decodeIfPresent(Bool.self, forKey: .compactTags) ?? d.compactTags
    }

    /// ~/Library/Application Support/Yomiscan/anki.json
    public static var defaultURL: URL {
        DictionaryStore.defaultURL.deletingLastPathComponent().appendingPathComponent("anki.json")
    }

    /// A deck, a note type and at least one field with a template: enough to add notes.
    public var isConfigured: Bool {
        !deck.isEmpty && !model.isEmpty && fields.contains { !$0.template.isEmpty }
    }

    /// The defaults when the file does not exist.
    public static func load(from url: URL = defaultURL) throws -> AnkiSettings {
        guard FileManager.default.fileExists(atPath: url.path) else { return AnkiSettings() }
        return try JSONDecoder().decode(AnkiSettings.self, from: Data(contentsOf: url))
    }

    public func save(to url: URL = defaultURL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}

extension AnkiSettings {
    /// Reads a Yomitan settings export (or a bare options object) and takes the current profile's
    /// anki, audio and compactTags options. Handles cardFormats (options v64+) and the older anki.terms.
    public static func importYomitan(_ data: Data) throws -> AnkiSettings {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw YomiError("Not a Yomitan settings file")
        }
        let options = root["options"] as? [String: Any] ?? root
        guard let profiles = options["profiles"] as? [[String: Any]], !profiles.isEmpty else {
            throw YomiError("The Yomitan settings have no profiles")
        }
        let current = options["profileCurrent"] as? Int ?? 0
        let profile = profiles[profiles.indices.contains(current) ? current : 0]["options"] as? [String: Any] ?? [:]
        let anki = profile["anki"] as? [String: Any] ?? [:]

        var settings = AnkiSettings()
        settings.server = anki["server"] as? String ?? settings.server
        settings.apiKey = anki["apiKey"] as? String ?? settings.apiKey
        settings.tags = anki["tags"] as? [String] ?? settings.tags
        settings.duplicateScope = (anki["duplicateScope"] as? String).flatMap(DuplicateScope.init) ?? settings.duplicateScope
        settings.compactTags = (profile["general"] as? [String: Any])?["compactTags"] as? Bool ?? false

        let formats = anki["cardFormats"] as? [[String: Any]]
        let format = formats?.first { ($0["type"] as? String ?? "term") == "term" } ?? anki["terms"] as? [String: Any] ?? [:]
        settings.deck = format["deck"] as? String ?? ""
        settings.model = format["model"] as? String ?? ""
        // Before options v59 a field was a bare string, after it {value, overwriteMode}.
        let fields = (format["fields"] as? [String: Any] ?? [:]).map { name, value in
            Field(name: name, template: value as? String ?? (value as? [String: Any])?["value"] as? String ?? "")
        }
        settings.fields = AnkiMarkers.orderedLikeLapis(fields)

        let audio = profile["audio"] as? [String: Any] ?? [:]
        if let sources = audio["sources"] as? [[String: Any]] {
            settings.audioSources = sources.filter { $0["type"] as? String == "custom-json" }.compactMap { $0["url"] as? String }
        } else if let sources = audio["sources"] as? [String], sources.contains("custom"),
                  audio["customSourceType"] as? String == "json", let url = audio["customSourceUrl"] as? String {
            // Options before v53: one custom source, with {expression} where {term} is now.
            settings.audioSources = [url.replacingOccurrences(of: "{expression}", with: "{term}")]
        }
        return settings
    }
}
