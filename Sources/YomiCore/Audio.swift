import CryptoKit
import Foundation
import UniformTypeIdentifiers

/// Where word audio comes from: Yomitan's audio sources, tried in order.
public enum AudioSource: Codable, Equatable, Sendable {
    /// JapanesePod101's audiomp3.php, Yomitan's default source.
    case jpod101
    /// JapanesePod101's dictionary search.
    case languagePod101
    /// Jisho's search page.
    case jisho
    /// A URL with {term} and {reading} that answers with Yomitan's audioSourceList JSON.
    case customJSON(String)

    /// Yomitan's default sources for Japanese, in its order.
    public static let defaults: [AudioSource] = [.jpod101, .languagePod101, .jisho]

    /// A Yomitan type name ("jpod101", "language-pod-101", "jisho"), or else a custom JSON URL.
    /// anki.json and the settings window use this text, so the plain URLs of older anki.json files still load.
    public init(_ text: String) { self = Self.defaults.first { $0.text == text.lowercased() } ?? .customJSON(text) }

    public var text: String {
        switch self {
        case .jpod101: "jpod101"
        case .languagePod101: "language-pod-101"
        case .jisho: "jisho"
        case .customJSON(let url): url
        }
    }

    public init(from decoder: Decoder) throws { self.init(try decoder.singleValueContainer().decode(String.self)) }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(text)
    }
}

/// Word audio and the source it came from.
public struct AudioClip: Sendable {
    public let source: AudioSource
    public let url: URL
    public let data: Data
    /// mp3, ogg and so on, for the media file name.
    public let fileExtension: String
}

private let unreserved = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
private func encoded(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: unreserved) ?? s }

/// XPath for an element with this class, like CSS .name.
private func hasClass(_ name: String) -> String { "contains(concat(' ', normalize-space(@class), ' '), ' \(name) ')" }
private func first(_ xpath: String, in node: XMLNode) -> XMLNode? { (try? node.nodes(forXPath: xpath))?.first }

/// SHA-256 of the clip jpod101 sends for a word it has no audio for.
private let jpod101NoAudio = "ae6398b5a27bc8c0a771df6c907ade794be15518174773c58c7c7ddd17098906"

extension AudioSource {
    /// The first real audio for the word from `sources`, tried in order (see AnkiSettings.audioSourcesToTry).
    /// nil when no source has audio. Blocks on the network, so call it off the main thread.
    public static func firstClip(term: String, reading: String, sources: [AudioSource], timeout: TimeInterval = 5) -> AudioClip? {
        for source in sources {
            for url in source.audioURLs(term: term, reading: reading, timeout: timeout) {
                if let clip = source.clip(url, timeout: timeout) { return clip }
            }
        }
        return nil
    }

    /// Yomitan's rule: a kana-only word sends only its kana.
    static func jpod101URL(term: String, reading: String) -> URL {
        let kanaOnly = term == reading && !term.isEmpty && term.unicodeScalars.allSatisfy { (0x3040...0x30ff).contains($0.value) }
        let params = [("kanji", kanaOnly ? "" : term), ("kana", reading)].filter { !$0.1.isEmpty }
        let query = params.map { "\($0.0)=\(encoded($0.1))" }.joined(separator: "&")
        return URL(string: "https://assets.languagepod101.com/dictionary/japanese/audiomp3.php?\(query)")!
    }

    /// Yomitan's LanguagePod101 rule: the first audio of each result row. When the reading differs from the term, the row's kana must match it.
    static func languagePod101URLs(_ html: Data, term: String, reading: String, base: URL) -> [URL] {
        let rows = (try? XMLDocument(data: html, options: .documentTidyXML).nodes(forXPath: "//*[\(hasClass("dc-result-row"))]")) ?? []
        var urls: [URL] = []
        for row in rows {
            let kana = first("(.//*[\(hasClass("dc-vocab_kana"))])[1]", in: row)?.stringValue ?? ""
            guard let src = first("(((.//audio)[1]//source)[1])/@src", in: row)?.stringValue,
                  !kana.isEmpty, reading == term || reading == kana,
                  let url = URL(string: src, relativeTo: base)?.absoluteURL, !urls.contains(url) else { continue }
            urls.append(url)
        }
        return urls
    }

    /// Yomitan's Jisho rule: the first source of the element with id audio_{term}:{reading}.
    static func jishoURLs(_ html: Data, term: String, reading: String, base: URL) -> [URL] {
        let id = "audio_\(term):\(reading)"
        guard let elements = try? XMLDocument(data: html, options: .documentTidyXML).nodes(forXPath: "//*[@id]"),
              let audio = elements.first(where: { ($0 as? XMLElement)?.attribute(forName: "id")?.stringValue == id }),
              let src = first("((.//source)[1])/@src", in: audio)?.stringValue,
              let url = URL(string: src, relativeTo: base)?.absoluteURL else { return [] }
        return [url]
    }

    /// The audio URLs to try. A custom JSON source is asked for its list, resolved against its own URL.
    private func audioURLs(term: String, reading: String, timeout: TimeInterval) -> [URL] {
        switch self {
        case .jpod101:
            return [Self.jpod101URL(term: term, reading: reading)]
        case .languagePod101:
            let url = URL(string: "https://www.japanesepod101.com/learningcenter/reference/dictionary_post")!
            let form = "post=dictionary_reference&match_type=exact&search_query=\(encoded(term))&vulgar=true"
            guard let response = try? fetch(url, form: form, timeout: timeout) else { return [] }
            return Self.languagePod101URLs(response.data, term: term, reading: reading, base: url)
        case .jisho:
            let url = URL(string: "https://jisho.org/search/\(encoded(term))")!
            guard let response = try? fetch(url, timeout: timeout) else { return [] }
            return Self.jishoURLs(response.data, term: term, reading: reading, base: url)
        case .customJSON(let template):
            let filled = template.replacingOccurrences(of: "{term}", with: encoded(term)).replacingOccurrences(of: "{reading}", with: encoded(reading))
            guard let source = URL(string: filled), let response = try? fetch(source, timeout: timeout),
                  let list = try? JSONSerialization.jsonObject(with: response.data) as? [String: Any],
                  list["type"] as? String == "audioSourceList", let items = list["audioSources"] as? [[String: Any]]
            else { return [] }
            return items.compactMap { ($0["url"] as? String).flatMap { URL(string: $0, relativeTo: source)?.absoluteURL } }
        }
    }

    /// nil when the download fails, is empty, or is jpod101's no-audio clip.
    private func clip(_ url: URL, timeout: TimeInterval) -> AudioClip? {
        guard let response = try? fetch(url, timeout: timeout), !response.data.isEmpty else { return nil }
        if self == .jpod101, SHA256.hash(data: response.data).map({ String(format: "%02x", $0) }).joined() == jpod101NoAudio { return nil }
        // The extension follows the content type, as in Yomitan, then the URL. mp3 when neither is audio.
        let type = [response.mimeType.flatMap { UTType(mimeType: $0) }, UTType(filenameExtension: url.pathExtension)]
            .compactMap { $0 }.first { $0.conforms(to: .audio) }
        return AudioClip(source: self, url: url, data: response.data, fileExtension: type?.preferredFilenameExtension ?? "mp3")
    }

    /// A GET, or a form POST. Sends no cookies: an audio request carries only the word.
    private func fetch(_ url: URL, form: String? = nil, timeout: TimeInterval) throws -> (data: Data, mimeType: String?) {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpShouldHandleCookies = false
        if let form {
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(form.utf8)
        }
        return try httpRequest(request)
    }
}
