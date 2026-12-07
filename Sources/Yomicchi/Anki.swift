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

private func pngData(_ image: CGImage) -> Data? {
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
        settings.note(context(entry, query: query, scan: scan, translator: nil), firstFieldOnly: true).duplicateQuery
    }

    /// One state per entry, or nil when Anki is not set up or does not answer within the 1 s timeout.
    static func states(_ result: LookupResult, query: String, scan: ScanContext?, settings: AnkiSettings) -> [AnkiButtonState]? {
        guard settings.isConfigured, !result.entries.isEmpty, let anki = try? AnkiConnect(settings) else { return nil }
        let notes = result.entries.map { settings.note(context($0, query: query, scan: scan, translator: nil), firstFieldOnly: true) }
        return try? anki.canAddNotes(notes)
    }

    /// Adds `entry` as a note. Media is fetched only when a template uses it. Returns the note id.
    static func add(_ entry: TermEntry, query: String, scan: ScanContext?, settings: AnkiSettings, translator: Translator?) throws -> Int {
        let anki = try AnkiConnect(settings, timeout: 5)
        var note = context(entry, query: query, scan: scan, translator: translator)
        if settings.usesScreenshot, let image = scan?.image, let png = pngData(image) {
            note.screenshotFile = try anki.storeMediaFile(filename: AnkiConnect.mediaFileName("screenshot", bytes: png, ext: "png"), data: png)
        }
        if settings.usesAudio {
            // Like Yomitan, a note without audio beats no note when a source fails.
            do {
                note.audioFile = try anki.storeAudio(term: entry.term, reading: entry.reading, sources: settings.audioSourcesToTry)
            } catch {
                NSLog("Yomicchi: audio failed: %@", error.localizedDescription)
            }
        }
        return try anki.addNote(settings.note(note))
    }

    /// Opens the entry's existing notes in Anki's browser.
    static func view(_ entry: TermEntry, query: String, scan: ScanContext?, settings: AnkiSettings) throws {
        let anki = try AnkiConnect(settings)
        let query = noteKey(entry, query: query, scan: scan, settings: settings)
        let ids = try anki.findNotes(query)
        try anki.guiBrowse(ids.isEmpty ? query : "nid:" + ids.map(String.init).joined(separator: ","))
    }
}
