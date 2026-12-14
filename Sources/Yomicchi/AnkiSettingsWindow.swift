import AppKit
import SwiftUI
import UniformTypeIdentifiers
import YomiCore

/// The settings being edited, plus what AnkiConnect reported. All AnkiConnect calls run off the main thread.
@MainActor
final class AnkiSettingsModel: ObservableObject {
    @Published var settings: AnkiSettings
    @Published var status = "Not connected"
    @Published var connected = false
    @Published var decks: [String] = []
    @Published var models: [String] = []
    @Published var message = ""
    /// Imported term dictionaries, for single-glossary-<dictionary> markers. The first is the primary one.
    let dictionaries: [String]

    init() {
        settings = loadAnkiSettings()
        dictionaries = (try? DictionaryStore(url: DictionaryStore.defaultURL).dictionaries().filter { $0.termCount > 0 }.map(\.title)) ?? []
    }

    private func background<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async -> Result<T, Error> {
        await Task.detached { Result { try work() } }.value
    }

    /// Reads the version, decks and note types, then puts the fields in the note type's order.
    func connect() {
        let settings = settings
        status = "Connecting…"
        Task {
            switch await background({ () -> (Int, [String], [String]) in
                let anki = try AnkiConnect(settings, timeout: 5)
                return (try anki.version(), try anki.deckNames(), try anki.modelNames())
            }) {
            case .success(let (version, decks, models)):
                status = "Connected to AnkiConnect version \(version)"
                connected = true
                self.decks = decks
                self.models = models
                if !settings.model.isEmpty { loadFields(reset: false) }
            case .failure(let error):
                status = error.localizedDescription
                connected = false
            }
        }
    }

    /// A new note type, or one with no templates yet, gets the default mapping. Otherwise the fields follow the note type, keeping their templates.
    func loadFields(reset: Bool) {
        let settings = settings
        Task {
            let names: [String]
            switch await background({ try AnkiConnect(settings, timeout: 5).modelFieldNames(settings.model) }) {
            case .success(let result): names = result
            case .failure(let error):
                status = "Cannot read the fields of \(settings.model): \(error.localizedDescription)"
                connected = false
                return
            }
            let defaults = AnkiMarkers.defaultFields(for: names, dictionaries: dictionaries)
            if reset || !self.settings.fields.contains(where: { !$0.template.isEmpty }) {
                self.settings.fields = defaults
            } else {
                let old = Dictionary(self.settings.fields.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
                self.settings.fields = names.map { old[$0] ?? AnkiSettings.Field(name: $0, template: "") }
            }
        }
    }

    func pickModel(_ model: String) {
        guard model != settings.model else { return }
        settings.model = model
        loadFields(reset: true)
    }

    func importYomitan() {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.message = "Choose a Yomitan settings export (Settings > Backup > Export Settings)."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            settings = try AnkiSettings.importYomitan(Data(contentsOf: url))
            message = "Imported \(url.lastPathComponent). Check it, then Save."
            connect()
        } catch {
            message = "Import failed: \(error.localizedDescription)"
        }
    }

    func save() {
        do {
            try settings.save(to: ankiSettingsURL)
            message = settings.isConfigured ? "Saved" : "Saved. No Anki buttons until a deck, note type and fields are set."
        } catch {
            message = "Save failed: \(error.localizedDescription)"
        }
    }
}

struct AnkiSettingsView: View {
    @ObservedObject var model: AnkiSettingsModel

    /// The choices plus the current value, so a deck or type Anki did not list still shows.
    private func choices(_ list: [String], _ current: String) -> [String] {
        current.isEmpty || list.contains(current) ? list : [current] + list
    }

    private var tags: Binding<String> {
        Binding(get: { model.settings.tags.joined(separator: " ") },
                set: { model.settings.tags = $0.split(separator: " ").map(String.init) })
    }

    private var audioSources: Binding<String> {
        Binding(get: { model.settings.audioSources.map(\.text).joined(separator: "\n") },
                set: { model.settings.audioSources = $0.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.map(AudioSource.init) })
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("AnkiConnect") {
                    TextField("Server", text: $model.settings.server)
                    SecureField("API key", text: $model.settings.apiKey)
                    HStack {
                        Text(model.status).foregroundStyle(model.connected ? Color.secondary : Color.red).lineLimit(2)
                        Spacer()
                        Button("Connect") { model.connect() }
                    }
                }
                Section("Note") {
                    Picker("Deck", selection: $model.settings.deck) {
                        Text("None").tag("")
                        ForEach(choices(model.decks, model.settings.deck), id: \.self) { Text($0).tag($0) }
                    }
                    Picker("Note type", selection: Binding(get: { model.settings.model }, set: { model.pickModel($0) })) {
                        Text("None").tag("")
                        ForEach(choices(model.models, model.settings.model), id: \.self) { Text($0).tag($0) }
                    }
                    TextField("Tags", text: tags, prompt: Text("Separated by spaces"))
                    Picker("Duplicates", selection: $model.settings.duplicateScope) {
                        Text("Collection").tag(DuplicateScope.collection)
                        Text("Deck").tag(DuplicateScope.deck)
                        Text("Deck root").tag(DuplicateScope.deckRoot)
                    }
                    Picker("When a duplicate is found", selection: $model.settings.duplicateBehavior) {
                        ForEach(DuplicateBehavior.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Toggle("Compact glossary tags", isOn: $model.settings.compactTags)
                }
                Section("Fields") {
                    if model.settings.fields.isEmpty {
                        Text("Connect and choose a note type.").foregroundStyle(.secondary)
                    }
                    ForEach($model.settings.fields, id: \.name) { $field in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                TextField(field.name, text: $field.template)
                                if model.settings.duplicateBehavior == .overwrite {
                                    Picker("Overwrite", selection: $field.overwrite) {
                                        ForEach(OverwriteMode.allCases, id: \.self) { Text($0.label).tag($0) }
                                    }
                                    .labelsHidden().fixedSize()
                                    .help("When ↻ updates a note: Coalesce keeps the old value unless it is empty, Coalesce new takes the new value unless it is empty, Skip keeps the old value, Append and Prepend join both, Overwrite takes the new value.")
                                }
                            }
                            let unsupported = AnkiMarkers.unsupportedMarkers(in: field.template, dictionaries: model.dictionaries)
                            if !unsupported.isEmpty {
                                Text("Renders empty: " + unsupported.map { "{\($0)}" }.joined(separator: " "))
                                    .font(.caption).foregroundStyle(.orange)
                            }
                        }
                    }
                }
                Section("Audio") {
                    TextField("Sources", text: audioSources, prompt: Text("jpod101 when empty. One per line: jpod101, language-pod-101, jisho, or a custom JSON URL with {term} and {reading}"), axis: .vertical)
                        .lineLimit(2...4)
                    Toggle("Also try JapanesePod101, LanguagePod101 and Jisho", isOn: $model.settings.defaultAudioSources)
                }
            }
            .formStyle(.grouped)
            HStack {
                Button("Import Yomitan Settings…") { model.importYomitan() }
                Spacer()
                Text(model.message).foregroundStyle(.secondary)
                Button("Save") { model.save() }.keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(minWidth: 520, minHeight: 560)
    }
}

/// The Anki Settings… window. One at a time.
@MainActor
enum AnkiSettingsWindow {
    private static var window: NSWindow?

    private static func make() -> NSWindow {
        let model = AnkiSettingsModel()
        let window = NSWindow(contentViewController: NSHostingController(rootView: AnkiSettingsView(model: model)))
        window.title = "Anki Settings"
        window.styleMask = [.titled, .closable, .resizable]
        window.setContentSize(NSSize(width: 560, height: 720))
        window.isReleasedWhenClosed = false
        window.center()
        model.connect()
        return window
    }

    /// A closed window is made again, so it shows anki.json as it is now and not stale edits.
    static func show() {
        if let window, SettingsWindows.isOpen(window) { return SettingsWindows.show(window) }
        let window = make()
        self.window = window
        SettingsWindows.show(window)
    }

    /// `--settings-snapshot`: draws the window offscreen after AnkiConnect answers, and writes a PNG.
    static func snapshot(to path: String) {
        let window = make()
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        window.orderBack(nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 2))
        guard let view = window.contentView?.superview, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            print("snapshot failed: no view")
            exit(1)
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]), (try? png.write(to: URL(fileURLWithPath: path))) != nil else {
            print("snapshot failed: cannot write \(path)")
            exit(1)
        }
        print("wrote \(path) (\(rep.pixelsWide)x\(rep.pixelsHigh))")
    }
}

/// Yomitan's names for the choices.
private extension DuplicateBehavior {
    var label: String {
        switch self {
        case .prevent: "Prevent adding"
        case .new: "Allow adding"
        case .overwrite: "Allow overwriting"
        }
    }
}

private extension OverwriteMode {
    var label: String {
        switch self {
        case .coalesce: "Coalesce"
        case .coalesceNew: "Coalesce new"
        case .skip: "Skip"
        case .append: "Append"
        case .prepend: "Prepend"
        case .overwrite: "Overwrite"
        }
    }
}
