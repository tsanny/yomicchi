import Foundation

extension SelfTest {
    /// The input of tools/yomitan-anki-oracle.mjs for `context`: the entry with its tag bank data, the sentence
    /// tokens our parser found, and one field per marker. Yomitan's own renderer then shows what it would write.
    public static func ankiOracleInput(_ context: NoteContext, markers: [String], translator: Translator) throws -> Data {
        let e = context.entry
        let names = e.termTags + e.definitions.flatMap(\.tags)
        let (dictionaries, meta) = try translator.store.withDB { db in (try fetchDictionaries(db), try fetchTagMeta(db, names)) }
        let ids = Dictionary(dictionaries.map { ($0.value.title, $0.key) }, uniquingKeysWith: min)
        func index(_ title: String) -> Int { ids[title].flatMap { dictionaries[$0]?.index } ?? 0 }
        func tags(_ names: [String], _ dictionary: String) -> [[String: Any]] {
            names.map { name in
                let m = ids[dictionary].flatMap { meta["\($0)\u{0}\(name)"] }
                return ["name": name, "category": m?.category ?? "", "order": m?.order ?? 0]
            }
        }
        let primary = e.definitions.first?.dictionary ?? ""
        let entry: [String: Any] = [
            "term": e.term, "reading": e.reading, "source": e.matchedText, "deinflected": e.term,
            "inflections": e.inflections,
            "termTags": tags(e.termTags, primary),
            "definitions": e.definitions.map { d in
                ["dictionary": d.dictionary, "dictionaryIndex": index(d.dictionary), "tags": tags(d.tags, d.dictionary),
                 "glossary": (try? JSONSerialization.jsonObject(with: Data(d.glossaryJSON.utf8))) ?? [], "score": 0, "sequence": -1] as [String: Any]
            },
            "frequencies": e.frequencies.map { f in
                ["dictionary": f.dictionary, "dictionaryIndex": index(f.dictionary), "value": f.value, "displayValue": f.display,
                 "frequencyMode": f.mode ?? NSNull(), "hasReading": true] as [String: Any]
            },
        ]
        let parse = AnkiMarkers.sentenceTokens(context.cloze.sentence, translator: translator).map { token -> [String: String] in
            guard let h = token.headword else { return ["text": token.text] }
            return ["text": token.text, "term": h.term, "reading": h.reading]
        }
        var media: [String: String] = [:]
        media["audio"] = context.audioFile
        media["screenshot"] = context.screenshotFile
        let input: [String: Any] = [
            "entry": entry,
            "context": ["url": "", "documentTitle": context.documentTitle, "query": context.searchQuery, "fullQuery": context.searchQuery,
                        "sentence": ["text": context.cloze.sentence, "offset": context.cloze.prefix.unicodeScalars.count]],
            "options": ["resultOutputMode": "group", "glossaryLayoutMode": "default", "compactTags": context.compactTags],
            "fields": Dictionary(markers.map { ($0, "{\($0)}") }, uniquingKeysWith: { a, _ in a }),
            "parse": parse,
            "media": media,
        ]
        return try JSONSerialization.data(withJSONObject: input, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    /// Marker, mapping and settings checks that need no dictionary. Returns the failures.
    public static func anki() -> [String] {
        var failures: [String] = []
        func check(_ name: String, _ actual: String, _ expected: String) {
            if actual != expected { failures.append("\(name): got \(actual), want \(expected)") }
        }
        check("kebab oubunsha", AnkiMarkers.kebab("旺文社国語辞典 第十一版"), "旺文社国語辞典-第十一版")
        check("kebab jitendex", AnkiMarkers.kebab("Jitendex.org [2025-03-04]"), "jitendexorg-2025-03-04")
        check("kebab jmdict", AnkiMarkers.kebab("JMdict (English)"), "jmdict-english")

        let entry = TermEntry(term: "有り難う", reading: "ありがとう", matchedText: "有り難う", inflections: [[]],
                              definitions: [Definition(dictionary: "D", tags: ["n"], glossaryJSON: #"["thanks"]"#)],
                              frequencies: [Frequency(dictionary: "F", display: "120㋕", value: 120, mode: "rank-based"),
                                            Frequency(dictionary: "F", display: "900", value: 900, mode: "rank-based"),
                                            Frequency(dictionary: "G", display: "40", value: 40, mode: "rank-based")])
        let context = NoteContext(entry: entry, cloze: Cloze(text: "どうも有り難う。", offset: 3, length: 4), documentTitle: "a=b",
                                  screenshotFile: "s.png", audioFile: "a.mp3")
        func render(_ template: String) -> String { AnkiMarkers.render(template, context) }
        check("furigana", render("{furigana}"), "<ruby>有<rt>あ</rt></ruby>り<ruby>難<rt>がと</rt></ruby>う")
        check("furigana-plain", render("{furigana-plain}"), "有[あ]り 難[がと]う")
        check("cloze", render("{cloze-prefix}<b>{cloze-body}</b>{cloze-suffix}"), "どうも<b>有り難う</b>。")
        check("media", render("{screenshot}{audio}"), "<img src=\"s.png\" />[sound:a.mp3]")
        check("title escaped like handlebars", render("{document-title}"), "a&#x3D;b")
        check("harmonic rank, first value per dictionary", render("{frequency-harmonic-rank}"), "60")
        check("harmonic occurrence of rank-only", render("{frequency-harmonic-occurrence}"), "0")
        check("unknown marker", render("x{nope}y"), "xy")
        check("single glossary", render("{single-glossary-d}"),
              "<div style=\"text-align: left;\" class=\"yomitan-glossary\"><ol><li data-dictionary=\"D\"><i>(n, D)</i> thanks</li></ol></div>")
        check("unsupported", AnkiMarkers.unsupportedMarkers(in: "{expression}{pitch-accent-positions}{single-glossary-jmdict-english}{single-glossary-x}",
                                                            dictionaries: ["JMdict (English)"]).joined(separator: ","),
              "pitch-accent-positions,single-glossary-x")

        let line = Cloze(line: "前の文。彼女は猫を飼っている！次の文", index: 7, length: 1)
        check("sentence cut at 。！？", "\(line.prefix)|\(line.body)|\(line.suffix)", "彼女は|猫|を飼っている！")
        let open = Cloze(line: "文の途中で切れた行", index: 0, length: 1)
        check("sentence to line ends", "\(open.prefix)|\(open.body)|\(open.suffix)", "|文|の途中で切れた行")

        let lapis = AnkiMarkers.defaultFields(for: ["Expression", "MainDefinition", "Sentence", "SentenceFurigana", "IsClickCard", "Picture"],
                                              dictionaries: ["JMdict [2026-11-29]"])
        check("lapis mapping", lapis.map { "\($0.name)=\($0.template)" }.joined(separator: "|"),
              "Expression={expression}|MainDefinition={single-glossary-jmdict-2026-11-29}|Sentence={cloze-prefix}<b>{cloze-body}</b>{cloze-suffix}|SentenceFurigana=|IsClickCard=T|Picture=")
        let generic = AnkiMarkers.defaultFields(for: ["Front", "Back"], dictionaries: [])
        check("generic mapping", generic.map { "\($0.name)=\($0.template)" }.joined(separator: "|"), "Front={expression}|Back=")

        // anki.json before typed sources held only custom JSON URLs.
        let old = try? JSONDecoder().decode(AnkiSettings.self, from: Data(#"{"deck":"D","audioSources":["http://localhost:8770/?term={term}"]}"#.utf8))
        check("old anki.json audio sources", "\(old?.audioSources ?? [])", "\([AudioSource.customJSON("http://localhost:8770/?term={term}")])")
        var saved = AnkiSettings()
        saved.audioSources = [.jpod101, .customJSON("http://x/{term}")]
        let reloaded = (try? JSONEncoder().encode(saved)).flatMap { try? JSONDecoder().decode(AnkiSettings.self, from: $0) }
        check("audio sources round trip", "\(reloaded?.audioSources ?? [])", "\(saved.audioSources)")
        check("jpod101 kanji word", AudioSource.jpod101URL(term: "食べる", reading: "たべる").query ?? "",
              "kanji=%E9%A3%9F%E3%81%B9%E3%82%8B&kana=%E3%81%9F%E3%81%B9%E3%82%8B")
        check("jpod101 kana-only word", AudioSource.jpod101URL(term: "ありがとう", reading: "ありがとう").query ?? "",
              "kana=%E3%81%82%E3%82%8A%E3%81%8C%E3%81%A8%E3%81%86")
        return failures
    }
}
