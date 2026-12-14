import AppKit
import SwiftUI
import UniformTypeIdentifiers
import YomiCore

/// "529,001 terms", or what a dictionary without terms holds.
private func contents(_ info: DictionaryInfo) -> String {
    info.termCount > 0 ? "\(info.termCount.formatted()) terms" : "No terms (frequency or pitch data)"
}

/// The imported dictionaries and the job that changes them. One job at a time, off the main thread.
@MainActor
final class DictionariesModel: ObservableObject {
    @Published var dictionaries: [DictionaryInfo] = []
    /// What the running job is doing, such as "Importing 1/2: 45%". nil when no job runs.
    @Published var job: String?
    @Published var problem: String?
    private let store: DictionaryStore?
    private let lookup: Lookup

    init(lookup: Lookup) {
        self.lookup = lookup
        do {
            store = try DictionaryStore(url: DictionaryStore.defaultURL)
        } catch {
            store = nil
            problem = error.localizedDescription
        }
        reload()
    }

    func reload() {
        guard let store else { return }
        do {
            dictionaries = try store.dictionaries()
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Runs `work` off the main thread with `status` shown, then reloads the list and resets lookups.
    /// `work` gets a function that changes the status, callable from any thread.
    private func run(_ status: String, _ work: @escaping (DictionaryStore, _ update: @escaping (String) -> Void) throws -> Void) {
        guard job == nil, let store else { return }
        job = status
        DispatchQueue.global(qos: .userInitiated).async {
            let failure: Error?
            do {
                try work(store) { status in DispatchQueue.main.async { if self.job != nil { self.job = status } } }
                failure = nil
            } catch {
                failure = error
            }
            DispatchQueue.main.async { self.finish(failure) }
        }
    }

    private func finish(_ failure: Error?) {
        job = nil
        reload()
        Task { await lookup.reset() }
        guard let failure else { return }
        NSApp.activate()
        NSAlert(error: failure).runModal()
    }

    func move(_ info: DictionaryInfo, to position: Int) {
        run("Moving \(info.title)…") { store, _ in try store.moveDictionary(title: info.title, to: position) }
    }

    func hideStylesHint(_ info: DictionaryInfo) {
        run("Hiding the hint…") { store, _ in try store.markHasNoStyles(title: info.title) }
    }

    func delete(_ info: DictionaryInfo) {
        let alert = NSAlert()
        alert.messageText = "Delete “\(info.title)”?"
        let removed = info.termCount > 0 ? "its \(info.termCount.formatted()) terms" : "its frequency or pitch data"
        alert.informativeText = "This removes \(removed) from Yomicchi. You can download or import it again later."
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        run("Deleting \(info.title)…") { store, _ in try store.deleteDictionary(title: info.title) }
    }

    func importFiles() {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        panel.allowsMultipleSelection = true
        panel.message = "Choose one or more Yomitan dictionary zip files."
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        run("Importing…") { store, update in
            for (n, url) in urls.enumerated() {
                var shown = -1
                try store.importDictionary(zip: url) { progress in
                    let percent = Int(progress * 100)
                    guard percent != shown else { return }
                    shown = percent
                    update("Importing \(n + 1)/\(urls.count): \(percent)%")
                }
            }
        }
    }

    func download(_ dictionary: RecommendedDictionary) {
        run("Downloading \(dictionary.label)…") { store, update in
            var shown = ""
            try store.download(dictionary) { step, progress in
                let status = "\(step) \(dictionary.label): \(Int(progress * 100))%"
                guard status != shown else { return }
                shown = status
                update(status)
            }
        }
    }
}

struct DictionariesView: View {
    @ObservedObject var model: DictionariesModel

    private var busy: Bool { model.job != nil }

    var body: some View {
        let titles = model.dictionaries.map(\.title)
        VStack(spacing: 0) {
            Form {
                Section {
                    if let problem = model.problem {
                        Text(problem).foregroundStyle(.red)
                    } else if model.dictionaries.isEmpty {
                        Text("No dictionaries yet. Download JMdict below, or import a Yomitan dictionary zip.").foregroundStyle(.secondary)
                    }
                    ForEach(Array(model.dictionaries.enumerated()), id: \.element.title) { i, info in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(i + 1). \(info.title)")
                                Text(contents(info)).font(.caption).foregroundStyle(.secondary)
                                if info.importedWithoutStyles {
                                    HStack(spacing: 6) {
                                        Text("Import it again to show its own styles, if it has any.").foregroundStyle(.orange)
                                        Button("Hide") { model.hideStylesHint(info) }
                                            .buttonStyle(.link).disabled(busy)
                                            .help("It has no styles. Stop showing this.")
                                            .accessibilityLabel("Hide the styles hint for \(info.title)")
                                    }
                                    .font(.caption)
                                }
                            }
                            Spacer()
                            Button { model.move(info, to: i - 1) } label: { Image(systemName: "chevron.up") }
                                .buttonStyle(.borderless).disabled(busy || i == 0)
                                .help("Move up").accessibilityLabel("Move \(info.title) up")
                            Button { model.move(info, to: i + 1) } label: { Image(systemName: "chevron.down") }
                                .buttonStyle(.borderless).disabled(busy || i == model.dictionaries.count - 1)
                                .help("Move down").accessibilityLabel("Move \(info.title) down")
                            Button("Delete…") { model.delete(info) }.disabled(busy)
                        }
                    }
                } header: {
                    Text("Your dictionaries")
                } footer: {
                    Text("As in Yomitan, the popup shows definitions and frequencies from a higher dictionary first.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Recommended") {
                    ForEach(RecommendedDictionary.all) { dictionary in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(dictionary.label)
                                Text(dictionary.summary).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if dictionary.installedTitle(in: titles) != nil {
                                Label("Installed", systemImage: "checkmark").foregroundStyle(.secondary)
                            } else {
                                Button("Download") { model.download(dictionary) }.disabled(busy)
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Button("Import…") { model.importFiles() }.disabled(busy)
                Spacer()
                if let job = model.job {
                    ProgressView().controlSize(.small)
                    Text(job).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .padding(12)
        }
        .frame(minWidth: 520, minHeight: 520)
    }
}

/// The Dictionaries… window. One at a time. It stays alive when closed, so a running job keeps its progress.
@MainActor
enum DictionariesWindow {
    private static var window: NSWindow?
    private static var model: DictionariesModel?

    static func show(lookup: Lookup) {
        if let model {
            model.reload()
        } else {
            let model = DictionariesModel(lookup: lookup)
            let window = NSWindow(contentViewController: NSHostingController(rootView: DictionariesView(model: model)))
            window.title = "Dictionaries"
            window.styleMask = [.titled, .closable, .resizable]
            window.setContentSize(NSSize(width: 560, height: 620))
            window.isReleasedWhenClosed = false
            window.center()
            self.model = model
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}
