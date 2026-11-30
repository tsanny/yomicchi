import Foundation
import YomiCore

let usage = """
usage: yomi import <zip>... [--db <path>]
       yomi lookup <text> [--db <path>] [--html]
       yomi selftest [--cases <path>] [--db <path>]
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

func lookup(_ text: String, store: DictionaryStore, html: Bool) throws {
    let translator = try Translator(store: store)
    let start = ContinuousClock.now
    let result = try translator.lookup(text)
    let elapsed = ms(since: start)
    if html {
        print(Renderer.html(result))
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

    let rendererFailures = SelfTest.renderer()
    print("renderer sanitizer: \(rendererFailures.isEmpty ? "ok" : "FAIL")")
    for f in rendererFailures { print("  FAIL \(f)") }
    ok = ok && rendererFailures.isEmpty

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

let args = CommandLine.arguments
guard args.count >= 2 else { fail(usage) }
let opts = parse(args.dropFirst(2), options: ["db", "cases"])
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
    case "lookup":
        guard opts.positional.count == 1 else { fail(usage) }
        try lookup(opts.positional[0], store: DictionaryStore(url: dbURL), html: opts.flags.contains("html"))
    case "selftest":
        let cases = opts.values["cases"] ?? packageRoot.appendingPathComponent("Tests/ja-deinflect-cases.json").path
        try selftest(casesPath: cases, dbURL: dbURL)
    default:
        fail(usage)
    }
} catch {
    fail("error: \(error.localizedDescription)")
}
