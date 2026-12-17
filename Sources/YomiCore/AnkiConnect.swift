import Foundation

/// An error from AnkiConnect or from reaching it, with AnkiConnect's own message.
public struct AnkiConnectError: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// A note ready for addNote or canAddNotes.
public struct AnkiNote: Sendable {
    public var deck: String
    public var model: String
    /// In field order. The first one is the one Anki checks for duplicates.
    public var fields: [(name: String, value: String)]
    public var tags: [String]
    public var duplicateScope: DuplicateScope

    /// AnkiConnect's note object, with the duplicate scope Yomitan sends.
    func json(allowDuplicate: Bool) -> [String: Any] {
        let root = deck.components(separatedBy: "::").first ?? deck
        return [
            "deckName": deck, "modelName": model, "tags": tags,
            "fields": Dictionary(fields.map { ($0.name, $0.value) }, uniquingKeysWith: { a, _ in a }),
            "options": [
                "allowDuplicate": allowDuplicate,
                "duplicateScope": duplicateScope == .collection ? "collection" : "deck",
                "duplicateScopeOptions": [
                    "deckName": duplicateScope == .deckRoot ? root : NSNull(),
                    "checkChildren": duplicateScope == .deckRoot,
                    "checkAllModels": false,
                ] as [String: Any],
            ] as [String: Any],
        ]
    }

    /// Yomitan's duplicate search: the deck scope and the first field, in this note type only, as canAddNotes checks.
    public var duplicateQuery: String {
        func quoted(_ s: String) -> String { s.replacingOccurrences(of: "\"", with: "") }
        var query = "\"note:\(quoted(model))\" "
        switch duplicateScope {
        case .collection: break
        case .deck: query += "\"deck:\(quoted(deck))\" "
        case .deckRoot: query += "\"deck:\(quoted(deck.components(separatedBy: "::").first ?? deck))\" "
        }
        guard let first = fields.first else { return query }
        return query + "\"\(first.name.lowercased()):\(quoted(first.value))\""
    }
}

extension AnkiSettings {
    /// The note for `context`. `firstFieldOnly` renders just the duplicate-check field, as Yomitan does for canAddNotes.
    public func note(_ context: NoteContext, firstFieldOnly: Bool = false) -> AnkiNote {
        var context = context
        context.compactTags = compactTags
        let fields = firstFieldOnly ? Array(self.fields.prefix(1)) : self.fields
        return AnkiNote(deck: deck, model: model, fields: fields.map { ($0.name, AnkiMarkers.render($0.template, context)) },
                        tags: tags, duplicateScope: duplicateScope)
    }

    public var screenshotFields: Set<String> {
        Set(fields.filter { AnkiMarkers.markers(in: $0.template).contains("screenshot") }.map(\.name))
    }
    public var usesAudio: Bool { fields.contains { AnkiMarkers.markers(in: $0.template).contains("audio") } }
}

/// A note in Anki, as notesInfo gives it.
public struct AnkiNoteInfo: Sendable {
    public let id: Int
    public let fields: [String: String]

    /// The values of the {screenshot} fields `names`. Throws when the note lacks one, as after a change of note type.
    public func screenshotValues(_ names: Set<String>) throws -> [String: String] {
        let values = fields.filter { names.contains($0.key) }
        guard !values.isEmpty, values.count == names.count else {
            throw AnkiConnectError("Check the {screenshot} fields in Anki Settings.")
        }
        return values
    }
}

/// Final so the URLSession callback can fill it from another thread while the caller waits.
private final class ResponseBox: @unchecked Sendable {
    var data: Data?
    var mimeType: String?
    var error: Error?
}

/// Synchronous HTTP with a timeout. For background threads only: it blocks until the reply or the timeout.
func httpRequest(_ request: URLRequest) throws -> (data: Data, mimeType: String?) {
    let box = ResponseBox()
    let done = DispatchSemaphore(value: 0)
    URLSession.shared.dataTask(with: request) { data, response, error in
        if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
            box.error = AnkiConnectError("HTTP \(status) from \(request.url?.host ?? "server")")
        } else {
            box.data = data
            box.mimeType = response?.mimeType
            box.error = error
        }
        done.signal()
    }.resume()
    done.wait()
    if let error = box.error { throw error }
    return (box.data ?? Data(), box.mimeType)
}

/// AnkiConnect (protocol version 6). Each call blocks for at most `timeout` seconds, so call it off the main thread.
public struct AnkiConnect: Sendable {
    public let server: URL
    public let apiKey: String
    public let timeout: TimeInterval

    public init(server: String, apiKey: String = "", timeout: TimeInterval = 1) throws {
        guard let url = URL(string: server), let scheme = url.scheme, ["http", "https"].contains(scheme), url.host != nil else {
            throw AnkiConnectError("Not an AnkiConnect address: \(server)")
        }
        self.server = url
        self.apiKey = apiKey
        self.timeout = timeout
    }

    public init(_ settings: AnkiSettings, timeout: TimeInterval = 1) throws {
        try self.init(server: settings.server, apiKey: settings.apiKey, timeout: timeout)
    }

    /// POSTs {action, version: 6, params, key?} and returns `result`. A non-null `error` throws with its message.
    func call(_ action: String, _ params: [String: Any] = [:], timeout: TimeInterval? = nil) throws -> Any {
        var body: [String: Any] = ["action": action, "version": 6, "params": params]
        if !apiKey.isEmpty { body["key"] = apiKey }
        var request = URLRequest(url: server, timeoutInterval: timeout ?? self.timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data: Data
        do {
            data = try httpRequest(request).data
        } catch let error as AnkiConnectError {
            throw error
        } catch {
            throw AnkiConnectError("Cannot reach AnkiConnect at \(server.absoluteString): \(error.localizedDescription)")
        }
        guard let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any], reply.keys.contains("result") else {
            throw AnkiConnectError("AnkiConnect sent an unexpected reply to \(action)")
        }
        if let error = reply["error"], !(error is NSNull) { throw AnkiConnectError("\(error)") }
        return reply["result"] ?? NSNull()
    }

    private func call<T>(_ action: String, _ params: [String: Any] = [:], as: T.Type, timeout: TimeInterval? = nil) throws -> T {
        guard let result = try call(action, params, timeout: timeout) as? T else {
            throw AnkiConnectError("AnkiConnect sent an unexpected result for \(action)")
        }
        return result
    }

    public func version() throws -> Int { try call("version", as: Int.self) }
    public func deckNames() throws -> [String] { try call("deckNames", as: [String].self) }
    public func modelNames() throws -> [String] { try call("modelNames", as: [String].self) }
    public func modelFieldNames(_ model: String) throws -> [String] { try call("modelFieldNames", ["modelName": model], as: [String].self) }
    public func findNotes(_ query: String) throws -> [Int] { try call("findNotes", ["query": query], as: [Int].self) }
    /// Anki can take seconds to open its browser on a large collection.
    public func guiBrowse(_ query: String) throws { _ = try call("guiBrowse", ["query": query], timeout: max(timeout, 10)) }

    /// The new note's id. Unless `allowDuplicate`, a duplicate is refused with AnkiConnect's "duplicate" error.
    public func addNote(_ note: AnkiNote, allowDuplicate: Bool = false) throws -> Int {
        try call("addNote", ["note": note.json(allowDuplicate: allowDuplicate)], as: Int.self, timeout: max(timeout, 5))
    }

    /// One button state per note: .add, .added for a duplicate (ids are found when the user opens it), or .error.
    public func canAddNotes(_ notes: [AnkiNote]) throws -> [AnkiButtonState] {
        let params: [String: Any] = ["notes": notes.map { $0.json(allowDuplicate: false) }]
        let added = AnkiButtonState.added(noteIDs: [])
        do {
            let results = try call("canAddNotesWithErrorDetail", params, as: [[String: Any]].self)
            return results.map { r in
                if r["canAdd"] as? Bool == true { return .add }
                let error = r["error"] as? String ?? "Cannot add"
                return error.contains("duplicate") ? added : .error(error)
            }
        } catch let error as AnkiConnectError where error.message.contains("unsupported action") {
            // AnkiConnect before 2023: no reason given, so false is taken as a duplicate.
            return try call("canAddNotes", params, as: [Bool].self).map { $0 ? .add : added }
        }
    }

    /// The first note in Anki that `note` duplicates, as Yomitan's overwrite picks it.
    public func duplicateNote(of note: AnkiNote) throws -> AnkiNoteInfo {
        guard let id = try findNotes(note.duplicateQuery).first else { throw AnkiConnectError("The note is no longer in Anki") }
        return try noteInfo(id: id)
    }

    public func noteInfo(id: Int) throws -> AnkiNoteInfo {
        guard let info = try call("notesInfo", ["notes": [id]], as: [[String: Any]].self).first,
              let fields = info["fields"] as? [String: [String: Any]]
        else { throw AnkiConnectError("AnkiConnect sent an unexpected result for notesInfo") }
        return AnkiNoteInfo(id: id, fields: fields.compactMapValues { $0["value"] as? String })
    }

    /// AnkiConnect can report success but change nothing while the note is open in Anki's browser, so read it back.
    public func updateNoteFields(of note: AnkiNoteInfo, to fields: [String: String]) throws {
        let params: [String: Any] = ["note": ["id": note.id, "fields": fields] as [String: Any]]
        _ = try call("updateNoteFields", params, timeout: max(timeout, 5))
        // Anki skips a field that the note does not have.
        let changes = fields.contains { note.fields[$0.key, default: $0.value] != $0.value }
        guard try !changes || noteInfo(id: note.id).fields != note.fields else {
            throw AnkiConnectError("Anki did not save the change. Close the note in Anki's browser and try again.")
        }
    }

    /// Stores `data` in Anki's media folder. Returns the stored file name.
    public func storeMediaFile(filename: String, data: Data) throws -> String {
        try call("storeMediaFile", ["filename": filename, "data": data.base64EncodedString()], as: String.self, timeout: max(timeout, 5))
    }

    public func storeScreenshot(_ png: Data) throws -> String {
        try storeMediaFile(filename: Self.mediaFileName("screenshot", bytes: png, ext: "png"), data: png)
    }

    /// Stores the word's audio from `sources` (see AudioSource.firstClip). nil when no source has audio.
    public func storeAudio(term: String, reading: String, sources: [AudioSource]) throws -> String? {
        guard let clip = AudioSource.firstClip(term: term, reading: reading, sources: sources) else { return nil }
        return try storeMediaFile(filename: AnkiConnect.mediaFileName("audio", bytes: clip.data, ext: clip.fileExtension), data: clip.data)
    }

    /// yomicchi_<kind>_<hash>.<ext>: the same content gets the same name, so Anki keeps one copy.
    public static func mediaFileName(_ kind: String, bytes: Data, ext: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325 // FNV-1a
        for byte in bytes { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return "yomicchi_\(kind)_\(String(hash, radix: 16)).\(ext)"
    }
}
