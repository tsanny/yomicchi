import AppKit
import ImageIO
import UniformTypeIdentifiers
import YomiCore

/// anki.json, or the file after `--anki-settings` (for runs against a mock AnkiConnect).
let ankiSettingsURL: URL = CommandLine.arguments.firstIndex(of: "--anki-settings")
    .flatMap { CommandLine.arguments.indices.contains($0 + 1) ? URL(fileURLWithPath: CommandLine.arguments[$0 + 1]) : nil }
    ?? AnkiSettings.defaultURL

/// The saved settings, or the defaults (no buttons) when the file is missing or unreadable.
func loadAnkiSettings() -> AnkiSettings { (try? AnkiSettings.load(from: ankiSettingsURL)) ?? AnkiSettings() }

/// The scan behind a popup. A note's sentence, screenshot and document title come from it.
struct ScanContext: @unchecked Sendable { // CGImage is immutable
    let line: String
    /// Character index of the hit in `line`.
    let index: Int
    /// The captured region the line was read from.
    let image: CGImage?
    let documentTitle: String
}

/// A window on screen, as CGWindowListCopyWindowInfo gives it.
struct ScreenWindow {
    let pid: pid_t
    let owner: String
    let title: String

    /// The title, or the app's name when the window has none.
    var documentTitle: String { title.isEmpty ? owner : title }
    var bundleID: String? { NSRunningApplication(processIdentifier: pid)?.bundleIdentifier }
}

/// The front-most normal window under `p` (CG global) that is not Yomicchi's.
func frontWindow(at p: CGPoint) -> ScreenWindow? {
    let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
    for w in windows where w[kCGWindowLayer as String] as? Int == 0 {
        guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
              let bounds = w[kCGWindowBounds as String], let rect = CGRect(dictionaryRepresentation: bounds as! CFDictionary),
              rect.contains(p) else { continue }
        return ScreenWindow(pid: pid, owner: w[kCGWindowOwnerName as String] as? String ?? "", title: w[kCGWindowName as String] as? String ?? "")
    }
    return nil
}

func pngData(_ image: CGImage) -> Data? {
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(destination, image, nil)
    return CGImageDestinationFinalize(destination) ? data as Data : nil
}

/// The Anki side of a popup. Every call blocks on AnkiConnect, so run it off the main thread.
enum Mining {
    /// A popup reached through a lookup link has no scan: its sentence is the query and it has no screenshot.
    static func context(_ entry: TermEntry, query: String, scan: ScanContext?, translator: Translator?) -> NoteContext {
        let length = entry.matchedText.count
        let cloze = scan.map { Cloze(line: $0.line, index: $0.index, length: length) } ?? Cloze(text: query, offset: 0, length: length)
        return NoteContext(entry: entry, cloze: cloze, documentTitle: scan?.documentTitle ?? "", searchQuery: query, translator: translator)
    }

    /// The note's identity: the deck scope and first field that Anki's duplicate check uses.
    static func noteKey(_ entry: TermEntry, query: String, scan: ScanContext?, settings: AnkiSettings) -> String {
        keyNote(entry, query: query, scan: scan, settings: settings).duplicateQuery
    }

    /// The first field only: what Anki's duplicate check compares.
    private static func keyNote(_ entry: TermEntry, query: String, scan: ScanContext?, settings: AnkiSettings) -> AnkiNote {
        settings.note(context(entry, query: query, scan: scan, translator: nil), firstFieldOnly: true)
    }

    /// One state per entry, or nil when Anki is not set up or does not answer within the 1 s timeout.
    static func states(_ result: LookupResult, query: String, scan: ScanContext?, settings: AnkiSettings) -> [AnkiButtonState]? {
        guard settings.isConfigured, !result.entries.isEmpty, let anki = try? AnkiConnect(settings) else { return nil }
        let notes = result.entries.map { keyNote($0, query: query, scan: scan, settings: settings) }
        return try? anki.canAddNotes(notes).map {
            guard case .added(let ids, _, _) = $0 else { return $0 }
            return .added(noteIDs: ids, duplicate: settings.duplicateBehavior)
        }
    }

    /// Writes `entry` the way its button asks: `.prevent` is a plain ＋, which still lets Anki refuse a note added since
    /// the popup opened. `.new` is ＋ beside ✓ and adds a duplicate, `.overwrite` is ↻. Returns the note's id.
    static func write(_ duplicate: DuplicateBehavior, _ entry: TermEntry, query: String, scan: ScanContext?, settings: AnkiSettings,
                      translator: Translator?) throws -> Int {
        let anki = try AnkiConnect(settings, timeout: 5)
        switch duplicate {
        case .prevent, .new:
            return try anki.addNote(note(entry, query: query, scan: scan, settings: settings, translator: translator, anki: anki),
                                    allowDuplicate: duplicate == .new)
        case .overwrite:
            return try overwrite(entry, query: query, scan: scan, settings: settings, translator: translator, anki: anki)
        }
    }

    /// Merges `entry` into the first note it duplicates, as Yomitan's overwrite does. Returns that note's id.
    private static func overwrite(_ entry: TermEntry, query: String, scan: ScanContext?, settings: AnkiSettings, translator: Translator?,
                                  anki: AnkiConnect) throws -> Int {
        // Found before the media is stored, so a missing note leaves no files in Anki.
        let key = noteKey(entry, query: query, scan: scan, settings: settings)
        let existing = try anki.existingNote(matching: key)
        let note = try note(entry, query: query, scan: scan, settings: settings, translator: translator, anki: anki)
        try anki.updateNoteFields(id: existing.id, fields: settings.overwrittenFields(note, existing: existing.fields))
        return existing.id
    }

    /// The full note. Media is stored only when a template uses it.
    private static func note(_ entry: TermEntry, query: String, scan: ScanContext?, settings: AnkiSettings, translator: Translator?,
                             anki: AnkiConnect) throws -> AnkiNote {
        var note = context(entry, query: query, scan: scan, translator: translator)
        if !settings.screenshotFields.isEmpty, let image = scan?.image, let png = pngData(image) {
            note.screenshotFile = try anki.storeScreenshot(png)
        }
        if settings.usesAudio {
            // Like Yomitan, a note without audio beats no note when a source fails.
            do {
                note.audioFile = try anki.storeAudio(term: entry.term, reading: entry.reading, sources: settings.audioSourcesToTry)
            } catch {
                NSLog("Yomicchi: audio failed: %@", error.localizedDescription)
            }
        }
        return settings.note(note)
    }

    /// Adds `png` to the {screenshot} fields of note `id`, or of the first note that `key` finds.
    static func attachScreenshot(_ png: Data, id: Int?, key: String, settings: AnkiSettings) throws {
        let anki = try AnkiConnect(settings, timeout: 5)
        let note = try anki.existingNote(id: id, matching: key)
        var file = ""
        let fields = try note.appendingScreenshot(to: settings.screenshotFields) {
            file = try anki.storeScreenshot(png)
            return file
        }
        try anki.updateNoteFields(id: note.id, fields: fields)
        // AnkiConnect can report success but change nothing while the note is open in Anki's browser.
        let saved = try anki.existingNote(id: note.id, matching: key)
        guard fields.keys.allSatisfy({ saved.fields[$0]?.contains(file) == true }) else {
            throw AnkiConnectError("Anki did not save the screenshot. Close the note in Anki's browser and try again.")
        }
    }

    /// Opens the entry's existing notes in Anki's browser.
    static func view(_ entry: TermEntry, query: String, scan: ScanContext?, settings: AnkiSettings) throws {
        let anki = try AnkiConnect(settings)
        let query = noteKey(entry, query: query, scan: scan, settings: settings)
        let ids = try anki.findNotes(query)
        try anki.guiBrowse(ids.isEmpty ? query : "nid:" + ids.map(String.init).joined(separator: ","))
    }
}
