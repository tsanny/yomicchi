import Foundation

/// One result of deinflecting a text: the candidate dictionary form, the conditions it must satisfy,
/// and the transforms that led to it.
struct Deinflection {
    struct Frame {
        let transform: Int
        let rule: Int
        let text: String
    }

    var text: String
    var conditions: UInt32
    /// Innermost transform first, as in Yomitan's _extendTrace.
    var frames: [Frame]
}

/// Port of Yomitan's LanguageTransformer (ext/js/language/language-transformer.js).
/// JS measures suffixes in UTF-16 units and this port in Characters; they agree for kana and kanji.
final class LanguageTransformer: Sendable {
    private struct Rule {
        let wholeWord: Bool
        let inflected: String
        let inflectedCount: Int
        let deinflected: String
        let conditionsIn: UInt32
        let conditionsOut: UInt32
        let transform: Int
        let index: Int
    }

    private struct Descriptor: Decodable {
        struct Condition: Decodable {
            let isDictionaryForm: Bool
            let subConditions: [String]?
        }
        struct RuleData: Decodable {
            let type: String
            let inflected: String
            let deinflected: String
            let conditionsIn: [String]
            let conditionsOut: [String]
        }
        struct Transform: Decodable {
            let id: String
            let name: String
            let rules: [RuleData]
        }
        let conditions: [String: Condition]
        let transforms: [Transform]
    }

    static let japanese = Result { try LanguageTransformer(json: jaTransformsJSON) }

    /// Transform id and user-facing name, in rule order.
    let transforms: [(id: String, name: String)]
    private let conditionFlags: [String: UInt32]
    private let partOfSpeechFlags: [String: UInt32]
    /// Rules bucketed by the last Character of `inflected`, each bucket in (transform, rule) order.
    private let rulesByLastCharacter: [Character: [Rule]]

    init(json: String) throws {
        let descriptor = try JSONDecoder().decode(Descriptor.self, from: Data(json.utf8))
        conditionFlags = try Self.conditionFlagsMap(descriptor.conditions)
        partOfSpeechFlags = conditionFlags.filter { descriptor.conditions[$0.key]!.isDictionaryForm }
        transforms = descriptor.transforms.map { ($0.id, $0.name) }
        var buckets: [Character: [Rule]] = [:]
        for (t, transform) in descriptor.transforms.enumerated() {
            for (r, rule) in transform.rules.enumerated() {
                guard let flagsIn = Self.strictFlags(conditionFlags, rule.conditionsIn),
                      let flagsOut = Self.strictFlags(conditionFlags, rule.conditionsOut),
                      let last = rule.inflected.last,
                      rule.type == "suffix" || rule.type == "wholeWord"
                else { throw YomiError("invalid rule \(transform.id)[\(r)]") }
                buckets[last, default: []].append(Rule(
                    wholeWord: rule.type == "wholeWord", inflected: rule.inflected,
                    inflectedCount: rule.inflected.count, deinflected: rule.deinflected,
                    conditionsIn: flagsIn, conditionsOut: flagsOut, transform: t, index: r))
            }
        }
        rulesByLastCharacter = buckets
    }

    /// Leaf conditions get one bit each; a condition with subConditions is the union of theirs.
    private static func conditionFlagsMap(_ conditions: [String: Descriptor.Condition]) throws -> [String: UInt32] {
        var flags: [String: UInt32] = [:]
        var nextBit = 0
        var targets = Array(conditions)
        while !targets.isEmpty {
            var next: [(key: String, value: Descriptor.Condition)] = []
            for target in targets {
                if let sub = target.value.subConditions {
                    guard let union = strictFlags(flags, sub) else { next.append(target); continue }
                    flags[target.key] = union
                } else {
                    guard nextBit < 32 else { throw YomiError("more than 32 leaf conditions") }
                    flags[target.key] = 1 << nextBit
                    nextBit += 1
                }
            }
            guard next.count < targets.count else { throw YomiError("cycle in subConditions") }
            targets = next
        }
        return flags
    }

    private static func strictFlags(_ map: [String: UInt32], _ names: [String]) -> UInt32? {
        var flags: UInt32 = 0
        for name in names {
            guard let f = map[name] else { return nil }
            flags |= f
        }
        return flags
    }

    static func conditionsMatch(_ current: UInt32, _ next: UInt32) -> Bool {
        current == 0 || current & next != 0
    }

    func flags(conditionType: String) -> UInt32 { conditionFlags[conditionType] ?? 0 }

    /// Flags of a dictionary entry's space-separated `rules`, counting only isDictionaryForm conditions.
    func flags(partsOfSpeech rules: String) -> UInt32 {
        rules.split(separator: " ").reduce(0) { $0 | (partOfSpeechFlags[String($1)] ?? 0) }
    }

    func trace(_ d: Deinflection) -> [String] { d.frames.map { transforms[$0.transform].id } }

    /// Breadth-first over results, like Yomitan's transform(): the source itself first, then every rule
    /// whose conditions and suffix match, skipping a (transform, rule, text) already in the trace.
    func transform(_ source: String) -> [Deinflection] {
        var results = [Deinflection(text: source, conditions: 0, frames: [])]
        var i = 0
        while i < results.count {
            let current = results[i]
            i += 1
            guard let last = current.text.last, let rules = rulesByLastCharacter[last] else { continue }
            for rule in rules {
                guard Self.conditionsMatch(current.conditions, rule.conditionsIn) else { continue }
                let matches = rule.wholeWord ? current.text == rule.inflected : current.text.hasSuffix(rule.inflected)
                guard matches else { continue }
                let isCycle = current.frames.contains {
                    $0.transform == rule.transform && $0.rule == rule.index && $0.text == current.text
                }
                if isCycle { continue }
                let text = rule.wholeWord ? rule.deinflected : current.text.dropLast(rule.inflectedCount) + rule.deinflected
                let frame = Deinflection.Frame(transform: rule.transform, rule: rule.index, text: current.text)
                results.append(Deinflection(text: text, conditions: rule.conditionsOut, frames: [frame] + current.frames))
            }
        }
        return results
    }
}

struct YomiError: LocalizedError, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
    var errorDescription: String? { description }
}

/// Checks the engine against golden data. Used by `yomi selftest`.
public enum SelfTest {
    private struct Case: Decodable {
        let valid: Bool
        let term: String
        let source: String
        let rule: String?
        let reasons: [String]?
    }

    /// Runs Yomitan's deinflection cases ([{valid, term, source, rule, reasons}]) with the semantics of
    /// hasTermReasons in test/fixtures/language-transformer-test.js.
    public static func deinflectionCases(_ json: Data) throws -> (total: Int, failures: [String]) {
        let transformer = try LanguageTransformer.japanese.get()
        let cases = try JSONDecoder().decode([Case].self, from: json)
        var failures: [String] = []
        for c in cases {
            let has = transformer.transform(c.source).contains { d in
                guard d.text == c.term else { return false }
                if let rule = c.rule, !LanguageTransformer.conditionsMatch(d.conditions, transformer.flags(conditionType: rule)) {
                    return false
                }
                if let reasons = c.reasons, transformer.trace(d) != reasons { return false }
                return true
            }
            if has != c.valid {
                failures.append("\(c.source) \(c.valid ? "lacks" : "has") \(c.term) rule=\(c.rule ?? "nil") reasons=\(c.reasons ?? [])")
            }
        }
        return (cases.count, failures)
    }
}
