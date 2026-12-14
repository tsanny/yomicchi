import Foundation

/// Which notes count as duplicates: Yomitan's anki.duplicateScope.
public enum DuplicateScope: String, Codable, CaseIterable, Sendable {
    case collection, deck
    case deckRoot = "deck-root"
}

/// What the popup offers for a word already in Anki: Yomitan's anki.duplicateBehavior.
public enum DuplicateBehavior: String, Codable, CaseIterable, Sendable {
    case prevent
    /// Adds another note.
    case new
    /// Updates the first note found, field by field with each field's OverwriteMode.
    case overwrite
}

/// How an overwrite merges a field: Yomitan's anki field overwriteMode.
public enum OverwriteMode: String, Codable, CaseIterable, Sendable {
    case coalesce, coalesceNew = "coalesce-new", skip, append, prepend, overwrite

    public func merge(existing: String, new: String) -> String {
        switch self {
        case .coalesce: existing.isEmpty ? new : existing
        case .coalesceNew: new.isEmpty ? existing : new
        case .skip: existing
        case .append: existing + new
        case .prepend: new + existing
        case .overwrite: new
        }
    }
}

/// The Anki options. Saved as anki.json next to the dictionary database.
public struct AnkiSettings: Codable, Equatable, Sendable {
    public struct Field: Codable, Equatable, Sendable {
        public var name: String
        /// Text with Yomitan {marker}s.
        public var template: String
        public var overwrite: OverwriteMode

        public init(name: String, template: String, overwrite: OverwriteMode = .coalesce) {
            self.name = name
            self.template = template
            self.overwrite = overwrite
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(name: try c.decode(String.self, forKey: .name), template: try c.decode(String.self, forKey: .template),
                      overwrite: try c.decodeIfPresent(OverwriteMode.self, forKey: .overwrite) ?? .coalesce)
        }
    }

    public var server = "http://127.0.0.1:8765"
    public var apiKey = ""
    public var deck = ""
    public var model = ""
    /// In the note type's field order.
    public var fields: [Field] = []
    public var tags = ["yomicchi"]
    public var duplicateScope = DuplicateScope.collection
    public var duplicateBehavior = DuplicateBehavior.new
    /// Tried in order for the popup's 🔊 and for {audio}. Empty means jpod101.
    public var audioSources: [AudioSource] = []
    /// Yomitan's audio.enableDefaultAudioSources: after audioSources, also try the defaults it lacks.
    public var defaultAudioSources = true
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
        duplicateBehavior = try c.decodeIfPresent(DuplicateBehavior.self, forKey: .duplicateBehavior) ?? d.duplicateBehavior
        audioSources = try c.decodeIfPresent([AudioSource].self, forKey: .audioSources) ?? d.audioSources
        defaultAudioSources = try c.decodeIfPresent(Bool.self, forKey: .defaultAudioSources) ?? d.defaultAudioSources
        compactTags = try c.decodeIfPresent(Bool.self, forKey: .compactTags) ?? d.compactTags
    }

    /// ~/Library/Application Support/Yomicchi/anki.json
    public static var defaultURL: URL {
        DictionaryStore.defaultURL.deletingLastPathComponent().appendingPathComponent("anki.json")
    }

    /// The sources the popup and {audio} try: audioSources, then the defaults it lacks when defaultAudioSources is on.
    public var audioSourcesToTry: [AudioSource] {
        let sources = audioSources.isEmpty ? [.jpod101] : audioSources
        return sources + (defaultAudioSources ? AudioSource.defaults.filter { !sources.contains($0) } : [])
    }

    /// Yomitan's _getOverwrittenNote: each field of `note` merged into the note in Anki by the field's overwrite mode.
    public func overwrittenFields(_ note: AnkiNote, existing: [String: String]) -> [String: String] {
        let modes = Dictionary(fields.map { ($0.name, $0.overwrite) }, uniquingKeysWith: { a, _ in a })
        return Dictionary(note.fields.map { name, value in
            (name, (modes[name] ?? .coalesce).merge(existing: existing[name] ?? "", new: value))
        }, uniquingKeysWith: { a, _ in a })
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
        settings.duplicateBehavior = (anki["duplicateBehavior"] as? String).flatMap(DuplicateBehavior.init) ?? settings.duplicateBehavior
        settings.compactTags = (profile["general"] as? [String: Any])?["compactTags"] as? Bool ?? false

        let formats = anki["cardFormats"] as? [[String: Any]]
        let format = formats?.first { ($0["type"] as? String ?? "term") == "term" } ?? anki["terms"] as? [String: Any] ?? [:]
        settings.deck = format["deck"] as? String ?? ""
        settings.model = format["model"] as? String ?? ""
        // Before options v59 a field was a bare string, after it {value, overwriteMode}.
        let fields = (format["fields"] as? [String: Any] ?? [:]).map { name, value in
            let field = value as? [String: Any]
            return Field(name: name, template: value as? String ?? field?["value"] as? String ?? "",
                         overwrite: (field?["overwriteMode"] as? String).flatMap(OverwriteMode.init) ?? .coalesce)
        }
        settings.fields = AnkiMarkers.orderedLikeLapis(fields)

        let audio = profile["audio"] as? [String: Any] ?? [:]
        // Options before v70 have no enableDefaultAudioSources, and Yomitan turns it on for them.
        settings.defaultAudioSources = audio["enableDefaultAudioSources"] as? Bool ?? true
        // Sources Yomicchi does not have, such as text-to-speech, are left out.
        let builtIn = { (type: String) in AudioSource.defaults.first { $0.text == type } }
        if let sources = audio["sources"] as? [[String: Any]] {
            settings.audioSources = sources.compactMap { source in
                let type = source["type"] as? String ?? ""
                return type == "custom-json" ? (source["url"] as? String).map(AudioSource.customJSON) : builtIn(type)
            }
        } else if let sources = audio["sources"] as? [String] {
            // Options before v12: type names, and one custom source with {expression} where {term} is now.
            let custom = audio["customSourceType"] as? String == "json" ? audio["customSourceUrl"] as? String : nil
            settings.audioSources = sources.compactMap { type in
                type == "custom" ? custom.map { .customJSON($0.replacingOccurrences(of: "{expression}", with: "{term}")) } : builtIn(type)
            }
        }
        return settings
    }
}
