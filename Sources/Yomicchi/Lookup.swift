import YomiCore

let noDictionaryMessage = "No dictionary yet. Click the よ icon in the menu bar, choose Dictionaries…, and click Download next to JMdict."

/// Owns the one Translator. The actor serializes lookups from scans and from popup links.
actor Lookup {
    private var translator: Translator?

    /// Drops the Translator so the next lookup rebuilds it, for example after an import.
    func reset() { translator = nil }

    /// nil when no dictionary is imported.
    func lookup(_ text: String) throws -> LookupResult? {
        if translator == nil {
            let store = try DictionaryStore(url: DictionaryStore.defaultURL)
            guard try !store.dictionaries().isEmpty else { return nil }
            translator = try Translator(store: store)
        }
        return try translator?.lookup(text)
    }

    /// The Translator of the last lookup, for sentence furigana in notes. Safe to use from other threads.
    func currentTranslator() -> Translator? { translator }
}
