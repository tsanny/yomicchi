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

func selftest(casesPath: String) throws {
    var ok = true
    let (total, failures) = try SelfTest.deinflectionCases(Data(contentsOf: URL(fileURLWithPath: casesPath)))
    print("deinflection: \(total - failures.count)/\(total) passed, \(failures.count) failed")
    for f in failures.prefix(10) { print("  FAIL \(f)") }
    ok = ok && failures.isEmpty
    if !ok { exit(1) }
}

let args = CommandLine.arguments
guard args.count >= 2 else { fail(usage) }
let opts = parse(args.dropFirst(2), options: ["db", "cases"])

do {
    switch args[1] {
    case "selftest":
        try selftest(casesPath: opts.values["cases"] ?? packageRoot.appendingPathComponent("Tests/ja-deinflect-cases.json").path)
    default:
        fail(usage)
    }
} catch {
    fail("error: \(error.localizedDescription)")
}
