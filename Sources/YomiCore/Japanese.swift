import Foundation

// Ports of Yomitan's ja/japanese.js, ja/japanese-text-preprocessors.js and CJK-util.js.
enum Japanese {
    private static let ranges: [ClosedRange<UInt32>] = [
        0x3040...0x309f, // hiragana
        0x30a0...0x30ff, // katakana
        0x4e00...0x9fff, 0x3400...0x4dbf, 0x20000...0x2a6df, 0x2a700...0x2b73f, 0x2b740...0x2b81f,
        0x2b820...0x2ceaf, 0x2ceb0...0x2ebef, 0x30000...0x3134f, 0x31350...0x323af, 0x2ebf0...0x2ee5f,
        0x323b0...0x3347f, 0xf900...0xfaff, 0x2f800...0x2fa1f, // CJK ideographs
        0xff66...0xff9f, // halfwidth katakana
        0x30fb...0x30fc, 0xff61...0xff65, // kana punctuation
        0x3000...0x303f, // CJK punctuation
        0xff10...0xff19, 0xff21...0xff3a, 0xff41...0xff5a, // fullwidth alphanumerics
        0xff01...0xff0f, 0xff1a...0xff1f, 0xff3b...0xff3f, 0xff5b...0xff60, 0xffe0...0xffee,
    ]

    static func isJapanese(_ scalar: Unicode.Scalar) -> Bool {
        ranges.contains { $0.contains(scalar.value) }
    }

    /// Yomitan's removeNonJapaneseCharacters: cut at the first non-Japanese code point.
    static func japanesePrefix(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.prefix(while: isJapanese)))
    }

    private static let hiraganaToKatakanaOffset: UInt32 = 0x30a1 - 0x3041
    private static let prolongedSoundMark: Unicode.Scalar = "\u{30fc}"

    static func toKatakana(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for c in text.unicodeScalars {
            if (0x3041...0x3096).contains(c.value), let k = Unicode.Scalar(c.value + hiraganaToKatakanaOffset) {
                out.append(k)
            } else {
                out.append(c)
            }
        }
        return String(out)
    }

    private static let vowelOfKana: [Unicode.Scalar: Unicode.Scalar] = {
        let table: [(Unicode.Scalar, String)] = [
            ("あ", "ぁあかがさざただなはばぱまゃやらゎわヵァアカガサザタダナハバパマャヤラヮワヵヷ"),
            ("い", "ぃいきぎしじちぢにひびぴみりゐィイキギシジチヂニヒビピミリヰヸ"),
            ("う", "ぅうくぐすずっつづぬふぶぷむゅゆるゥウクグスズッツヅヌフブプムュユルヴ"),
            ("え", "ぇえけげせぜてでねへべぺめれゑヶェエケゲセゼテデネヘベペメレヱヶヹ"),
            ("う", "ぉおこごそぞとどのほぼぽもょよろをォオコゴソゾトドノホボポモョヨロヲヺ"), // o-row prolongs with う
        ]
        var map: [Unicode.Scalar: Unicode.Scalar] = [:]
        for (vowel, kana) in table { for k in kana.unicodeScalars { map[k] = vowel } }
        for k in "のノ".unicodeScalars { map[k] = nil } // Yomitan maps these to '', which yields no prolonged kana
        return map
    }()

    /// Katakana to hiragana. A prolonged sound mark becomes the vowel of the kana before it.
    static func toHiragana(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for c in text.unicodeScalars {
            var ch = c
            switch c.value {
            case 0x30f5, 0x30f6: break // small ka/ke stay
            case prolongedSoundMark.value:
                if let last = out.last, let vowel = vowelOfKana[last] { ch = vowel }
            case 0x30a1...0x30f6:
                ch = Unicode.Scalar(c.value - hiraganaToKatakanaOffset) ?? c
            default: break
            }
            out.append(ch)
        }
        return String(out)
    }

    private static func isEmphatic(_ c: Unicode.Scalar) -> Bool {
        c == "\u{3063}" || c == "\u{30c3}" || c == prolongedSoundMark
    }

    /// すっっごーーい → すっごーい (full: false) or すごい (full: true). Leading and trailing runs stay.
    static func collapseEmphatic(_ text: String, full: Bool) -> String {
        let s = Array(text.unicodeScalars)
        var left = 0
        while left < s.count && isEmphatic(s[left]) { left += 1 }
        var right = s.count - 1
        while right >= 0 && isEmphatic(s[right]) { right -= 1 }
        if left > right { return text }
        var out = String.UnicodeScalarView(s[..<left])
        var current: Unicode.Scalar?
        for c in s[left...right] {
            if isEmphatic(c) {
                if current != c {
                    current = c
                    if !full { out.append(c) }
                }
            } else {
                current = nil
                out.append(c)
            }
        }
        out.append(contentsOf: s[(right + 1)...])
        return String(out)
    }

    // ponytail: NFKC stands in for Yomitan's half-width, combining, CJK-compatibility and alphanumeric-width
    // processors. alphabeticToHiragana, normalizeRadicalCharacters and standardizeKanji are not ported.
    static let preprocessors: [(name: String, process: (String) -> [String])] = [
        ("nfkc", { [$0, $0.precomposedStringWithCompatibilityMapping] }),
        ("kana", { [$0, toKatakana($0), toHiragana($0)] }),
        ("emphatic", { [$0, collapseEmphatic($0, full: false), collapseEmphatic($0, full: true)] }),
    ]

    /// Yomitan's _getTextVariants: every combination of preprocessor outputs, in first-seen order, with the
    /// shortest number of processors that changed the text to reach it.
    static func variants(_ text: String) -> [(text: String, chain: Int)] {
        var order = [text]
        var chain = [text: 0]
        for (_, process) in preprocessors {
            var newOrder: [String] = []
            var newChain: [String: Int] = [:]
            for variant in order {
                let length = chain[variant]!
                for processed in process(variant) {
                    let existing = newChain[processed]
                    if existing == nil { newOrder.append(processed) }
                    if processed == variant {
                        if existing == nil { newChain[processed] = length }
                    } else {
                        newChain[processed] = min(existing ?? .max, length + 1)
                    }
                }
            }
            order = newOrder
            chain = newChain
        }
        return order.map { ($0, chain[$0]!) }
    }
}
