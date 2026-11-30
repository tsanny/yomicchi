import Foundation

/// A piece of a word and the kana over it. `reading` is "" when the text needs no furigana.
public struct FuriganaSegment: Equatable, Sendable, Decodable {
    public var text: String
    public var reading: String

    public init(text: String, reading: String) {
        self.text = text
        self.reading = reading
    }
}

// Ports of distributeFurigana and distributeFuriganaInflected from Yomitan's ja/japanese.js.
// JavaScript indexes strings by UTF-16 code unit, so these work on UTF-16 arrays to cut in the same places.
public enum Furigana {
    private typealias Units = [UInt16]

    private static func string<S: Sequence>(_ units: S) -> String where S.Element == UInt16 {
        String(decoding: Array(units), as: UTF16.self)
    }

    private static func units(_ s: String) -> Units { Array(s.utf16) }

    private static func isKana(_ c: Unicode.Scalar) -> Bool { (0x3040...0x30ff).contains(c.value) }

    private struct Group {
        let isKana: Bool
        var text: String
    }

    public static func distribute(_ term: String, _ reading: String) -> [FuriganaSegment] {
        if units(reading) == units(term) { return [FuriganaSegment(text: term, reading: "")] }
        var groups: [Group] = []
        for c in term.unicodeScalars {
            if let last = groups.last, last.isKana == isKana(c) {
                groups[groups.count - 1].text.unicodeScalars.append(c)
            } else {
                groups.append(Group(isKana: isKana(c), text: String(c)))
            }
        }
        return segmentize(units(reading), units(Japanese.toHiragana(reading)), groups[...])
            ?? [FuriganaSegment(text: term, reading: reading)]
    }

    /// nil when the reading does not fit the groups, or fits in more than one way.
    private static func segmentize(_ reading: Units, _ readingNormalized: Units, _ groups: ArraySlice<Group>) -> [FuriganaSegment]? {
        guard let group = groups.first else { return reading.isEmpty ? [] : nil }
        let text = units(group.text)
        let rest = groups.dropFirst()
        if group.isKana {
            guard readingNormalized.starts(with: units(Japanese.toHiragana(group.text))),
                  var segments = segmentize(Array(reading.dropFirst(text.count)), Array(readingNormalized.dropFirst(text.count)), rest)
            else { return nil }
            if reading.starts(with: text) {
                segments.insert(FuriganaSegment(text: group.text, reading: ""), at: 0)
            } else {
                segments.insert(contentsOf: kanaSegments(text, reading), at: 0)
            }
            return segments
        }
        var result: [FuriganaSegment]?
        var i = reading.count
        while i >= text.count {
            if var segments = segmentize(Array(reading.dropFirst(i)), Array(readingNormalized.dropFirst(i)), rest) {
                if result != nil { return nil } // more than one way to split the tail
                segments.insert(FuriganaSegment(text: group.text, reading: string(reading.prefix(i))), at: 0)
                result = segments
            }
            if groups.count == 1 { break } // the last non-kana group takes the whole remaining reading
            i -= 1
        }
        return result
    }

    /// JavaScript's substring: both ends clamped to the length, swapped when reversed.
    private static func substring(_ u: Units, _ a: Int, _ b: Int) -> String {
        let (x, y) = (min(max(a, 0), u.count), min(max(b, 0), u.count))
        return string(u[min(x, y)..<max(x, y)])
    }

    /// A kana group whose reading differs only in script (for example カ read か): runs of equal and unequal units.
    private static func kanaSegments(_ text: Units, _ reading: Units) -> [FuriganaSegment] {
        func same(_ i: Int) -> Bool { i < reading.count && reading[i] == text[i] }
        var segments: [FuriganaSegment] = []
        var start = 0
        var state = same(0)
        for i in 1..<max(text.count, 1) where same(i) != state {
            segments.append(FuriganaSegment(text: substring(text, start, i), reading: state ? "" : substring(reading, start, i)))
            state.toggle()
            start = i
        }
        segments.append(FuriganaSegment(text: substring(text, start, text.count), reading: state ? "" : substring(reading, start, text.count)))
        return segments
    }

    /// Furigana for `source`, an inflected form of `term`: the shared stem gets the reading, the rest none.
    public static func distributeInflected(_ term: String, _ reading: String, _ source: String) -> [FuriganaSegment] {
        let sourceUnits = units(source)
        let sourceNormalized = units(Japanese.toHiragana(source))
        var mainText = units(term)
        var readingUnits = units(reading)
        var stemLength = commonPrefixLength(units(Japanese.toHiragana(term)), sourceNormalized)
        // The source can come from the reading instead of the term.
        let readingStemLength = commonPrefixLength(units(Japanese.toHiragana(reading)), sourceNormalized)
        if readingStemLength > 0 && readingStemLength >= stemLength {
            mainText = readingUnits
            stemLength = readingStemLength
            readingUnits = Array(sourceUnits.prefix(stemLength)) + readingUnits.dropFirst(stemLength)
        }

        var segments: [FuriganaSegment] = []
        if stemLength > 0 {
            mainText = Array(sourceUnits.prefix(stemLength)) + mainText.dropFirst(stemLength)
            var consumed = 0
            for segment in distribute(string(mainText), string(readingUnits)) {
                let start = consumed
                consumed += segment.text.utf16.count
                if consumed < stemLength {
                    segments.append(segment)
                } else if consumed == stemLength {
                    segments.append(segment)
                    break
                } else {
                    if start < stemLength { segments.append(FuriganaSegment(text: string(mainText[start..<stemLength]), reading: "")) }
                    break
                }
            }
        }
        if stemLength < sourceUnits.count {
            let remainder = string(sourceUnits.dropFirst(stemLength))
            if let last = segments.last, last.reading.isEmpty {
                segments[segments.count - 1].text += remainder
            } else {
                segments.append(FuriganaSegment(text: remainder, reading: ""))
            }
        }
        return segments
    }

    /// Yomitan's getStemLength: shared prefix in UTF-16 units, never ending inside a surrogate pair.
    private static func commonPrefixLength(_ a: Units, _ b: Units) -> Int {
        let minLength = min(a.count, b.count)
        var i = 0
        while i < minLength {
            let width = UTF16.isLeadSurrogate(a[i]) && i + 1 < a.count ? 2 : 1
            guard a[i..<min(i + width, a.count)].elementsEqual(b[i..<min(i + width, b.count)]) else { break }
            if i + width > minLength { break }
            i += width
        }
        return i
    }
}

extension SelfTest {
    private struct FuriganaCases: Decodable {
        struct Plain: Decodable { let term: String; let reading: String; let expected: [FuriganaSegment] }
        struct Inflected: Decodable { let term: String; let reading: String; let source: String; let expected: [FuriganaSegment] }
        let distributeFurigana: [Plain]
        let distributeFuriganaInflected: [Inflected]
    }

    /// Runs the cases exported from Yomitan's test/japanese-util.test.js by tools/export-furigana-cases.mjs.
    public static func furiganaCases(_ json: Data) throws -> (total: Int, failures: [String]) {
        let cases = try JSONDecoder().decode(FuriganaCases.self, from: json)
        func show(_ s: [FuriganaSegment]) -> String { s.map { "\($0.text)[\($0.reading)]" }.joined(separator: " ") }
        var failures: [String] = []
        for c in cases.distributeFurigana {
            let actual = Furigana.distribute(c.term, c.reading)
            if actual != c.expected { failures.append("distribute(\(c.term), \(c.reading)) = \(show(actual)), want \(show(c.expected))") }
        }
        for c in cases.distributeFuriganaInflected {
            let actual = Furigana.distributeInflected(c.term, c.reading, c.source)
            if actual != c.expected { failures.append("distributeInflected(\(c.term), \(c.reading), \(c.source)) = \(show(actual)), want \(show(c.expected))") }
        }
        return (cases.distributeFurigana.count + cases.distributeFuriganaInflected.count, failures)
    }
}
