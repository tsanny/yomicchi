import Foundation
import YomiCore

let usage = """
usage: yomi import <zip>... [--db <path>]
       yomi lookup <text> [--db <path>] [--html [--anki add,adding,added,error:message,...]]
       yomi dictionaries [move <title> <position, 1 is first> | delete <title> | download <\(RecommendedDictionary.all.map(\.name).joined(separator: "|"))>] [--db <path>]
       yomi selftest [--cases <path>] [--db <path>]
       yomi anki-render <sentence> --offset <n> [--title <t>] [--compact] [--oracle-input <path>] [--db <path>]
       yomi anki-import <yomitan-settings.json>
       yomi anki-defaults --server <url> --deck <deck> --model <note type> [--db <path>]
       yomi audio <term> [--reading <kana>] [--anki-settings <anki.json>] [--out <file> | --store]
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

/// Splits arguments into positionals, `--key value` options and bare flags.
func parse(_ args: ArraySlice<String>, options: Set<String>) -> (positional: [String], values: [String: String], flags: Set<String>) {
    var positional: [String] = [], values: [String: String] = [:], flags: Set<String> = []
    var it = args.makeIterator()
    while let arg = it.next() {
        if arg.hasPrefix("--") {
            let key = String(arg.dropFirst(2))
            if options.contains(key) {
                guard let value = it.next() else { fail("missing value for \(arg)") }
                values[key] = value
            } else {
                flags.insert(key)
            }
        } else {
            positional.append(arg)
        }
    }
    return (positional, values, flags)
}

let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

func ms(since start: ContinuousClock.Instant) -> Double {
    let d = ContinuousClock.now - start
    return Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
}

func headline(_ e: TermEntry) -> String {
    let chains = e.inflections.filter { !$0.isEmpty }.map { $0.joined(separator: " « ") }
    return "\(e.term) [\(e.reading)]" + (chains.isEmpty ? "" : " « " + chains.joined(separator: " / ")) + " | matched: \(e.matchedText)"
}

func lookup(_ text: String, store: DictionaryStore, html: Bool, anki: String? = nil) throws {
    let translator = try Translator(store: store)
    let start = ContinuousClock.now
    let result = try translator.lookup(text)
    let elapsed = ms(since: start)
    if html {
        // Anki button states to preview, one per entry: add, adding, added, added-again, added-overwrite or error:<message>.
        let states = anki.map { $0.split(separator: ",").map { s -> AnkiButtonState in
            switch s {
            case "add": .add
            case "adding": .adding
            case "added": .added(noteIDs: [])
            case "added-again": .added(noteIDs: [], duplicate: .new)
            case "added-overwrite": .added(noteIDs: [], duplicate: .overwrite)
            default: .error(String(s.drop { $0 != ":" }.dropFirst()))
            }
        } }
        print(Renderer.html(result, anki: states))
        return
    }
    for e in result.entries {
        print(headline(e))
        for line in e.definitions.flatMap(Renderer.plainText).prefix(2) { print("    \(line)") }
        if !e.frequencies.isEmpty {
            print("    freq: " + e.frequencies.map { "\($0.dictionary) \($0.display)" }.joined(separator: ", "))
        }
    }
    print("\(result.entries.count) entries, matchLength \(result.matchLength), lookup \(String(format: "%.2f", elapsed)) ms")
}

let expectedTopTerms = [
    ("彼女は", "彼女"), ("食べてしまった", "食べる"), ("食べさせられなかった", "食べる"), ("行かなきゃ", "行く"),
    // すっごーい has its own JMdict row (a ⟶凄い redirect) that outranks any collapsed variant, as in Yomitan.
    // おいしーい has none, so only collapseEmphaticSequences reaches 美味しい.
    ("ｶﾀｶﾅ", "カタカナ"), ("おいしーい", "美味しい"), ("読みやすかった", "読みやすい"),
]

func selftest(casesPath: String, dbURL: URL) throws {
    var ok = true
    let (total, failures) = try SelfTest.deinflectionCases(Data(contentsOf: URL(fileURLWithPath: casesPath)))
    print("deinflection: \(total - failures.count)/\(total) passed, \(failures.count) failed")
    for f in failures.prefix(10) { print("  FAIL \(f)") }
    ok = ok && failures.isEmpty

    let furigana = try SelfTest.furiganaCases(Data(contentsOf: packageRoot.appendingPathComponent("Tests/ja-furigana-cases.json")))
    print("furigana: \(furigana.total - furigana.failures.count)/\(furigana.total) passed, \(furigana.failures.count) failed")
    for f in furigana.failures.prefix(10) { print("  FAIL \(f)") }
    ok = ok && furigana.failures.isEmpty

    let ankiFailures = SelfTest.anki()
    print("anki markers: \(ankiFailures.isEmpty ? "ok" : "FAIL")")
    for f in ankiFailures { print("  FAIL \(f)") }
    ok = ok && ankiFailures.isEmpty

    for (file, deck, fields) in [("yomitan-settings-v73.json", "Japanese::Vocabulary::Mining Deck", 22), ("yomitan-settings-legacy.json", "Mining", 3)] {
        let url = packageRoot.appendingPathComponent("Tests/\(file)")
        guard FileManager.default.fileExists(atPath: url.path) else { continue }
        let settings = try AnkiSettings.importYomitan(Data(contentsOf: url))
        let pass = settings.deck == deck && settings.fields.count == fields
            && settings.audioSources == [.jpod101, .customJSON("http://localhost:8770/?term={term}&reading={reading}")]
        print("yomitan import \(file): \(pass ? "ok" : "FAIL \(settings)")")
        ok = ok && pass
    }

    let rendererFailures = SelfTest.renderer()
    print("renderer sanitizer: \(rendererFailures.isEmpty ? "ok" : "FAIL")")
    for f in rendererFailures { print("  FAIL \(f)") }
    ok = ok && rendererFailures.isEmpty

    let cssFailures = SelfTest.dictionaryCSS()
    print("dictionary styles: \(cssFailures.isEmpty ? "ok" : "FAIL")")
    for f in cssFailures { print("  FAIL \(f)") }
    ok = ok && cssFailures.isEmpty

    let storeFailures = SelfTest.dictionaryStore()
    print("dictionary order and delete: \(storeFailures.isEmpty ? "ok" : "FAIL")")
    for f in storeFailures { print("  FAIL \(f)") }
    ok = ok && storeFailures.isEmpty

    let store = try DictionaryStore(url: dbURL)
    if try store.dictionaries().contains(where: { $0.title.hasPrefix("JMdict") }) {
        let translator = try Translator(store: store)
        var passed = 0
        for (text, expected) in expectedTopTerms {
            let top = try translator.lookup(text).entries.first
            let pass = top?.term == expected
            if pass { passed += 1 }
            print("  \(pass ? "ok  " : "FAIL") \(text) → \(top.map(headline) ?? "no entries") (want \(expected))")
        }
        print("lookups: \(passed)/\(expectedTopTerms.count) passed")
        ok = ok && passed == expectedTopTerms.count
    } else {
        print("lookups: skipped, no JMdict in \(dbURL.path)")
    }
    if !ok { exit(1) }
}

/// Renders every supported marker for the top entry at `offset` in `sentence`, as JSON, with fixed media names.
/// `oracleInput` also writes the same note as input for tools/yomitan-anki-oracle.mjs.
func ankiRender(_ sentence: String, offset: Int, title: String, compact: Bool, oracleInput: String?, store: DictionaryStore) throws {
    let translator = try Translator(store: store)
    let query = String(sentence.dropFirst(offset))
    guard let entry = try translator.lookup(query).entries.first else { fail("no entry for \(query)") }
    let context = NoteContext(entry: entry, cloze: Cloze(text: sentence, offset: offset, length: entry.matchedText.count),
                              documentTitle: title, searchQuery: query, screenshotFile: "yomicchi_screenshot_x.png",
                              audioFile: "yomicchi_audio_x.mp3", compactTags: compact, translator: translator)
    let dictionaries = try store.dictionaries().filter { $0.termCount > 0 }.map(\.title)
    let markers = AnkiMarkers.table.keys.sorted() + dictionaries.map { "single-glossary-\(AnkiMarkers.kebab($0))" }
    var fields: [String: String] = [:]
    for marker in markers { fields[marker] = AnkiMarkers.render("{\(marker)}", context) }
    if let oracleInput {
        try SelfTest.ankiOracleInput(context, markers: markers, translator: translator).write(to: URL(fileURLWithPath: oracleInput))
    }
    let json = try JSONSerialization.data(withJSONObject: fields, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    print(String(decoding: json, as: UTF8.self))
}

let args = CommandLine.arguments
guard args.count >= 2 else { fail(usage) }
let opts = parse(args.dropFirst(2), options: ["db", "cases", "offset", "title", "oracle-input", "server", "deck", "model", "anki",
                                              "reading", "anki-settings", "out"])
let dbURL = opts.values["db"].map { URL(fileURLWithPath: $0) } ?? DictionaryStore.defaultURL

do {
    switch args[1] {
    case "import":
        guard !opts.positional.isEmpty else { fail(usage) }
        let store = try DictionaryStore(url: dbURL)
        for path in opts.positional {
            let start = ContinuousClock.now
            let info = try store.importDictionary(zip: URL(fileURLWithPath: path))
            print("\(info.title): \(info.termCount) terms in \(String(format: "%.2f", ms(since: start) / 1000))s")
        }
    case "dictionaries":
        let store = try DictionaryStore(url: dbURL)
        let p = opts.positional
        switch (p.first, p.count) {
        case (nil, _): break
        case ("move", 3):
            guard let position = Int(p[2]) else { fail(usage) }
            try store.moveDictionary(title: p[1], to: position - 1)
        case ("delete", 2):
            try store.deleteDictionary(title: p[1])
        case ("download", 2):
            guard let dictionary = RecommendedDictionary.all.first(where: { $0.name.lowercased().hasPrefix(p[1].lowercased()) }) else { fail(usage) }
            let start = ContinuousClock.now
            var shown = ""
            let info = try store.download(dictionary) { step, _ in
                if step != shown { FileHandle.standardError.write(Data("\(step) \(dictionary.url.lastPathComponent)\n".utf8)) }
                shown = step
            }
            print("\(info.title): \(info.termCount) terms in \(String(format: "%.2f", ms(since: start) / 1000))s")
        default:
            fail(usage)
        }
        for (i, d) in try store.dictionaries().enumerated() { print("\(i + 1). \(d.title) (\(d.revision), \(d.termCount) terms)") }
    case "lookup":
        guard opts.positional.count == 1 else { fail(usage) }
        try lookup(opts.positional[0], store: DictionaryStore(url: dbURL), html: opts.flags.contains("html"), anki: opts.values["anki"])
    case "anki-render":
        guard opts.positional.count == 1, let offset = opts.values["offset"].flatMap(Int.init) else { fail(usage) }
        try ankiRender(opts.positional[0], offset: offset, title: opts.values["title"] ?? "", compact: opts.flags.contains("compact"),
                       oracleInput: opts.values["oracle-input"], store: DictionaryStore(url: dbURL))
    case "anki-defaults":
        guard let server = opts.values["server"], let deck = opts.values["deck"], let model = opts.values["model"] else { fail(usage) }
        var settings = AnkiSettings()
        settings.server = server
        settings.deck = deck
        settings.model = model
        let dictionaries = try DictionaryStore(url: dbURL).dictionaries().filter { $0.termCount > 0 }.map(\.title)
        settings.fields = AnkiMarkers.defaultFields(for: try AnkiConnect(settings).modelFieldNames(model), dictionaries: dictionaries)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        print(String(decoding: try encoder.encode(settings), as: UTF8.self))
    case "anki-import":
        guard opts.positional.count == 1 else { fail(usage) }
        let settings = try AnkiSettings.importYomitan(Data(contentsOf: URL(fileURLWithPath: opts.positional[0])))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        print(String(decoding: try encoder.encode(settings), as: UTF8.self))
    case "audio":
        // The sources of anki.json (read only). The reading defaults to the term, as for a kana-only word.
        // --store sends the audio to that file's AnkiConnect, the way ＋ does for {audio}.
        guard opts.positional.count == 1 else { fail(usage) }
        let term = opts.positional[0], reading = opts.values["reading"] ?? term
        let settings = try AnkiSettings.load(from: opts.values["anki-settings"].map { URL(fileURLWithPath: $0) } ?? AnkiSettings.defaultURL)
        if opts.flags.contains("store") {
            let name = try AnkiConnect(settings, timeout: 5).storeAudio(term: term, reading: reading, sources: settings.audioSourcesToTry)
            print(name.map { "stored \($0) in Anki at \(settings.server)" } ?? "no audio")
        } else if let clip = AudioSource.firstClip(term: term, reading: reading, sources: settings.audioSourcesToTry) {
            print("\(clip.source.text): \(clip.url.absoluteString), \(clip.data.count) bytes, .\(clip.fileExtension)")
            if let out = opts.values["out"] { try clip.data.write(to: URL(fileURLWithPath: out)) }
        } else {
            print("no audio")
        }
    case "selftest":
        let cases = opts.values["cases"] ?? packageRoot.appendingPathComponent("Tests/ja-deinflect-cases.json").path
        try selftest(casesPath: cases, dbURL: dbURL)
    default:
        fail(usage)
    }
} catch {
    fail("error: \(error.localizedDescription)")
}
